import Foundation

/// A checked entry path of a backup archive. An archive is hostile input, so a path is
/// only ever turned into a file URL through this type: it is built from validated
/// components and can never leave the folder it is resolved in.
///
/// Rules (each failure is `BackupError.unsafeEntry` with the `BackupEntryProblem` named):
/// - not empty (`emptyPath`), at most `BackupLimits.maxPathBytes` UTF-8 bytes and
///   `maxComponentBytes` per component (`tooLong`), at most `maxPathDepth` components
///   (`tooDeep`);
/// - no control character (`controlCharacter`), no backslash (`backslash`), no leading
///   `/` and no `:` (`absolutePath`);
/// - components separated by `/`; none empty or `.` (`emptyComponent`), none `..`
///   (`parentTraversal`);
/// - no hidden component except a room's `.layout-draft.json` (`hiddenFile`);
/// - the first component is one of `BackupFormat.allowedTopLevelNames`
///   (`unknownTopLevel`) and the rest has the shape that name allows (`notAllowedHere`):
///   `manifest.json` and `settings.json` stand alone; `Objects/<UUID>/<file…>` and
///   `Rooms/<UUID>/<file…>` need a canonical upper-case UUID and at least one more
///   component; `Catalog/catalog.json`; `Catalog/<UUID>/model.usdz` or `thumbnail.jpg`.
///
/// Checks across paths (duplicates, case collisions, a file used as a folder) are in
/// `validateSet(_:)`.
public struct BackupArchivePath: Equatable, Sendable {
    /// Where an entry belongs.
    public enum Location: Equatable, Sendable {
        case manifest
        case settings
        /// A file of one scan; `relative` are its components below the scan folder.
        case scanFile(kind: ScanKind, id: UUID, relative: [String])
        /// `Catalog/catalog.json`.
        case catalogFile
        /// `Catalog/<UUID>/<name>`.
        case catalogItemFile(id: UUID, name: String)
    }

    /// The path as it stands in the archive.
    public let path: String
    public let components: [String]
    public let location: Location

    /// - Throws: `BackupError.unsafeEntry`.
    public init(_ path: String) throws {
        let components = try BackupArchivePath.checkedComponents(of: path)
        let location = try BackupArchivePath.location(of: components)
        self.path = path
        self.components = components
        self.location = location
    }

    /// The file this entry stands for below `root` (the Documents folder, or a staging
    /// folder with the same layout). Built component by component, so the result is
    /// always inside `root`.
    public func fileURL(in root: URL) -> URL {
        var url = root
        for (index, component) in components.enumerated() {
            let isLast = index == components.count - 1
            url = url.appending(path: component, directoryHint: isLast ? .notDirectory : .isDirectory)
        }
        return url
    }

    /// What two paths must not share: the path with every component in Unicode
    /// normalisation form C and lower case. A Mac's default file system treats such
    /// names as one file.
    public var collisionKey: String {
        components.map { BackupArchivePath.folded($0) }.joined(separator: "/")
    }

    // MARK: Sets of paths

    /// Checks every path and the set as a whole.
    /// - Returns: the checked paths, in input order.
    /// - Throws: `BackupError.unsafeEntry` with `duplicate` for the same path twice,
    ///   `caseCollision` for two paths with the same `collisionKey`,
    ///   `fileDirectoryConflict` when a path is a folder of another, and whatever
    ///   `init(_:)` throws.
    public static func validateSet(_ paths: [String]) throws -> [BackupArchivePath] {
        // Bytes, not `String`: two spellings of one name in different Unicode normalisation
        // are equal as strings, and they are a case collision, not a duplicate.
        var exact = Set<[UInt8]>()
        var keys = Set<String>()
        var folderKeys = Set<String>()
        var checked: [BackupArchivePath] = []
        checked.reserveCapacity(paths.count)
        for raw in paths {
            let path = try BackupArchivePath(raw)
            guard exact.insert(Array(raw.utf8)).inserted else {
                throw BackupError.unsafeEntry(.duplicate)
            }
            guard keys.insert(path.collisionKey).inserted else {
                throw BackupError.unsafeEntry(.caseCollision)
            }
            let componentKeys = path.components.map { folded($0) }
            var prefix = ""
            for key in componentKeys.dropLast() {
                prefix = prefix.isEmpty ? key : prefix + "/" + key
                folderKeys.insert(prefix)
            }
            checked.append(path)
        }
        for path in checked where folderKeys.contains(path.collisionKey) {
            throw BackupError.unsafeEntry(.fileDirectoryConflict)
        }
        return checked
    }

    // MARK: Rules

    private static func folded(_ component: String) -> String {
        component.precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Works on UTF-8 bytes, as the file system does. A `Character` can hold a separator
    /// together with a combining mark that follows it, so searching and splitting by
    /// `Character` would miss that separator.
    private static func checkedComponents(of path: String) throws -> [String] {
        guard !path.isEmpty else { throw BackupError.unsafeEntry(.emptyPath) }
        guard path.utf8.count <= BackupLimits.maxPathBytes else { throw BackupError.unsafeEntry(.tooLong) }
        for scalar in path.unicodeScalars {
            if scalar.properties.generalCategory == .control || scalar.value == 0 {
                throw BackupError.unsafeEntry(.controlCharacter)
            }
        }
        let bytes = Array(path.utf8)
        let separator = UInt8(ascii: "/")
        guard !bytes.contains(UInt8(ascii: "\\")) else { throw BackupError.unsafeEntry(.backslash) }
        guard bytes.first != separator, !bytes.contains(UInt8(ascii: ":")) else {
            throw BackupError.unsafeEntry(.absolutePath)
        }

        let components = bytes.split(separator: separator, omittingEmptySubsequences: false)
            .map { String(decoding: $0, as: UTF8.self) }
        for component in components {
            guard component != ".." else { throw BackupError.unsafeEntry(.parentTraversal) }
            guard !component.isEmpty, component != "." else { throw BackupError.unsafeEntry(.emptyComponent) }
            guard component.utf8.count <= BackupLimits.maxComponentBytes else {
                throw BackupError.unsafeEntry(.tooLong)
            }
        }
        guard components.count <= BackupLimits.maxPathDepth else { throw BackupError.unsafeEntry(.tooDeep) }
        return components
    }

    private static func location(of components: [String]) throws -> Location {
        guard let top = components.first, BackupFormat.allowedTopLevelNames.contains(top) else {
            throw BackupError.unsafeEntry(.unknownTopLevel)
        }
        let rest = Array(components.dropFirst())
        if top == BackupFormat.manifestPath || top == BackupFormat.settingsPath {
            guard rest.isEmpty else { throw BackupError.unsafeEntry(.notAllowedHere) }
            return top == BackupFormat.manifestPath ? .manifest : .settings
        }
        if let kind = BackupFormat.scanKind(forTopLevelName: top) {
            return try scanLocation(kind: kind, rest: rest)
        }
        return try catalogLocation(rest: rest)
    }

    private static func scanLocation(kind: ScanKind, rest: [String]) throws -> Location {
        guard rest.count >= 2, let id = canonicalUUID(rest[0]) else {
            throw BackupError.unsafeEntry(.notAllowedHere)
        }
        let relative = Array(rest.dropFirst())
        for (index, component) in relative.enumerated() where BackupContentRules.isHiddenName(component) {
            let isDraft = kind == .room && relative.count == 1 && index == 0
                && BackupContentRules.allowedHiddenFileNames.contains(component)
            guard isDraft else { throw BackupError.unsafeEntry(.hiddenFile) }
        }
        return .scanFile(kind: kind, id: id, relative: relative)
    }

    private static func catalogLocation(rest: [String]) throws -> Location {
        if rest.contains(where: { BackupContentRules.isHiddenName($0) }) {
            throw BackupError.unsafeEntry(.hiddenFile)
        }
        if rest.count == 1, rest[0] == CatalogLayout.catalogFileName {
            return .catalogFile
        }
        guard rest.count == 2, let id = canonicalUUID(rest[0]),
              BackupContentRules.catalogItemFileNames.contains(rest[1])
        else {
            throw BackupError.unsafeEntry(.notAllowedHere)
        }
        return .catalogItemFile(id: id, name: rest[1])
    }

    /// The UUID `text` spells in exactly the form `UUID.uuidString` writes (upper case),
    /// so one scan cannot appear under two folder names.
    private static func canonicalUUID(_ text: String) -> UUID? {
        guard let id = UUID(uuidString: text), id.uuidString == text else { return nil }
        return id
    }
}
