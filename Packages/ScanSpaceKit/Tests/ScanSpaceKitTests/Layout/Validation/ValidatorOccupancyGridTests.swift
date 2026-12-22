import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("ValidatorOccupancyGrid")
struct ValidatorOccupancyGridTests {
    typealias Support = ValidatorKernelSupport
    typealias Grid = ValidatorOccupancyGrid

    /// 2 m × 1 m at 0.25 m: 8 columns × 4 rows, binary-exact centres.
    static let roomBounds = PlanBounds(minX: 0, minZ: 0, maxX: 2, maxZ: 1)
    static let resolution: Double = 0.25

    private func makeGrid() throws -> Grid {
        try #require(Grid(bounds: Self.roomBounds, resolution: Self.resolution))
    }

    private func freeCount(_ grid: Grid) -> Int {
        var count = 0
        for row in 0..<grid.rows {
            for column in 0..<grid.columns where grid.isFree(column: column, row: row) {
                count += 1
            }
        }
        return count
    }

    // MARK: Dimensions

    @Test("dimensions, origin and cell centres")
    func dimensions() throws {
        let grid = try makeGrid()

        #expect(grid.columns == 8)
        #expect(grid.rows == 4)
        #expect(grid.cellCount == 32)
        #expect(grid.resolution == Self.resolution)
        #expect(grid.origin == Support.point(0, 0))
        #expect(Support.isClose(grid.center(column: 0, row: 0), Support.point(0.125, 0.125)))
        #expect(Support.isClose(grid.center(column: 7, row: 3), Support.point(1.875, 0.875)))
        #expect(freeCount(grid) == 32)
    }

    @Test("origin is the min corner and partial cells round up")
    func offsetOriginAndPartialCells() throws {
        let bounds = PlanBounds(minX: -1, minZ: 2, maxX: 0.1, maxZ: 3)

        let grid = try #require(Grid(bounds: bounds, resolution: 0.5))

        #expect(grid.origin == Support.point(-1, 2))
        #expect(grid.columns == 3)
        #expect(grid.rows == 2)
        #expect(Support.isClose(grid.center(column: 1, row: 1), Support.point(-0.25, 2.75)))
    }

    @Test("coarsens by doubling the resolution until the cells fit")
    func coarsening() throws {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 10, maxZ: 10)

        let grid = try #require(Grid(bounds: bounds, resolution: 0.05, maxCells: 100))

        #expect(grid.cellCount <= 100)
        #expect(Support.isClose(grid.resolution, 1.6))
        #expect(grid.columns == 7)
        #expect(grid.rows == 7)
    }

    @Test("the default cell budget coarsens a large apartment")
    func defaultBudget() throws {
        let bounds = PlanBounds(minX: 0, minZ: 0, maxX: 100, maxZ: 100)

        let grid = try #require(Grid(bounds: bounds, resolution: 0.05))

        #expect(grid.cellCount <= Grid.defaultMaxCells)
        #expect(Support.isClose(grid.resolution, 0.2))
    }

    @Test("a budget of one cell gives a single cell")
    func singleCell() throws {
        let grid = try #require(Grid(bounds: Self.roomBounds, resolution: 0.01, maxCells: 1))

        #expect(grid.columns == 1)
        #expect(grid.rows == 1)
        #expect(grid.resolution >= 2)
    }

    @Test("a tiny resolution over a huge plan still terminates")
    func extremeResolution() throws {
        let bounds = PlanBounds(minX: -1e6, minZ: -1e6, maxX: 1e6, maxZ: 1e6)

        let grid = try #require(Grid(bounds: bounds, resolution: 1e-300))

        #expect(grid.cellCount <= Grid.defaultMaxCells)
        #expect(grid.cellCount >= 1)
    }

    @Test("nil for empty or non-finite bounds", arguments: [
        PlanBounds(minX: 0, minZ: 0, maxX: 0, maxZ: 1),
        PlanBounds(minX: 0, minZ: 0, maxX: 1, maxZ: 0),
        PlanBounds(minX: 1, minZ: 0, maxX: 0, maxZ: 1),
        PlanBounds(minX: .nan, minZ: 0, maxX: 1, maxZ: 1),
        PlanBounds(minX: 0, minZ: 0, maxX: .infinity, maxZ: 1),
        PlanBounds(minX: -Double.greatestFiniteMagnitude, minZ: 0, maxX: Double.greatestFiniteMagnitude, maxZ: 1),
    ])
    func invalidBounds(bounds: PlanBounds) {
        #expect(Grid(bounds: bounds, resolution: 0.1) == nil)
    }

    @Test("nil for a resolution that is not positive and finite", arguments: [0.0, -0.1, Double.nan, .infinity])
    func invalidResolution(resolution: Double) {
        #expect(Grid(bounds: Self.roomBounds, resolution: resolution) == nil)
    }

    // MARK: Cells

    @Test("cell(at:) inside, on the borders and outside")
    func cellLookup() throws {
        let grid = try makeGrid()

        #expect(grid.cell(at: Support.point(0, 0)).map { [$0.column, $0.row] } == [0, 0])
        #expect(grid.cell(at: Support.point(2, 1)).map { [$0.column, $0.row] } == [7, 3])
        #expect(grid.cell(at: Support.point(0.25, 0.5)).map { [$0.column, $0.row] } == [1, 2])
        #expect(grid.cell(at: Support.point(0.3, 0.9)).map { [$0.column, $0.row] } == [1, 3])
        #expect(grid.cell(at: Support.point(-0.01, 0.5)) == nil)
        #expect(grid.cell(at: Support.point(2.01, 0.5)) == nil)
        #expect(grid.cell(at: Support.point(1, -0.01)) == nil)
        #expect(grid.cell(at: Support.point(1e300, 0.5)) == nil)
        #expect(grid.cell(at: Support.point(.nan, 0.5)) == nil)
    }

    @Test("isFree is false outside the grid")
    func isFreeOutside() throws {
        let grid = try makeGrid()

        #expect(grid.isFree(column: 0, row: 0))
        #expect(!grid.isFree(column: -1, row: 0))
        #expect(!grid.isFree(column: 8, row: 0))
        #expect(!grid.isFree(column: 0, row: 4))
        #expect(!grid.isFree(column: 0, row: -1))
    }

    @Test("blocking by a predicate on the cell centre")
    func blockByPredicate() throws {
        var grid = try makeGrid()

        grid.block { $0.x < 1 }

        #expect(!grid.isFree(column: 3, row: 0))
        #expect(!grid.isFree(column: 0, row: 3))
        #expect(grid.isFree(column: 4, row: 0))
        #expect(freeCount(grid) == 16)
    }

    @Test("blocking within bounds only tests cells whose centre is inside")
    func blockWithinBounds() throws {
        var grid = try makeGrid()
        let bounds = PlanBounds(minX: 0.5, minZ: 0.25, maxX: 1, maxZ: 0.75)

        grid.block(within: bounds) { _ in true }

        #expect(!grid.isFree(column: 2, row: 1))
        #expect(!grid.isFree(column: 3, row: 2))
        #expect(grid.isFree(column: 1, row: 1))
        #expect(grid.isFree(column: 4, row: 2))
        #expect(grid.isFree(column: 2, row: 0))
        #expect(freeCount(grid) == 28)
    }

    @Test("blocking within bounds clamps to the grid and ignores bad bounds")
    func blockWithinClamped() throws {
        var grid = try makeGrid()

        grid.block(within: PlanBounds(minX: -5, minZ: -5, maxX: 0.3, maxZ: 0.3)) { _ in true }
        grid.block(within: PlanBounds(minX: 10, minZ: 10, maxX: 20, maxZ: 20)) { _ in true }
        grid.block(within: PlanBounds(minX: .nan, minZ: 0, maxX: 1, maxZ: 1)) { _ in true }

        #expect(!grid.isFree(column: 0, row: 0))
        #expect(freeCount(grid) == 31)
    }

    // MARK: Components

    @Test("an open room is one component")
    func openRoomComponent() throws {
        let grid = try makeGrid()

        let components = grid.components()

        #expect(components.sizes == [32])
        #expect(components.label(column: 0, row: 0) == 0)
        #expect(components.label(column: 7, row: 3) == 0)
        #expect(components.columns == 8)
        #expect(components.rows == 4)
    }

    @Test("a blocked column splits the room into two components in row-major order")
    func splitRoom() throws {
        var grid = try makeGrid()
        grid.block { $0.x > 0.75 && $0.x < 1 }

        let components = grid.components()

        #expect(components.sizes == [12, 16])
        #expect(components.label(column: 0, row: 3) == 0)
        #expect(components.label(column: 4, row: 0) == 1)
        #expect(components.label(column: 3, row: 1) == nil)
        #expect(components.labels[3] == -1)
    }

    @Test("a one-cell gap in the blocked column joins both halves")
    func joinedByGap() throws {
        var grid = try makeGrid()
        grid.block { $0.x > 0.75 && $0.x < 1 && $0.z < 0.5 }
        grid.block { $0.x > 0.75 && $0.x < 1 && $0.z > 0.75 }

        let components = grid.components()

        #expect(grid.isFree(column: 3, row: 2))
        #expect(components.sizes == [29])
        #expect(components.label(column: 0, row: 0) == components.label(column: 7, row: 0))
    }

    @Test("components are the same on every run")
    func deterministicLabels() throws {
        var grid = try makeGrid()
        grid.block { ($0.x > 0.5 && $0.x < 0.75) || ($0.x > 1.25 && $0.x < 1.5) }

        let first = grid.components()
        let second = grid.components()

        #expect(first.labels == second.labels)
        #expect(first.sizes == second.sizes)
        #expect(first.sizes == [8, 8, 8])
    }

    @Test("a fully blocked grid has no components and labels outside are nil")
    func fullyBlocked() throws {
        var grid = try makeGrid()
        grid.block { _ in true }

        let components = grid.components()

        #expect(components.sizes.isEmpty)
        #expect(components.labels.allSatisfy { $0 == -1 })
        #expect(components.label(column: 0, row: 0) == nil)
        #expect(components.label(column: 99, row: 0) == nil)
    }

    // MARK: Nearest free cell

    @Test("nearest free cell is the cell under a free point")
    func nearestUnderPoint() throws {
        let grid = try makeGrid()

        let cell = try #require(grid.nearestFreeCell(to: Support.point(0.3, 0.3), maxDistance: 0.5))

        #expect(cell.column == 1)
        #expect(cell.row == 1)
    }

    @Test("nearest free cell skips blocked cells and breaks ties by the lowest row")
    func nearestSkipsBlocked() throws {
        var grid = try makeGrid()
        grid.block { $0.x < 1 }

        let cell = try #require(grid.nearestFreeCell(to: Support.point(0.5, 0.5), maxDistance: 1))

        #expect(cell.column == 4)
        #expect(cell.row == 1)
    }

    @Test("nearest free cell works for a point outside the grid")
    func nearestFromOutside() throws {
        let grid = try makeGrid()

        let cell = try #require(grid.nearestFreeCell(to: Support.point(-1, 0.5), maxDistance: 1.5))

        #expect(cell.column == 0)
        #expect(cell.row == 1)
    }

    @Test("nearest free cell is nil when nothing free is in range or the input is bad")
    func nearestNone() throws {
        var grid = try makeGrid()
        grid.block { $0.x < 1 }
        let point = Support.point(0.5, 0.5)

        #expect(grid.nearestFreeCell(to: point, maxDistance: 0.3) == nil)
        #expect(grid.nearestFreeCell(to: point, maxDistance: -1) == nil)
        #expect(grid.nearestFreeCell(to: point, maxDistance: .nan) == nil)
        #expect(grid.nearestFreeCell(to: Support.point(.nan, 0), maxDistance: 1) == nil)
    }

    @Test("nearest free cell accepts an infinite search distance")
    func nearestInfinite() throws {
        var grid = try makeGrid()
        grid.block { $0.x < 1.75 }

        let cell = try #require(grid.nearestFreeCell(to: Support.point(0, 0), maxDistance: .infinity))

        #expect(cell.column == 7)
        #expect(cell.row == 0)
    }
}
