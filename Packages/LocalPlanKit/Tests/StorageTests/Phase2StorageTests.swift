import CoreDomain
import Foundation
import GRDB
import Storage
import Testing

@Suite("Phase2Storage")
struct Phase2StorageTests {
    @Test("migrates v1_core_schema with existing issues/comments into v2_planning_and_fts5 with backup and FTS5 rebuild")
    func v1ToV2MigrationAndFTS5Rebuild() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-v2-mig-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let layout = DataDirectoryLayout(rootURL: tempDir)
        let v1DB = try AppDatabase.open(layout: layout, migrator: AppDatabase.makeV1Migrator())
        #expect(try v1DB.fetchStatus().schemaVersion == "v1_core_schema")

        // Insert a v1-era project, issue, and comment directly
        let now = DateFormatting.string(from: Date())
        let projectID = UUID().uuidString.lowercased()
        let colID = UUID().uuidString.lowercased()
        let issueID = UUID().uuidString.lowercased()
        try v1DB.dbWriter.write { db in
            try db.execute(
                sql: "INSERT INTO project (id, key, name, description, next_issue_number, is_archived, created_at, updated_at) VALUES (?, 'MIG', 'Migrate', '', 2, 0, ?, ?)",
                arguments: [projectID, now, now]
            )
            try db.execute(
                sql: "INSERT INTO project_column (id, project_id, name, category, position, color_token) VALUES (?, ?, 'Todo', 'todo', 1024, 'blue')",
                arguments: [colID, projectID]
            )
            try db.execute(
                sql: """
                INSERT INTO issue (id, project_id, number, column_id, issue_type_id, parent_id, title, body_markdown, priority, due_date, position, created_at, updated_at, archived_at)
                VALUES (?, ?, 1, ?, NULL, NULL, 'レガシー全文検索テスト', '移行前ボディ記事', 2, NULL, 1024, ?, ?, NULL)
                """,
                arguments: [issueID, projectID, colID, now, now]
            )
            try db.execute(
                sql: """
                INSERT INTO issue_activity (id, issue_id, kind, body_markdown, metadata_json, created_at, updated_at)
                VALUES (?, ?, 'comment', '移行前のコメント記録です', NULL, ?, ?)
                """,
                arguments: [UUID().uuidString.lowercased(), issueID, now, now]
            )
        }

        // Re-open with current migrator (v2)
        let v2DB = try AppDatabase.open(layout: layout)
        #expect(try v2DB.fetchStatus().schemaVersion == "v3_knowledge_and_events")

        let backups = try FileManager.default.contentsOfDirectory(at: layout.backupsDirectoryURL, includingPropertiesForKeys: nil)
        #expect(backups.count == 1)

        let repo = GRDBWorkspaceRepository(database: v2DB)
        // Rebuilt FTS5 finds existing issue by title (>=3 chars)
        let byTitle = try repo.listIssues(filter: IssueFilter(projectKeyOrID: "MIG", query: "レガシー"))
        #expect(byTitle.count == 1)

        // Rebuilt FTS5 finds existing issue by comment body
        let byComment = try repo.listIssues(filter: IssueFilter(projectKeyOrID: "MIG", query: "コメント記録"))
        #expect(byComment.count == 1)

        // LIKE fallback finds <= 2 chars in title or comment
        let shortTitle = try repo.listIssues(filter: IssueFilter(projectKeyOrID: "MIG", query: "全文"))
        #expect(shortTitle.count == 1)
        let shortComment = try repo.listIssues(filter: IssueFilter(projectKeyOrID: "MIG", query: "記録"))
        #expect(shortComment.count == 1)
    }

    @Test("FTS5 handles Japanese queries, special characters safely, and updates on edit/delete")
    func fts5HybridAndSafety() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)

        _ = try repo.createProject(CreateProjectInput(key: "FS", name: "Search"))
        let created = try repo.createIssue(CreateIssueInput(
            projectKeyOrID: "FS",
            title: "仕様書 \"quotes\" * test - alpha",
            bodyMarkdown: "セキュリティ設計の確認"
        ))
        _ = try repo.addComment(issueIDOrKey: created.issue.id, bodyMarkdown: "ローカル専用メモ")

        // Special characters don't throw FTS5 syntax errors
        let special = try repo.listIssues(filter: IssueFilter(projectKeyOrID: "FS", query: "\"quotes\" *"))
        #expect(special.count == 1)

        let byBody = try repo.listIssues(filter: IssueFilter(projectKeyOrID: "FS", query: "セキュリティ"))
        #expect(byBody.count == 1)

        let byComment = try repo.listIssues(filter: IssueFilter(projectKeyOrID: "FS", query: "ローカル専用"))
        #expect(byComment.count == 1)

        // Update triggers sync FTS5
        _ = try repo.updateIssue(idOrKey: created.issue.id, input: UpdateIssueInput(bodyMarkdown: "更新済みドキュメント"))
        #expect(try repo.listIssues(filter: IssueFilter(projectKeyOrID: "FS", query: "セキュリティ")).isEmpty)
        #expect(try repo.listIssues(filter: IssueFilter(projectKeyOrID: "FS", query: "更新済み")).count == 1)
    }

    @Test("Cycles rollover moves only incomplete unarchived issues and marks source cycle completed")
    func cyclesRollover() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        _ = try repo.createProject(CreateProjectInput(key: "CY", name: "Cycles"))

        let start1 = try #require(DateFormatting.parse("2026-12-01"))
        let end1 = try #require(DateFormatting.parse("2026-12-14"))
        let start2 = try #require(DateFormatting.parse("2026-12-15"))
        let end2 = try #require(DateFormatting.parse("2026-12-28"))

        let c1 = try repo.createCycle(projectIDOrKey: "CY", name: "Sprint 1", description: "", startDate: start1, endDate: end1, status: .active)
        let c2 = try repo.createCycle(projectIDOrKey: "CY", name: "Sprint 2", description: "", startDate: start2, endDate: end2, status: .planned)

        let todo = try repo.createIssue(CreateIssueInput(projectKeyOrID: "CY", title: "残タスク", columnIdentifier: "todo", cycleID: c1.id)).issue
        let done = try repo.createIssue(CreateIssueInput(projectKeyOrID: "CY", title: "完了タスク", columnIdentifier: "done", cycleID: c1.id)).issue
        let canceled = try repo.createIssue(CreateIssueInput(projectKeyOrID: "CY", title: "中止タスク", columnIdentifier: "canceled", cycleID: c1.id)).issue

        let rollover = try repo.rolloverCycle(fromCycleID: c1.id, toCycleID: c2.id)
        #expect(rollover.movedIssueCount == 1)

        #expect(try repo.getIssueDetail(idOrKey: todo.id).issue.cycleID == c2.id)
        #expect(try repo.getIssueDetail(idOrKey: done.id).issue.cycleID == c1.id)
        #expect(try repo.getIssueDetail(idOrKey: canceled.id).issue.cycleID == c1.id)

        let updatedC1 = try repo.listCycles(projectIDOrKey: "CY").first { $0.id == c1.id }
        #expect(updatedC1?.status == .completed)
    }

    @Test("Initiatives, CustomFields, and SavedViews CRUD")
    func planningEntitiesCRUD() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        _ = try repo.createProject(CreateProjectInput(key: "PL", name: "Planning"))

        let initiative = try repo.createInitiative(
            name: "Q1 品質強化",
            description: "検索・UI改善",
            status: .active,
            targetDate: DateFormatting.parse("2027-03-31")
        )
        #expect(try repo.listInitiatives().count == 1)

        let field = try repo.createCustomField(
            projectIDOrKey: "PL",
            name: "見積工数",
            fieldType: .select,
            options: ["S", "M", "L"]
        )
        #expect(field.options == ["S", "M", "L"])

        let issue = try repo.createIssue(CreateIssueInput(
            projectKeyOrID: "PL",
            title: "FTS5検証",
            initiativeID: initiative.id
        )).issue

        _ = try repo.setCustomFieldValue(issueIDOrKey: issue.id, customFieldID: field.id, valueText: "M")
        let detail = try repo.getIssueDetail(idOrKey: issue.id)
        #expect(detail.issue.initiativeID == initiative.id)
        #expect(detail.customFieldValues.first?.valueText == "M")

        let view = try repo.saveView(
            projectIDOrKey: "PL",
            name: "高優先度テーブル",
            viewMode: .table,
            filter: IssueFilter(projectKeyOrID: "PL", priority: .high, initiativeID: initiative.id)
        )
        #expect(try repo.listSavedViews(projectIDOrKey: "PL").count == 1)
        try repo.deleteSavedView(id: view.id)
        #expect(try repo.listSavedViews(projectIDOrKey: "PL").isEmpty)
    }
}
