import SwiftUI
import ScanSpaceKit

/// One section of the taskbar.
struct RetroTaskbarItem<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let systemImage: String
    /// The original 16 x 16 artwork drawn in place of `systemImage` (Phase 7.1).
    let pixelIcon: RetroPixelIcon?

    var id: Value { value }

    init(_ title: String, systemImage: String, value: Value) {
        self.title = title
        self.systemImage = systemImage
        self.pixelIcon = nil
        self.value = value
    }

    /// A section with pixel artwork; `systemImage` stays the fallback name.
    init(_ title: String, pixelIcon: RetroPixelIcon, systemImage: String = "square", value: Value) {
        self.title = title
        self.systemImage = systemImage
        self.pixelIcon = pixelIcon
        self.value = value
    }
}

/// The icon of a taskbar item: its pixel artwork, else its SF Symbol. Decorative.
private struct RetroTaskbarItemIcon<Value: Hashable>: View {
    let item: RetroTaskbarItem<Value>

    var body: some View {
        if let pixelIcon = item.pixelIcon {
            RetroPixelIconView(icon: pixelIcon)
        } else {
            Image(systemName: item.systemImage)
        }
    }
}

/// The app's section switcher: a raised bar pinned to the bottom (put it in
/// `safeAreaInset(edge: .bottom, spacing: 0)`), with a "Menu" button that lists the
/// sections, one button per section (the active one pressed in and bold) and a sunken
/// clock cell on the right.
///
/// - The clock redraws once a minute, on the minute (`RetroMinuteSchedule`), never per second.
/// - Buttons keep 44 pt targets. When the labels do not fit (large Dynamic Type), the
///   inactive buttons drop to icons, then all of them, and the row scrolls sideways.
/// - Section icons are 16 x 16 pixel artwork (`RetroPixelIcon`), decorative: the button's
///   label is the section's name.
/// - Every section button is labelled with the section's name and carries the selected
///   trait; the active state is also the pressed-in shape and the bold text, not colour.
struct RetroTaskbar<Value: Hashable>: View {
    private let items: [RetroTaskbarItem<Value>]
    @Binding private var selection: Value
    private let menuTitle: String

    @State private var isMenuOpen = false

    init(items: [RetroTaskbarItem<Value>], selection: Binding<Value>, menuTitle: String = "Menu") {
        self.items = items
        self._selection = selection
        self.menuTitle = menuTitle
    }

    var body: some View {
        VStack(spacing: 0) {
            if isMenuOpen {
                menuPanel
            }
            bar
        }
        // The face colour continues under the home indicator.
        .background(RetroColor.face.ignoresSafeArea(edges: .bottom))
        // The bar stays at the bottom of the screen when the keyboard opens; the keyboard
        // covers it (a text field above it still scrolls into view).
        // NOTE: verify on a device that the content area does not keep a gap above the
        // keyboard because of the bar.
        .ignoresSafeArea(.keyboard, edges: .bottom)
        .accessibilityAction(.escape) { isMenuOpen = false }
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: RetroMetrics.spacing) {
            menuButton
            sectionButtons
                .frame(maxWidth: .infinity, alignment: .leading)
            RetroTaskbarClock()
        }
        .padding(retroBorderWidth(.thinRaised) + RetroMetrics.spacingTight)
        .retroBevel(.thinRaised, fill: RetroColor.face)
    }

    private var menuButton: some View {
        Button {
            isMenuOpen.toggle()
            if isMenuOpen {
                // NOTE: The panel appears above the bar without moving VoiceOver focus, so
                // it is announced. Confirm the wording and timing with VoiceOver on a device.
                AccessibilityNotification.Announcement("\(menuTitle) open, \(items.count) sections").post()
            }
        } label: {
            HStack(spacing: RetroMetrics.insetPadding) {
                RetroMenuGlyph()
                    .frame(width: RetroMetrics.iconSide, height: RetroMetrics.iconSide)
                Text(menuTitle)
                    .fontWeight(.bold)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.retro(.normal, isOn: isMenuOpen))
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(menuTitle)
        .accessibilityValue(isMenuOpen ? "Open" : "Closed")
        .accessibilityHint("Lists the sections")
    }

    /// Labels for every button, else a label for the active one only, else icons in a
    /// row that scrolls.
    private var sectionButtons: some View {
        ViewThatFits(in: .horizontal) {
            buttonRow(titles: .all)
            buttonRow(titles: .selectedOnly)
            ScrollView(.horizontal, showsIndicators: false) {
                buttonRow(titles: .none)
            }
        }
    }

    private enum TitleMode {
        case all
        case selectedOnly
        case none
    }

    private func buttonRow(titles: TitleMode) -> some View {
        HStack(spacing: RetroMetrics.spacingSmall) {
            ForEach(items) { item in
                let isSelected = item.value == selection
                let showsTitle = titles == .all || (titles == .selectedOnly && isSelected)
                sectionButton(item, isSelected: isSelected, showsTitle: showsTitle)
            }
        }
    }

    private func sectionButton(_ item: RetroTaskbarItem<Value>, isSelected: Bool, showsTitle: Bool) -> some View {
        Button {
            selection = item.value
            isMenuOpen = false
        } label: {
            if showsTitle {
                HStack(spacing: RetroMetrics.insetPadding) {
                    RetroTaskbarItemIcon(item: item)
                    Text(item.title)
                        .fontWeight(isSelected ? .bold : .regular)
                        .lineLimit(1)
                }
            } else {
                RetroTaskbarItemIcon(item: item)
            }
        }
        .buttonStyle(.retro(.normal, isOn: isSelected))
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: Menu

    private var menuPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                menuRow(item)
                if item.id != items.last?.id {
                    RetroDivider().padding(.horizontal, RetroMetrics.spacingSmall)
                }
            }
        }
        .retroRaisedPanel(padding: RetroMetrics.spacingTight)
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, RetroMetrics.spacingTight)
        .padding(.bottom, RetroMetrics.spacingTight)
    }

    private func menuRow(_ item: RetroTaskbarItem<Value>) -> some View {
        let isSelected = item.value == selection
        return Button {
            selection = item.value
            isMenuOpen = false
        } label: {
            HStack(spacing: RetroMetrics.groupPadding) {
                RetroTaskbarItemIcon(item: item)
                    .frame(width: RetroMetrics.barButtonSide)
                Text(item.title)
                    .fontWeight(isSelected ? .bold : .regular)
                Spacer(minLength: RetroMetrics.screenMargin)
                if isSelected {
                    Image(systemName: "checkmark")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.retroToolbar)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: Clock

/// The minutes of a clock: an entry now and one on every full minute after it
/// (`RetroClockFormat.secondsUntilNextMinute`), so a view redraws once a minute.
struct RetroMinuteSchedule: TimelineSchedule {
    struct Entries: Sequence, IteratorProtocol {
        private var upcoming: Date

        init(startingAt start: Date) {
            upcoming = start
        }

        mutating func next() -> Date? {
            let current = upcoming
            upcoming = current.addingTimeInterval(RetroClockFormat.secondsUntilNextMinute(after: current))
            return current
        }
    }

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(startingAt: startDate)
    }
}

/// The sunken clock cell of the taskbar.
struct RetroTaskbarClock: View {
    var body: some View {
        TimelineView(RetroMinuteSchedule()) { context in
            Text(RetroClockFormat.string(for: context.date))
                .font(.retroSmall)
                .monospacedDigit()
                .foregroundStyle(RetroColor.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, RetroMetrics.insetPadding)
                .frame(minHeight: RetroMetrics.minimumHitTarget - RetroMetrics.spacing)
                .retroBevel(.thinSunken, fill: RetroColor.face)
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(RetroClockFormat.accessibilityLabel(for: context.date))
        }
    }
}

// MARK: Glyph

/// The "Menu" glyph, original: a navy diamond around a smaller teal one.
struct RetroMenuGlyph: View {
    var body: some View {
        ZStack {
            RetroDiamond().fill(RetroColor.selection)
            RetroDiamond().fill(RetroColor.desktop).scaleEffect(0.45)
        }
        .accessibilityHidden(true)
    }
}

/// A square standing on a corner, filling its frame.
struct RetroDiamond: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.closeSubpath()
        return path
    }
}

private struct RetroTaskbarPreview: View {
    @State private var selection = 1

    var body: some View {
        Color(retro: RetroPalette.desktop)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                RetroTaskbar(
                    items: [
                        RetroTaskbarItem("Objects", pixelIcon: .cube, value: 0),
                        RetroTaskbarItem("Rooms", pixelIcon: .floorPlan, value: 1),
                        RetroTaskbarItem("Catalog", pixelIcon: .chair, value: 2),
                        RetroTaskbarItem("Settings", pixelIcon: .sliders, value: 3),
                    ],
                    selection: $selection
                )
            }
    }
}

#Preview("Taskbar") {
    RetroTaskbarPreview()
}

#Preview("Taskbar, accessibility text") {
    RetroTaskbarPreview()
        .environment(\.dynamicTypeSize, .accessibility3)
}
