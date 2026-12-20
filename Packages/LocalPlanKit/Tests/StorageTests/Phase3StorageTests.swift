import CoreDomain
import Foundation
import Storage
import Testing

@Suite("Phase3Storage")
struct Phase3StorageTests {
    @Test("migrates v2_planning_and_fts5 into v3_knowledge_and_events with auto backup")
    func migrateV2ToV3() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-v2v3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let layout = DataDirectoryLayout(rootURL: root)

        let v2DB = try AppDatabase.open(layout: layout, migrator: AppDatabase.makeV2Migrator())
        let v2Repo = GRDBWorkspaceRepository(database: v2DB)
        _ = try v2Repo.createProject(CreateProjectInput(key: "MG", name: "Migrate"))
        _ = try v2Repo.createIssue(CreateIssueInput(projectKeyOrID: "MG", title: "既存タスク"))

        let v3DB = try AppDatabase.open(layout: layout)
        #expect(try v3DB.fetchStatus().schemaVersion == "v3_knowledge_and_events")

        let backups = try FileManager.default.contentsOfDirectory(at: layout.backupsDirectoryURL, includingPropertiesForKeys: nil)
        #expect(backups.contains { $0.lastPathComponent.hasPrefix("localplan-pre-migration-") })

        let v3Repo = GRDBWorkspaceRepository(database: v3DB)
        let issues = try v3Repo.listIssues(filter: IssueFilter(projectKeyOrID: "MG"))
        #expect(issues.count == 1)
    }

    @Test("Docs support hierarchy, revisions, restore, FTS5 Japanese search, and issue linking")
    func docsFullWorkflow() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        _ = try repo.createProject(CreateProjectInput(key: "DC", name: "Docs"))
        let issue = try repo.createIssue(CreateIssueInput(projectKeyOrID: "DC", title: "API設計")).issue

        let parent = try repo.createDocument(projectIDOrKey: "DC", parentID: nil, title: "アーキテクチャ方針", bodyMarkdown: "ローカル優先設計")
        let child = try repo.createDocument(projectIDOrKey: "DC", parentID: parent.id, title: "認証メモ", bodyMarkdown: "Bearer トークン検証")
        #expect(child.parentID == parent.id)

        // Updating content records a revision of the previous state
        let updated = try repo.updateDocument(
            id: parent.id,
            title: "アーキテクチャ方針 v2",
            bodyMarkdown: "ローカル優先設計＋イベント配信",
            parentID: nil,
            clearParent: false
        )
        #expect(updated.title == "アーキテクチャ方針 v2")

        var detail = try repo.getDocumentDetail(id: parent.id)
        #expect(detail.revisions.count == 1)
        #expect(detail.revisions[0].revisionNumber == 1)
        #expect(detail.revisions[0].title == "アーキテクチャ方針")

        // Restore revision 1
        let restored = try repo.restoreDocumentRevision(documentID: parent.id, revisionID: detail.revisions[0].id)
        #expect(restored.title == "アーキテクチャ方針")
        #expect(restored.bodyMarkdown == "ローカル優先設計")

        detail = try repo.getDocumentDetail(id: parent.id)
        #expect(detail.revisions.count == 2)

        // FTS5 (>= 3 chars) & LIKE (<= 2 chars)
        let ftsHit = try repo.listDocuments(projectIDOrKey: "DC", query: "トークン")
        #expect(ftsHit.map(\.id) == [child.id])

        let likeHit = try repo.listDocuments(projectIDOrKey: "DC", query: "認証")
        #expect(likeHit.map(\.id) == [child.id])

        // Link & unlink issue
        try repo.linkDocumentIssue(documentID: parent.id, issueIDOrKey: issue.key)
        detail = try repo.getDocumentDetail(id: parent.id)
        #expect(detail.linkedIssues.map(\.key) == ["DC-1"])

        try repo.unlinkDocumentIssue(documentID: parent.id, issueIDOrKey: issue.key)
        detail = try repo.getDocumentDetail(id: parent.id)
        #expect(detail.linkedIssues.isEmpty)

        // Self-parent guard
        #expect(throws: DomainError.self) {
            _ = try repo.updateDocument(id: parent.id, title: nil, bodyMarkdown: nil, parentID: parent.id, clearParent: false)
        }
    }

    @Test("NoteBoards CRUD and workspace_event sequence tracking")
    func notesAndEvents() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        let proj = try repo.createProject(CreateProjectInput(key: "EV", name: "Events"))
        let issue = try repo.createIssue(CreateIssueInput(projectKeyOrID: "EV", title: "Event Test")).issue
        _ = try repo.moveIssue(idOrKey: issue.id, toColumn: "in_progress", position: nil)
        _ = try repo.addComment(issueIDOrKey: issue.id, bodyMarkdown: "コメント")

        let board = try repo.createNoteBoard(projectIDOrKey: "EV", title: "ブレスト")
        let node = NoteStickyNode(text: "アイデアA", x: 100, y: 120, colorToken: "yellow")
        let updatedBoard = try repo.updateNoteBoard(id: board.id, title: "ブレスト v2", nodes: [node])
        #expect(updatedBoard.title == "ブレスト v2")
        #expect(updatedBoard.nodes.count == 1)

        try repo.deleteNoteBoard(id: board.id)
        #expect(try repo.listNoteBoards(projectIDOrKey: "EV").isEmpty)

        let events = try repo.listWorkspaceEvents(afterSeq: 0, projectIDOrKey: proj.key, eventTypes: nil, limit: 100)
        let types = events.map(\.eventType)
        #expect(types.contains("project.created"))
        #expect(types.contains("issue.created"))
        #expect(types.contains("issue.moved"))
        #expect(types.contains("comment.created"))
        #expect(types.contains("note_board.created"))
        #expect(types.contains("note_board.updated"))
        #expect(types.contains("note_board.deleted"))

        let filtered = try repo.listWorkspaceEvents(afterSeq: 0, projectIDOrKey: proj.key, eventTypes: ["issue.moved"], limit: 10)
        #expect(filtered.count == 1)

        // Monotonic seq
        let seqs = events.map(\.seq)
        #expect(seqs == seqs.sorted())
        #expect(try repo.latestWorkspaceEventSeq() == seqs.last)
    }

    @Test("WorkspaceExporter round-trips Docs, revisions, issue links, and NoteBoards")
    func exporterIncludesKnowledgeTables() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-exp3-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let srcLayout = DataDirectoryLayout(rootURL: root.appendingPathComponent("src", isDirectory: true))
        let dstLayout = DataDirectoryLayout(rootURL: root.appendingPathComponent("dst", isDirectory: true))
        let backupURL = root.appendingPathComponent("backup", isDirectory: true)

        let srcDB = try AppDatabase.open(layout: srcLayout)
        let srcRepo = GRDBWorkspaceRepository(database: srcDB)
        let srcExporter = WorkspaceExporter(database: srcDB, attachmentStore: AttachmentStore(layout: srcLayout))

        _ = try srcRepo.createProject(CreateProjectInput(key: "KB", name: "Knowledge"))
        let issue = try srcRepo.createIssue(CreateIssueInput(projectKeyOrID: "KB", title: "参照対象")).issue
        let rootDoc = try srcRepo.createDocument(projectIDOrKey: "KB", parentID: nil, title: "親Doc", bodyMarkdown: "v1")
        let childDoc = try srcRepo.createDocument(projectIDOrKey: "KB", parentID: rootDoc.id, title: "子Doc", bodyMarkdown: "階層検索テスト")
        _ = try srcRepo.updateDocument(id: rootDoc.id, title: "親Doc改", bodyMarkdown: "v2", parentID: nil, clearParent: false)
        try srcRepo.linkDocumentIssue(documentID: childDoc.id, issueIDOrKey: issue.key)

        let board = try srcRepo.createNoteBoard(projectIDOrKey: "KB", title: "付箋")
        _ = try srcRepo.updateNoteBoard(id: board.id, title: nil, nodes: [NoteStickyNode(text: "貼付メモ", x: 50, y: 60, colorToken: "blue")])

        _ = try srcExporter.exportJSON(to: backupURL)

        let dstDB = try AppDatabase.open(layout: dstLayout)
        let dstRepo = GRDBWorkspaceRepository(database: dstDB)
        let dstExporter = WorkspaceExporter(database: dstDB, attachmentStore: AttachmentStore(layout: dstLayout))
        _ = try dstExporter.importJSON(from: backupURL)

        let docs = try dstRepo.listDocuments(projectIDOrKey: "KB", query: "階層検索")
        #expect(docs.map(\.id) == [childDoc.id])

        let restoredRootDetail = try dstRepo.getDocumentDetail(id: rootDoc.id)
        #expect(restoredRootDetail.revisions.count == 1)

        let restoredChildDetail = try dstRepo.getDocumentDetail(id: childDoc.id)
        #expect(restoredChildDetail.document.parentID == rootDoc.id)
        #expect(restoredChildDetail.linkedIssues.map(\.key) == ["KB-1"])

        let boards = try dstRepo.listNoteBoards(projectIDOrKey: "KB")
        #expect(boards.count == 1)
        #expect(boards[0].nodes.first?.text == "貼付メモ")
    }
}
