import Foundation
import Synchronization
import Testing
@testable import ScanSpaceKit

/// Free space as the test wants it; `nil` stands for "the system does not say".
struct BackupFakeDiskSpace: DiskSpaceProviding {
    var bytes: Int64? = .max

    func availableBytes(at url: URL) -> Int64? { bytes }
}

/// Fixed ids, so two devices can hold the same scan and every run makes the same files.
/// They contain letters, which the canonical (upper-case) form matters for.
enum BackupTestIDs {
    static func make(_ number: UInt8) -> UUID {
        UUID(uuid: (0xAB, 0xCD, 0xEF, 0, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, number))
    }

    static let object = make(1)
    static let room = make(2)
    /// Placed in the room's layout; has a model and a thumbnail.
    static let sofa = make(3)
    /// Placed only in the room's draft.
    static let lamp = make(4)
    /// In the catalog, used by no room.
    static let table = make(5)
}

/// One device: its own Documents, work and temporary folder and its own settings.
final class BackupTestDevice {
    private let temp: TemporaryDirectory
    let locations: BackupLocations
    let settings: InMemorySettingsStore

    init(settings: AppSettings = .default, consent: AIDataSharingConsent = .notAsked) throws {
        temp = try TemporaryDirectory()
        locations = BackupLocations(
            documentsURL: temp.url.appending(path: "Documents", directoryHint: .isDirectory),
            workURL: temp.url.appending(path: "Work", directoryHint: .isDirectory),
            temporaryURL: temp.url.appending(path: "Temporary", directoryHint: .isDirectory)
        )
        self.settings = InMemorySettingsStore(settings, aiDataSharingConsent: consent)
        try BackupFileSystem.createDirectory(locations.documentsURL)
        try BackupFileSystem.createDirectory(locations.temporaryURL)
    }

    /// Settings that differ from the defaults in everything a backup carries.
    static var customSettings: AppSettings {
        var validator = LayoutValidatorSettings.default
        validator.minClearanceMeters = 0.9
        return AppSettings(
            claudeModel: "claude-custom-1",
            lengthUnit: .mm,
            layoutValidator: validator,
            graphicsQuality: .nice,
            layoutEditor: LayoutEditorPreferences(rotationSnap: .rightAngle)
        )
    }

    // MARK: Services

    func exporter(
        diskSpace: BackupFakeDiskSpace = BackupFakeDiskSpace(),
        now: Date = TestDates.jan3,
        performance: any PerformanceRecording = NoopPerformanceRecorder()
    ) -> BackupExporter {
        BackupExporter(
            locations: locations, settingsStore: settings, appVersion: "0.1.0 (1)",
            diskSpace: diskSpace, now: { now }, performance: performance
        )
    }

    func importer(
        diskSpace: BackupFakeDiskSpace = BackupFakeDiskSpace(),
        performance: any PerformanceRecording = NoopPerformanceRecorder(),
        stepHook: BackupCommitStepHook? = nil
    ) -> BackupImporter {
        BackupImporter(
            locations: locations, settingsStore: settings, diskSpace: diskSpace,
            now: { TestDates.jan3 }, performance: performance, stepHook: stepHook
        )
    }

    var scans: ScanStore { ScanStore(rootURL: locations.documentsURL) }
    var catalog: CatalogFileStore {
        CatalogFileStore(catalogDirectory: locations.catalogURL, performance: NoopPerformanceRecorder())
    }

    func folder(_ kind: ScanKind, _ id: UUID) -> URL {
        scans.folderURL(id: id, kind: kind)
    }

    // MARK: Contents

    /// Writes a file below Documents, creating its folders.
    func write(_ text: String, to path: String) throws {
        let url = locations.documentsURL.appending(path: path, directoryHint: .notDirectory)
        try BackupFileSystem.createDirectory(url.deletingLastPathComponent())
        try Data(text.utf8).write(to: url)
    }

    /// An object scan whose files all changed at `date`; `content` tells copies apart.
    func addObject(_ id: UUID = BackupTestIDs.object, content: String = "model", changedAt date: Date) throws {
        let store = ScanStore(rootURL: locations.documentsURL, now: { date }, makeID: { id })
        _ = try store.create(kind: .object, name: "Mug")
        let path = "Objects/" + id.uuidString
        try write(content, to: path + "/model.usdz")
        try write("photo of " + content, to: path + "/Images/IMG_0001.HEIC")
        try write("solid " + content, to: path + "/exports/Mug.stl")
        try setDates(in: store.folderURL(id: id, kind: .object), to: date)
    }

    /// A room scan with every file a room can have.
    func addRoom(_ id: UUID = BackupTestIDs.room, name: String = "Living room", changedAt date: Date) throws {
        let store = ScanStore(rootURL: locations.documentsURL, now: { date }, makeID: { id })
        _ = try store.create(kind: .room, name: name)
        let folder = store.folderURL(id: id, kind: .room)
        let plan = try SampleFloorPlan.apartment()
        try FloorPlanCodec.encode(plan).write(to: RoomScanLayout.floorPlanURL(in: folder))

        let sofa = FurniturePlacement(
            id: BackupTestIDs.make(20), itemID: BackupTestIDs.sofa, position: PlanPoint(x: 1, z: 1)
        )
        try LayoutFileStore().saveLayout(FurnitureLayout(name: "Cosy", placements: [sofa]), inScanFolder: folder)
        let lamp = FurniturePlacement(
            id: BackupTestIDs.make(21), itemID: BackupTestIDs.lamp, position: PlanPoint(x: 2, z: 1)
        )
        let draft = StoredLayoutDraft(
            baseLayoutName: "Cosy", layout: FurnitureLayout(name: "Cosy", placements: [lamp]), savedAt: TestDates.jan1
        )
        try LayoutDraftFileStore().saveDraft(draft, inScanFolder: folder)
        let floor = RoomFinishes(roomID: BackupTestIDs.make(22), floor: FinishSpec(kind: .plank))
        try FinishesFileStore().saveFinishes(FinishesDocument(rooms: [floor]), inScanFolder: folder)
        let edit = PlanEditDocument(plan: plan, scanFingerprint: PlanFingerprint.make(of: plan))
        try PlanEditFileStore().savePlanEdit(edit, inScanFolder: folder)
        try setDates(in: folder, to: date)
    }

    /// A catalog item; `model` is the content of its model file, `nil` for none.
    func addItem(_ id: UUID, name: String, model: String? = nil) throws {
        var item = FurnitureTestSupport.item(id: id, name: name)
        let store = catalog
        if let model {
            let source = locations.temporaryURL.appending(path: "source-file", directoryHint: .notDirectory)
            try Data(model.utf8).write(to: source)
            item.modelPath = try store.installModel(from: source, forItemID: id)
            item.thumbnailPath = try store.installThumbnail(from: source, forItemID: id)
            try BackupFileSystem.remove(source)
        }
        try store.save(item)
    }

    /// One object, one room and three catalog items.
    func populate(changedAt date: Date = TestDates.jan2) throws {
        try addObject(changedAt: date)
        try addRoom(changedAt: date)
        try addItem(BackupTestIDs.sofa, name: "Sofa", model: "sofa model")
        try addItem(BackupTestIDs.lamp, name: "Lamp")
        try addItem(BackupTestIDs.table, name: "Table", model: "table model")
    }

    func setDates(in folder: URL, to date: Date) throws {
        for path in try BackupTestTree.filePaths(in: folder) {
            let url = folder.appending(path: path, directoryHint: .notDirectory)
            try FileManager.default.setAttributes(
                [.modificationDate: date], ofItemAtPath: url.path(percentEncoded: false)
            )
        }
    }

    // MARK: Looking

    /// Every file below Documents with its bytes.
    func tree() throws -> [String: Data] {
        try BackupTestTree.contents(of: locations.documentsURL)
    }

    /// Exports into this device's temporary folder.
    func backup(_ scope: BackupScope = .everything) async throws -> URL {
        try await exporter().export(scope) { _ in }.archiveURL
    }

    /// No journal and no staging folder.
    var isWorkFolderClean: Bool {
        let names = (try? BackupFileSystem.names(in: locations.workURL)) ?? []
        return names.isEmpty
    }
}

/// Folder trees as values: relative path of every regular file -> its bytes or date.
enum BackupTestTree {
    static func filePaths(in root: URL) throws -> [String] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path(percentEncoded: false))
        return paths.sorted().filter { path in
            BackupFileSystem.item(at: root.appending(path: path, directoryHint: .notDirectory))?.isRegularFile == true
        }
    }

    static func contents(of root: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for path in try filePaths(in: root) {
            result[path] = try Data(contentsOf: root.appending(path: path, directoryHint: .notDirectory))
        }
        return result
    }

    static func dates(in root: URL) throws -> [String: Date] {
        var result: [String: Date] = [:]
        for path in try filePaths(in: root) {
            let item = BackupFileSystem.item(at: root.appending(path: path, directoryHint: .notDirectory))
            result[path] = item?.modifiedAt
        }
        return result
    }
}

/// Writes archives the exporter never would: any entry name, any manifest.
struct BackupArchiveForge {
    var files: [(path: String, data: Data)]
    var scope: BackupScopeKind = .everything
    var modifiedAt = TestDates.jan2
    var hasManifest = true
    /// Changes the honest manifest before it is written.
    var editManifest: (inout BackupManifest) -> Void = { _ in }

    /// `meta.json` of an object scan, as `ScanStore` writes it.
    static func metaFile(_ id: UUID, kind: ScanKind = .object) throws -> (path: String, data: Data) {
        let meta = ScanMeta(id: id, kind: kind, name: "Forged", createdAt: TestDates.jan1)
        let data = try ScanMeta.makeEncoder().encode(meta)
        return (path: kind.directoryName + "/" + id.uuidString + "/meta.json", data: data)
    }

    func write(in folder: URL) throws -> URL {
        let url = folder.appending(path: "forged-\(UUID().uuidString).zip", directoryHint: .notDirectory)
        let writer = try StoredZipWriter(url: url)
        var entries: [BackupFileEntry] = []
        for file in files {
            try writer.addData(file.data, path: file.path)
            var hash = BackupSHA256()
            hash.update(file.data)
            entries.append(BackupFileEntry(
                path: file.path, size: Int64(file.data.count), sha256: hash.finalizedHex(), modifiedAt: modifiedAt
            ))
        }
        if hasManifest {
            var manifest = BackupManifest(
                appVersion: "forged", createdAt: TestDates.jan3, scope: scope, files: entries
            )
            editManifest(&manifest)
            try writer.addData(BackupManifestCodec.encode(manifest), path: BackupFormat.manifestPath)
        }
        try writer.finish()
        return url
    }
}

/// Cancels a task from inside its own progress handler, which may run before the test
/// has the task in hand: the handler then waits (it is on a GCD thread) until it is set.
final class BackupTaskCanceller: @unchecked Sendable {
    private let isReady = DispatchSemaphore(value: 0)
    private let cancel = Mutex<(@Sendable () -> Void)?>(nil)

    func set(_ action: @escaping @Sendable () -> Void) {
        cancel.withLock { $0 = action }
        isReady.signal()
    }

    func cancelTask() {
        isReady.wait()
        isReady.signal()
        let action = cancel.withLock { $0 }
        action?()
    }
}

/// Collects values from a `@Sendable` callback.
final class BackupTestRecorder<Value: Sendable>: Sendable {
    private let storage = Mutex<[Value]>([])

    var values: [Value] { storage.withLock { $0 } }

    func append(_ value: Value) {
        storage.withLock { $0.append(value) }
    }
}

/// The `BackupError` that `work` throws; `nil` (and a recorded issue for any other error)
/// when it throws none.
func backupFailure<T>(_ work: () async throws -> T) async -> BackupError? {
    do {
        _ = try await work()
        return nil
    } catch let error as BackupError {
        return error
    } catch {
        Issue.record("Unexpected error: \(error)")
        return nil
    }
}
