import Foundation

// The rows of one room: which finish covers which surface, and what it needs before
// rounding to packs.

/// A row of a room together with what the shopping list needs to round it to packs.
struct CalculatedLine {
    var line: EstimateLine
    /// Reduced to the parameters of its kind.
    var finish: FinishSpec
    var surface: FinishSurfaceKind
    /// `EstimateRoomSection.id` of the room.
    var sectionID: String
}

/// One finish on one part of a room, measured.
private struct SurfaceJob {
    var id: String
    var sectionID: String
    var surface: FinishSurfaceKind
    var title: String
    var finish: FinishSpec
    /// Square metres, or metres for skirting; `nil` when the surface has no usable size.
    var basis: Double?
    /// Walls only: the faces covered by the finish.
    var faces: [WallFaceMeasurement] = []
    var notes: [String] = []
}

/// How one material of a job is calculated and priced.
private struct MaterialRecipe {
    var material: EstimateMaterial
    var productName: String
    var productKey: FinishProductKey
    /// How much of the need's unit one `productKey.unitPrice` buys.
    var unitsPerPrice: Double
    var assumptions: [String]
    /// The need for a basis (square metres or metres).
    var need: (Double) throws -> MaterialNeed
}

extension FinishEstimator {
    static func section(for room: RoomSurfaceMeasurement, lines: [EstimateLine]) -> EstimateRoomSection {
        EstimateRoomSection(
            id: room.id,
            roomID: room.roomID,
            name: room.name,
            floorArea: room.floorArea,
            wallArea: room.wallNetArea(policy: .deductAll),
            perimeter: room.perimeter,
            ceilingHeight: room.ceilingHeight,
            usesAssumedHeight: room.usesAssumedHeight,
            lines: lines,
            subtotal: lines.reduce(CostSummary.zero) { $0.adding($1.cost) },
            missingWallLength: room.missingWallLength
        )
    }

    /// Walls (one row per distinct finish, in order of the faces), floor, ceiling and
    /// skirting. Surfaces without a finish, with `noFinish`, or without any size have no
    /// row; neither has a finish whose kind does not belong on the surface.
    static func calculatedLines(for room: RoomSurfaceMeasurement, finishes: RoomFinishes) -> [CalculatedLine] {
        let floorArea = usable(room.floorArea) // The ceiling is flat: the same area.
        let skirtingRun = usable(room.perimeter) == nil ? nil : usable(room.skirtingRun)
        let otherJobs = [
            roomWideJob(.floor, finish: finishes.floor, basis: floorArea, room: room),
            roomWideJob(.ceiling, finish: finishes.ceiling, basis: floorArea, room: room),
            roomWideJob(.skirting, finish: finishes.skirting, basis: skirtingRun, room: room),
        ]
        let jobs = wallJobs(for: room, finishes: finishes) + otherJobs.compactMap { $0 }
        return jobs.flatMap { rows(for: $0) }
    }

    /// `value` when it can be a measured size, else `nil`.
    private static func usable(_ value: Double) -> Double? {
        value.isFinite && value >= 0 ? value : nil
    }

    /// The finish with only the parameters of its kind, so leftovers of other kinds do not
    /// split a surface into several rows; `nil` when there is nothing to estimate.
    private static func relevantFinish(_ finish: FinishSpec?, on surface: FinishSurfaceKind) -> FinishSpec? {
        guard let finish, finish.kind != .noFinish, surface.allowedKinds.contains(finish.kind) else { return nil }
        return FinishSpec(product: finish.product, name: finish.name, color: finish.color, unitPrice: finish.unitPrice)
    }

    private static func roomWideJob(
        _ surface: FinishSurfaceKind,
        finish: FinishSpec?,
        basis: Double?,
        room: RoomSurfaceMeasurement
    ) -> SurfaceJob? {
        guard let relevant = relevantFinish(finish, on: surface) else { return nil }
        return SurfaceJob(
            id: "\(room.id)-\(surface.rawValue)-0",
            sectionID: room.id,
            surface: surface,
            title: surface.displayName,
            finish: relevant,
            basis: basis
        )
    }

    private static func wallJobs(for room: RoomSurfaceMeasurement, finishes: RoomFinishes) -> [SurfaceJob] {
        var order: [FinishSpec] = []
        var facesByFinish: [FinishSpec: [WallFaceMeasurement]] = [:]
        for face in room.faces {
            let effective = finishes.effectiveWallFinish(for: face.face)
            guard let finish = relevantFinish(effective, on: .wall) else { continue }
            if facesByFinish[finish] == nil { order.append(finish) }
            facesByFinish[finish, default: []].append(face)
        }
        // A wall side the room passes twice is one wall, as in the editor.
        let wallCount = room.wallSides.count
        return order.enumerated().map { index, finish in
            let faces = facesByFinish[finish] ?? []
            let title = FinishSurfaceKind.wall.displayName
            let coveredCount = Set(faces.map { $0.face }).count
            return SurfaceJob(
                id: "\(room.id)-\(FinishSurfaceKind.wall.rawValue)-\(index)",
                sectionID: room.id,
                surface: .wall,
                title: coveredCount == wallCount ? title : "\(title) (\(coveredCount) of \(wallCount))",
                finish: finish,
                basis: netArea(of: faces, policy: openingsPolicy(of: finish.product)),
                faces: faces,
                notes: room.usesAssumedHeight ? [FinishEstimateText.assumedHeightNote] : []
            )
        }
    }

    /// `nil` when a face has no usable size.
    private static func netArea(of faces: [WallFaceMeasurement], policy: OpeningsPolicy) -> Double? {
        var total = 0.0
        for face in faces {
            guard usable(face.length) != nil, usable(face.height) != nil else { return nil }
            total += face.netArea(policy: policy)
        }
        return usable(total)
    }

    private static func openingsPolicy(of product: FinishProduct) -> OpeningsPolicy {
        switch product {
        case .paint(let parameters): parameters.openings
        case .wallpaper(let parameters): parameters.openings
        case .tile(let parameters): parameters.openings
        case .noFinish, .plank, .skirting: .deductAll
        }
    }

    // MARK: - Rows

    private static func rows(for job: SurfaceJob) -> [CalculatedLine] {
        if let basis = job.basis, basis <= PackRounding.tolerance { return [] }
        guard let main = mainRecipe(for: job) else { return [] }
        let mainLine = calculatedLine(for: job, recipe: main, idSuffix: "")
        // Tile values that cannot be used are reported once, on the tile row.
        guard mainLine.line.issue == nil, let grout = groutRecipe(for: job) else { return [mainLine] }
        return [mainLine, calculatedLine(for: job, recipe: grout, idSuffix: "-grout")]
    }

    private static func mainRecipe(for job: SurfaceJob) -> MaterialRecipe? {
        let finish = job.finish
        let unitsPerPrice: Double
        let material: EstimateMaterial
        let assumptions: [String]
        let need: (Double) throws -> MaterialNeed
        switch finish.product {
        case .noFinish:
            return nil
        case .paint(let parameters):
            material = .paint
            unitsPerPrice = 1
            assumptions = PaintCalculator.needAssumptions(parameters) + openingsAssumption(parameters.openings, for: job)
            need = { try PaintCalculator.need(area: $0, parameters: parameters) }
        case .wallpaper(let parameters):
            let faces = job.faces
            material = .wallpaper
            unitsPerPrice = parameters.rollLength
            assumptions = WallpaperCalculator.needAssumptions(parameters) + openingsAssumption(parameters.openings, for: job)
            need = { _ in try WallpaperCalculator.need(faces: faces, parameters: parameters) }
        case .tile(let parameters):
            material = .tile
            unitsPerPrice = TileCalculator.boxArea(parameters)
            assumptions = TileCalculator.assumptions(parameters) + openingsAssumption(parameters.openings, for: job)
            need = { try TileCalculator.need(area: $0, parameters: parameters) }
        case .plank(let parameters):
            material = .plank
            unitsPerPrice = parameters.areaPerPack
            assumptions = PlankCalculator.assumptions(parameters)
            need = { try PlankCalculator.need(area: $0, parameters: parameters) }
        case .skirting(let parameters):
            material = .skirting
            unitsPerPrice = parameters.boardLength
            assumptions = SkirtingCalculator.assumptions(parameters)
            need = { try SkirtingCalculator.need(run: $0, parameters: parameters) }
        }
        return MaterialRecipe(
            material: material,
            productName: productName(of: finish),
            productKey: finish.productKey,
            unitsPerPrice: unitsPerPrice,
            assumptions: assumptions,
            need: need
        )
    }

    private static func groutRecipe(for job: SurfaceJob) -> MaterialRecipe? {
        guard case .tile(let parameters) = job.finish.product, let grout = parameters.grout else { return nil }
        // The tile's key with the price of the grout: the price of the tile says nothing
        // about which grout is bought.
        var key = job.finish.productKey
        key.unitPrice = grout.pricePerKilogram
        return MaterialRecipe(
            material: .grout,
            // The tile it is for; screens and exports show the material next to it.
            productName: productName(of: job.finish),
            productKey: key,
            unitsPerPrice: 1,
            assumptions: TileCalculator.groutAssumptions(grout),
            need: { try TileCalculator.groutNeed(area: $0, parameters: parameters, grout: grout) }
        )
    }

    private static func calculatedLine(for job: SurfaceJob, recipe: MaterialRecipe, idSuffix: String) -> CalculatedLine {
        var need: MaterialNeed?
        var issue: FinishCalculationError?
        do {
            guard let basis = job.basis else { throw FinishCalculationError.invalidMeasurement }
            need = try recipe.need(basis)
        } catch {
            issue = calculationError(error)
        }
        var cost: FurniturePrice?
        if let need {
            cost = FinishEstimator.cost(of: need.total, at: recipe.productKey.unitPrice, unitsPerPrice: recipe.unitsPerPrice)
        }
        let line = EstimateLine(
            id: job.id + idSuffix,
            material: recipe.material,
            surfaceTitle: job.title,
            productName: recipe.productName,
            productKey: recipe.productKey,
            basis: job.basis ?? 0,
            basisUnit: job.surface == .skirting ? .meter : .squareMeter,
            need: need,
            cost: cost,
            isPriceMissing: need != nil && cost == nil,
            issue: issue,
            assumptions: recipe.assumptions + job.notes,
            surface: job.surface
        )
        return CalculatedLine(line: line, finish: job.finish, surface: job.surface, sectionID: job.sectionID)
    }

    /// The calculators only throw `FinishCalculationError`; anything else would mean the
    /// surface could not be calculated.
    static func calculationError(_ error: any Error) -> FinishCalculationError {
        (error as? FinishCalculationError) ?? .invalidMeasurement
    }

    private static func productName(of finish: FinishSpec) -> String {
        let name = FinishSpec.normalizedName(finish.name)
        return name.isEmpty ? finish.kind.displayName : name
    }

    /// Floors and ceilings have no openings to talk about.
    private static func openingsAssumption(_ policy: OpeningsPolicy, for job: SurfaceJob) -> [String] {
        job.surface == .wall ? [AssumptionText.openings(policy)] : []
    }
}
