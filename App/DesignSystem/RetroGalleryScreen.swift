import SwiftUI
import ScanSpaceKit

/// Every component of the design system in every state, for judging the look in one place
/// (Settings > About > Design gallery) and in Xcode previews. Pushed inside a
/// `NavigationStack`.
struct RetroGalleryScreen: View {
    @State private var checkboxOn = true
    @State private var radio = 1
    @State private var tab = 0
    @State private var amount = 0.4
    @State private var text = "claude-sonnet-5-5"
    @State private var menuChoice = "cm"
    @State private var taskbarSelection = 1
    @State private var isMessageBoxShown = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: RetroMetrics.sectionSpacing) {
                buttonsBox
                togglesBox
                fieldsBox
                progressBox
                tabsBox
                bevelsBox
                iconsBox
                containersBox
                taskbarBox
                paletteBox
            }
            .padding(RetroMetrics.windowPadding)
        }
        .retroScreen()
        .navigationTitle("Design gallery")
        .retroMessageBox(
            "A message box",
            isPresented: $isMessageBoxShown,
            kind: .question,
            message: "Boxes like this replace alerts and confirmation dialogs.",
            actions: [
                RetroMessageBoxAction("OK", role: .defaultAction),
                RetroMessageBoxAction("Cancel", role: .cancel),
            ]
        )
    }

    // MARK: Boxes

    private var buttonsBox: some View {
        RetroGroupBox("Buttons") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                caption("Normal, default, disabled")
                HStack {
                    Button("Normal") {}.buttonStyle(.retro)
                    Button("Default") {}.buttonStyle(.retroDefault)
                    Button("Disabled") {}.buttonStyle(.retro).disabled(true)
                }
                caption("Pressed in (toggled)")
                HStack {
                    Button("On") {}.buttonStyle(.retro(.normal, isOn: true))
                    Button("Off") {}.buttonStyle(.retro(.normal, isOn: false))
                }
                caption("Toolbar")
                RetroToolbar {
                    Button("File") {}.buttonStyle(.retroToolbar)
                    Button("Snap") {}.buttonStyle(.retro(.toolbar, isOn: true))
                    Button("Undo", systemImage: "arrow.uturn.backward") {}
                        .buttonStyle(.retroToolbar)
                        .disabled(true)
                }
                caption("Wide")
                Button("Fills the width") {}.buttonStyle(.retro(.normal, fillsWidth: true))
                Button("Show a message box") { isMessageBoxShown = true }.buttonStyle(.retro)
            }
        }
    }

    private var togglesBox: some View {
        RetroGroupBox("Check boxes, radio buttons, lists") {
            VStack(alignment: .leading, spacing: 0) {
                Toggle("Checked", isOn: $checkboxOn).toggleStyle(.retroCheckbox)
                Toggle("Unchecked", isOn: .constant(false)).toggleStyle(.retroCheckbox)
                Toggle("Disabled", isOn: .constant(true)).toggleStyle(.retroCheckbox).disabled(true)
                RetroDivider().padding(.vertical, 4)
                RetroRadioGroup(
                    "Units",
                    selection: $radio,
                    options: [RetroRadioOption("Centimetres", value: 1), RetroRadioOption("Millimetres", value: 2)]
                )
                RetroDivider().padding(.vertical, 4)
                RetroMenuPicker(
                    "Unit",
                    selection: $menuChoice,
                    options: [RetroRadioOption("cm", value: "cm"), RetroRadioOption("m", value: "m")]
                )
            }
        }
    }

    private var fieldsBox: some View {
        RetroGroupBox("Fields and steppers") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                TextField("Model", text: $text).retroTextField()
                TextField("Disabled", text: .constant("Read only")).retroTextField().disabled(true)
                RetroStepper("Walking space", value: $amount, in: 0...1, step: 0.1, valueText: "\(Int(amount * 100)) cm")
                RetroSlider(value: $amount, in: 0...1)
                    .accessibilityLabel("Amount")
                Text("An inset panel").font(.retroBody).retroInsetPanel()
            }
        }
    }

    private var progressBox: some View {
        RetroGroupBox("Progress") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                ProgressView("Building mesh", value: amount).progressViewStyle(.retro)
                ProgressView("Please wait").progressViewStyle(.retro)
            }
        }
    }

    private var tabsBox: some View {
        RetroGroupBox("Tabs") {
            VStack(spacing: 0) {
                RetroTabStrip(
                    "Page",
                    selection: $tab,
                    tabs: [RetroTabItem("General", value: 0), RetroTabItem("AI", value: 1), RetroTabItem("About", value: 2)]
                )
                Text("The page under the strip.").font(.retroBody).retroTabPage()
            }
        }
    }

    private var bevelsBox: some View {
        RetroGroupBox("Bevel styles") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: RetroMetrics.spacing)], spacing: RetroMetrics.spacing) {
                ForEach(RetroBevelStyle.allCases, id: \.self) { style in
                    Text(style.rawValue)
                        .font(.retroSmall)
                        .foregroundStyle(RetroColor.text)
                        .padding(retroBorderWidth(style) + 8)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .retroBevel(style, fill: RetroColor.face)
                }
            }
        }
    }

    private var iconsBox: some View {
        RetroGroupBox("Icons") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                iconRow(.info, "Information")
                iconRow(.warning, "Warning")
                iconRow(.error, "Error")
                iconRow(.question, "Question")
                sectionIconRow
            }
        }
    }

    /// The taskbar's section artwork at its drawn size and at message-box size.
    private var sectionIconRow: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            HStack(spacing: RetroMetrics.spacing) {
                ForEach(AppSection.allCases) { section in
                    RetroPixelIconView(icon: section.pixelIcon)
                }
            }
            HStack(spacing: RetroMetrics.spacing) {
                ForEach(AppSection.allCases) { section in
                    RetroPixelIconView(icon: section.pixelIcon, side: RetroMetrics.largeIconSide)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func iconRow(_ kind: RetroMessageKind, _ name: String) -> some View {
        HStack(spacing: RetroMetrics.spacing) {
            RetroMessageIcon(kind: kind)
            Text(name).font(.retroBody).foregroundStyle(RetroColor.text)
        }
        .accessibilityElement(children: .combine)
    }

    private var containersBox: some View {
        RetroGroupBox("Windows and bars") {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                RetroWindow("Properties", onHelp: {}, onClose: {}) {
                    Text("A window body.").font(.retroBody)
                }
                RetroWindow("Inactive window", isActive: false) {
                    Text("An inactive title bar stays readable.").font(.retroBody)
                }
                RetroHint("A hint on the tooltip colour.")
                RetroStatusBar {
                    RetroStatusCell("3 objects")
                    RetroStatusCell("cm", expands: false)
                }
                .retroBevel(.flat, fill: RetroColor.face)
            }
        }
    }

    private var taskbarBox: some View {
        RetroGroupBox("Taskbar") {
            RetroTaskbar(
                items: [
                    RetroTaskbarItem("Objects", pixelIcon: .cube, value: 0),
                    RetroTaskbarItem("Rooms", pixelIcon: .floorPlan, value: 1),
                    RetroTaskbarItem("Catalog", pixelIcon: .chair, value: 2),
                    RetroTaskbarItem("Settings", pixelIcon: .sliders, value: 3),
                ],
                selection: $taskbarSelection
            )
        }
    }

    private var paletteBox: some View {
        RetroGroupBox("Palette") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: RetroMetrics.spacing)], alignment: .leading, spacing: RetroMetrics.spacing) {
                ForEach(Self.swatches, id: \.name) { swatch in
                    HStack(spacing: RetroMetrics.insetPadding) {
                        Color(retro: swatch.color)
                            .frame(width: 28, height: 28)
                            .retroSunkenFrame(fill: RetroColor.window)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(swatch.name).font(.retroSmall)
                            Text(Self.hexText(swatch.color)).font(.retroSmall.monospaced())
                        }
                        .foregroundStyle(RetroColor.text)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Helpers

    private func caption(_ text: String) -> some View {
        Text(text).font(.retroSmall).foregroundStyle(RetroColor.text)
    }

    struct Swatch {
        let name: String
        let color: RetroRGB
    }

    static let swatches: [Swatch] = [
        Swatch(name: "Face", color: RetroPalette.face),
        Swatch(name: "Highlight", color: RetroPalette.highlight),
        Swatch(name: "Light", color: RetroPalette.light),
        Swatch(name: "Shadow", color: RetroPalette.shadow),
        Swatch(name: "Dark shadow", color: RetroPalette.darkShadow),
        Swatch(name: "Window", color: RetroPalette.window),
        Swatch(name: "Disabled text", color: RetroPalette.disabledText),
        Swatch(name: "Title bar start", color: RetroPalette.titleBarStart),
        Swatch(name: "Title bar end", color: RetroPalette.titleBarEnd),
        Swatch(name: "Inactive title", color: RetroPalette.inactiveTitleBar),
        Swatch(name: "Desktop", color: RetroPalette.desktop),
        Swatch(name: "Selection", color: RetroPalette.selection),
        Swatch(name: "Tooltip", color: RetroPalette.tooltip),
        Swatch(name: "Info icon", color: RetroPalette.iconInfo),
        Swatch(name: "Warning icon", color: RetroPalette.iconWarning),
        Swatch(name: "Error icon", color: RetroPalette.iconError),
        Swatch(name: "Error text", color: RetroPalette.errorText),
    ]

    /// `#RRGGBB`.
    static func hexText(_ color: RetroRGB) -> String {
        let digits = String(color.hex, radix: 16, uppercase: true)
        return "#" + String(repeating: "0", count: Swift.max(0, 6 - digits.count)) + digits
    }
}

#Preview("Gallery") {
    NavigationStack { RetroGalleryScreen() }
        .retroNavigationContainer()
}

#Preview("Gallery, accessibility text") {
    NavigationStack { RetroGalleryScreen() }
        .retroNavigationContainer()
        .environment(\.dynamicTypeSize, .accessibility3)
}

#Preview("Gallery, dark appearance") {
    NavigationStack { RetroGalleryScreen() }
        .retroNavigationContainer()
        .environment(\.colorScheme, .dark)
}
