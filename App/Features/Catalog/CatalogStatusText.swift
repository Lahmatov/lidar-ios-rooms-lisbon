import Foundation

/// The texts of the catalog's status bar.
enum CatalogStatusText {
    /// `12 items`, `1 item`, or `3 of 12 items` while a search or filter hides some.
    static func itemCount(shown: Int, total: Int) -> String {
        let shown = Swift.max(0, shown)
        let total = Swift.max(shown, total)
        if shown == total {
            return shown == 1 ? "1 item" : "\(shown) items"
        }
        return "\(shown) of \(total) items"
    }
}
