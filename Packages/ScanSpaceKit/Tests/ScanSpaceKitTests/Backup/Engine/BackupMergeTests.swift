import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("BackupMergePlanner")
struct BackupMergePlannerTests {
    private func key(_ number: UInt8, _ kind: ScanKind = .room) -> BackupScanKey {
        BackupScanKey(kind: kind, id: BackupTestIDs.make(number))
    }

    @Test func newerWinsAndATieKeepsTheDevice() {
        let result = BackupMergePlanner.mergeScans(
            device: [key(1): TestDates.jan1, key(2): TestDates.jan2, key(3): TestDates.jan3, key(9): TestDates.jan1],
            archive: [key(1): TestDates.jan2, key(2): TestDates.jan2, key(3): TestDates.jan2, key(4): TestDates.jan1]
        )
        #expect(result.added == [key(4)])
        #expect(result.replaced == [key(1)])
        #expect(result.kept == [key(2), key(3)])
    }

    @Test func fractionsOfASecondDoNotCount() {
        let result = BackupMergePlanner.mergeScans(
            device: [key(1): TestDates.jan1.addingTimeInterval(0.2)],
            archive: [key(1): TestDates.jan1.addingTimeInterval(0.8)]
        )
        #expect(result.kept == [key(1)])
    }

    @Test func theSameIDOfAnotherKindIsAnotherScan() {
        let result = BackupMergePlanner.mergeScans(
            device: [key(1, .object): TestDates.jan1], archive: [key(1, .room): TestDates.jan1]
        )
        #expect(result.added == [key(1, .room)])
    }

    @Test func theCatalogKeepsTheDevicesItems() throws {
        let mine = FurnitureTestSupport.item(id: BackupTestIDs.sofa, name: "Mine")
        let theirs = FurnitureTestSupport.item(id: BackupTestIDs.sofa, name: "Theirs")
        let new = FurnitureTestSupport.item(id: BackupTestIDs.lamp, name: "New")
        let merge = try BackupMergePlanner.mergeCatalog(
            device: CatalogCodec.Contents(items: [mine], unreadable: []),
            archive: CatalogCodec.Contents(items: [new, theirs], unreadable: [])
        )
        #expect(merge.contents.items == [mine, new])
        #expect(merge.addedIDs == [BackupTestIDs.lamp])
        #expect(merge.keptCount == 1)
    }

    @Test func anItemTheDeviceCannotReadIsNotReplaced() throws {
        let json = #"{"schemaVersion":1,"items":[{"id":"\#(BackupTestIDs.sofa.uuidString)","future":true}]}"#
        let device = try CatalogCodec.decodeFile(Data(json.utf8))
        #expect(device.unreadable.count == 1)
        let theirs = FurnitureTestSupport.item(id: BackupTestIDs.sofa, name: "Theirs")
        let merge = try BackupMergePlanner.mergeCatalog(
            device: device, archive: CatalogCodec.Contents(items: [theirs], unreadable: [])
        )
        #expect(merge.addedIDs.isEmpty)
        #expect(merge.contents.unreadable.count == 1)
    }

    @Test func aCatalogThatWouldBeTooLongIsRefused() {
        let many = (0..<CatalogLimits.maxItems).map { FurnitureTestSupport.item(name: "Item \($0)") }
        let device = CatalogCodec.Contents(items: many, unreadable: [])
        let archive = CatalogCodec.Contents(items: [FurnitureTestSupport.item()], unreadable: [])
        #expect(throws: BackupError.limitExceeded("The furniture catalog would hold too many items.")) {
            _ = try BackupMergePlanner.mergeCatalog(device: device, archive: archive)
        }
    }

    @Test func movesOfAMergeEndWithTheCatalogFile() {
        let scans = BackupScanMerge(added: [key(4)], replaced: [key(1)], kept: [key(2)])
        let moves = BackupMergePlanner.mergeMoves(
            scans: scans, itemFolders: [BackupTestIDs.lamp], replacesCatalogFile: true
        )
        #expect(moves.map(\.destination) == [
            key(4).relativePath, key(1).relativePath,
            "Catalog/" + BackupTestIDs.lamp.uuidString, "Catalog/catalog.json",
        ])
        #expect(moves.allSatisfy { $0.staged == $0.destination })
    }

    @Test func movesOfAReplaceClearWhatTheArchiveDoesNotHave() {
        let all = BackupMergePlanner.replaceAllMoves(stagedFolders: ["Rooms"], keepsCatalog: false)
        #expect(all.map(\.destination) == ["Objects", "Rooms", "Catalog"])
        #expect(all.map(\.staged) == [nil, "Rooms", nil])
        let kept = BackupMergePlanner.replaceAllMoves(stagedFolders: ["Rooms"], keepsCatalog: true)
        #expect(kept.map(\.destination) == ["Objects", "Rooms"])
    }

    @Test(arguments: ["", "/Rooms", "../Rooms", "Rooms/../../x", "Rooms//x", "Library/x", "Rooms/."])
    func aMoveNeverLeavesTheThreeFolders(path: String) {
        #expect(!BackupImportMove(path: path, hasStagedItem: true).isValid)
    }
}

@Suite("Backup merge and replace")
struct BackupMergeTests {
    private let source: BackupTestDevice
    private let target: BackupTestDevice

    init() throws {
        source = try BackupTestDevice(settings: BackupTestDevice.customSettings)
        target = try BackupTestDevice(consent: .grant(at: TestDates.jan1))
    }

    private func bring(_ mode: BackupImportMode, scope: BackupScope = .everything) async throws -> BackupImportPlan {
        let archive = try await source.backup(scope)
        let importer = target.importer()
        return try await importer.commit(try await importer.prepareImport(archiveAt: archive, mode: mode) { _ in })
    }

    private func model(_ id: UUID) throws -> String {
        let url = ObjectScanLayout.modelURL(in: target.folder(.object, id))
        return String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    // MARK: Merge

    @Test func aMergeTakesNewAndNewerScansAndKeepsTheRest() async throws {
        let (new, newer, same, older, mine) = (
            BackupTestIDs.make(31), BackupTestIDs.make(32), BackupTestIDs.make(33),
            BackupTestIDs.make(34), BackupTestIDs.make(35)
        )
        for id in [new, newer, same, older] {
            try source.addObject(id, content: "archive", changedAt: TestDates.jan2)
        }
        try target.addObject(newer, content: "device", changedAt: TestDates.jan1)
        try target.write("only on the device", to: "Objects/" + newer.uuidString + "/notes.txt")
        try target.setDates(in: target.folder(.object, newer), to: TestDates.jan1)
        try target.addObject(same, content: "device", changedAt: TestDates.jan2)
        try target.addObject(older, content: "device", changedAt: TestDates.jan3)
        try target.addObject(mine, content: "device", changedAt: TestDates.jan1)

        let plan = try await bring(.merge)

        #expect(plan.scansAdded == 1)
        #expect(plan.scansReplaced == 1)
        #expect(plan.scansKept == 2)
        #expect(plan.scansRemoved == 0)
        let contents = try [new, newer, same, older, mine].map { try model($0) }
        #expect(contents == ["archive", "archive", "device", "device", "device"])
        // A scan is replaced as a whole, not file by file.
        let tree = try target.tree()
        #expect(tree["Objects/" + newer.uuidString + "/notes.txt"] == nil)
        #expect(target.isWorkFolderClean)
    }

    @Test func aMergeAddsNewItemsAndKeepsTheDevicesOwn() async throws {
        try source.addItem(BackupTestIDs.sofa, name: "Archive sofa", model: "archive sofa")
        try source.addItem(BackupTestIDs.lamp, name: "Archive lamp", model: "archive lamp")
        try target.addItem(BackupTestIDs.sofa, name: "Device sofa", model: "device sofa")
        try target.addItem(BackupTestIDs.table, name: "Device table")

        let plan = try await bring(.merge)

        #expect(plan.catalogItemsAdded == 1)
        #expect(plan.catalogItemsKept == 1)
        let names = try target.catalog.loadItems().map(\.name)
        #expect(names == ["Device sofa", "Device table", "Archive lamp"])
        let tree = try target.tree()
        #expect(tree["Catalog/" + BackupTestIDs.sofa.uuidString + "/model.usdz"] == Data("device sofa".utf8))
        #expect(tree["Catalog/" + BackupTestIDs.lamp.uuidString + "/model.usdz"] == Data("archive lamp".utf8))
    }

    @Test func aMergeLeavesTheSettings() async throws {
        try source.addObject(changedAt: TestDates.jan1)
        let before = target.settings.load()
        let plan = try await bring(.merge)
        #expect(!plan.replacesSettings)
        #expect(target.settings.load() == before)
    }

    @Test func importingTheSameBackupTwiceChangesNothing() async throws {
        try source.populate()
        _ = try await bring(.merge)
        let first = try target.tree()
        let plan = try await bring(.merge)
        let second = try target.tree()
        #expect(plan.isEmpty)
        #expect(plan.scansKept == 2)
        #expect(plan.catalogItemsKept == 3)
        #expect(second == first)
    }

    @Test func aDamagedCatalogOnTheDeviceIsNotOverwritten() async throws {
        try source.populate()
        try target.write("damaged", to: "Catalog/catalog.json")
        let plan = try await bring(.merge)
        #expect(plan.catalogItemsAdded == 0)
        #expect(plan.scansAdded == 2)
        let tree = try target.tree()
        #expect(tree["Catalog/catalog.json"] == Data("damaged".utf8))
    }

    // MARK: Replace all

    @Test func replaceAllLeavesOnlyTheArchive() async throws {
        try source.populate()
        try target.addObject(content: "device", changedAt: TestDates.jan3)
        try target.addObject(BackupTestIDs.make(40), content: "old", changedAt: TestDates.jan3)
        try target.addItem(BackupTestIDs.make(41), name: "Old item", model: "old")
        let consent = target.settings.loadAIDataSharingConsent()

        let plan = try await bring(.replaceAll)

        #expect(plan.scansAdded == 1)
        #expect(plan.scansReplaced == 1)
        #expect(plan.scansRemoved == 1)
        #expect(plan.catalogItemsAdded == 3)
        #expect(plan.replacesSettings)
        let restored = try target.tree()
        let expected = try source.tree()
        #expect(restored == expected)
        #expect(target.settings.load() == BackupTestDevice.customSettings)
        #expect(target.settings.loadAIDataSharingConsent() == consent)
        #expect(consent.isGranted)
    }

    @Test func replaceAllWithoutObjectsStillLeavesTheFolders() async throws {
        try source.addRoom(changedAt: TestDates.jan1)
        try target.addObject(changedAt: TestDates.jan1)
        _ = try await bring(.replaceAll)
        let objects = try target.scans.list(.object)
        #expect(objects.isEmpty)
        for name in ["Objects", "Rooms", "Catalog"] {
            let url = target.locations.documentsURL.appending(path: name, directoryHint: .notDirectory)
            let isFolder = BackupFileSystem.item(at: url)?.isDirectory
            #expect(isFolder == true)
        }
    }

    @Test func aSingleScanCannotReplaceEverything() async throws {
        try source.populate()
        try target.addObject(changedAt: TestDates.jan1)
        let before = try target.tree()
        let archive = try await source.backup(.scan(id: BackupTestIDs.room, kind: .room))
        let importer = target.importer()
        let error = await backupFailure {
            try await importer.prepareImport(archiveAt: archive, mode: .replaceAll) { _ in }
        }
        #expect(error == .replaceNeedsWholeBackup)
        let after = try target.tree()
        #expect(after == before)
        #expect(target.isWorkFolderClean)
    }

    // MARK: Content the app cannot read

    @Test(arguments: BackupImportMode.allCases)
    func brokenContentIsLeftOutAndCounted(mode: BackupImportMode) async throws {
        try source.populate()
        let broken = BackupTestIDs.make(50)
        try source.addObject(broken, changedAt: TestDates.jan1)
        try source.write("damaged", to: "Objects/" + broken.uuidString + "/meta.json")
        let planless = BackupTestIDs.make(51)
        try source.addRoom(planless, changedAt: TestDates.jan1)
        try source.write("damaged", to: "Rooms/" + planless.uuidString + "/floorplan.json")
        let room = "Rooms/" + BackupTestIDs.room.uuidString
        try source.write("damaged", to: room + "/layouts/Broken.json")
        try source.write("damaged", to: room + "/finishes.json")

        let plan = try await bring(mode)

        #expect(plan.scansAdded == 2)
        #expect(plan.scansSkipped == 2)
        #expect(plan.filesSkipped == 2)
        let tree = try target.tree()
        let leftOut = tree.keys.filter { path in
            path.contains(broken.uuidString) || path.contains(planless.uuidString)
                || path.hasSuffix("Broken.json") || path.hasSuffix("finishes.json")
        }
        #expect(leftOut.isEmpty)
        #expect(tree[room + "/layouts/Cosy.json"] != nil)
        #expect(tree[room + "/plan-edit.json"] != nil)
    }

    /// The app's own size limit for a thumbnail holds for one that comes in an archive.
    @Test(arguments: BackupImportMode.allCases)
    func anOversizedCatalogFileIsLeftOutAndCounted(mode: BackupImportMode) async throws {
        try source.populate()
        let sofa = "Catalog/" + BackupTestIDs.sofa.uuidString
        let tooLarge = Data(count: CatalogLimits.maxThumbnailFileBytes + 1)
        let url = source.locations.documentsURL.appending(path: sofa + "/thumbnail.jpg", directoryHint: .notDirectory)
        try tooLarge.write(to: url)

        let plan = try await bring(mode)

        #expect(plan.filesSkipped == 1)
        let tree = try target.tree()
        #expect(tree[sofa + "/thumbnail.jpg"] == nil)
        #expect(tree[sofa + "/model.usdz"] == Data("sofa model".utf8))
        let table = "Catalog/" + BackupTestIDs.table.uuidString
        #expect(tree[table + "/thumbnail.jpg"] != nil)
        #expect(target.isWorkFolderClean)
    }

    @Test func anUnreadableCatalogKeepsTheDevicesOne() async throws {
        try source.populate()
        try source.write("damaged", to: "Catalog/catalog.json")
        try target.addItem(BackupTestIDs.table, name: "Device table", model: "device")
        let plan = try await bring(.replaceAll)
        #expect(plan.filesSkipped == 1)
        #expect(plan.catalogItemsAdded == 0)
        let names = try target.catalog.loadItems().map(\.name)
        #expect(names == ["Device table"])
        let rooms = try target.scans.list(.room)
        #expect(rooms.count == 1)
    }

    @Test func replaceAllNeedsAtLeastOneReadableScan() async throws {
        try source.populate()
        for path in ["Objects/" + BackupTestIDs.object.uuidString, "Rooms/" + BackupTestIDs.room.uuidString] {
            try source.write("damaged", to: path + "/meta.json")
        }
        try target.addObject(changedAt: TestDates.jan1)
        let before = try target.tree()
        let archive = try await source.backup()
        let importer = target.importer()
        let error = await backupFailure {
            try await importer.prepareImport(archiveAt: archive, mode: .replaceAll) { _ in }
        }
        #expect(error == .invalidContent("Its scans can't be read by this version of ScanSpace."))
        let after = try target.tree()
        #expect(after == before)
        #expect(target.isWorkFolderClean)
    }

    // MARK: Space and cancelling

    @Test func notEnoughSpaceExtractsNothing() async throws {
        try source.populate()
        let archive = try await source.backup()
        let importer = target.importer(diskSpace: BackupFakeDiskSpace(bytes: BackupLimits.diskSpaceMarginBytes))
        let error = await backupFailure {
            try await importer.prepareImport(archiveAt: archive, mode: .merge) { _ in }
        }
        guard case .notEnoughDiskSpace? = error else {
            Issue.record("Expected a disk space error, got \(String(describing: error))")
            return
        }
        let tree = try target.tree()
        #expect(tree.isEmpty)
        #expect(target.isWorkFolderClean)
    }

    @Test func unknownFreeSpaceIsNoReasonToStop() async throws {
        try source.addObject(changedAt: TestDates.jan1)
        let archive = try await source.backup()
        let importer = target.importer(diskSpace: BackupFakeDiskSpace(bytes: nil))
        let prepared = try await importer.prepareImport(archiveAt: archive, mode: .merge) { _ in }
        #expect(prepared.plan.scansAdded == 1)
    }

    @Test func cancellingPrepareLeavesNothingBehind() async throws {
        try source.populate()
        try target.addObject(changedAt: TestDates.jan1)
        let before = try target.tree()
        let archive = try await source.backup()
        let importer = target.importer()
        let canceller = BackupTaskCanceller()
        let task = Task {
            try await importer.prepareImport(archiveAt: archive, mode: .replaceAll) { progress in
                if progress.phase == .copying { canceller.cancelTask() }
            }
        }
        canceller.set { task.cancel() }
        let error = await backupFailure { try await task.value }

        #expect(error == .cancelled)
        let after = try target.tree()
        #expect(after == before)
        #expect(target.isWorkFolderClean)
    }

    @Test func discardingRemovesTheStagedFiles() async throws {
        try source.populate()
        let archive = try await source.backup()
        let importer = target.importer()
        let prepared = try await importer.prepareImport(archiveAt: archive, mode: .merge) { _ in }
        #expect(importer.hasInterruptedImport)
        await importer.discard(prepared)
        #expect(target.isWorkFolderClean)

        let error = await backupFailure { try await importer.commit(prepared) }
        guard case .invalidContent? = error else {
            Issue.record("Expected invalidContent, got \(String(describing: error))")
            return
        }
    }
}
