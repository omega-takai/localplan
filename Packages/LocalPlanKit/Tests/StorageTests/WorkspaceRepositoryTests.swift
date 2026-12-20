import CoreDomain
import Foundation
import GRDB
import Storage
import Testing

private final class SpyNotifier: DatabaseChangeNotifying, @unchecked Sendable {
    private let lock = NSLock()
    private var _count = 0

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return _count
    }

    func notifyDatabaseDidChange() {
        lock.lock()
        _count += 1
        lock.unlock()
    }
}

@Suite("WorkspaceRepository")
struct WorkspaceRepositoryTests {
    @Test("auto-backups existing v0_meta database before migrating to v1_core_schema")
    func preMigrationAutoBackup() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-mig-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let layout = DataDirectoryLayout(rootURL: tempDir)
        let v0 = try AppDatabase.open(layout: layout, migrator: AppDatabase.makeV0Migrator())
        #expect(try v0.fetchStatus().schemaVersion == "v0_meta")

        let upgraded = try AppDatabase.open(layout: layout)
        #expect(try upgraded.fetchStatus().schemaVersion == "v3_knowledge_and_events")

        let backups = try FileManager.default.contentsOfDirectory(
            at: layout.backupsDirectoryURL,
            includingPropertiesForKeys: nil
        )
        #expect(backups.count == 1)
        let backupURL = backups[0]

        let attrs = try FileManager.default.attributesOfItem(atPath: backupURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let backupQueue = try DatabaseQueue(path: backupURL.path)
        let backupPhase = try backupQueue.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM app_meta WHERE key = 'schema_phase'")
        }
        #expect(backupPhase == "phase0")

        let currentPhase = try upgraded.dbWriter.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM app_meta WHERE key = 'schema_phase'")
        }
        #expect(currentPhase == "phase3")
    }

    @Test("full CRUD, numbering, idempotency, links, checklist, labels, attachments, and activities")
    func fullLifecycle() throws {
        let db = try AppDatabase.openInMemory()
        let notifier = SpyNotifier()
        let repo = GRDBWorkspaceRepository(database: db, notifier: notifier)

        let project = try repo.createProject(CreateProjectInput(key: "lp", name: "LocalPlan", description: "Core"))
        #expect(project.key == "LP")

        let columns = try repo.listColumns(projectIDOrKey: "LP")
        #expect(columns.count == 5)
        let types = try repo.listIssueTypes(projectIDOrKey: "LP")
        #expect(types.count == 3)

        // Issue create + idempotency
        let first = try repo.createIssue(CreateIssueInput(
            projectKeyOrID: "LP",
            title: "初回チケット",
            bodyMarkdown: "本文テスト",
            priority: .high,
            labels: ["bug", "mvp"],
            idempotencyKey: "req-001"
        ))
        #expect(first.deduplicated == false)
        #expect(first.issue.key == "LP-1")

        let dup = try repo.createIssue(CreateIssueInput(
            projectKeyOrID: "LP",
            title: "別タイトル",
            idempotencyKey: "req-001"
        ))
        #expect(dup.deduplicated == true)
        #expect(dup.issue.id == first.issue.id)

        // Subtask
        let child = try repo.createIssue(CreateIssueInput(
            projectKeyOrID: "LP",
            title: "サブタスク",
            parentIDOrKey: "LP-1"
        ))
        #expect(child.issue.key == "LP-2")
        #expect(child.issue.parentID == first.issue.id)

        // Checklist
        let item = try repo.addChecklistItem(issueIDOrKey: "LP-1", title: "テストを書く")
        let toggled = try repo.updateChecklistItem(id: item.id, title: nil, isDone: true, position: nil)
        #expect(toggled.isDone == true)

        // Link & self-link rejection
        let link = try repo.addIssueLink(sourceIDOrKey: "LP-1", targetIDOrKey: "LP-2", kind: .blocks)
        #expect(link.kind == .blocks)
        #expect(throws: DomainError.selfLinkNotAllowed) {
            _ = try repo.addIssueLink(sourceIDOrKey: "LP-1", targetIDOrKey: "LP-1", kind: .relates)
        }

        // Attachment metadata
        _ = try repo.addAttachmentMetadata(
            issueIDOrKey: "LP-1",
            sha256: "ABCDEF0123456789",
            originalName: "memo.txt",
            mimeType: "text/plain",
            byteSize: 12
        )
        #expect(try repo.allReferencedAttachmentSHA256s().contains("abcdef0123456789"))

        // Move & status_changed activity
        _ = try repo.moveIssue(idOrKey: "LP-1", toColumn: "in_progress", position: nil)
        _ = try repo.addComment(issueIDOrKey: "LP-1", bodyMarkdown: "対応中です")

        let detail = try repo.getIssueDetail(idOrKey: "LP-1")
        #expect(detail.labels.count == 2)
        #expect(detail.checklistItems.count == 1)
        #expect(detail.links.count == 1)
        #expect(detail.attachments.count == 1)
        #expect(detail.subtasks.count == 1)
        #expect(detail.activities.contains { $0.kind == .created })
        #expect(detail.activities.contains { $0.kind == .statusChanged })
        #expect(detail.activities.contains { $0.kind == .comment && $0.bodyMarkdown == "対応中です" })

        // Filter & search
        let filtered = try repo.listIssues(filter: IssueFilter(projectKeyOrID: "LP", columnIdentifier: "in_progress", query: "初回"))
        #expect(filtered.count == 1)
        #expect(filtered[0].key == "LP-1")

        #expect(notifier.count > 0)
    }

    @Test("concurrent writers allocate unique sequential issue numbers")
    func concurrentIssueNumbering() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-conc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let layout = DataDirectoryLayout(rootURL: tempDir)
        let db1 = try AppDatabase.open(layout: layout)
        let db2 = try AppDatabase.open(layout: layout)
        let repo1 = GRDBWorkspaceRepository(database: db1)
        let repo2 = GRDBWorkspaceRepository(database: db2)

        _ = try repo1.createProject(CreateProjectInput(key: "CN", name: "Concurrent"))

        let collector = NumberCollector()
        let group = DispatchGroup()

        for i in 0..<20 {
            group.enter()
            DispatchQueue.global().async {
                defer { group.leave() }
                let repo = i.isMultiple(of: 2) ? repo1 : repo2
                if let res = try? repo.createIssue(CreateIssueInput(projectKeyOrID: "CN", title: "Task \(i)")) {
                    collector.append(res.issue.number)
                }
            }
        }
        group.wait()

        let createdNumbers = collector.values
        #expect(createdNumbers.count == 20)
        #expect(Set(createdNumbers) == Set(1...20))
    }
}

private final class NumberCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Int] = []

    func append(_ value: Int) {
        lock.lock()
        items.append(value)
        lock.unlock()
    }

    var values: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}
