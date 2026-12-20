import CoreDomain
import Foundation
import GRDB

public final class AppDatabase: Sendable {
    public static let defaultBusyTimeoutMilliseconds = 5_000

    public let dbWriter: any DatabaseWriter
    public let databasePath: String
    public let layout: DataDirectoryLayout?

    private init(dbWriter: any DatabaseWriter, databasePath: String, layout: DataDirectoryLayout?) {
        self.dbWriter = dbWriter
        self.databasePath = databasePath
        self.layout = layout
    }

    public static func open(
        layout: DataDirectoryLayout,
        migrator: DatabaseMigrator = AppDatabase.makeMigrator()
    ) throws -> AppDatabase {
        try prepareDirectories(for: layout)

        let fm = FileManager.default
        let existedBeforeOpen = fm.fileExists(atPath: layout.databaseURL.path)

        let config = makeConfiguration()
        let pool = try DatabasePool(path: layout.databaseURL.path, configuration: config)
        try setOwnerOnlyFilePermissions(at: layout.databaseURL)

        let needsMigration = try pool.read { db in
            try !migrator.hasCompletedMigrations(db)
        }

        if existedBeforeOpen && needsMigration {
            _ = try createPreMigrationBackup(from: pool, in: layout.backupsDirectoryURL)
        }

        if needsMigration {
            try migrator.migrate(pool)
        }

        return AppDatabase(dbWriter: pool, databasePath: layout.databaseURL.path, layout: layout)
    }

    public static func openInMemory(
        migrator: DatabaseMigrator = AppDatabase.makeMigrator()
    ) throws -> AppDatabase {
        let config = makeConfiguration()
        let queue = try DatabaseQueue(configuration: config)
        try migrator.migrate(queue)
        return AppDatabase(dbWriter: queue, databasePath: ":memory:", layout: nil)
    }

    public static func createPreMigrationBackup(
        from pool: DatabasePool,
        in backupsDirectoryURL: URL,
        now: Date = Date()
    ) throws -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: backupsDirectoryURL.path) {
            try fm.createDirectory(
                at: backupsDirectoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"

        let shortID = UUID().uuidString.prefix(8).lowercased()
        let filename = "localplan-pre-migration-\(formatter.string(from: now))-\(shortID).sqlite"
        let backupURL = backupsDirectoryURL.appendingPathComponent(filename, isDirectory: false)

        let backupQueue = try DatabaseQueue(path: backupURL.path)
        try pool.backup(to: backupQueue)
        try backupQueue.close()
        try setOwnerOnlyFilePermissions(at: backupURL)

        return backupURL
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

    public static func makeV0Migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        registerV0Migration(into: &migrator)
        return migrator
    }

    public static func makeV1Migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        registerV0Migration(into: &migrator)
        registerV1Migration(into: &migrator)
        return migrator
    }

    public static func makeV2Migrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        registerV0Migration(into: &migrator)
        registerV1Migration(into: &migrator)
        registerV2Migration(into: &migrator)
        return migrator
    }

    public static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        registerV0Migration(into: &migrator)
        registerV1Migration(into: &migrator)
        registerV2Migration(into: &migrator)
        registerV3Migration(into: &migrator)
        return migrator
    }

    private static func registerV0Migration(into migrator: inout DatabaseMigrator) {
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
    }

    private static func registerV1Migration(into migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v1_core_schema") { db in
            try db.create(table: "project") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("key", .text).notNull().unique()
                t.column("name", .text).notNull()
                t.column("description", .text).notNull().defaults(to: "")
                t.column("next_issue_number", .integer).notNull().defaults(to: 1)
                t.column("is_archived", .boolean).notNull().defaults(to: false)
                t.column("created_at", .text).notNull()
                t.column("updated_at", .text).notNull()
            }

            try db.create(table: "project_column") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("category", .text).notNull()
                    .check(sql: "category IN ('backlog', 'todo', 'in_progress', 'done', 'canceled')")
                t.column("position", .double).notNull()
                t.column("color_token", .text).notNull().defaults(to: "gray")
            }
            try db.create(index: "idx_project_column_project_pos", on: "project_column", columns: ["project_id", "position"])

            try db.create(table: "issue_type") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("icon_name", .text).notNull().defaults(to: "checkmark.circle")
                t.column("color_token", .text).notNull().defaults(to: "blue")
                t.column("is_default", .boolean).notNull().defaults(to: false)
                t.uniqueKey(["project_id", "name"])
            }

            try db.create(table: "issue") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("number", .integer).notNull()
                t.column("column_id", .text).notNull().references("project_column", onDelete: .restrict)
                t.column("issue_type_id", .text).references("issue_type", onDelete: .setNull)
                t.column("parent_id", .text).references("issue", onDelete: .setNull)
                t.column("title", .text).notNull()
                t.column("body_markdown", .text).notNull().defaults(to: "")
                t.column("priority", .integer).notNull().defaults(to: 0)
                    .check(sql: "priority BETWEEN 0 AND 4")
                t.column("due_date", .text)
                t.column("position", .double).notNull()
                t.column("created_at", .text).notNull()
                t.column("updated_at", .text).notNull()
                t.column("archived_at", .text)
                t.uniqueKey(["project_id", "number"])
            }
            try db.create(index: "idx_issue_project_col_pos", on: "issue", columns: ["project_id", "column_id", "position"])
            try db.create(index: "idx_issue_parent_id", on: "issue", columns: ["parent_id"])
            try db.create(index: "idx_issue_due_date", on: "issue", columns: ["due_date"])

            try db.create(table: "label") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("color_token", .text).notNull().defaults(to: "gray")
                t.uniqueKey(["project_id", "name"])
            }

            try db.create(table: "issue_label") { t in
                t.column("issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.column("label_id", .text).notNull().references("label", onDelete: .cascade)
                t.primaryKey(["issue_id", "label_id"])
            }

            try db.create(table: "issue_checklist_item") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.column("title", .text).notNull()
                t.column("is_done", .boolean).notNull().defaults(to: false)
                t.column("position", .double).notNull()
            }
            try db.create(index: "idx_checklist_issue_pos", on: "issue_checklist_item", columns: ["issue_id", "position"])

            try db.create(table: "issue_link") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("source_issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.column("target_issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.column("kind", .text).notNull()
                    .check(sql: "kind IN ('blocks', 'relates', 'duplicates')")
                t.check(sql: "source_issue_id <> target_issue_id")
                t.uniqueKey(["source_issue_id", "target_issue_id", "kind"])
            }

            try db.create(table: "issue_attachment") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.column("sha256", .text).notNull()
                t.column("original_name", .text).notNull()
                t.column("mime_type", .text).notNull()
                t.column("byte_size", .integer).notNull()
                t.column("created_at", .text).notNull()
            }
            try db.create(index: "idx_issue_attachment_sha256", on: "issue_attachment", columns: ["sha256"])

            try db.create(table: "issue_activity") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.column("kind", .text).notNull()
                t.column("body_markdown", .text).notNull().defaults(to: "")
                t.column("metadata_json", .text)
                t.column("created_at", .text).notNull()
                t.column("updated_at", .text).notNull()
            }
            try db.create(index: "idx_issue_activity_issue_created", on: "issue_activity", columns: ["issue_id", "created_at"])

            try db.create(table: "idempotency_key") { t in
                t.column("key", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.column("created_at", .text).notNull()
            }

            try db.execute(
                sql: "INSERT OR REPLACE INTO app_meta (key, value) VALUES (?, ?)",
                arguments: ["schema_phase", "phase1"]
            )
        }
    }

    private static func registerV2Migration(into migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v2_planning_and_fts5") { db in
            try db.create(table: "cycle") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("description", .text).notNull().defaults(to: "")
                t.column("start_date", .text).notNull()
                t.column("end_date", .text).notNull()
                t.column("status", .text).notNull().defaults(to: "planned")
                    .check(sql: "status IN ('planned', 'active', 'completed')")
                t.column("created_at", .text).notNull()
                t.column("updated_at", .text).notNull()
            }
            try db.create(index: "idx_cycle_project_dates", on: "cycle", columns: ["project_id", "start_date", "end_date"])

            try db.create(table: "initiative") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("name", .text).notNull()
                t.column("description", .text).notNull().defaults(to: "")
                t.column("status", .text).notNull().defaults(to: "planned")
                    .check(sql: "status IN ('planned', 'active', 'completed', 'canceled')")
                t.column("target_date", .text)
                t.column("created_at", .text).notNull()
                t.column("updated_at", .text).notNull()
            }

            try db.create(table: "custom_field") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("field_type", .text).notNull()
                    .check(sql: "field_type IN ('text', 'number', 'date', 'select')")
                t.column("options_json", .text).notNull().defaults(to: "[]")
                t.column("position", .double).notNull().defaults(to: 1024.0)
                t.uniqueKey(["project_id", "name"])
            }

            try db.create(table: "issue_custom_field_value") { t in
                t.column("issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.column("custom_field_id", .text).notNull().references("custom_field", onDelete: .cascade)
                t.column("value_text", .text).notNull().defaults(to: "")
                t.primaryKey(["issue_id", "custom_field_id"])
            }

            try db.create(table: "saved_view") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("name", .text).notNull()
                t.column("view_mode", .text).notNull()
                t.column("filter_json", .text).notNull()
                t.column("created_at", .text).notNull()
                t.column("updated_at", .text).notNull()
            }
            try db.create(index: "idx_saved_view_project", on: "saved_view", columns: ["project_id"])

            // Extend issue table for Timeline & Planning
            try db.alter(table: "issue") { t in
                t.add(column: "start_date", .text)
                t.add(column: "cycle_id", .text).references("cycle", onDelete: .setNull)
                t.add(column: "initiative_id", .text).references("initiative", onDelete: .setNull)
            }
            try db.create(index: "idx_issue_start_date", on: "issue", columns: ["start_date"])
            try db.create(index: "idx_issue_cycle_id", on: "issue", columns: ["cycle_id"])
            try db.create(index: "idx_issue_initiative_id", on: "issue", columns: ["initiative_id"])

            // External-content FTS5 tables with trigram tokenizer (Japanese friendly)
            try db.execute(sql: """
                CREATE VIRTUAL TABLE issue_fts USING fts5(
                    title,
                    body_markdown,
                    content='issue',
                    content_rowid='rowid',
                    tokenize='trigram'
                );

                CREATE TRIGGER issue_fts_ai AFTER INSERT ON issue BEGIN
                    INSERT INTO issue_fts(rowid, title, body_markdown)
                    VALUES (new.rowid, new.title, new.body_markdown);
                END;

                CREATE TRIGGER issue_fts_ad AFTER DELETE ON issue BEGIN
                    INSERT INTO issue_fts(issue_fts, rowid, title, body_markdown)
                    VALUES ('delete', old.rowid, old.title, old.body_markdown);
                END;

                CREATE TRIGGER issue_fts_au AFTER UPDATE OF title, body_markdown ON issue BEGIN
                    INSERT INTO issue_fts(issue_fts, rowid, title, body_markdown)
                    VALUES ('delete', old.rowid, old.title, old.body_markdown);
                    INSERT INTO issue_fts(rowid, title, body_markdown)
                    VALUES (new.rowid, new.title, new.body_markdown);
                END;

                CREATE VIRTUAL TABLE activity_fts USING fts5(
                    body_markdown,
                    content='issue_activity',
                    content_rowid='rowid',
                    tokenize='trigram'
                );

                CREATE TRIGGER activity_fts_ai AFTER INSERT ON issue_activity BEGIN
                    INSERT INTO activity_fts(rowid, body_markdown)
                    VALUES (new.rowid, new.body_markdown);
                END;

                CREATE TRIGGER activity_fts_ad AFTER DELETE ON issue_activity BEGIN
                    INSERT INTO activity_fts(activity_fts, rowid, body_markdown)
                    VALUES ('delete', old.rowid, old.body_markdown);
                END;

                CREATE TRIGGER activity_fts_au AFTER UPDATE OF body_markdown ON issue_activity BEGIN
                    INSERT INTO activity_fts(activity_fts, rowid, body_markdown)
                    VALUES ('delete', old.rowid, old.body_markdown);
                    INSERT INTO activity_fts(rowid, body_markdown)
                    VALUES (new.rowid, new.body_markdown);
                END;

                INSERT INTO issue_fts(issue_fts) VALUES('rebuild');
                INSERT INTO activity_fts(activity_fts) VALUES('rebuild');
                """)

            try db.execute(
                sql: "INSERT OR REPLACE INTO app_meta (key, value) VALUES (?, ?)",
                arguments: ["schema_phase", "phase2"]
            )
        }
    }

    private static func registerV3Migration(into migrator: inout DatabaseMigrator) {
        migrator.registerMigration("v3_knowledge_and_events") { db in
            // Docs (hierarchical Markdown)
            try db.create(table: "document") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("parent_id", .text).references("document", onDelete: .setNull)
                t.column("title", .text).notNull()
                t.column("body_markdown", .text).notNull().defaults(to: "")
                t.column("position", .double).notNull().defaults(to: 1024.0)
                t.column("created_at", .text).notNull()
                t.column("updated_at", .text).notNull()
            }
            try db.create(index: "idx_document_project_parent_pos", on: "document", columns: ["project_id", "parent_id", "position"])

            try db.create(table: "document_revision") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("document_id", .text).notNull().references("document", onDelete: .cascade)
                t.column("revision_number", .integer).notNull()
                t.column("title", .text).notNull()
                t.column("body_markdown", .text).notNull()
                t.column("created_at", .text).notNull()
                t.uniqueKey(["document_id", "revision_number"])
            }
            try db.create(index: "idx_document_revision_doc", on: "document_revision", columns: ["document_id", "revision_number"])

            try db.create(table: "document_issue_link") { t in
                t.column("document_id", .text).notNull().references("document", onDelete: .cascade)
                t.column("issue_id", .text).notNull().references("issue", onDelete: .cascade)
                t.primaryKey(["document_id", "issue_id"])
            }

            // External-content FTS5 for Documents (trigram tokenizer for Japanese)
            try db.execute(sql: """
                CREATE VIRTUAL TABLE document_fts USING fts5(
                    title,
                    body_markdown,
                    content='document',
                    content_rowid='rowid',
                    tokenize='trigram'
                );

                CREATE TRIGGER document_fts_ai AFTER INSERT ON document BEGIN
                    INSERT INTO document_fts(rowid, title, body_markdown)
                    VALUES (new.rowid, new.title, new.body_markdown);
                END;

                CREATE TRIGGER document_fts_ad AFTER DELETE ON document BEGIN
                    INSERT INTO document_fts(document_fts, rowid, title, body_markdown)
                    VALUES ('delete', old.rowid, old.title, old.body_markdown);
                END;

                CREATE TRIGGER document_fts_au AFTER UPDATE OF title, body_markdown ON document BEGIN
                    INSERT INTO document_fts(document_fts, rowid, title, body_markdown)
                    VALUES ('delete', old.rowid, old.title, old.body_markdown);
                    INSERT INTO document_fts(rowid, title, body_markdown)
                    VALUES (new.rowid, new.title, new.body_markdown);
                END;

                INSERT INTO document_fts(document_fts) VALUES('rebuild');
                """)

            // Notes (sticky canvas boards)
            try db.create(table: "note_board") { t in
                t.column("id", .text).primaryKey().notNull()
                t.column("project_id", .text).notNull().references("project", onDelete: .cascade)
                t.column("title", .text).notNull()
                t.column("nodes_json", .text).notNull().defaults(to: "[]")
                t.column("created_at", .text).notNull()
                t.column("updated_at", .text).notNull()
            }
            try db.create(index: "idx_note_board_project", on: "note_board", columns: ["project_id"])

            // Local workspace event log (for localplan watch)
            try db.create(table: "workspace_event") { t in
                t.autoIncrementedPrimaryKey("seq")
                t.column("event_type", .text).notNull()
                t.column("entity_type", .text).notNull()
                t.column("entity_id", .text).notNull()
                t.column("project_id", .text)
                t.column("payload_json", .text).notNull().defaults(to: "{}")
                t.column("created_at", .text).notNull()
            }
            try db.create(index: "idx_workspace_event_project_seq", on: "workspace_event", columns: ["project_id", "seq"])
            try db.create(index: "idx_workspace_event_created_at", on: "workspace_event", columns: ["created_at"])

            try db.execute(
                sql: "INSERT OR REPLACE INTO app_meta (key, value) VALUES (?, ?)",
                arguments: ["schema_phase", "phase3"]
            )
        }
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

    static func setOwnerOnlyFilePermissions(at url: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}
