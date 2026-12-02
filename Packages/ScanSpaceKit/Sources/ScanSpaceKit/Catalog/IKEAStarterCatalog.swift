import Foundation

/// The bundled starter set of popular IKEA furniture (`Resources/ikea_catalog.json`).
/// The sizes are approximate nominal values and must be checked against the product page
/// (`isVerified` stays `false` until the user confirms them).
public enum IKEAStarterCatalog {
    /// Shown wherever the starter set is offered.
    public static let disclaimer =
        "Sizes of the IKEA starter set are approximate. Check them against the product page before you rely on them."

    /// - Throws: `CatalogError.missingFile` when the resource is missing,
    ///   `.unreadable` when it is damaged.
    public static func load() throws -> [FurnitureItem] {
        guard let url = Bundle.module.url(forResource: "ikea_catalog", withExtension: "json") else {
            throw CatalogError.missingFile("ikea_catalog.json")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw CatalogError.unreadable(error.localizedDescription)
        }
        guard data.count <= CatalogLimits.maxCatalogFileBytes else {
            throw CatalogError.unreadable("The file is too large.")
        }
        let file: StarterFile
        do {
            file = try JSONDecoder().decode(StarterFile.self, from: data)
        } catch {
            throw CatalogError.unreadable("The starter catalog is damaged.")
        }
        guard (1...CatalogLimits.currentSchemaVersion).contains(file.schemaVersion) else {
            throw CatalogError.unsupportedSchemaVersion(file.schemaVersion)
        }
        return try file.items.map { try $0.validated() }
    }

    private struct StarterFile: Decodable {
        var schemaVersion: Int
        var note: String?
        var items: [FurnitureItem]
    }
}
