import Foundation

/// A square-cell occupancy grid over part of the plan, for the reachability flood fill.
///
/// Cells are stored row-major (`index = row * columns + column`); column `c` covers
/// `origin.x + c · resolution ..< origin.x + (c + 1) · resolution` along x, row `r` the
/// same along z. Every cell starts free; checks block cells whose centre an obstacle
/// covers. All operations are bounded: the grid never has more than the `maxCells` it
/// was created with, and no function recurses.
struct ValidatorOccupancyGrid: Sendable {
    /// Upper bound on the number of cells (500 × 500).
    static let defaultMaxCells = 250_000
    /// Safety bound on resolution doublings; more than enough to go from the smallest
    /// positive `Double` to the largest.
    private static let maxCoarseningSteps = 2_200

    /// The min corner of the grid (the bounds' `minX`, `minZ`).
    let origin: PlanPoint
    /// Cell size in metres: the requested resolution, doubled as often as needed to stay
    /// within the cell budget.
    let resolution: Double
    let columns: Int
    let rows: Int
    /// `true` = free, row-major.
    private var cells: [Bool]

    /// `nil` for non-finite or empty bounds (no width or no depth) and for a resolution
    /// that is not positive and finite. `maxCells` below 1 counts as 1.
    init?(bounds: PlanBounds, resolution: Double, maxCells: Int = ValidatorOccupancyGrid.defaultMaxCells) {
        let values = [bounds.minX, bounds.minZ, bounds.maxX, bounds.maxZ]
        guard values.allSatisfy(\.isFinite), resolution.isFinite, resolution > 0 else { return nil }
        let width = bounds.width
        let depth = bounds.depth
        guard width.isFinite, depth.isFinite, width > 0, depth > 0 else { return nil }
        let budget = Double(Swift.max(maxCells, 1))
        guard let size = Self.fittingSize(width: width, depth: depth, resolution: resolution, budget: budget) else {
            return nil
        }
        self.origin = PlanPoint(x: bounds.minX, z: bounds.minZ)
        self.resolution = size.resolution
        self.columns = size.columns
        self.rows = size.rows
        self.cells = Array(repeating: true, count: size.columns * size.rows)
    }

    var cellCount: Int { columns * rows }

    /// Centre of a cell in plan metres (also for indices outside the grid).
    func center(column: Int, row: Int) -> PlanPoint {
        let columnOffset: Double = (Double(column) + 0.5) * resolution
        let rowOffset: Double = (Double(row) + 0.5) * resolution
        return PlanPoint(x: origin.x + columnOffset, z: origin.z + rowOffset)
    }

    /// The cell containing `point`; points on the grid's max edge belong to the last
    /// cell. `nil` outside the grid or for a non-finite point.
    func cell(at point: PlanPoint) -> (column: Int, row: Int)? {
        guard let column = index(of: point.x - origin.x, count: columns),
              let row = index(of: point.z - origin.z, count: rows) else { return nil }
        return (column, row)
    }

    /// `false` for blocked cells and for indices outside the grid.
    func isFree(column: Int, row: Int) -> Bool {
        guard let index = storageIndex(column: column, row: row) else { return false }
        return cells[index]
    }

    /// Blocks every still-free cell whose centre satisfies `isBlocked`.
    mutating func block(where isBlocked: (PlanPoint) -> Bool) {
        blockCells(columns: 0..<columns, rows: 0..<rows, where: isBlocked)
    }

    /// Like `block(where:)`, but only for cells whose centre lies inside `bounds`
    /// (edges included). Bounds outside the grid or non-finite bounds block nothing.
    mutating func block(within bounds: PlanBounds, where isBlocked: (PlanPoint) -> Bool) {
        let values = [bounds.minX, bounds.minZ, bounds.maxX, bounds.maxZ]
        guard values.allSatisfy(\.isFinite), bounds.minX <= bounds.maxX, bounds.minZ <= bounds.maxZ else { return }
        guard let columnRange = candidateRange(from: bounds.minX - origin.x, to: bounds.maxX - origin.x, count: columns),
              let rowRange = candidateRange(from: bounds.minZ - origin.z, to: bounds.maxZ - origin.z, count: rows)
        else { return }
        blockCells(columns: columnRange, rows: rowRange) { centre in
            let insideX = centre.x >= bounds.minX && centre.x <= bounds.maxX
            let insideZ = centre.z >= bounds.minZ && centre.z <= bounds.maxZ
            return insideX && insideZ && isBlocked(centre)
        }
    }

    /// The 4-connected components of the free cells. Labels are numbered in row-major
    /// order of each component's first cell, so the same grid always gives the same
    /// labels. Iterative (explicit stack), so a large open room cannot overflow the stack.
    func components() -> ValidatorGridComponents {
        var labels = Array(repeating: -1, count: cells.count)
        var sizes: [Int] = []
        var stack: [Int] = []
        for seed in cells.indices where cells[seed] && labels[seed] == -1 {
            let label = sizes.count
            labels[seed] = label
            stack.append(seed)
            var size = 0
            while let current = stack.popLast() {
                size += 1
                for neighbour in neighbours(of: current) where cells[neighbour] && labels[neighbour] == -1 {
                    labels[neighbour] = label
                    stack.append(neighbour)
                }
            }
            sizes.append(size)
        }
        return ValidatorGridComponents(columns: columns, rows: rows, labels: labels, sizes: sizes)
    }

    /// The free cell whose centre is closest to `point` and at most `maxDistance` away
    /// (ties: lowest row, then lowest column). `point` may lie outside the grid;
    /// `maxDistance` may be `.infinity`. `nil` when there is none, for a negative or NaN
    /// distance or a non-finite point.
    func nearestFreeCell(to point: PlanPoint, maxDistance: Double) -> (column: Int, row: Int)? {
        guard point.x.isFinite, point.z.isFinite, !maxDistance.isNaN, maxDistance >= 0 else { return nil }
        let offsetX: Double = point.x - origin.x
        let offsetZ: Double = point.z - origin.z
        guard let columnRange = candidateRange(from: offsetX - maxDistance, to: offsetX + maxDistance, count: columns),
              let rowRange = candidateRange(from: offsetZ - maxDistance, to: offsetZ + maxDistance, count: rows)
        else { return nil }
        var best: (column: Int, row: Int)?
        var bestDistance = Double.infinity
        for row in rowRange {
            for column in columnRange where isFree(column: column, row: row) {
                let distance = PlanGeometry.distance(point, center(column: column, row: row))
                if distance <= maxDistance && distance < bestDistance {
                    best = (column, row)
                    bestDistance = distance
                }
            }
        }
        return best
    }

    // MARK: Helpers

    private struct Size {
        var resolution: Double
        var columns: Int
        var rows: Int
    }

    /// The first resolution (requested, then doubled) whose grid fits the budget; counts
    /// are computed in `Double` first so they cannot overflow `Int`.
    private static func fittingSize(width: Double, depth: Double, resolution: Double, budget: Double) -> Size? {
        var effective = resolution
        for _ in 0..<maxCoarseningSteps {
            guard effective.isFinite else { return nil }
            let columnCount = Swift.max((width / effective).rounded(.up), 1)
            let rowCount = Swift.max((depth / effective).rounded(.up), 1)
            let total: Double = columnCount * rowCount
            if total.isFinite && total <= budget {
                return Size(resolution: effective, columns: Int(columnCount), rows: Int(rowCount))
            }
            effective *= 2
        }
        return nil
    }

    /// The cell index for an offset from the origin along one axis, with the max edge
    /// mapped to the last cell; `nil` outside `0...count · resolution` or when not finite.
    private func index(of offset: Double, count: Int) -> Int? {
        guard offset.isFinite, offset >= 0 else { return nil }
        let scaled: Double = offset / resolution
        guard scaled.isFinite, scaled <= Double(count) else { return nil }
        let raw = Int(scaled.rounded(.down))
        return Swift.min(raw, count - 1)
    }

    /// Cells along one axis that may lie within `lower...upper` (offsets from the origin),
    /// clamped to the grid; one extra cell on each side absorbs rounding. Callers still
    /// test the exact condition. `nil` when the range misses the grid.
    private func candidateRange(from lower: Double, to upper: Double, count: Int) -> Range<Int>? {
        guard !lower.isNaN, !upper.isNaN, lower <= upper, count > 0 else { return nil }
        let maxIndex = Double(count - 1)
        let first: Double = (lower / resolution).rounded(.down) - 1
        let last: Double = (upper / resolution).rounded(.down) + 1
        guard last >= 0, first <= maxIndex else { return nil }
        let clampedFirst = Swift.min(Swift.max(first, 0), maxIndex)
        let clampedLast = Swift.min(Swift.max(last, 0), maxIndex)
        return Int(clampedFirst)..<(Int(clampedLast) + 1)
    }

    private mutating func blockCells(
        columns columnRange: Range<Int>,
        rows rowRange: Range<Int>,
        where isBlocked: (PlanPoint) -> Bool
    ) {
        for row in rowRange {
            for column in columnRange {
                guard let index = storageIndex(column: column, row: row), cells[index] else { continue }
                if isBlocked(center(column: column, row: row)) {
                    cells[index] = false
                }
            }
        }
    }

    private func storageIndex(column: Int, row: Int) -> Int? {
        guard column >= 0, column < columns, row >= 0, row < rows else { return nil }
        return row * columns + column
    }

    /// Row-major indices of the up to four edge neighbours of a cell.
    private func neighbours(of index: Int) -> [Int] {
        let row = index / columns
        let column = index % columns
        var result: [Int] = []
        result.reserveCapacity(4)
        if row > 0 { result.append(index - columns) }
        if column > 0 { result.append(index - 1) }
        if column < columns - 1 { result.append(index + 1) }
        if row < rows - 1 { result.append(index + columns) }
        return result
    }
}

/// The connected free areas of a `ValidatorOccupancyGrid`.
struct ValidatorGridComponents: Sendable {
    let columns: Int
    let rows: Int
    /// Row-major component label per cell; −1 for a blocked cell.
    let labels: [Int]
    /// Number of cells per label (`sizes[label]`).
    let sizes: [Int]

    /// The component of a cell; `nil` for a blocked cell or an index outside the grid.
    func label(column: Int, row: Int) -> Int? {
        guard column >= 0, column < columns, row >= 0, row < rows else { return nil }
        let index = row * columns + column
        guard labels.indices.contains(index) else { return nil }
        let label = labels[index]
        return label >= 0 ? label : nil
    }
}
