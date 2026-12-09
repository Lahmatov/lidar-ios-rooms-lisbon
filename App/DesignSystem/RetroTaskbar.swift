import SwiftUI
import ScanSpaceKit

/// One section of the taskbar.
struct RetroTaskbarItem<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    let systemImage: String

    var id: Value { value }

    init(_ title: String, systemImage: String, value: Value) {
        self.title = title
        self.systemImage = systemImage
        self.value = value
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
        .background(RetroColor.face.ignoresSafeArea(edges: .bottom))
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
        .padding(retroBorderWidth(.thinRaised) + 2)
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
            HStack(spacing: 6) {
                RetroMenuGlyph()
                    .frame(width: 18, height: 18)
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
        HStack(spacing: 4) {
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
                HStack(spacing: 6) {
                    Image(systemName: item.systemImage)
                    Text(item.title)
                        .fontWeight(isSelected ? .bold : .regular)
                        .lineLimit(1)
                }
            } else {
                Image(systemName: item.systemImage)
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
                    RetroDivider().padding(.horizontal, 4)
                }
            }
        }
        .retroRaisedPanel(padding: 2)
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
    }

    private func menuRow(_ item: RetroTaskbarItem<Value>) -> some View {
        let isSelected = item.value == selection
        return Button {
            selection = item.value
            isMenuOpen = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: item.systemImage)
                    .frame(width: 24)
                Text(item.title)
                    .fontWeight(isSelected ? .bold : .regular)
                Spacer(minLength: 16)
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
                .padding(.horizontal, 6)
                .frame(minHeight: RetroMetrics.minimumHitTarget - 8)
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
                        RetroTaskbarItem("Objects", systemImage: "cube.transparent", value: 0),
                        RetroTaskbarItem("Rooms", systemImage: "square.split.bottomrightquarter", value: 1),
                        RetroTaskbarItem("Catalog", systemImage: "sofa", value: 2),
                        RetroTaskbarItem("Settings", systemImage: "gearshape", value: 3),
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
