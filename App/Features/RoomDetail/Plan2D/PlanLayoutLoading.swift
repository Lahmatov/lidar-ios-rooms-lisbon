import CoreGraphics
import Foundation
import Observation
import ScanSpaceKit

// The 2D plan's geometry (Phase 7): `PlanLayout.make` and its label layout run off the
// main actor, once per input, never in a view's `body`. `FloorPlan2DView` builds a
// `PlanLayoutKey` from its inputs and the bucketed size, `PlanLayoutLoader` turns it
// into a layout (from `PlanLayoutCache` or with `BlockingWork.run`) and records
// `.planLayout` for every layout it really makes.

/// Everything a `PlanLayout` depends on. The size is bucketed to whole points, so a
/// size that wobbles by a fraction of a point (a sheet settling, rounding in a stack)
/// does not make a new layout.
///
/// Hashable for `LRUCache` although `FloorPlan` is only `Equatable`: the hash leaves the
/// plan out (only its element counts go in), equality compares it last. Equal keys
/// therefore always have equal hashes.
struct PlanLayoutKey: Hashable, Sendable {
    var plan: FloorPlan
    /// Whole points, never negative (see `bucketedSize(_:)`).
    private(set) var size: CGSize
    var unit: LengthUnit
    var locale: Locale
    var showsObjects: Bool
    var padding: Double
    var minimumLabelLength: Double
    var labelGap: Double

    init(
        plan: FloorPlan,
        size: CGSize,
        unit: LengthUnit,
        locale: Locale,
        showsObjects: Bool,
        padding: Double,
        minimumLabelLength: Double,
        labelGap: Double
    ) {
        self.plan = plan
        self.size = Self.bucketedSize(size)
        self.unit = unit
        self.locale = locale
        self.showsObjects = showsObjects
        self.padding = padding
        self.minimumLabelLength = minimumLabelLength
        self.labelGap = labelGap
    }

    /// Rounds each side down to whole points; a negative or non-finite side becomes 0.
    static func bucketedSize(_ size: CGSize) -> CGSize {
        CGSize(width: bucketed(size.width), height: bucketed(size.height))
    }

    private static func bucketed(_ length: CGFloat) -> CGFloat {
        guard length.isFinite, length > 0 else { return 0 }
        return length.rounded(.down)
    }

    /// `false` for the zero size of the first layout pass: there is nothing to lay out yet.
    var isDrawable: Bool { size.width >= 1 && size.height >= 1 }

    /// The layout itself. Pure and `Sendable`, so it runs on any thread.
    func makeLayout() -> PlanLayout {
        PlanLayout.make(
            plan: plan,
            size: size,
            unit: unit,
            locale: locale,
            showsObjects: showsObjects,
            padding: padding,
            minimumLabelLength: minimumLabelLength,
            labelGap: labelGap
        )
    }

    static func == (lhs: PlanLayoutKey, rhs: PlanLayoutKey) -> Bool {
        // Cheap fields first; the plan (arrays of walls, rooms, objects) last.
        lhs.size.width == rhs.size.width
            && lhs.size.height == rhs.size.height
            && lhs.unit == rhs.unit
            && lhs.showsObjects == rhs.showsObjects
            && lhs.padding == rhs.padding
            && lhs.minimumLabelLength == rhs.minimumLabelLength
            && lhs.labelGap == rhs.labelGap
            && lhs.locale == rhs.locale
            && lhs.plan == rhs.plan
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(Double(size.width))
        hasher.combine(Double(size.height))
        hasher.combine(unit)
        hasher.combine(showsObjects)
        hasher.combine(padding)
        hasher.combine(minimumLabelLength)
        hasher.combine(labelGap)
        hasher.combine(locale)
        hasher.combine(plan.walls.count)
        hasher.combine(plan.rooms.count)
        hasher.combine(plan.objects.count)
    }
}

/// A made layout together with the key it was made for, so a view draws it at exactly
/// the size it was laid out for.
struct KeyedPlanLayout: Equatable, Sendable {
    let key: PlanLayoutKey
    let layout: PlanLayout
}

/// The last few layouts, shared by every 2D plan: switching from 3D back to 2D, or the
/// proposal preview showing the same room, finds its layout here instead of making it
/// again. Bounded (`LRUCache`); only used on the main actor.
@MainActor
final class PlanLayoutCache {
    static let shared = PlanLayoutCache()

    private var entries: LRUCache<PlanLayoutKey, PlanLayout>

    /// - Parameter countLimit: most layouts kept (a plan at a few sizes, units and with
    ///   or without objects).
    init(countLimit: Int = 8) {
        entries = LRUCache(countLimit: countLimit)
    }

    var count: Int { entries.count }

    /// The layout without changing the order (safe to call from `body`).
    func peek(_ key: PlanLayoutKey) -> PlanLayout? {
        entries.peek(key)
    }

    /// The layout, marked as most recently used.
    func layout(for key: PlanLayoutKey) -> PlanLayout? {
        entries.value(forKey: key)
    }

    func insert(_ layout: PlanLayout, for key: PlanLayoutKey) {
        entries.insert(layout, forKey: key)
    }

    func removeAll() {
        entries.removeAll()
    }
}

/// Makes the layout for the newest key off the main actor and publishes it. One per
/// `FloorPlan2DView`; the view reads `displayed(for:)` in `body` (a lookup, never a
/// layout) and calls `load(_:)` from `.task(id:)`.
@MainActor
@Observable
final class PlanLayoutLoader {
    /// The layout made for the newest requested key (or, while that one is being made,
    /// for an earlier one).
    private(set) var current: KeyedPlanLayout?

    @ObservationIgnored private let cache: PlanLayoutCache
    @ObservationIgnored private let performance: any PerformanceRecording
    /// The key of the newest `load`; an older result is cached but not shown.
    @ObservationIgnored private var requestedKey: PlanLayoutKey?
    /// How many layouts this loader made itself (not found in the cache). For tests.
    @ObservationIgnored private(set) var madeCount = 0

    /// - Parameters:
    ///   - cache: `nil` uses `PlanLayoutCache.shared`.
    ///   - performance: `nil` uses `PerformanceMonitor.shared`.
    init(cache: PlanLayoutCache? = nil, performance: (any PerformanceRecording)? = nil) {
        self.cache = cache ?? PlanLayoutCache.shared
        self.performance = performance ?? PerformanceMonitor.shared
    }

    /// What to draw for `key` right now: its layout when made or cached, else the last
    /// layout made (shown until the new one is ready, so a resize never flashes empty),
    /// else `nil`.
    func displayed(for key: PlanLayoutKey) -> KeyedPlanLayout? {
        if let current, current.key == key { return current }
        if let cached = cache.peek(key) { return KeyedPlanLayout(key: key, layout: cached) }
        return current
    }

    /// Makes (or finds) the layout for `key`. The newest call wins: a slower, older layout
    /// is cached but never replaces a newer one on screen.
    func load(_ key: PlanLayoutKey) async {
        guard key.isDrawable else { return }
        requestedKey = key
        if let current, current.key == key { return }
        if let cached = cache.layout(for: key) {
            current = KeyedPlanLayout(key: key, layout: cached)
            return
        }
        madeCount += 1
        let performance = self.performance
        let elementCount = key.plan.walls.count
        let made: PlanLayout
        do {
            made = try await BlockingWork.run {
                performance.measure(.planLayout, count: elementCount) { key.makeLayout() }
            }
        } catch {
            // `makeLayout` does not throw; nothing to show for a failed run.
            return
        }
        cache.insert(made, for: key)
        guard requestedKey == key else { return }
        current = KeyedPlanLayout(key: key, layout: made)
    }
}
