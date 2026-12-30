import Foundation
import Testing
@testable import ScanSpaceKit

@Suite("BackupSHA256")
struct BackupChecksumTests {
    @Test func emptyInputHasThePublishedDigest() {
        let digest = BackupSHA256().finalizedHex()
        #expect(digest == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    @Test func abcHasThePublishedDigest() {
        var hasher = BackupSHA256()
        hasher.update(Data("abc".utf8))
        let digest = hasher.finalizedHex()
        #expect(digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func chunksGiveTheSameDigestAsTheWhole() {
        var hasher = BackupSHA256()
        hasher.update(Data("a".utf8))
        hasher.update(Data())
        hasher.update(Data("bc".utf8))
        let digest = hasher.finalizedHex()
        #expect(digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func finalizingDoesNotEndTheHash() {
        var hasher = BackupSHA256()
        hasher.update(Data("ab".utf8))
        _ = hasher.finalizedHex()
        hasher.update(Data("c".utf8))
        let digest = hasher.finalizedHex()
        #expect(digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func digestHasTheFormTheManifestAccepts() {
        #expect(BackupManifestCodec.isSHA256(BackupSHA256().finalizedHex()))
    }
}
