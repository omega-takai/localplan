import CoreDomain
import Foundation
import GRDB
import Storage
import Testing

@Suite("AppDatabase")
struct AppDatabaseTests {
    @Test("in-memory database enables foreign keys, busy_timeout, FTS5, and migrates v0_meta")
    func inMemorySmoke() throws {
        let db = try AppDatabase.openInMemory()
        let status = try db.fetchStatus()

        #expect(status.databasePath == ":memory:")
        #expect(status.schemaVersion == "v3_knowledge_and_events")
        #expect(status.foreignKeysEnabled == true)
        #expect(status.busyTimeoutMilliseconds == AppDatabase.defaultBusyTimeoutMilliseconds)
        #expect(status.fts5Enabled == true)
    }

    @Test("file database uses WAL mode, 0700 directory permissions, and allows concurrent readers/writers")
    func fileDatabaseWALAndConcurrentAccess() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-db-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let layout = DataDirectoryLayout(rootURL: tempDir)
        let db1 = try AppDatabase.open(layout: layout)
        let db2 = try AppDatabase.open(layout: layout)

        let status = try db1.fetchStatus()
        #expect(status.journalMode == "wal")
        #expect(status.foreignKeysEnabled == true)
        #expect(status.busyTimeoutMilliseconds == AppDatabase.defaultBusyTimeoutMilliseconds)
        #expect(status.fts5Enabled == true)
        #expect(status.schemaVersion == "v3_knowledge_and_events")

        let attrs = try FileManager.default.attributesOfItem(atPath: layout.rootURL.path)
        let permissions = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(permissions == 0o700)

        try db1.dbWriter.write { db in
            try db.execute(
                sql: "INSERT INTO app_meta (key, value) VALUES (?, ?)",
                arguments: ["writer", "db1"]
            )
        }
        try db2.dbWriter.write { db in
            try db.execute(
                sql: "INSERT INTO app_meta (key, value) VALUES (?, ?)",
                arguments: ["writer2", "db2"]
            )
        }

        let values = try db1.dbWriter.read { db in
            try String.fetchAll(db, sql: "SELECT value FROM app_meta WHERE key LIKE 'writer%' ORDER BY key")
        }
        #expect(values == ["db1", "db2"])
    }
}
