import CoreDomain
import CryptoKit
import Foundation
import GRDB

private struct IssueLabelRow: Codable, Sendable {
    let issueID: String
    let labelID: String
}

private struct WorkspaceDump: Codable, Sendable {
    let projects: [Project]
    let columns: [ProjectColumn]
    let issueTypes: [IssueType]
    let cycles: [Cycle]
    let initiatives: [Initiative]
    let customFields: [CustomField]
    let issues: [Issue]
    let labels: [Label]
    let issueLabels: [IssueLabelRow]
    let checklistItems: [IssueChecklistItem]
    let links: [IssueLink]
    let attachments: [IssueAttachment]
    let activities: [IssueActivity]
    let customFieldValues: [IssueCustomFieldValue]
    let savedViews: [SavedView]
    let documents: [Document]
    let documentRevisions: [DocumentRevision]
    let documentIssueLinks: [DocumentIssueLink]
    let noteBoards: [NoteBoard]

    init(
        projects: [Project],
        columns: [ProjectColumn],
        issueTypes: [IssueType],
        cycles: [Cycle],
        initiatives: [Initiative],
        customFields: [CustomField],
        issues: [Issue],
        labels: [Label],
        issueLabels: [IssueLabelRow],
        checklistItems: [IssueChecklistItem],
        links: [IssueLink],
        attachments: [IssueAttachment],
        activities: [IssueActivity],
        customFieldValues: [IssueCustomFieldValue],
        savedViews: [SavedView],
        documents: [Document] = [],
        documentRevisions: [DocumentRevision] = [],
        documentIssueLinks: [DocumentIssueLink] = [],
        noteBoards: [NoteBoard] = []
    ) {
        self.projects = projects
        self.columns = columns
        self.issueTypes = issueTypes
        self.cycles = cycles
        self.initiatives = initiatives
        self.customFields = customFields
        self.issues = issues
        self.labels = labels
        self.issueLabels = issueLabels
        self.checklistItems = checklistItems
        self.links = links
        self.attachments = attachments
        self.activities = activities
        self.customFieldValues = customFieldValues
        self.savedViews = savedViews
        self.documents = documents
        self.documentRevisions = documentRevisions
        self.documentIssueLinks = documentIssueLinks
        self.noteBoards = noteBoards
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        projects = try c.decode([Project].self, forKey: .projects)
        columns = try c.decode([ProjectColumn].self, forKey: .columns)
        issueTypes = try c.decode([IssueType].self, forKey: .issueTypes)
        cycles = try c.decode([Cycle].self, forKey: .cycles)
        initiatives = try c.decode([Initiative].self, forKey: .initiatives)
        customFields = try c.decode([CustomField].self, forKey: .customFields)
        issues = try c.decode([Issue].self, forKey: .issues)
        labels = try c.decode([Label].self, forKey: .labels)
        issueLabels = try c.decode([IssueLabelRow].self, forKey: .issueLabels)
        checklistItems = try c.decode([IssueChecklistItem].self, forKey: .checklistItems)
        links = try c.decode([IssueLink].self, forKey: .links)
        attachments = try c.decode([IssueAttachment].self, forKey: .attachments)
        activities = try c.decode([IssueActivity].self, forKey: .activities)
        customFieldValues = try c.decode([IssueCustomFieldValue].self, forKey: .customFieldValues)
        savedViews = try c.decode([SavedView].self, forKey: .savedViews)
        documents = try c.decodeIfPresent([Document].self, forKey: .documents) ?? []
        documentRevisions = try c.decodeIfPresent([DocumentRevision].self, forKey: .documentRevisions) ?? []
        documentIssueLinks = try c.decodeIfPresent([DocumentIssueLink].self, forKey: .documentIssueLinks) ?? []
        noteBoards = try c.decodeIfPresent([NoteBoard].self, forKey: .noteBoards) ?? []
    }
}

public final class WorkspaceExporter: WorkspaceExporting, Sendable {
    private let database: AppDatabase
    private let attachmentStore: AttachmentStore
    private let notifier: (any DatabaseChangeNotifying)?

    public init(
        database: AppDatabase,
        attachmentStore: AttachmentStore,
        notifier: (any DatabaseChangeNotifying)? = nil
    ) {
        self.database = database
        self.attachmentStore = attachmentStore
        self.notifier = notifier
    }

    public func exportJSON(to directoryURL: URL) throws -> ExportReport {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let (schemaVersion, dump) = try readWorkspaceDump()

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]

        let dumpData = try encoder.encode(dump)
        let dumpURL = directoryURL.appendingPathComponent("workspace.json", isDirectory: false)
        try dumpData.write(to: dumpURL, options: [.atomic])

        var attachmentEntries: [ExportAttachmentEntry] = []
        let uniqueHashes = Set(dump.attachments.map { $0.sha256.lowercased() }).sorted()
        for hash in uniqueHashes {
            let sourceURL = attachmentStore.fileURL(forSHA256: hash)
            guard fm.fileExists(atPath: sourceURL.path) else {
                continue
            }
            let prefix = String(hash.prefix(2))
            let relativePath = "attachments/\(prefix)/\(hash)"
            let destinationURL = directoryURL.appendingPathComponent(relativePath, isDirectory: false)
            let parent = destinationURL.deletingLastPathComponent()
            if !fm.fileExists(atPath: parent.path) {
                try fm.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            }
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.copyItem(at: sourceURL, to: destinationURL)
            let attrs = try fm.attributesOfItem(atPath: destinationURL.path)
            let byteSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
            attachmentEntries.append(ExportAttachmentEntry(sha256: hash, byteSize: byteSize, relativePath: relativePath))
        }

        let manifest = ExportManifest(
            formatVersion: 1,
            schemaVersion: schemaVersion,
            exportedAt: Date(),
            counts: ExportCounts(
                projects: dump.projects.count,
                columns: dump.columns.count,
                issueTypes: dump.issueTypes.count,
                cycles: dump.cycles.count,
                initiatives: dump.initiatives.count,
                customFields: dump.customFields.count,
                issues: dump.issues.count,
                labels: dump.labels.count,
                checklistItems: dump.checklistItems.count,
                links: dump.links.count,
                attachments: dump.attachments.count,
                activities: dump.activities.count,
                savedViews: dump.savedViews.count
            ),
            attachments: attachmentEntries
        )

        let manifestURL = directoryURL.appendingPathComponent("manifest.json", isDirectory: false)
        try encoder.encode(manifest).write(to: manifestURL, options: [.atomic])

        return ExportReport(
            outputDirectory: directoryURL.path,
            projectCount: dump.projects.count,
            issueCount: dump.issues.count,
            attachmentCount: attachmentEntries.count,
            fileCount: 2 + attachmentEntries.count
        )
    }

    public func importJSON(from directoryURL: URL) throws -> ImportReport {
        let fm = FileManager.default
        let manifestURL = directoryURL.appendingPathComponent("manifest.json", isDirectory: false)
        let dumpURL = directoryURL.appendingPathComponent("workspace.json", isDirectory: false)

        guard fm.fileExists(atPath: manifestURL.path), fm.fileExists(atPath: dumpURL.path) else {
            throw DomainError.invalidInput("manifest.json または workspace.json が見つかりません。")
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let manifest = try decoder.decode(ExportManifest.self, from: Data(contentsOf: manifestURL))
        let dump = try decoder.decode(WorkspaceDump.self, from: Data(contentsOf: dumpURL))

        // Verify SHA-256 of every attachment before touching the database
        var importedAttachmentCount = 0
        for entry in manifest.attachments {
            let fileURL = directoryURL.appendingPathComponent(entry.relativePath, isDirectory: false)
            guard fm.fileExists(atPath: fileURL.path) else {
                throw DomainError.invalidInput("添付ファイルが欠損しています: \(entry.relativePath)")
            }
            let data = try Data(contentsOf: fileURL)
            let computed = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            guard computed.lowercased() == entry.sha256.lowercased() else {
                throw DomainError.invalidInput("添付ファイルの SHA-256 が一致しません（改ざんまたは破損）: \(entry.relativePath)")
            }
            _ = try attachmentStore.importData(data)
            importedAttachmentCount += 1
        }

        try database.dbWriter.write { db in
            for p in dump.projects {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO project (id, key, name, description, next_issue_number, is_archived, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        p.id, p.key, p.name, p.description, p.nextIssueNumber, p.isArchived,
                        DateFormatting.string(from: p.createdAt), DateFormatting.string(from: p.updatedAt)
                    ]
                )
            }

            for c in dump.columns {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO project_column (id, project_id, name, category, position, color_token)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [c.id, c.projectID, c.name, c.category.rawValue, c.position, c.colorToken]
                )
            }

            for t in dump.issueTypes {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO issue_type (id, project_id, name, icon_name, color_token, is_default)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [t.id, t.projectID, t.name, t.iconName, t.colorToken, t.isDefault]
                )
            }

            for cy in dump.cycles {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO cycle (id, project_id, name, description, start_date, end_date, status, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        cy.id, cy.projectID, cy.name, cy.description,
                        DateFormatting.string(from: cy.startDate),
                        DateFormatting.string(from: cy.endDate),
                        cy.status.rawValue,
                        DateFormatting.string(from: cy.createdAt),
                        DateFormatting.string(from: cy.updatedAt)
                    ]
                )
            }

            for initItem in dump.initiatives {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO initiative (id, name, description, status, target_date, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        initItem.id, initItem.name, initItem.description, initItem.status.rawValue,
                        initItem.targetDate.map(DateFormatting.string(from:)),
                        DateFormatting.string(from: initItem.createdAt),
                        DateFormatting.string(from: initItem.updatedAt)
                    ]
                )
            }

            for f in dump.customFields {
                let optionsData = (try? JSONEncoder().encode(f.options)) ?? Data("[]".utf8)
                let optionsJSON = String(decoding: optionsData, as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO custom_field (id, project_id, name, field_type, options_json, position)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [f.id, f.projectID, f.name, f.fieldType.rawValue, optionsJSON, f.position]
                )
            }

            for l in dump.labels {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO label (id, project_id, name, color_token) VALUES (?, ?, ?, ?)",
                    arguments: [l.id, l.projectID, l.name, l.colorToken]
                )
            }

            // Two-pass insert for self-referencing parent_id
            for i in dump.issues {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO issue (
                        id, project_id, number, column_id, issue_type_id, parent_id,
                        title, body_markdown, priority, start_date, due_date, cycle_id, initiative_id,
                        position, created_at, updated_at, archived_at
                    ) VALUES (?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        i.id, i.projectID, i.number, i.columnID, i.issueTypeID,
                        i.title, i.bodyMarkdown, i.priority.rawValue,
                        i.startDate.map(DateFormatting.string(from:)),
                        i.dueDate.map(DateFormatting.string(from:)),
                        i.cycleID, i.initiativeID, i.position,
                        DateFormatting.string(from: i.createdAt),
                        DateFormatting.string(from: i.updatedAt),
                        i.archivedAt.map(DateFormatting.string(from:))
                    ]
                )
            }
            for i in dump.issues {
                if let parentID = i.parentID {
                    try db.execute(
                        sql: "UPDATE issue SET parent_id = ? WHERE id = ?",
                        arguments: [parentID, i.id]
                    )
                }
            }

            for il in dump.issueLabels {
                try db.execute(
                    sql: "INSERT OR REPLACE INTO issue_label (issue_id, label_id) VALUES (?, ?)",
                    arguments: [il.issueID, il.labelID]
                )
            }

            for item in dump.checklistItems {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO issue_checklist_item (id, issue_id, title, is_done, position)
                    VALUES (?, ?, ?, ?, ?)
                    """,
                    arguments: [item.id, item.issueID, item.title, item.isDone, item.position]
                )
            }

            for link in dump.links {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO issue_link (id, source_issue_id, target_issue_id, kind)
                    VALUES (?, ?, ?, ?)
                    """,
                    arguments: [link.id, link.sourceIssueID, link.targetIssueID, link.kind.rawValue]
                )
            }

            for att in dump.attachments {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO issue_attachment (id, issue_id, sha256, original_name, mime_type, byte_size, created_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        att.id, att.issueID, att.sha256, att.originalName, att.mimeType, att.byteSize,
                        DateFormatting.string(from: att.createdAt)
                    ]
                )
            }

            for act in dump.activities {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO issue_activity (id, issue_id, kind, body_markdown, metadata_json, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        act.id, act.issueID, act.kind.rawValue, act.bodyMarkdown, act.metadataJSON,
                        DateFormatting.string(from: act.createdAt),
                        DateFormatting.string(from: act.updatedAt)
                    ]
                )
            }

            for cfv in dump.customFieldValues {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO issue_custom_field_value (issue_id, custom_field_id, value_text)
                    VALUES (?, ?, ?)
                    """,
                    arguments: [cfv.issueID, cfv.customFieldID, cfv.valueText]
                )
            }

            for sv in dump.savedViews {
                let filterJSON = String(decoding: (try? JSONEncoder().encode(sv.filter)) ?? Data("{}".utf8), as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO saved_view (id, project_id, name, view_mode, filter_json, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        sv.id, sv.projectID, sv.name, sv.viewMode.rawValue, filterJSON,
                        DateFormatting.string(from: sv.createdAt),
                        DateFormatting.string(from: sv.updatedAt)
                    ]
                )
            }

            // Two-pass insert for hierarchical documents
            for doc in dump.documents {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO document (id, project_id, parent_id, title, body_markdown, position, created_at, updated_at)
                    VALUES (?, ?, NULL, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        doc.id, doc.projectID, doc.title, doc.bodyMarkdown, doc.position,
                        DateFormatting.string(from: doc.createdAt),
                        DateFormatting.string(from: doc.updatedAt)
                    ]
                )
            }
            for doc in dump.documents {
                if let parentID = doc.parentID {
                    try db.execute(
                        sql: "UPDATE document SET parent_id = ? WHERE id = ?",
                        arguments: [parentID, doc.id]
                    )
                }
            }

            for rev in dump.documentRevisions {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO document_revision (id, document_id, revision_number, title, body_markdown, created_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        rev.id, rev.documentID, rev.revisionNumber, rev.title, rev.bodyMarkdown,
                        DateFormatting.string(from: rev.createdAt)
                    ]
                )
            }

            for dlink in dump.documentIssueLinks {
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO document_issue_link (document_id, issue_id)
                    VALUES (?, ?)
                    """,
                    arguments: [dlink.documentID, dlink.issueID]
                )
            }

            for board in dump.noteBoards {
                let nodesJSON = String(decoding: (try? JSONEncoder().encode(board.nodes)) ?? Data("[]".utf8), as: UTF8.self)
                try db.execute(
                    sql: """
                    INSERT OR REPLACE INTO note_board (id, project_id, title, nodes_json, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [
                        board.id, board.projectID, board.title, nodesJSON,
                        DateFormatting.string(from: board.createdAt),
                        DateFormatting.string(from: board.updatedAt)
                    ]
                )
            }

            try db.execute(sql: "INSERT INTO issue_fts(issue_fts) VALUES('rebuild')")
            try db.execute(sql: "INSERT INTO activity_fts(activity_fts) VALUES('rebuild')")
            try db.execute(sql: "INSERT INTO document_fts(document_fts) VALUES('rebuild')")
        }

        notifier?.notifyDatabaseDidChange()

        return ImportReport(
            projectCount: dump.projects.count,
            issueCount: dump.issues.count,
            attachmentCount: importedAttachmentCount
        )
    }

    public func exportMarkdown(to directoryURL: URL, projectIDOrKey: String?) throws -> ExportReport {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let (_, dump) = try readWorkspaceDump()

        let targetProjects: [Project]
        if let projectRef = projectIDOrKey?.trimmingCharacters(in: .whitespacesAndNewlines), !projectRef.isEmpty {
            targetProjects = dump.projects.filter { $0.id == projectRef || $0.key.lowercased() == projectRef.lowercased() }
            if targetProjects.isEmpty {
                throw DomainError.notFound("Project '\(projectRef)' が見つかりません。")
            }
        } else {
            targetProjects = dump.projects
        }

        let targetProjectIDs = Set(targetProjects.map(\.id))
        let columnsByID = Dictionary(uniqueKeysWithValues: dump.columns.map { ($0.id, $0) })
        let cyclesByID = Dictionary(uniqueKeysWithValues: dump.cycles.map { ($0.id, $0) })
        let initiativesByID = Dictionary(uniqueKeysWithValues: dump.initiatives.map { ($0.id, $0) })
        let labelsByID = Dictionary(uniqueKeysWithValues: dump.labels.map { ($0.id, $0) })
        let customFieldsByID = Dictionary(uniqueKeysWithValues: dump.customFields.map { ($0.id, $0) })

        let issueLabelsByIssue = Dictionary(grouping: dump.issueLabels, by: \.issueID)
        let checklistByIssue = Dictionary(grouping: dump.checklistItems, by: \.issueID)
        let attachmentsByIssue = Dictionary(grouping: dump.attachments, by: \.issueID)
        let activitiesByIssue = Dictionary(grouping: dump.activities, by: \.issueID)
        let customValuesByIssue = Dictionary(grouping: dump.customFieldValues, by: \.issueID)

        let attachmentsOutDir = directoryURL.appendingPathComponent("attachments", isDirectory: true)
        var copiedAttachmentNames = Set<String>()
        var fileCount = 0
        var exportedIssueCount = 0

        for project in targetProjects {
            let projectDir = directoryURL.appendingPathComponent(project.key, isDirectory: true)
            try fm.createDirectory(at: projectDir, withIntermediateDirectories: true)

            let projectIssues = dump.issues
                .filter { $0.projectID == project.id && targetProjectIDs.contains($0.projectID) }
                .sorted { $0.number < $1.number }

            for issue in projectIssues {
                var mdLines: [String] = ["---"]
                mdLines.append("key: \(yamlString(issue.key))")
                mdLines.append("title: \(yamlString(issue.title))")
                mdLines.append("status: \(yamlString(columnsByID[issue.columnID]?.name ?? issue.columnID))")
                mdLines.append("priority: \(yamlString(issue.priority.label))")
                if let start = issue.startDate {
                    mdLines.append("start_date: \(yamlString(DateFormatting.string(from: start)))")
                }
                if let due = issue.dueDate {
                    mdLines.append("due_date: \(yamlString(DateFormatting.string(from: due)))")
                }
                if let cycleID = issue.cycleID, let cycle = cyclesByID[cycleID] {
                    mdLines.append("cycle: \(yamlString(cycle.name))")
                }
                if let initID = issue.initiativeID, let initiative = initiativesByID[initID] {
                    mdLines.append("initiative: \(yamlString(initiative.name))")
                }
                let issueLabelNames = (issueLabelsByIssue[issue.id] ?? [])
                    .compactMap { labelsByID[$0.labelID]?.name }
                    .sorted()
                if !issueLabelNames.isEmpty {
                    mdLines.append("labels:")
                    for name in issueLabelNames {
                        mdLines.append("  - \(yamlString(name))")
                    }
                }
                let cfValues = (customValuesByIssue[issue.id] ?? []).compactMap { val -> (String, String)? in
                    guard let field = customFieldsByID[val.customFieldID] else { return nil }
                    return (field.name, val.valueText)
                }.sorted { $0.0 < $1.0 }
                if !cfValues.isEmpty {
                    mdLines.append("custom_fields:")
                    for (k, v) in cfValues {
                        mdLines.append("  \(yamlString(k)): \(yamlString(v))")
                    }
                }
                mdLines.append("created_at: \(yamlString(DateFormatting.string(from: issue.createdAt)))")
                mdLines.append("updated_at: \(yamlString(DateFormatting.string(from: issue.updatedAt)))")
                mdLines.append("---")
                mdLines.append("")
                mdLines.append("# \(issue.key) \(issue.title)")
                mdLines.append("")

                if !issue.bodyMarkdown.isEmpty {
                    mdLines.append(issue.bodyMarkdown)
                    mdLines.append("")
                }

                let checklist = (checklistByIssue[issue.id] ?? []).sorted { $0.position < $1.position }
                if !checklist.isEmpty {
                    mdLines.append("## Checklist")
                    for item in checklist {
                        mdLines.append("- [\(item.isDone ? "x" : " ")] \(item.title)")
                    }
                    mdLines.append("")
                }

                let attachments = (attachmentsByIssue[issue.id] ?? []).sorted { $0.createdAt < $1.createdAt }
                if !attachments.isEmpty {
                    mdLines.append("## Attachments")
                    if !fm.fileExists(atPath: attachmentsOutDir.path) {
                        try fm.createDirectory(at: attachmentsOutDir, withIntermediateDirectories: true)
                    }
                    for att in attachments {
                        let safeName = sanitizeFilename(att.originalName)
                        let exportedFilename = "\(att.sha256.prefix(8))-\(safeName)"
                        let source = attachmentStore.fileURL(forSHA256: att.sha256)
                        let dest = attachmentsOutDir.appendingPathComponent(exportedFilename, isDirectory: false)
                        if fm.fileExists(atPath: source.path), !fm.fileExists(atPath: dest.path) {
                            try fm.copyItem(at: source, to: dest)
                        }
                        copiedAttachmentNames.insert(exportedFilename)
                        mdLines.append("- [\(att.originalName)](../attachments/\(exportedFilename))")
                    }
                    mdLines.append("")
                }

                let comments = (activitiesByIssue[issue.id] ?? [])
                    .filter { $0.kind == .comment }
                    .sorted { $0.createdAt < $1.createdAt }
                if !comments.isEmpty {
                    mdLines.append("## Comments")
                    for comment in comments {
                        mdLines.append("### \(DateFormatting.string(from: comment.createdAt))")
                        mdLines.append(comment.bodyMarkdown)
                        mdLines.append("")
                    }
                }

                let slug = slugify(issue.title)
                let filename = slug.isEmpty ? "\(issue.key).md" : "\(issue.key)-\(slug).md"
                let mdURL = projectDir.appendingPathComponent(filename, isDirectory: false)
                try Data(mdLines.joined(separator: "\n").utf8).write(to: mdURL, options: [.atomic])
                fileCount += 1
                exportedIssueCount += 1
            }
        }

        return ExportReport(
            outputDirectory: directoryURL.path,
            projectCount: targetProjects.count,
            issueCount: exportedIssueCount,
            attachmentCount: copiedAttachmentNames.count,
            fileCount: fileCount + copiedAttachmentNames.count
        )
    }

    // MARK: - Helpers

    private func readWorkspaceDump() throws -> (String, WorkspaceDump) {
        let schemaVersion = (try? database.fetchStatus().schemaVersion) ?? "v3_knowledge_and_events"
        let dump = try database.dbWriter.read { db -> WorkspaceDump in
            let projects = try Row.fetchAll(db, sql: "SELECT * FROM project ORDER BY key ASC").map { row in
                Project(
                    id: row["id"], key: row["key"], name: row["name"], description: row["description"],
                    nextIssueNumber: row["next_issue_number"], isArchived: row["is_archived"],
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                    updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }
            let projectKeyByID = Dictionary(uniqueKeysWithValues: projects.map { ($0.id, $0.key) })

            let columns = try Row.fetchAll(db, sql: "SELECT * FROM project_column ORDER BY position ASC").map { row in
                let rawCat: String = row["category"]
                return ProjectColumn(
                    id: row["id"], projectID: row["project_id"], name: row["name"],
                    category: ColumnCategory(rawValue: rawCat) ?? .backlog,
                    position: row["position"], colorToken: row["color_token"]
                )
            }
            let issueTypes = try Row.fetchAll(db, sql: "SELECT * FROM issue_type").map { row in
                IssueType(
                    id: row["id"], projectID: row["project_id"], name: row["name"],
                    iconName: row["icon_name"], colorToken: row["color_token"], isDefault: row["is_default"]
                )
            }
            let cycles = try Row.fetchAll(db, sql: "SELECT * FROM cycle ORDER BY start_date ASC").map { row in
                let rawStatus: String = row["status"]
                return Cycle(
                    id: row["id"], projectID: row["project_id"], name: row["name"], description: row["description"],
                    startDate: DateFormatting.parse(row["start_date"]) ?? Date(timeIntervalSince1970: 0),
                    endDate: DateFormatting.parse(row["end_date"]) ?? Date(timeIntervalSince1970: 0),
                    status: CycleStatus(rawValue: rawStatus) ?? .planned,
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                    updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }
            let initiatives = try Row.fetchAll(db, sql: "SELECT * FROM initiative").map { row in
                let rawStatus: String = row["status"]
                let targetRaw: String? = row["target_date"]
                return Initiative(
                    id: row["id"], name: row["name"], description: row["description"],
                    status: InitiativeStatus(rawValue: rawStatus) ?? .planned,
                    targetDate: targetRaw.flatMap(DateFormatting.parse),
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                    updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }
            let customFields = try Row.fetchAll(db, sql: "SELECT * FROM custom_field ORDER BY position ASC").map { row in
                let rawType: String = row["field_type"]
                let optJSON: String = row["options_json"]
                let opts = (try? JSONDecoder().decode([String].self, from: Data(optJSON.utf8))) ?? []
                return CustomField(
                    id: row["id"], projectID: row["project_id"], name: row["name"],
                    fieldType: CustomFieldType(rawValue: rawType) ?? .text,
                    options: opts, position: row["position"]
                )
            }
            let issues = try Row.fetchAll(db, sql: "SELECT * FROM issue ORDER BY project_id ASC, number ASC").map { row in
                let projectID: String = row["project_id"]
                let rawPriority: Int = row["priority"]
                let startRaw: String? = row["start_date"]
                let dueRaw: String? = row["due_date"]
                let archivedRaw: String? = row["archived_at"]
                return Issue(
                    id: row["id"], projectID: projectID, projectKey: projectKeyByID[projectID] ?? "?",
                    number: row["number"], columnID: row["column_id"], issueTypeID: row["issue_type_id"],
                    parentID: row["parent_id"], title: row["title"], bodyMarkdown: row["body_markdown"],
                    priority: IssuePriority(rawValue: rawPriority) ?? .none,
                    startDate: startRaw.flatMap(DateFormatting.parse),
                    dueDate: dueRaw.flatMap(DateFormatting.parse),
                    cycleID: row["cycle_id"], initiativeID: row["initiative_id"],
                    position: row["position"],
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                    updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0),
                    archivedAt: archivedRaw.flatMap(DateFormatting.parse)
                )
            }
            let labels = try Row.fetchAll(db, sql: "SELECT * FROM label").map { row in
                Label(id: row["id"], projectID: row["project_id"], name: row["name"], colorToken: row["color_token"])
            }
            let issueLabels = try Row.fetchAll(db, sql: "SELECT * FROM issue_label").map { row in
                IssueLabelRow(issueID: row["issue_id"], labelID: row["label_id"])
            }
            let checklistItems = try Row.fetchAll(db, sql: "SELECT * FROM issue_checklist_item").map { row in
                IssueChecklistItem(id: row["id"], issueID: row["issue_id"], title: row["title"], isDone: row["is_done"], position: row["position"])
            }
            let links = try Row.fetchAll(db, sql: "SELECT * FROM issue_link").map { row in
                let rawKind: String = row["kind"]
                return IssueLink(id: row["id"], sourceIssueID: row["source_issue_id"], targetIssueID: row["target_issue_id"], kind: IssueLinkKind(rawValue: rawKind) ?? .relates)
            }
            let attachments = try Row.fetchAll(db, sql: "SELECT * FROM issue_attachment").map { row in
                IssueAttachment(
                    id: row["id"], issueID: row["issue_id"], sha256: row["sha256"],
                    originalName: row["original_name"], mimeType: row["mime_type"], byteSize: row["byte_size"],
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }
            let activities = try Row.fetchAll(db, sql: "SELECT * FROM issue_activity").map { row in
                let rawKind: String = row["kind"]
                return IssueActivity(
                    id: row["id"], issueID: row["issue_id"], kind: IssueActivityKind(rawValue: rawKind) ?? .updated,
                    bodyMarkdown: row["body_markdown"], metadataJSON: row["metadata_json"],
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                    updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }
            let customFieldValues = try Row.fetchAll(db, sql: "SELECT * FROM issue_custom_field_value").map { row in
                IssueCustomFieldValue(issueID: row["issue_id"], customFieldID: row["custom_field_id"], valueText: row["value_text"])
            }
            let savedViews = try Row.fetchAll(db, sql: "SELECT * FROM saved_view").map { row in
                let rawMode: String = row["view_mode"]
                let filterJSON: String = row["filter_json"]
                let filter = (try? JSONDecoder().decode(IssueFilter.self, from: Data(filterJSON.utf8))) ?? IssueFilter()
                return SavedView(
                    id: row["id"], projectID: row["project_id"], name: row["name"],
                    viewMode: WorkspaceViewMode(rawValue: rawMode) ?? .kanban,
                    filter: filter,
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                    updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }

            let documents = try Row.fetchAll(db, sql: "SELECT * FROM document ORDER BY position ASC").map { row in
                Document(
                    id: row["id"], projectID: row["project_id"], parentID: row["parent_id"],
                    title: row["title"], bodyMarkdown: row["body_markdown"], position: row["position"],
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                    updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }
            let documentRevisions = try Row.fetchAll(db, sql: "SELECT * FROM document_revision ORDER BY revision_number ASC").map { row in
                DocumentRevision(
                    id: row["id"], documentID: row["document_id"], revisionNumber: row["revision_number"],
                    title: row["title"], bodyMarkdown: row["body_markdown"],
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }
            let documentIssueLinks = try Row.fetchAll(db, sql: "SELECT * FROM document_issue_link").map { row in
                DocumentIssueLink(documentID: row["document_id"], issueID: row["issue_id"])
            }
            let noteBoards = try Row.fetchAll(db, sql: "SELECT * FROM note_board").map { row in
                let nodesJSON: String = row["nodes_json"]
                let nodes = (try? JSONDecoder().decode([NoteStickyNode].self, from: Data(nodesJSON.utf8))) ?? []
                return NoteBoard(
                    id: row["id"], projectID: row["project_id"], title: row["title"], nodes: nodes,
                    createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                    updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
                )
            }

            return WorkspaceDump(
                projects: projects,
                columns: columns,
                issueTypes: issueTypes,
                cycles: cycles,
                initiatives: initiatives,
                customFields: customFields,
                issues: issues,
                labels: labels,
                issueLabels: issueLabels,
                checklistItems: checklistItems,
                links: links,
                attachments: attachments,
                activities: activities,
                customFieldValues: customFieldValues,
                savedViews: savedViews,
                documents: documents,
                documentRevisions: documentRevisions,
                documentIssueLinks: documentIssueLinks,
                noteBoards: noteBoards
            )
        }
        return (schemaVersion, dump)
    }

    private func yamlString(_ raw: String) -> String {
        let escaped = raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }

    private func sanitizeFilename(_ name: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>| ")
        return name.unicodeScalars.map { forbidden.contains($0) ? "_" : String($0) }.joined()
    }

    private func slugify(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        var result = ""
        for scalar in trimmed.unicodeScalars {
            if allowed.contains(scalar) {
                result.append(Character(scalar))
            } else if result.last != "-" && !result.isEmpty {
                result.append("-")
            }
            if result.count >= 40 { break }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
}
