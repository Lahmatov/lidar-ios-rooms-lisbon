import Foundation
import Testing
@testable import ScanSpaceKit

/// The path rules of a backup archive: one refusal per rule, and every accepted shape.
@Suite("BackupArchivePath")
struct BackupArchivePathTests {
    private static let idText = "0A1B2C3D-0000-4000-8000-00000000000F"
    private let scan = "Objects/\(BackupArchivePathTests.idText)"
    private let room = "Rooms/\(BackupArchivePathTests.idText)"
    private let item = "Catalog/\(BackupArchivePathTests.idText)"

    private func scanID() throws -> UUID {
        try #require(UUID(uuidString: BackupArchivePathTests.idText))
    }

    /// The rule that refuses `path`; `nil` when the path is accepted.
    private func problem(_ path: String) throws -> BackupEntryProblem? {
        do {
            _ = try BackupArchivePath(path)
            return nil
        } catch BackupError.unsafeEntry(let problem) {
            return problem
        }
    }

    private func setProblem(_ paths: [String]) throws -> BackupEntryProblem? {
        do {
            _ = try BackupArchivePath.validateSet(paths)
            return nil
        } catch BackupError.unsafeEntry(let problem) {
            return problem
        }
    }

    // MARK: Accepted

    @Test func topLevelFilesAreAccepted() throws {
        let manifest = try BackupArchivePath("manifest.json")
        let settings = try BackupArchivePath("settings.json")
        #expect(manifest.location == .manifest)
        #expect(settings.location == .settings)
        #expect(manifest.components == ["manifest.json"])
    }

    @Test func scanFilesAreAccepted() throws {
        let id = try scanID()
        let photo = try BackupArchivePath(scan + "/Images/IMG_0001.HEIC")
        let layout = try BackupArchivePath(room + "/layouts/Küche.json")
        #expect(photo.location == .scanFile(kind: .object, id: id, relative: ["Images", "IMG_0001.HEIC"]))
        #expect(layout.location == .scanFile(kind: .room, id: id, relative: ["layouts", "Küche.json"]))
    }

    @Test func theLayoutDraftOfARoomIsAccepted() throws {
        let id = try scanID()
        let draft = try BackupArchivePath(room + "/.layout-draft.json")
        #expect(draft.location == .scanFile(kind: .room, id: id, relative: [".layout-draft.json"]))
    }

    @Test func catalogFilesAreAccepted() throws {
        let id = try scanID()
        let catalog = try BackupArchivePath("Catalog/catalog.json")
        let model = try BackupArchivePath(item + "/model.usdz")
        let thumbnail = try BackupArchivePath(item + "/thumbnail.jpg")
        #expect(catalog.location == .catalogFile)
        #expect(model.location == .catalogItemFile(id: id, name: "model.usdz"))
        #expect(thumbnail.location == .catalogItemFile(id: id, name: "thumbnail.jpg"))
    }

    @Test func dotsInsideANameAreAccepted() throws {
        let found = try problem(scan + "/exports/a..b.stl")
        #expect(found == nil)
    }

    // MARK: Refused by init

    @Test func anEmptyPathIsRefused() throws {
        let found = try problem("")
        #expect(found == .emptyPath)
    }

    @Test(arguments: ["/etc/passwd", "/", "C:/Windows/x", "Objects:x"])
    func absolutePathsAreRefused(path: String) throws {
        let found = try problem(path)
        #expect(found == .absolutePath)
    }

    @Test(arguments: ["..", "../evil", "Objects/../../evil", "manifest.json/.."])
    func parentFoldersAreRefused(path: String) throws {
        let found = try problem(path)
        #expect(found == .parentTraversal)
    }

    @Test func aParentFolderInsideAScanIsRefused() throws {
        let found = try problem(scan + "/Images/../../x")
        #expect(found == .parentTraversal)
    }

    @Test(arguments: ["Objects//x", "Objects/", "./manifest.json", "Objects/./x"])
    func emptyComponentsAreRefused(path: String) throws {
        let found = try problem(path)
        #expect(found == .emptyComponent)
    }

    @Test func backslashesAreRefused() throws {
        let found = try problem(scan + "/..\\evil")
        #expect(found == .backslash)
    }

    @Test(arguments: ["\u{0}", "\n", "\u{1B}", "\u{7F}", "\u{85}"])
    func controlCharactersAreRefused(character: String) throws {
        let found = try problem(scan + "/a" + character + "b")
        #expect(found == .controlCharacter)
    }

    @Test func aComponentMayHave255BytesAndNoMore() throws {
        let longest = try problem(scan + "/" + String(repeating: "a", count: 255))
        let tooLong = try problem(scan + "/" + String(repeating: "a", count: 256))
        // Bytes count, not characters: 128 times two bytes.
        let twoByte = try problem(scan + "/" + String(repeating: "é", count: 128))
        #expect(longest == nil)
        #expect(tooLong == .tooLong)
        #expect(twoByte == .tooLong)
    }

    @Test func aPathMayHave512BytesAndNoMore() throws {
        // "Objects/" and the UUID are 44 bytes; two components of 233 with their slashes
        // make 468 more.
        let part = "/" + String(repeating: "a", count: 233)
        let longest = scan + part + part
        #expect(longest.utf8.count == 512)
        let accepted = try problem(longest)
        let refused = try problem(longest + "a")
        #expect(accepted == nil)
        #expect(refused == .tooLong)
    }

    @Test func aPathMayHaveEightComponentsAndNoMore() throws {
        let deepest = try problem(scan + "/3/4/5/6/7/8")
        let tooDeep = try problem(scan + "/3/4/5/6/7/8/9")
        #expect(deepest == nil)
        #expect(tooDeep == .tooDeep)
    }

    @Test(arguments: ["__MACOSX/x", "objects/x", "Documents", ".DS_Store", "import-journal.json"])
    func unknownTopLevelNamesAreRefused(path: String) throws {
        let found = try problem(path)
        #expect(found == .unknownTopLevel)
    }

    @Test(arguments: [
        "manifest.json/x",
        "settings.json/x",
        "Objects",
        "Objects/loose.txt",
        "Rooms/not-a-uuid/meta.json",
        "Objects/0A1B2C3D-0000-4000-8000-00000000000F",
        "Catalog",
        "Catalog/other.json",
        "Catalog/not-a-uuid/model.usdz",
        "Catalog/0A1B2C3D-0000-4000-8000-00000000000F/other.bin",
        "Catalog/0A1B2C3D-0000-4000-8000-00000000000F/model.usdz/x",
    ])
    func shapesOutsideTheLayoutAreRefused(path: String) throws {
        let found = try problem(path)
        #expect(found == .notAllowedHere)
    }

    @Test func aLowerCaseUUIDFolderIsRefused() throws {
        let inRooms = try problem(room.replacingOccurrences(of: "0A1B2C3D", with: "0a1b2c3d") + "/meta.json")
        let inCatalog = try problem(item.replacingOccurrences(of: "0A1B2C3D", with: "0a1b2c3d") + "/model.usdz")
        #expect(inRooms == .notAllowedHere)
        #expect(inCatalog == .notAllowedHere)
    }

    @Test func hiddenFilesAreRefused() throws {
        let paths = [
            scan + "/.DS_Store",
            scan + "/.layout-draft.json", // only rooms have a draft
            scan + "/.hidden/x",
            room + "/layouts/.layout-draft.json", // only at the top of the scan
            item + "/.model.usdz",
            "Catalog/.catalog.json",
        ]
        for path in paths {
            let found = try problem(path)
            #expect(found == .hiddenFile, "\(path)")
        }
    }

    // MARK: Combining marks

    // U+0301 joins the character in front of it: "/" + U+0301 is ONE `Character` that is
    // not equal to "/", but the file system still sees the separator.

    @Test func aCombiningMarkDoesNotHideASeparator() throws {
        let id = try scanID()
        let path = try BackupArchivePath(scan + "/a/\u{301}b")
        #expect(path.location == .scanFile(kind: .object, id: id, relative: ["a", "\u{301}b"]))
    }

    @Test func aCombiningMarkDoesNotHideAForbiddenCharacter() throws {
        let parent = try problem(scan + "/../\u{301}x")
        let backslash = try problem(scan + "/a\\\u{301}b")
        let colon = try problem(scan + "/a:\u{301}b")
        let root = try problem("/\u{301}Objects")
        let hidden = try problem(scan + "/.\u{301}x")
        #expect(parent == .parentTraversal)
        #expect(backslash == .backslash)
        #expect(colon == .absolutePath)
        #expect(root == .absolutePath)
        #expect(hidden == .hiddenFile)
    }

    // MARK: Sets

    @Test func aValidSetComesBackInOrder() throws {
        let paths = [room + "/meta.json", scan + "/meta.json", "Catalog/catalog.json", "manifest.json"]
        let checked = try BackupArchivePath.validateSet(paths)
        #expect(checked.map(\.path) == paths)
    }

    @Test func anEmptySetIsValid() throws {
        let checked = try BackupArchivePath.validateSet([])
        #expect(checked.isEmpty)
    }

    @Test func aSetAppliesTheRulesOfASinglePath() throws {
        let found = try setProblem(["manifest.json", "../evil"])
        #expect(found == .parentTraversal)
    }

    @Test func aRepeatedPathIsADuplicate() throws {
        let found = try setProblem([scan + "/a", "manifest.json", scan + "/a"])
        #expect(found == .duplicate)
    }

    @Test func pathsThatDifferOnlyInCaseCollide() throws {
        let found = try setProblem([scan + "/Model.usdz", scan + "/model.usdz"])
        #expect(found == .caseCollision)
    }

    @Test func pathsThatDifferOnlyInNormalisationCollide() throws {
        let composed = scan + "/\u{E9}.json"
        let decomposed = scan + "/e\u{301}.json"
        let found = try setProblem([composed, decomposed])
        #expect(found == .caseCollision)
        let composedKey = try BackupArchivePath(composed).collisionKey
        let decomposedKey = try BackupArchivePath(decomposed).collisionKey
        #expect(composedKey == decomposedKey)
    }

    @Test func aFileUsedAsAFolderIsAConflict() throws {
        let fileFirst = try setProblem([scan + "/a", scan + "/a/b"])
        let folderFirst = try setProblem([scan + "/a/b", scan + "/a"])
        let otherCase = try setProblem([scan + "/A/b", scan + "/a"])
        #expect(fileFirst == .fileDirectoryConflict)
        #expect(folderFirst == .fileDirectoryConflict)
        #expect(otherCase == .fileDirectoryConflict)
    }

    // MARK: File URLs

    @Test func fileURLStaysBelowTheRoot() throws {
        let root = URL(filePath: "/tmp/root", directoryHint: .isDirectory)
        let url = try BackupArchivePath(room + "/layouts/Mine.json").fileURL(in: root)
        let expected = "/tmp/root/Rooms/0A1B2C3D-0000-4000-8000-00000000000F/layouts/Mine.json"
        #expect(url.path(percentEncoded: false) == expected)
    }

    @Test func percentSignsInANameAreNotDecoded() throws {
        let root = URL(filePath: "/tmp/root", directoryHint: .isDirectory)
        let url = try BackupArchivePath(scan + "/%2E%2E%2Fevil").fileURL(in: root)
        #expect(url.lastPathComponent == "%2E%2E%2Fevil")
        let expected = "/tmp/root/Objects/0A1B2C3D-0000-4000-8000-00000000000F/%2E%2E%2Fevil"
        #expect(url.path(percentEncoded: false) == expected)
    }
}
