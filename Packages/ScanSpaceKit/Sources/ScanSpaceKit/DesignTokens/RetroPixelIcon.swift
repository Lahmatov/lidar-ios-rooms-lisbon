import Foundation

// Original 16 x 16 pixel icons for the retro design system (Phase 7.1): the taskbar's
// sections and the four message kinds. Plain data (rows of characters over a small palette)
// so the grids are unit-tested; `RetroPixelIconView` in App/DesignSystem draws them in one
// Canvas with whole-pixel cells. The artwork is original (a cube, a floor plan, a chair,
// sliders, "i", "!", a cross, "?"): it imitates no existing icon, logo or button.

/// A 16 x 16 icon: `rows` are 16 strings of 16 characters, each a key of `palette`.
public struct RetroPixelIcon: Equatable, Sendable {
    /// Cells per side.
    public static let side = 16

    /// A cell that is not drawn.
    public static let transparent: Character = "."

    /// The characters an icon may use and the colour of each (`transparent` has none).
    /// - `K` black (`RetroPalette.text`), `W` white (`highlight`), `L` light, `G` face grey,
    ///   `S` shadow grey, `N` navy (`iconInfo`), `T` desktop teal, `Y` yellow (`iconWarning`),
    ///   `R` red (`iconError`), `B` blue (`titleBarEnd`).
    public static let palette: [Character: RetroRGB] = [
        "K": RetroPalette.text,
        "W": RetroPalette.highlight,
        "L": RetroPalette.light,
        "G": RetroPalette.face,
        "S": RetroPalette.shadow,
        "N": RetroPalette.iconInfo,
        "T": RetroPalette.desktop,
        "Y": RetroPalette.iconWarning,
        "R": RetroPalette.iconError,
        "B": RetroPalette.titleBarEnd,
    ]

    /// A short identifier ("cube", "info"); unique among `all`.
    public let name: String
    public let rows: [String]

    public init(name: String, rows: [String]) {
        self.name = name
        self.rows = rows
    }

    /// 16 rows of 16 characters, every character `transparent` or in `palette`.
    public var isValid: Bool {
        guard rows.count == Self.side else { return false }
        return rows.allSatisfy { row in
            row.count == Self.side
                && row.allSatisfy { $0 == Self.transparent || Self.palette[$0] != nil }
        }
    }

    /// Cells that are drawn.
    public var filledCellCount: Int {
        rows.reduce(0) { total, row in total + row.filter { $0 != Self.transparent }.count }
    }

    /// The colour of the cell, or `nil` for a transparent cell or a position outside the grid.
    public func color(row: Int, column: Int) -> RetroRGB? {
        guard rows.indices.contains(row) else { return nil }
        let characters = Array(rows[row])
        guard characters.indices.contains(column) else { return nil }
        return Self.palette[characters[column]]
    }

    // MARK: Taskbar sections

    /// Objects: a cube.
    public static let cube = RetroPixelIcon(name: "cube", rows: [
        "................",
        "....KKKKKKKKKKK.",
        "...KWWWWWWWWWKK.",
        "..KWWWWWWWWWKSK.",
        ".KKKKKKKKKKKSSK.",
        ".KGGGGGGGGGKSSK.",
        ".KGGGGGGGGGKSSK.",
        ".KGGGGGGGGGKSSK.",
        ".KGGGGGGGGGKSSK.",
        ".KGGGGGGGGGKSSK.",
        ".KGGGGGGGGGKSSK.",
        ".KGGGGGGGGGKSSK.",
        ".KGGGGGGGGGKSK..",
        ".KGGGGGGGGGKK...",
        ".KKKKKKKKKKK....",
        "................",
    ])

    /// Rooms: a floor plan with two rooms, a doorway and a window.
    public static let floorPlan = RetroPixelIcon(name: "floorPlan", rows: [
        "................",
        ".KKBBBBKKKKKKKK.",
        ".KWWWWWWKWWWWWK.",
        ".KWWWWWWKWWWWWK.",
        ".KWWWWWWKWWWWWK.",
        ".KWWWWWWKKKKKKK.",
        ".KWWWWWWKWWWWWK.",
        ".KWWWWWWKWWWWWK.",
        ".KWWWWWWWWWWWWK.",
        ".KWWWWWWWWWWWWK.",
        ".KWWWWWWKWWWWWK.",
        ".KWWWWWWKWWWWWK.",
        ".KWWWWWWKWWWWWK.",
        ".KKKKKKKKKKKKKK.",
        "................",
        "................",
    ])

    /// Catalog: a chair seen from the side.
    public static let chair = RetroPixelIcon(name: "chair", rows: [
        "................",
        "....KKKK........",
        "....KBBK........",
        "....KBBK........",
        "....KBBK........",
        "....KBBK........",
        "....KBBKKKKKKK..",
        "....KBBBBBBBBK..",
        "....KKKKKKKKKK..",
        "....KK......KK..",
        "....KK......KK..",
        "....KK......KK..",
        "....KK......KK..",
        "....KK......KK..",
        "................",
        "................",
    ])

    /// Settings: three sliders.
    public static let sliders = RetroPixelIcon(name: "sliders", rows: [
        "................",
        "................",
        "................",
        "...KKK..........",
        "SSSKGKSSSSSSSSSS",
        "...KKK..........",
        "................",
        "..........KKK...",
        "SSSSSSSSSSKGKSSS",
        "..........KKK...",
        "................",
        "......KKK.......",
        "SSSSSSKGKSSSSSSS",
        "......KKK.......",
        "................",
        "................",
    ])

    // MARK: Message kinds

    /// Information: a navy disc with an "i".
    public static let info = RetroPixelIcon(name: "info", rows: [
        ".....KKKKKK.....",
        "...KNNNNNNNNK...",
        "..KNNNNNNNNNNK..",
        ".KNNNNNWWNNNNNK.",
        "KNNNNNNWWNNNNNNK",
        "KNNNNNNNNNNNNNNK",
        "KNNNNNWWWNNNNNNK",
        "KNNNNNNWWNNNNNNK",
        "KNNNNNNWWNNNNNNK",
        "KNNNNNNWWNNNNNNK",
        "KNNNNNNWWNNNNNNK",
        "KNNNNNNWWNNNNNNK",
        ".KNNNNWWWWNNNNK.",
        "..KNNNNNNNNNNK..",
        "...KNNNNNNNNK...",
        ".....KKKKKK.....",
    ])

    /// Warning: a yellow triangle with an "!".
    public static let warning = RetroPixelIcon(name: "warning", rows: [
        "................",
        ".......KK.......",
        "......KYYK......",
        "......KYYK......",
        ".....KYYYYK.....",
        ".....KYKKYK.....",
        "....KYYKKYYK....",
        "....KYYKKYYK....",
        "...KYYYKKYYYK...",
        "...KYYYKKYYYK...",
        "..KYYYYYYYYYYK..",
        "..KYYYYKKYYYYK..",
        ".KYYYYYKKYYYYYK.",
        ".KYYYYYYYYYYYYK.",
        "KKKKKKKKKKKKKKKK",
        "................",
    ])

    /// Error: a red disc with a cross.
    public static let error = RetroPixelIcon(name: "error", rows: [
        ".....KKKKKK.....",
        "...KRRRRRRRRK...",
        "..KRRRRRRRRRRK..",
        ".KRRRRRRRRRRRRK.",
        "KRRRWWRRRRWWRRRK",
        "KRRRRWWRRWWRRRRK",
        "KRRRRRWWWWRRRRRK",
        "KRRRRRRWWRRRRRRK",
        "KRRRRRWWWWRRRRRK",
        "KRRRRWWRRWWRRRRK",
        "KRRRWWRRRRWWRRRK",
        "KRRWWRRRRRRWWRRK",
        ".KRRRRRRRRRRRRK.",
        "..KRRRRRRRRRRK..",
        "...KRRRRRRRRK...",
        ".....KKKKKK.....",
    ])

    /// Question: a white disc with a navy "?".
    public static let question = RetroPixelIcon(name: "question", rows: [
        ".....KKKKKK.....",
        "...KWWWWWWWWK...",
        "..KWWWWWWWWWWK..",
        ".KWWWWNNNNWWWWK.",
        "KWWWWNNWWNNWWWWK",
        "KWWWWWWWWNNWWWWK",
        "KWWWWWWWNNWWWWWK",
        "KWWWWWWNNWWWWWWK",
        "KWWWWWWNNWWWWWWK",
        "KWWWWWWWWWWWWWWK",
        "KWWWWWWNNWWWWWWK",
        "KWWWWWWNNWWWWWWK",
        ".KWWWWWWWWWWWWK.",
        "..KWWWWWWWWWWK..",
        "...KWWWWWWWWK...",
        ".....KKKKKK.....",
    ])

    /// Every icon, sections first.
    public static let all: [RetroPixelIcon] = [cube, floorPlan, chair, sliders, info, warning, error, question]
}
