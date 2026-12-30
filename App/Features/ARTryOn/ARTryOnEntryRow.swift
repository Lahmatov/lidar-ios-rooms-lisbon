import SwiftUI
import ScanSpaceKit

/// "Try in AR…" on the room screen. It stays enabled where AR does not work: the screen it
/// opens then says why.
struct ARTryOnEntryRow: View {
    /// `false` until the open layout is loaded, so the try-on never starts without it.
    let isReady: Bool
    let onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Button(action: onOpen) {
                Label(ARTryOnTexts.entryTitle, systemImage: "arkit")
            }
            .buttonStyle(.retro(.normal, fillsWidth: true))
            .disabled(!isReady)
            .accessibilityLabel(ARTryOnTexts.entryAccessibilityLabel)
            .accessibilityHint(ARTryOnTexts.entryHint)
            RoomListFootnote(text: ARTryOnTexts.entryHint)
                // The button's hint says it.
                .accessibilityHidden(true)
        }
        .roomDetailListRow()
    }
}

#Preview {
    List {
        ARTryOnEntryRow(isReady: true, onOpen: {})
    }
    .listStyle(.plain)
}
