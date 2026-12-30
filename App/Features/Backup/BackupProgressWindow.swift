import SwiftUI
import ScanSpaceKit

/// The progress of an export or of the preparation of an import: phase, bar, percent and
/// Cancel. VoiceOver hears a new value at most about once a second.
struct BackupProgressWindow: View {
    let title: String
    let progress: BackupProgress
    let isCancelling: Bool
    let onCancel: () -> Void

    var body: some View {
        RetroWindow(title) {
            VStack(alignment: .leading, spacing: RetroMetrics.spacing) {
                BackupProgressReadout(progress: progress, isCancelling: isCancelling)
                Button("Cancel", action: onCancel)
                    .buttonStyle(.retro(.normal, fillsWidth: true))
                    .disabled(isCancelling)
                    .accessibilityLabel("Cancel \(title.lowercased())")
            }
        }
    }
}

private struct BackupProgressReadout: View {
    let progress: BackupProgress
    let isCancelling: Bool

    @State private var spokenPercent = 0
    @State private var spokenAt = Date.distantPast

    private static let spokenInterval: TimeInterval = 1

    var body: some View {
        let percent = BackupTexts.percent(progress)
        // No number while the size is unknown: the bar is indeterminate then.
        let spokenValue: String = progress.totalBytes > 0 ? "\(spokenPercent) percent" : ""
        VStack(alignment: .leading, spacing: RetroMetrics.spacingSmall) {
            Text(phaseText)
                .font(.retroBody)
                .fixedSize(horizontal: false, vertical: true)
            RetroProgressBar(fraction: progress.totalBytes > 0 ? progress.fraction : nil)
            if progress.totalBytes > 0 {
                Text("\(percent)%").font(.retroSmall)
            }
        }
        .foregroundStyle(RetroColor.text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(phaseText)
        .accessibilityValue(spokenValue)
        .accessibilityAddTraits(.updatesFrequently)
        .onChange(of: percent, initial: true) { _, newValue in
            let now = Date()
            guard newValue == 100 || now.timeIntervalSince(spokenAt) >= Self.spokenInterval else { return }
            spokenAt = now
            spokenPercent = newValue
        }
    }

    private var phaseText: String {
        isCancelling ? BackupTexts.cancelling : BackupTexts.progressTitle(progress.phase)
    }
}

/// A window with a busy bar, for steps that can't be cancelled or have no size.
struct BackupBusyWindow: View {
    let title: String
    let caption: String

    var body: some View {
        RetroWindow(title) {
            ProgressView(caption)
                .progressViewStyle(.retro)
        }
    }
}

#Preview("Backup progress") {
    BackupProgressWindow(
        title: "Backing up",
        progress: BackupProgress(phase: .copying, completedBytes: 42, totalBytes: 100),
        isCancelling: false,
        onCancel: {}
    )
    .padding()
    .background(RetroColor.desktop)
}
