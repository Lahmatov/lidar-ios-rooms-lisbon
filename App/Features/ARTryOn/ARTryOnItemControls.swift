import SwiftUI
import ScanSpaceKit

/// "Place an item": choose, place at the reticle, then move and turn. The buttons do
/// everything the gestures on the camera view do.
struct ARTryOnPlaceControls: View {
    let model: ARTryOnViewModel
    let editor: LayoutEditorViewModel?
    let unit: LengthUnit
    let onOpenCatalog: () -> Void

    var body: some View {
        let model = self.model
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            if model.isPlacing {
                Button(ARTryOnTexts.placeButton) { model.placeAtScreenCenter() }
                    .buttonStyle(.retro(.defaultAction, fillsWidth: true))
            }
            ARTryOnChooseItemMenu(
                layoutItems: ARTryOnItemChoices.items(in: editor?.resolution.placements ?? []),
                onChoose: { model.choose(item: $0) },
                onOpenCatalog: onOpenCatalog
            )
            if !model.isPlacing, model.placedItem != nil {
                ARTryOnItemControls(model: model, unit: unit)
                Button(ARTryOnTexts.placeAgainButton) { model.placeAgain() }
                    .buttonStyle(.retro(.normal, fillsWidth: true))
            }
        }
    }
}

/// The catalog items of a layout, each once, in layout order.
enum ARTryOnItemChoices {
    static func items(in placements: [ResolvedPlacement]) -> [FurnitureItem] {
        var seen = Set<UUID>()
        return placements.map(\.item).filter { seen.insert($0.id).inserted }
    }
}

/// "Choose item…": the open layout's items first, then the whole catalog.
private struct ARTryOnChooseItemMenu: View {
    let layoutItems: [FurnitureItem]
    let onChoose: (FurnitureItem) -> Void
    let onOpenCatalog: () -> Void

    var body: some View {
        if layoutItems.isEmpty {
            Button(ARTryOnTexts.chooseButton, action: onOpenCatalog)
                .buttonStyle(.retro(.normal, fillsWidth: true))
        } else {
            Menu {
                Section(ARTryOnTexts.chooseFromLayout) {
                    ForEach(layoutItems) { item in
                        Button(item.name) { onChoose(item) }
                    }
                }
                Button(ARTryOnTexts.chooseFromCatalog, action: onOpenCatalog)
            } label: {
                HStack(spacing: RetroMetrics.insetPadding) {
                    Text(ARTryOnTexts.chooseButton)
                        .font(.retroBody)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.heavy))
                        .accessibilityHidden(true)
                }
                .foregroundStyle(RetroColor.text)
                .padding(.horizontal, RetroMetrics.buttonHorizontalPadding)
                .frame(maxWidth: .infinity, minHeight: RetroMetrics.minimumHitTarget)
                .retroBevel(.raised, fill: RetroColor.face)
                .contentShape(Rectangle())
            }
        }
    }
}

// MARK: - Selected item

/// Choosing an item without tapping it in the picture, its name and real size, and the
/// buttons that move and turn it.
struct ARTryOnItemControls: View {
    let model: ARTryOnViewModel
    let unit: LengthUnit

    var body: some View {
        let model = self.model
        let items = model.items
        VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
            RetroMenuPicker(
                ARTryOnTexts.selectionTitle,
                selection: Binding(get: { model.selectedItemID }, set: { model.select(itemID: $0) }),
                options: Self.options(for: items)
            )
            if let item = model.selectedItem {
                RetroValueRow(
                    ARTryOnTexts.realSizeNote,
                    value: ARTryOnTexts.sizeText(item.size, unit: unit),
                    spokenValue: ARTryOnTexts.spokenSize(item.size, unit: unit)
                )
                if item.isMovable {
                    ARTryOnMovePad(
                        subject: item.name,
                        step: ARTryOnViewModel.itemNudgeStepMeters,
                        turnStep: ARTryOnViewModel.itemTurnStepDegrees,
                        onMove: { model.nudgeSelected(right: $0, forward: $1) },
                        onTurn: { model.turnSelected(byDegrees: $0) }
                    )
                } else {
                    Label(ARTryOnTexts.lockedNote, systemImage: "lock.fill")
                        .font(.retroSmall)
                        .foregroundStyle(RetroColor.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private static func options(for items: [ARTryOnItem]) -> [RetroRadioOption<UUID?>] {
        let none = RetroRadioOption<UUID?>(ARTryOnTexts.noSelection, value: nil)
        return [none] + items.map { RetroRadioOption<UUID?>($0.name, value: $0.id) }
    }
}

/// Move and turn buttons, as seen from the phone: left, right, away, closer, and a turn
/// either way. Used for one item and for the whole plan.
struct ARTryOnMovePad: View {
    /// What moves, for VoiceOver ("Move Sofa left").
    let subject: String
    /// Metres per press.
    let step: Double
    /// Degrees per press.
    let turnStep: Double
    let onMove: (_ right: Double, _ forward: Double) -> Void
    let onTurn: (_ degrees: Double) -> Void

    var body: some View {
        VStack(spacing: RetroMetrics.spacingSmall) {
            CaptureButtonRow {
                button("arrow.left", "Move \(subject) left") { onMove(-step, 0) }
                button("arrow.right", "Move \(subject) right") { onMove(step, 0) }
                button("arrow.up", "Move \(subject) away") { onMove(0, step) }
                button("arrow.down", "Move \(subject) closer") { onMove(0, -step) }
            }
            CaptureButtonRow {
                // Positive degrees turn counter-clockwise seen from above.
                button("arrow.counterclockwise", "Turn \(subject) left") { onTurn(turnStep) }
                button("arrow.clockwise", "Turn \(subject) right") { onTurn(-turnStep) }
            }
        }
    }

    private func button(_ systemImage: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
        }
        .buttonStyle(.retro(.normal, fillsWidth: true))
        .accessibilityLabel(label)
    }
}
