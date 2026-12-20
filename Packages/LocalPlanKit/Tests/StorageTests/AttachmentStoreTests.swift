import CoreDomain
import Foundation
import Storage
import Testing

@Suite("AttachmentStore")
struct AttachmentStoreTests {
    @Test("deduplicates identical content and sets 0600 permissions")
    func importAndDeduplicate() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-att-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AttachmentStore(layout: DataDirectoryLayout(rootURL: tempDir))
        let payload = Data("hello localplan attachment".utf8)

        let first = try store.importData(payload)
        let second = try store.importData(payload)

        #expect(first.deduplicated == false)
        #expect(second.deduplicated == true)
        #expect(first.sha256 == second.sha256)
        #expect(first.storedPath == second.storedPath)

        let attrs = try FileManager.default.attributesOfItem(atPath: first.storedPath)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)
    }

    @Test("GC deletes only unreferenced files older than grace period")
    func garbageCollection() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-gc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = AttachmentStore(layout: DataDirectoryLayout(rootURL: tempDir))
        let kept = try store.importData(Data("keep".utf8))
        let recentOrphan = try store.importData(Data("recent".utf8))
        let oldOrphan = try store.importData(Data("old-orphan".utf8))

        let twoDaysAgo = Date().addingTimeInterval(-172_800)
        try FileManager.default.setAttributes(
            [.modificationDate: twoDaysAgo],
            ofItemAtPath: oldOrphan.storedPath
        )

        let report = try store.collectGarbage(referencedSHA256s: [kept.sha256], gracePeriod: 86_400)
        #expect(report.deletedCount == 1)
        #expect(report.skippedWithinGraceCount == 1)
        #expect(report.freedBytes == oldOrphan.byteSize)

        let fm = FileManager.default
        #expect(fm.fileExists(atPath: kept.storedPath))
        #expect(fm.fileExists(atPath: recentOrphan.storedPath))
        #expect(!fm.fileExists(atPath: oldOrphan.storedPath))
    }
}
