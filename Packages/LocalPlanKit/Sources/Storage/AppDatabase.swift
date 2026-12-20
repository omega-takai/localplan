import CoreDomain
import Foundation
import GRDB

public final class AppDatabase: Sendable {
    public static let defaultBusyTimeoutMilliseconds = 5_000

    public let dbWriter: any DatabaseWriter
    public let databasePath: String

    private init(dbWriter: any DatabaseWriter, databasePath: String) {
        self.dbWriter = dbWriter
        self.databasePath = databasePath
    }

    public static func open(layout: DataDirectoryLayout) throws -> AppDatabase {
        try prepareDirectories(for: layout)

        let config = makeConfiguration()
        let pool = try DatabasePool(path: layout.databaseURL.path, configuration: config)
        try setOwnerOnlyFilePermissions(at: layout.databaseURL)

        let migrator = makeMigrator()
        try migrator.migrate(pool)

        return AppDatabase(dbWriter: pool, databasePath: layout.databaseURL.path)
    }

    public static func openInMemory() throws -> AppDatabase {
        let config = makeConfiguration()
        let queue = try DatabaseQueue(configuration: config)

        let migrator = makeMigrator()
        try migrator.migrate(queue)

        return AppDatabase(dbWriter: queue, databasePath: ":memory:")
    }

    public func fetchStatus() throws -> DatabaseStatus {
        let migrator = Self.makeMigrator()
        return try dbWriter.read { db in
            let sqliteVersion = try String.fetchOne(db, sql: "SELECT sqlite_version()") ?? "unknown"
            let journalMode = try String.fetchOne(db, sql: "PRAGMA journal_mode") ?? "unknown"
            let foreignKeys = (try Int.fetchOne(db, sql: "PRAGMA foreign_keys") ?? 0) == 1
            let busyTimeout = try Int.fetchOne(db, sql: "PRAGMA busy_timeout") ?? 0
            let compileOptions = try String.fetchAll(db, sql: "PRAGMA compile_options")
            let fts5Enabled = compileOptions.contains { $0.uppercased() == "ENABLE_FTS5" }
            let applied = try migrator.appliedIdentifiers(db)
            let schemaVersion = applied.max() ?? "none"

            return DatabaseStatus(
                databasePath: databasePath,
                schemaVersion: schemaVersion,
                sqliteVersion: sqliteVersion,
                journalMode: journalMode.lowercased(),
                foreignKeysEnabled: foreignKeys,
                busyTimeoutMilliseconds: busyTimeout,
                fts5Enabled: fts5Enabled
            )
        }
    }

    public static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()

        migrator.registerMigration("v0_meta") { db in
            try db.create(table: "app_meta") { table in
                table.column("key", .text).primaryKey().notNull()
                table.column("value", .text).notNull()
            }
            try db.execute(
                sql: "INSERT INTO app_meta (key, value) VALUES (?, ?)",
                arguments: ["schema_phase", "phase0"]
            )
        }

        return migrator
    }

    private static func makeConfiguration() -> Configuration {
        var config = Configuration()
        config.foreignKeysEnabled = true
        config.busyMode = .timeout(Double(defaultBusyTimeoutMilliseconds) / 1000.0)
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA busy_timeout = \(defaultBusyTimeoutMilliseconds)")
        }
        return config
    }

    private static func prepareDirectories(for layout: DataDirectoryLayout) throws {
        let fm = FileManager.default
        let ownerOnlyDir: [FileAttributeKey: Any] = [.posixPermissions: 0o700]

        for directory in [layout.rootURL, layout.attachmentsDirectoryURL, layout.backupsDirectoryURL] {
            if !fm.fileExists(atPath: directory.path) {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: ownerOnlyDir)
            }
        }
        try fm.setAttributes(ownerOnlyDir, ofItemAtPath: layout.rootURL.path)
    }

    private static func setOwnerOnlyFilePermissions(at url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
