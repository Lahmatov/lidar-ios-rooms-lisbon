import SwiftUI
import ScanSpaceKit

// MARK: Panels

extension View {
    /// A sunken panel around padded content: text areas, chat messages, read-only values.
    func retroInsetPanel(fill: Color = RetroColor.window, padding: CGFloat = RetroMetrics.insetPadding) -> some View {
        self.padding(padding + retroBorderWidth(.sunken))
            .retroBevel(.sunken, fill: fill)
    }

    /// A sunken frame around content that draws edge to edge: the 2D plan's drawing area
    /// (white), the 3D view (desktop teal or light), an image.
    func retroSunkenFrame(fill: Color = RetroColor.window) -> some View {
        self.padding(retroBorderWidth(.sunken))
            .retroBevel(.sunken, fill: fill)
    }

    /// A raised panel on the face colour (tool palettes, cards on the desktop).
    func retroRaisedPanel(padding: CGFloat = RetroMetrics.windowPadding) -> some View {
        self.padding(padding + retroBorderWidth(.raised))
            .retroBevel(.raised, fill: RetroColor.face)
    }
}

/// A group box: an etched border with a bold caption sitting on its top edge.
struct RetroGroupBox<Content: View>: View {
    private let caption: String
    private let content: Content

    /// How far the caption rises above the border; grows with Dynamic Type.
    @ScaledMetric(relativeTo: .subheadline) private var captionOverhang: CGFloat = 10

    init(_ caption: String, @ViewBuilder content: () -> Content) {
        self.caption = caption
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, RetroMetrics.groupPadding)
            .padding(.bottom, RetroMetrics.groupPadding)
            .padding(.top, captionOverhang + RetroMetrics.windowPadding)
            .retroBevel(.etched, fill: nil)
            .padding(.top, captionOverhang)
            .overlay(alignment: .topLeading) {
                Text(caption)
                    .font(.retroCaption)
                    .foregroundStyle(RetroColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, RetroMetrics.spacingSmall)
                    .background(RetroColor.face)
                    .padding(.leading, RetroMetrics.windowPadding)
                    .accessibilityAddTraits(.isHeader)
            }
    }
}

/// An etched horizontal line (menu separators, between dialog sections).
struct RetroDivider: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let line = CGFloat(PixelAlignment.lineWidth(points: Double(RetroMetrics.lineWidth), scale: Double(displayScale)))
        VStack(spacing: 0) {
            RetroColor.shadow.frame(height: line)
            RetroColor.highlight.frame(height: line)
        }
        .accessibilityHidden(true)
    }
}

// MARK: Bars

/// A menu-like toolbar: a thin raised bar holding `.retroToolbar` buttons.
struct RetroToolbar<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: RetroMetrics.spacingTight) {
            content
        }
        .padding(retroBorderWidth(.thinRaised) + RetroMetrics.lineWidth)
        .frame(maxWidth: .infinity, alignment: .leading)
        .retroBevel(.thinRaised, fill: RetroColor.face)
    }
}

/// The status bar at the bottom of a main screen: sunken cells on the face colour.
struct RetroStatusBar<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: RetroMetrics.spacingTight) {
            content
        }
        .padding(RetroMetrics.spacingTight)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RetroColor.face)
    }
}

/// One sunken cell of a status bar.
struct RetroStatusCell: View {
    private let text: String
    private let expands: Bool

    /// - Parameter expands: `true` lets the cell take the free width (the main message);
    ///   `false` hugs its text (counts, units).
    init(_ text: String, expands: Bool = true) {
        self.text = text
        self.expands = expands
    }

    var body: some View {
        Text(text)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            // Never cut off: a long status wraps onto as many lines as it needs.
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, RetroMetrics.insetPadding)
            .padding(.vertical, RetroMetrics.spacingSmall)
            .frame(maxWidth: expands ? .infinity : nil, alignment: .leading)
            .retroBevel(.thinSunken, fill: RetroColor.face)
    }
}

// MARK: Screens

/// What fills a screen behind its content.
enum RetroScreenBackground: Sendable {
    /// Window grey: forms and dense screens.
    case face
    /// Desktop teal: screens with free space around windows (lists, empty states).
    case desktop

    var color: Color {
        switch self {
        case .face: RetroColor.face
        case .desktop: RetroColor.desktop
        }
    }
}

extension View {
    /// The chrome of a screen inside a `NavigationStack`: an opaque background and the
    /// system navigation bar as a navy title bar (Phase 7.1): the title-bar gradient, an
    /// inline bold white title, a light status bar, and a back button without the previous
    /// screen's title (the drawn retro button of `RetroNavigationBarAppearance`). The bar
    /// is the system's, so navigation, toolbar placements, the swipe-back gesture and
    /// VoiceOver stay exactly as the system provides them.
    ///
    /// Toolbar items must be legible on navy: use `RetroBarButton` / `RetroBarLabel`, and
    /// put `retroNavigationContainer()` on the enclosing `NavigationStack`. The content
    /// keeps the navy tint.
    func retroScreen(_ fill: RetroScreenBackground = .face) -> some View {
        self.background { fill.color.ignoresSafeArea() }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(RetroColor.titleBarGradient(isActive: true), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            // No title next to the back button; VoiceOver reads it as "Back".
            .toolbarRole(.editor)
            .tint(RetroColor.accent)
    }

    /// The chrome of a sheet: grey, opaque, square corners. System sheets (share, file
    /// picker) are left alone.
    func retroSheet() -> some View {
        self.presentationBackground(RetroColor.face)
            .presentationCornerRadius(0)
            .tint(RetroColor.accent)
    }

    /// A `List` or `ScrollView` as a classic list box: white, in a sunken frame, plain rows.
    func retroListBox() -> some View {
        self.listStyle(.plain)
            .scrollContentBackground(.hidden)
            .environment(\.defaultMinListRowHeight, RetroMetrics.minimumHitTarget)
            .retroSunkenFrame(fill: RetroColor.window)
    }

    /// A row of a `retroListBox()`: black on white, or white on navy when selected (also
    /// exposed to VoiceOver as selected), no separators.
    func retroListRow(isSelected: Bool = false) -> some View {
        self.foregroundStyle(isSelected ? RetroColor.selectionText : RetroColor.text)
            .listRowBackground(isSelected ? RetroColor.selection : RetroColor.window)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(
                top: RetroMetrics.spacingSmall, leading: RetroMetrics.windowPadding,
                bottom: RetroMetrics.spacingSmall, trailing: RetroMetrics.windowPadding
            ))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview("Containers") {
    VStack(alignment: .leading, spacing: RetroMetrics.spacingLarge) {
        RetroToolbar {
            Button("File") {}.buttonStyle(.retroToolbar)
            Button("Edit") {}.buttonStyle(.retroToolbar)
            Button("Snap") {}.buttonStyle(.retro(.toolbar, isOn: true))
        }
        RetroGroupBox("Units") {
            Text("Lengths are shown in centimetres.").font(.retroBody)
        }
        Text("An inset panel").font(.retroBody).retroInsetPanel()
        RetroDivider()
        RetroStatusBar {
            RetroStatusCell("3 objects")
            RetroStatusCell("cm", expands: false)
        }
    }
    .padding()
    .background(RetroColor.face)
}

// MARK: States

/// An empty or failed state as a small window on the desktop: an icon, a bold title, a
/// message and optional buttons. Replaces `ContentUnavailableView`.
struct RetroEmptyState<Actions: View>: View {
    private let title: String
    private let message: String?
    private let kind: RetroMessageKind
    private let actions: Actions

    init(
        _ title: String,
        message: String? = nil,
        kind: RetroMessageKind = .info,
        @ViewBuilder actions: () -> Actions
    ) {
        self.title = title
        self.message = message
        self.kind = kind
        self.actions = actions()
    }

    var body: some View {
        RetroWindow(title) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacingLarge) {
                HStack(alignment: .top, spacing: RetroMetrics.spacingLarge) {
                    RetroMessageIcon(kind: kind)
                    if let message {
                        Text(message)
                            .font(.retroBody)
                            .foregroundStyle(RetroColor.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                actions
            }
        }
        .frame(maxWidth: RetroMetrics.dialogMaxWidth)
        .padding(RetroMetrics.screenMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension RetroEmptyState where Actions == EmptyView {
    init(_ title: String, message: String? = nil, kind: RetroMessageKind = .info) {
        self.init(title, message: message, kind: kind) { EmptyView() }
    }
}

/// A "please wait" box: a caption over a busy progress bar.
struct RetroBusyView: View {
    private let caption: String

    init(_ caption: String) {
        self.caption = caption
    }

    var body: some View {
        ProgressView(caption)
            .progressViewStyle(.retro)
            .frame(maxWidth: 280)
            .retroRaisedPanel()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A hint on the pale-yellow tooltip colour with a one-line black border.
struct RetroHint: View {
    private let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.retroSmall)
            .foregroundStyle(RetroColor.text)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, RetroMetrics.insetPadding)
            .padding(.vertical, RetroMetrics.spacingSmall)
            .background(RetroColor.tooltip)
            .border(RetroColor.darkShadow, width: RetroMetrics.lineWidth)
    }
}
