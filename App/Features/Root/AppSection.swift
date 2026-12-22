import Foundation
import ScanSpaceKit

/// The four sections of the app, in taskbar order.
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case objects
    case rooms
    case catalog
    case settings

    var id: String { rawValue }

    /// Taskbar button label, VoiceOver name and menu entry.
    var title: String {
        switch self {
        case .objects: "Objects"
        case .rooms: "Rooms"
        case .catalog: "Catalog"
        case .settings: "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .objects: "cube.transparent"
        case .rooms: "square.split.bottomrightquarter"
        case .catalog: "sofa"
        case .settings: "gearshape"
        }
    }

    /// The taskbar's pixel artwork of the section (a cube, a floor plan, a chair, sliders).
    var pixelIcon: RetroPixelIcon {
        switch self {
        case .objects: RetroPixelIcon.cube
        case .rooms: RetroPixelIcon.floorPlan
        case .catalog: RetroPixelIcon.chair
        case .settings: RetroPixelIcon.sliders
        }
    }

    /// The section shown at launch.
    static let initial: AppSection = .objects

    /// Sections built so far plus `selected`: a section is built the first time it is
    /// shown (its view models and its `NavigationStack` do not exist before) and then
    /// kept, so its navigation state survives switching sections.
    static func built(_ built: Set<AppSection>, selected: AppSection) -> Set<AppSection> {
        built.union([selected])
    }
}
