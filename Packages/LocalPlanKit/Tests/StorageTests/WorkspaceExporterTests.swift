import CoreDomain
import Foundation
import Storage
import Testing

@Suite("WorkspaceExporter")
struct WorkspaceExporterTests {
    @Test("exports full workspace JSON + attachments and restores cleanly into an empty database")
    func jsonExportImportRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-exp-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let srcLayout = DataDirectoryLayout(rootURL: root.appendingPathComponent("src", isDirectory: true))
        let dstLayout = DataDirectoryLayout(rootURL: root.appendingPathComponent("dst", isDirectory: true))
        let exportDir = root.appendingPathComponent("export-json", isDirectory: true)

        let srcDB = try AppDatabase.open(layout: srcLayout)
        let srcRepo = GRDBWorkspaceRepository(database: srcDB)
        let srcAtt = AttachmentStore(layout: srcLayout)
        let srcExporter = WorkspaceExporter(database: srcDB, attachmentStore: srcAtt)

        _ = try srcRepo.createProject(CreateProjectInput(key: "EX", name: "ExportTest"))
        let cycle = try srcRepo.createCycle(
            projectIDOrKey: "EX",
            name: "Cycle 1",
            description: "",
            startDate: try #require(DateFormatting.parse("2026-12-01")),
            endDate: try #require(DateFormatting.parse("2026-12-14")),
            status: .active
        )
        let initiative = try srcRepo.createInitiative(name: "Init A", description: "desc", status: .active, targetDate: nil)
        let field = try srcRepo.createCustomField(projectIDOrKey: "EX", name: "サイズ", fieldType: .select, options: ["S", "L"])

        let parent = try srcRepo.createIssue(CreateIssueInput(
            projectKeyOrID: "EX",
            title: "親タスクエクスポート検証",
            bodyMarkdown: "添付とリレーション復元テスト",
            priority: .high,
            startDate: DateFormatting.parse("2026-12-02"),
            dueDate: DateFormatting.parse("2026-12-10"),
            cycleID: cycle.id,
            initiativeID: initiative.id,
            labels: ["export"]
        )).issue

        let child = try srcRepo.createIssue(CreateIssueInput(
            projectKeyOrID: "EX",
            title: "子タスク",
            parentIDOrKey: parent.id
        )).issue

        _ = try srcRepo.addChecklistItem(issueIDOrKey: parent.id, title: "確認項目")
        _ = try srcRepo.addIssueLink(sourceIDOrKey: parent.id, targetIDOrKey: child.id, kind: .blocks)
        _ = try srcRepo.setCustomFieldValue(issueIDOrKey: parent.id, customFieldID: field.id, valueText: "L")
        _ = try srcRepo.addComment(issueIDOrKey: parent.id, bodyMarkdown: "復元されるコメント")
        _ = try srcRepo.saveView(projectIDOrKey: "EX", name: "重要一覧", viewMode: .table, filter: IssueFilter(priority: .high))

        let payload = Data("attachment-binary-content".utf8)
        let importedAtt = try srcAtt.importData(payload)
        _ = try srcRepo.addAttachmentMetadata(
            issueIDOrKey: parent.id,
            sha256: importedAtt.sha256,
            originalName: "spec.txt",
            mimeType: "text/plain",
            byteSize: importedAtt.byteSize
        )

        let exportReport = try srcExporter.exportJSON(to: exportDir)
        #expect(exportReport.projectCount == 1)
        #expect(exportReport.issueCount == 2)
        #expect(exportReport.attachmentCount == 1)

        // Restore into brand new empty database
        let dstDB = try AppDatabase.open(layout: dstLayout)
        let dstRepo = GRDBWorkspaceRepository(database: dstDB)
        let dstAtt = AttachmentStore(layout: dstLayout)
        let dstExporter = WorkspaceExporter(database: dstDB, attachmentStore: dstAtt)

        let importReport = try dstExporter.importJSON(from: exportDir)
        #expect(importReport.projectCount == 1)
        #expect(importReport.issueCount == 2)
        #expect(importReport.attachmentCount == 1)

        let detail = try dstRepo.getIssueDetail(idOrKey: "EX-1")
        #expect(detail.issue.cycleID == cycle.id)
        #expect(detail.issue.initiativeID == initiative.id)
        #expect(detail.labels.map(\.name) == ["export"])
        #expect(detail.subtasks.count == 1)
        #expect(detail.checklistItems.count == 1)
        #expect(detail.links.count == 1)
        #expect(detail.attachments.count == 1)
        #expect(detail.customFieldValues.first?.valueText == "L")
        #expect(detail.activities.contains { $0.kind == .comment && $0.bodyMarkdown == "復元されるコメント" })
        #expect(try dstRepo.listSavedViews(projectIDOrKey: "EX").count == 1)

        // Attachment bytes restored
        let restoredURL = dstAtt.fileURL(forSHA256: importedAtt.sha256)
        #expect(try Data(contentsOf: restoredURL) == payload)

        // FTS5 rebuilt and searchable
        #expect(try dstRepo.listIssues(filter: IssueFilter(projectKeyOrID: "EX", query: "エクスポート")).count == 1)
    }

    @Test("importJSON rejects tampered attachment failing SHA-256 verification")
    func importRejectsTamperedAttachment() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-tamper-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let srcLayout = DataDirectoryLayout(rootURL: root.appendingPathComponent("src", isDirectory: true))
        let dstLayout = DataDirectoryLayout(rootURL: root.appendingPathComponent("dst", isDirectory: true))
        let exportDir = root.appendingPathComponent("export", isDirectory: true)

        let srcDB = try AppDatabase.open(layout: srcLayout)
        let srcRepo = GRDBWorkspaceRepository(database: srcDB)
        let srcAtt = AttachmentStore(layout: srcLayout)
        let exporter = WorkspaceExporter(database: srcDB, attachmentStore: srcAtt)

        _ = try srcRepo.createProject(CreateProjectInput(key: "TM", name: "Tamper"))
        let issue = try srcRepo.createIssue(CreateIssueInput(projectKeyOrID: "TM", title: "Has file")).issue
        let att = try srcAtt.importData(Data("original".utf8))
        _ = try srcRepo.addAttachmentMetadata(issueIDOrKey: issue.id, sha256: att.sha256, originalName: "a.txt", mimeType: "text/plain", byteSize: att.byteSize)

        _ = try exporter.exportJSON(to: exportDir)

        // Tamper exported attachment
        let prefix = String(att.sha256.prefix(2))
        let exportedFile = exportDir.appendingPathComponent("attachments/\(prefix)/\(att.sha256)")
        try Data("tampered!".utf8).write(to: exportedFile)

        let dstDB = try AppDatabase.open(layout: dstLayout)
        let dstExporter = WorkspaceExporter(database: dstDB, attachmentStore: AttachmentStore(layout: dstLayout))
        #expect(throws: DomainError.self) {
            _ = try dstExporter.importJSON(from: exportDir)
        }
    }

    @Test("exportMarkdown writes Frontmatter, checklist, comments, and relative attachment links")
    func markdownExport() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-md-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let layout = DataDirectoryLayout(rootURL: root.appendingPathComponent("data", isDirectory: true))
        let outDir = root.appendingPathComponent("md", isDirectory: true)

        let db = try AppDatabase.open(layout: layout)
        let repo = GRDBWorkspaceRepository(database: db)
        let attStore = AttachmentStore(layout: layout)
        let exporter = WorkspaceExporter(database: db, attachmentStore: attStore)

        _ = try repo.createProject(CreateProjectInput(key: "MD", name: "Markdown"))
        let issue = try repo.createIssue(CreateIssueInput(
            projectKeyOrID: "MD",
            title: "Hello World",
            bodyMarkdown: "Body text",
            labels: ["docs"]
        )).issue
        _ = try repo.addChecklistItem(issueIDOrKey: issue.id, title: "Done item")
        let att = try attStore.importData(Data("file-bytes".utf8))
        _ = try repo.addAttachmentMetadata(issueIDOrKey: issue.id, sha256: att.sha256, originalName: "notes.txt", mimeType: "text/plain", byteSize: att.byteSize)
        _ = try repo.addComment(issueIDOrKey: issue.id, bodyMarkdown: "Nice note")

        let report = try exporter.exportMarkdown(to: outDir, projectIDOrKey: "MD")
        #expect(report.issueCount == 1)
        #expect(report.attachmentCount == 1)

        let mdFiles = try FileManager.default.contentsOfDirectory(at: outDir.appendingPathComponent("MD"), includingPropertiesForKeys: nil)
        #expect(mdFiles.count == 1)
        let content = try String(contentsOf: mdFiles[0], encoding: .utf8)
        #expect(content.contains("---"))
        #expect(content.contains("key: \"MD-1\""))
        #expect(content.contains("- [ ] Done item"))
        #expect(content.contains("../attachments/\(att.sha256.prefix(8))-notes.txt"))
        #expect(content.contains("Nice note"))
    }
}
