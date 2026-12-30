import Foundation

// Finishes (Phase 8): parameters of the piece materials (tile with grout, plank
// flooring, skirting). See `FinishParameters.swift` for the conventions.

// MARK: - Tile

public enum TilePattern: String, Codable, CaseIterable, Sendable {
    case straight
    case brick
    case diagonal
    case herringbone

    /// Retailer and calculator consensus, no standards text (medium confidence).
    public var defaultWasteFraction: Double {
        switch self {
        case .straight, .brick: 0.10
        case .diagonal: 0.15
        case .herringbone: 0.20
        }
    }
}

/// Grout for a tiled surface. Estimate: the formula text in the source was garbled.
public struct GroutParameters: Codable, Hashable, Sendable {
    public static let jointWidthRange: ClosedRange<Double> = 0.0005...0.03
    public static let tileThicknessRange: ClosedRange<Double> = 0.002...0.05
    public static let densityRange: ClosedRange<Double> = 0.5...3
    public static let defaultJointWidth: Double = 0.003
    public static let defaultTileThickness: Double = 0.009
    public static let defaultDensity: Double = 1.6
    public static let defaultWaste: Double = 0.10

    /// Metres.
    public var jointWidth: Double
    /// Joint depth, metres.
    public var tileThickness: Double
    /// Kilograms per litre. Estimate: inferred from the manufacturer's factor 1.6.
    public var density: Double
    public var wasteFraction: Double
    public var pricePerKilogram: FurniturePrice?

    public init(
        jointWidth: Double = GroutParameters.defaultJointWidth,
        tileThickness: Double = GroutParameters.defaultTileThickness,
        density: Double = GroutParameters.defaultDensity,
        wasteFraction: Double = GroutParameters.defaultWaste,
        pricePerKilogram: FurniturePrice? = nil
    ) {
        self.jointWidth = jointWidth
        self.tileThickness = tileThickness
        self.density = density
        self.wasteFraction = wasteFraction
        self.pricePerKilogram = pricePerKilogram
    }

    public var isValid: Bool {
        guard FinishBounds.isValid(jointWidth, in: Self.jointWidthRange) else { return false }
        guard FinishBounds.isValid(tileThickness, in: Self.tileThicknessRange) else { return false }
        guard FinishBounds.isValid(density, in: Self.densityRange) else { return false }
        return FinishBounds.isValid(wasteFraction, in: FinishBounds.wasteRange)
    }

    public func clamped() -> GroutParameters {
        GroutParameters(
            jointWidth: FinishBounds.clamped(jointWidth, to: Self.jointWidthRange, fallback: Self.defaultJointWidth),
            tileThickness: FinishBounds.clamped(tileThickness, to: Self.tileThicknessRange, fallback: Self.defaultTileThickness),
            density: FinishBounds.clamped(density, to: Self.densityRange, fallback: Self.defaultDensity),
            wasteFraction: FinishBounds.clamped(wasteFraction, to: FinishBounds.wasteRange, fallback: Self.defaultWaste),
            pricePerKilogram: pricePerKilogram
        )
    }
}

public struct TileParameters: Codable, Hashable, Sendable {
    public static let pieceSideRange: ClosedRange<Double> = 0.01...3
    public static let piecesPerBoxRange: ClosedRange<Int> = 1...1_000
    public static let defaultPieceWidth: Double = 0.30
    public static let defaultPieceLength: Double = 0.60
    /// Estimate: a placeholder, always take the value from the product.
    public static let defaultPiecesPerBox = 8

    /// Metres.
    public var pieceWidth: Double
    /// Metres.
    public var pieceLength: Double
    public var pattern: TilePattern
    /// Starts as `pattern.defaultWasteFraction`; editable.
    public var wasteFraction: Double
    public var piecesPerBox: Int
    /// `nil` leaves grout out of the estimate.
    public var grout: GroutParameters?
    public var openings: OpeningsPolicy

    public init(
        pieceWidth: Double = TileParameters.defaultPieceWidth,
        pieceLength: Double = TileParameters.defaultPieceLength,
        pattern: TilePattern = .straight,
        wasteFraction: Double? = nil,
        piecesPerBox: Int = TileParameters.defaultPiecesPerBox,
        grout: GroutParameters? = GroutParameters(),
        openings: OpeningsPolicy = .deductAll
    ) {
        self.pieceWidth = pieceWidth
        self.pieceLength = pieceLength
        self.pattern = pattern
        self.wasteFraction = wasteFraction ?? pattern.defaultWasteFraction
        self.piecesPerBox = piecesPerBox
        self.grout = grout
        self.openings = openings
    }

    /// Square metres of one piece.
    public var pieceArea: Double { pieceWidth * pieceLength }

    public var isValid: Bool {
        guard FinishBounds.isValid(pieceWidth, in: Self.pieceSideRange) else { return false }
        guard FinishBounds.isValid(pieceLength, in: Self.pieceSideRange) else { return false }
        guard FinishBounds.isValid(wasteFraction, in: FinishBounds.wasteRange) else { return false }
        guard Self.piecesPerBoxRange.contains(piecesPerBox), openings.isValid else { return false }
        return grout?.isValid ?? true
    }

    public func clamped() -> TileParameters {
        TileParameters(
            pieceWidth: FinishBounds.clamped(pieceWidth, to: Self.pieceSideRange, fallback: Self.defaultPieceWidth),
            pieceLength: FinishBounds.clamped(pieceLength, to: Self.pieceSideRange, fallback: Self.defaultPieceLength),
            pattern: pattern,
            wasteFraction: FinishBounds.clamped(wasteFraction, to: FinishBounds.wasteRange, fallback: pattern.defaultWasteFraction),
            piecesPerBox: FinishBounds.clamped(piecesPerBox, to: Self.piecesPerBoxRange),
            grout: grout?.clamped(),
            openings: openings.clamped()
        )
    }
}

// MARK: - Plank flooring

public enum PlankPattern: String, Codable, CaseIterable, Sendable {
    case straight
    case diagonal
    case herringbone

    /// Manufacturer support pages and retailer guides (medium confidence).
    public var defaultWasteFraction: Double {
        switch self {
        case .straight: 0.10
        case .diagonal: 0.15
        case .herringbone: 0.20
        }
    }
}

public struct PlankParameters: Codable, Hashable, Sendable {
    public static let areaPerPackRange: ClosedRange<Double> = 0.1...20
    /// Estimate: a placeholder, always take the value from the product.
    public static let defaultAreaPerPack: Double = 1.99

    /// Square metres in one pack.
    public var areaPerPack: Double
    public var pattern: PlankPattern
    /// Starts as `pattern.defaultWasteFraction`; editable.
    public var wasteFraction: Double

    public init(
        areaPerPack: Double = PlankParameters.defaultAreaPerPack,
        pattern: PlankPattern = .straight,
        wasteFraction: Double? = nil
    ) {
        self.areaPerPack = areaPerPack
        self.pattern = pattern
        self.wasteFraction = wasteFraction ?? pattern.defaultWasteFraction
    }

    public var isValid: Bool {
        FinishBounds.isValid(areaPerPack, in: Self.areaPerPackRange)
            && FinishBounds.isValid(wasteFraction, in: FinishBounds.wasteRange)
    }

    public func clamped() -> PlankParameters {
        PlankParameters(
            areaPerPack: FinishBounds.clamped(areaPerPack, to: Self.areaPerPackRange, fallback: Self.defaultAreaPerPack),
            pattern: pattern,
            wasteFraction: FinishBounds.clamped(wasteFraction, to: FinishBounds.wasteRange, fallback: pattern.defaultWasteFraction)
        )
    }
}

// MARK: - Skirting

public struct SkirtingParameters: Codable, Hashable, Sendable {
    public static let boardLengthRange: ClosedRange<Double> = 0.5...6
    /// Estimate: lengths of 2.4, 3 and 3.6 m are all on sale.
    public static let defaultBoardLength: Double = 2.4
    /// Estimate (medium to low confidence).
    public static let defaultWaste: Double = 0.10

    /// Metres.
    public var boardLength: Double
    public var wasteFraction: Double

    public init(
        boardLength: Double = SkirtingParameters.defaultBoardLength,
        wasteFraction: Double = SkirtingParameters.defaultWaste
    ) {
        self.boardLength = boardLength
        self.wasteFraction = wasteFraction
    }

    public var isValid: Bool {
        FinishBounds.isValid(boardLength, in: Self.boardLengthRange)
            && FinishBounds.isValid(wasteFraction, in: FinishBounds.wasteRange)
    }

    public func clamped() -> SkirtingParameters {
        SkirtingParameters(
            boardLength: FinishBounds.clamped(boardLength, to: Self.boardLengthRange, fallback: Self.defaultBoardLength),
            wasteFraction: FinishBounds.clamped(wasteFraction, to: FinishBounds.wasteRange, fallback: Self.defaultWaste)
        )
    }
}
