import SwiftUI

extension View {
    /// The root modifier of the app (docs/adr/0003, decision 6): forces the light colour
    /// scheme, so the grey chrome and the system sheets it presents agree in both
    /// appearances, and applies the navy tint.
    func retroPreferredAppearance() -> some View {
        self.preferredColorScheme(.light)
            .tint(RetroColor.accent)
    }
}
