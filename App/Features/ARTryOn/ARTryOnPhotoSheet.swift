import SwiftUI
import UIKit
import ScanSpaceKit

/// Shows the photo sheet while the view model holds a photo. Zero size.
struct ARTryOnPhotoPresenter: View {
    let model: ARTryOnViewModel

    var body: some View {
        let model = self.model
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .sheet(isPresented: Binding(
                get: { model.pendingPhoto != nil },
                set: { isShown in if !isShown { model.discardPhoto() } }
            )) {
                if let data = model.pendingPhoto {
                    ARTryOnPhotoSheet(data: data, onDiscard: { model.discardPhoto() })
                }
            }
    }
}

/// The photo the user just took, with Share and Discard. The image is made from the data
/// in memory; nothing is written to disk and it leaves the app only through the share sheet.
struct ARTryOnPhotoSheet: View {
    let onDiscard: () -> Void

    /// Decoded once; `nil` when the data is no picture.
    @State private var picture: UIImage?

    init(data: Data, onDiscard: @escaping () -> Void) {
        self.onDiscard = onDiscard
        _picture = State(initialValue: UIImage(data: data))
    }

    var body: some View {
        ScrollView {
            RetroWindow(ARTryOnTexts.photoTitle, onClose: onDiscard) {
                VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                    if let picture {
                        preview(picture)
                    } else {
                        ARTryOnStepText(text: ARTryOnTexts.photoUnreadable, isWarning: true)
                    }
                    Button(ARTryOnTexts.discardPhotoButton, action: onDiscard)
                        .buttonStyle(.retro(.normal, fillsWidth: true))
                }
            }
            .padding(RetroMetrics.windowPadding)
        }
        .scrollBounceBehavior(.basedOnSize)
        .retroSheet()
    }

    @ViewBuilder
    private func preview(_ picture: UIImage) -> some View {
        let image = Image(uiImage: picture)
        image
            .resizable()
            .scaledToFit()
            .containerRelativeFrame(.vertical) { length, _ in length * 0.6 }
            .frame(maxWidth: .infinity)
            .retroSunkenFrame()
            .accessibilityLabel(ARTryOnTexts.photoPreviewName)
        RoomListFootnote(text: ARTryOnTexts.photoNote)
        // The share sheet offers "Save Image"; project.yml declares the add-only
        // NSPhotoLibraryAddUsageDescription for it (without the key iOS ends the app).
        ShareLink(item: image, preview: SharePreview(ARTryOnTexts.photoPreviewName, image: image)) {
            Label(ARTryOnTexts.sharePhotoButton, systemImage: "square.and.arrow.up")
        }
        .buttonStyle(.retro(.defaultAction, fillsWidth: true))
    }
}
