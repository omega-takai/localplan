import CoreDomain
import Foundation
import GRDB

public final class GRDBWorkspaceRepository: WorkspaceRepository, Sendable {
    private let database: AppDatabase
    private let notifier: (any DatabaseChangeNotifying)?

    public init(database: AppDatabase, notifier: (any DatabaseChangeNotifying)? = nil) {
        self.database = database
        self.notifier = notifier
    }

    // MARK: - Projects

    public func createProject(_ input: CreateProjectInput) throws -> Project {
        let key = try ProjectKeyValidator.normalize(input.key)
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            throw DomainError.invalidInput("プロジェクト名は必須です。")
        }

        let project = try database.dbWriter.write { db -> Project in
            let existing = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM project WHERE UPPER(key) = ?", arguments: [key]) ?? 0
            if existing > 0 {
                throw DomainError.conflict("Project Key '\(key)' は既に存在します。")
            }

            let now = Date()
            let nowText = DateFormatting.string(from: now)
            let projectID = UUID().uuidString.lowercased()

            try db.execute(
                sql: """
                INSERT INTO project (id, key, name, description, next_issue_number, is_archived, created_at, updated_at)
                VALUES (?, ?, ?, ?, 1, 0, ?, ?)
                """,
                arguments: [projectID, key, name, input.description, nowText, nowText]
            )

            let defaultColumns: [(String, ColumnCategory, Double, String)] = [
                ("Backlog", .backlog, 1024.0, "gray"),
                ("Todo", .todo, 2048.0, "blue"),
                ("In Progress", .inProgress, 3072.0, "orange"),
                ("Done", .done, 4096.0, "green"),
                ("Canceled", .canceled, 5120.0, "red")
            ]
            for (colName, category, pos, color) in defaultColumns {
                try db.execute(
                    sql: """
                    INSERT INTO project_column (id, project_id, name, category, position, color_token)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [UUID().uuidString.lowercased(), projectID, colName, category.rawValue, pos, color]
                )
            }

            let defaultTypes: [(String, String, String, Bool)] = [
                ("Task", "checkmark.circle", "blue", true),
                ("Bug", "ladybug", "red", false),
                ("Feature", "sparkles", "purple", false)
            ]
            for (typeName, icon, color, isDefault) in defaultTypes {
                try db.execute(
                    sql: """
                    INSERT INTO issue_type (id, project_id, name, icon_name, color_token, is_default)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    arguments: [UUID().uuidString.lowercased(), projectID, typeName, icon, color, isDefault]
                )
            }

            try Self.recordEvent(
                in: db,
                eventType: "project.created",
                entityType: "project",
                entityID: projectID,
                projectID: projectID,
                payload: ["key": key, "name": name],
                now: now
            )

            return Project(
                id: projectID,
                key: key,
                name: name,
                description: input.description,
                nextIssueNumber: 1,
                isArchived: false,
                createdAt: now,
                updatedAt: now
            )
        }

        notifier?.notifyDatabaseDidChange()
        return project
    }

    public func listProjects(includeArchived: Bool) throws -> [Project] {
        try database.dbWriter.read { db in
            let sql = includeArchived
                ? "SELECT * FROM project ORDER BY key ASC"
                : "SELECT * FROM project WHERE is_archived = 0 ORDER BY key ASC"
            let rows = try Row.fetchAll(db, sql: sql)
            return rows.map(Self.mapProject)
        }
    }

    public func getProject(idOrKey: String) throws -> Project {
        try database.dbWriter.read { db in
            try Self.resolveProject(idOrKey: idOrKey, in: db)
        }
    }

    public func updateProject(idOrKey: String, input: UpdateProjectInput) throws -> Project {
        let updated = try database.dbWriter.write { db -> Project in
            var project = try Self.resolveProject(idOrKey: idOrKey, in: db)
            if let name = input.name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw DomainError.invalidInput("プロジェクト名は空にできません。")
                }
                project.name = trimmed
            }
            if let description = input.description {
                project.description = description
            }
            if let isArchived = input.isArchived {
                project.isArchived = isArchived
            }
            let now = Date()
            project.updatedAt = now

            try db.execute(
                sql: "UPDATE project SET name = ?, description = ?, is_archived = ?, updated_at = ? WHERE id = ?",
                arguments: [project.name, project.description, project.isArchived, DateFormatting.string(from: now), project.id]
            )
            return project
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func archiveProject(idOrKey: String) throws -> Project {
        try updateProject(idOrKey: idOrKey, input: UpdateProjectInput(isArchived: true))
    }

    // MARK: - Columns & Issue Types

    public func listColumns(projectIDOrKey: String) throws -> [ProjectColumn] {
        try database.dbWriter.read { db in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM project_column WHERE project_id = ? ORDER BY position ASC",
                arguments: [project.id]
            )
            return rows.map(Self.mapColumn)
        }
    }

    public func createColumn(
        projectIDOrKey: String,
        name: String,
        category: ColumnCategory,
        colorToken: String
    ) throws -> ProjectColumn {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("列名は必須です。")
        }

        let col = try database.dbWriter.write { db -> ProjectColumn in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let lastPos = try Double.fetchOne(
                db,
                sql: "SELECT MAX(position) FROM project_column WHERE project_id = ?",
                arguments: [project.id]
            )
            let position = PositionOrdering.appendPosition(after: lastPos)
            let columnID = UUID().uuidString.lowercased()

            try db.execute(
                sql: """
                INSERT INTO project_column (id, project_id, name, category, position, color_token)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [columnID, project.id, trimmed, category.rawValue, position, colorToken]
            )

            return ProjectColumn(
                id: columnID,
                projectID: project.id,
                name: trimmed,
                category: category,
                position: position,
                colorToken: colorToken
            )
        }
        notifier?.notifyDatabaseDidChange()
        return col
    }

    public func updateColumn(
        id: String,
        name: String?,
        category: ColumnCategory?,
        position: Double?,
        colorToken: String?
    ) throws -> ProjectColumn {
        let updated = try database.dbWriter.write { db -> ProjectColumn in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM project_column WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("Column '\(id)' が見つかりません。")
            }
            var column = Self.mapColumn(row)
            if let name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw DomainError.invalidInput("列名は空にできません。")
                }
                column.name = trimmed
            }
            if let category { column.category = category }
            if let position { column.position = position }
            if let colorToken { column.colorToken = colorToken }

            try db.execute(
                sql: "UPDATE project_column SET name = ?, category = ?, position = ?, color_token = ? WHERE id = ?",
                arguments: [column.name, column.category.rawValue, column.position, column.colorToken, column.id]
            )
            return column
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func deleteColumn(id: String) throws {
        try database.dbWriter.write { db in
            let count = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM issue WHERE column_id = ?", arguments: [id]) ?? 0
            if count > 0 {
                throw DomainError.conflict("Issue が存在する列は削除できません。")
            }
            try db.execute(sql: "DELETE FROM project_column WHERE id = ?", arguments: [id])
            if db.changesCount == 0 {
                throw DomainError.notFound("Column '\(id)' が見つかりません。")
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    public func listIssueTypes(projectIDOrKey: String) throws -> [IssueType] {
        try database.dbWriter.read { db in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM issue_type WHERE project_id = ? ORDER BY is_default DESC, name ASC",
                arguments: [project.id]
            )
            return rows.map(Self.mapIssueType)
        }
    }

    // MARK: - Issues

    public func createIssue(_ input: CreateIssueInput) throws -> CreateIssueResult {
        let title = input.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            throw DomainError.invalidInput("Issue タイトルは必須です。")
        }

        let result = try database.dbWriter.write { db -> CreateIssueResult in
            let project = try Self.resolveProject(idOrKey: input.projectKeyOrID, in: db)

            if let rawKey = input.idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines), !rawKey.isEmpty {
                if let existingRow = try Row.fetchOne(
                    db,
                    sql: "SELECT project_id, issue_id FROM idempotency_key WHERE key = ?",
                    arguments: [rawKey]
                ) {
                    let existingProjectID: String = existingRow["project_id"]
                    if existingProjectID != project.id {
                        throw DomainError.idempotencyConflict("Idempotency-Key '\(rawKey)' は別プロジェクトで既に使用されています。")
                    }
                    let existingIssueID: String = existingRow["issue_id"]
                    let existingIssue = try Self.fetchIssue(id: existingIssueID, in: db)
                    return CreateIssueResult(issue: existingIssue, deduplicated: true)
                }
            }

            let column = try Self.resolveColumn(
                identifier: input.columnIdentifier,
                projectID: project.id,
                fallbackToDefault: true,
                in: db
            )

            let issueTypeID: String?
            if let explicitType = input.issueTypeID, !explicitType.isEmpty {
                let exists = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM issue_type WHERE id = ? AND project_id = ?",
                    arguments: [explicitType, project.id]
                ) ?? 0
                guard exists > 0 else {
                    throw DomainError.notFound("IssueType '\(explicitType)' が見つかりません。")
                }
                issueTypeID = explicitType
            } else {
                issueTypeID = try String.fetchOne(
                    db,
                    sql: "SELECT id FROM issue_type WHERE project_id = ? ORDER BY is_default DESC, name ASC LIMIT 1",
                    arguments: [project.id]
                )
            }

            let parentID: String?
            if let parentRef = input.parentIDOrKey?.trimmingCharacters(in: .whitespacesAndNewlines), !parentRef.isEmpty {
                let parent = try Self.resolveIssue(idOrKey: parentRef, in: db)
                parentID = parent.id
            } else {
                parentID = nil
            }

            let number = project.nextIssueNumber
            try db.execute(
                sql: "UPDATE project SET next_issue_number = ?, updated_at = ? WHERE id = ?",
                arguments: [number + 1, DateFormatting.string(from: Date()), project.id]
            )

            let lastPos = try Double.fetchOne(
                db,
                sql: "SELECT MAX(position) FROM issue WHERE project_id = ? AND column_id = ?",
                arguments: [project.id, column.id]
            )
            let position = PositionOrdering.appendPosition(after: lastPos)

            let now = Date()
            let nowText = DateFormatting.string(from: now)
            let startText = input.startDate.map(DateFormatting.string(from:))
            let dueText = input.dueDate.map(DateFormatting.string(from:))
            let issueID = UUID().uuidString.lowercased()

            try db.execute(
                sql: """
                INSERT INTO issue (
                    id, project_id, number, column_id, issue_type_id, parent_id,
                    title, body_markdown, priority, start_date, due_date, cycle_id, initiative_id,
                    position, created_at, updated_at, archived_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
                """,
                arguments: [
                    issueID, project.id, number, column.id, issueTypeID, parentID,
                    title, input.bodyMarkdown, input.priority.rawValue, startText, dueText,
                    input.cycleID, input.initiativeID, position, nowText, nowText
                ]
            )

            for rawLabel in input.labels {
                let labelName = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !labelName.isEmpty else { continue }
                let label = try Self.findOrCreateLabel(projectID: project.id, name: labelName, colorToken: "gray", in: db)
                try db.execute(
                    sql: "INSERT OR IGNORE INTO issue_label (issue_id, label_id) VALUES (?, ?)",
                    arguments: [issueID, label.id]
                )
            }

            if let rawKey = input.idempotencyKey?.trimmingCharacters(in: .whitespacesAndNewlines), !rawKey.isEmpty {
                try db.execute(
                    sql: "INSERT INTO idempotency_key (key, project_id, issue_id, created_at) VALUES (?, ?, ?, ?)",
                    arguments: [rawKey, project.id, issueID, nowText]
                )
            }

            try Self.insertActivity(
                issueID: issueID,
                kind: .created,
                bodyMarkdown: "Issue \(project.key)-\(number) を作成しました（列: \(column.name)）。",
                metadataJSON: Self.jsonString(["columnId": column.id, "columnName": column.name]),
                now: now,
                in: db
            )

            let created = Issue(
                id: issueID,
                projectID: project.id,
                projectKey: project.key,
                number: number,
                columnID: column.id,
                issueTypeID: issueTypeID,
                parentID: parentID,
                title: title,
                bodyMarkdown: input.bodyMarkdown,
                priority: input.priority,
                startDate: input.startDate,
                dueDate: input.dueDate,
                cycleID: input.cycleID,
                initiativeID: input.initiativeID,
                position: position,
                createdAt: now,
                updatedAt: now,
                archivedAt: nil
            )
            try Self.recordEvent(
                in: db,
                eventType: "issue.created",
                entityType: "issue",
                entityID: issueID,
                projectID: project.id,
                payload: ["key": "\(project.key)-\(number)", "title": title, "columnId": column.id],
                now: now
            )

            return CreateIssueResult(issue: created, deduplicated: false)
        }

        if !result.deduplicated {
            notifier?.notifyDatabaseDidChange()
        }
        return result
    }

    public func listIssues(filter: IssueFilter) throws -> [Issue] {
        try database.dbWriter.read { db in
            var clauses: [String] = []
            var arguments: [any DatabaseValueConvertible] = []

            var resolvedProjectID: String?
            if let projectRef = filter.projectKeyOrID?.trimmingCharacters(in: .whitespacesAndNewlines), !projectRef.isEmpty {
                let project = try Self.resolveProject(idOrKey: projectRef, in: db)
                resolvedProjectID = project.id
                clauses.append("i.project_id = ?")
                arguments.append(project.id)
            }

            if let colRef = filter.columnIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !colRef.isEmpty {
                if let projectID = resolvedProjectID {
                    let column = try Self.resolveColumn(
                        identifier: colRef,
                        projectID: projectID,
                        fallbackToDefault: false,
                        in: db
                    )
                    clauses.append("i.column_id = ?")
                    arguments.append(column.id)
                } else {
                    clauses.append("(c.id = ? OR LOWER(c.name) = LOWER(?) OR LOWER(c.category) = LOWER(?))")
                    arguments.append(contentsOf: [colRef, colRef, colRef])
                }
            }

            if let priority = filter.priority {
                clauses.append("i.priority = ?")
                arguments.append(priority.rawValue)
            }

            if let labelRef = filter.labelNameOrID?.trimmingCharacters(in: .whitespacesAndNewlines), !labelRef.isEmpty {
                clauses.append("""
                    EXISTS (
                        SELECT 1 FROM issue_label il
                        JOIN label l ON l.id = il.label_id
                        WHERE il.issue_id = i.id AND (l.id = ? OR LOWER(l.name) = LOWER(?))
                    )
                """)
                arguments.append(contentsOf: [labelRef, labelRef])
            }

            if let cycleID = filter.cycleID?.trimmingCharacters(in: .whitespacesAndNewlines), !cycleID.isEmpty {
                clauses.append("i.cycle_id = ?")
                arguments.append(cycleID)
            }

            if let initiativeID = filter.initiativeID?.trimmingCharacters(in: .whitespacesAndNewlines), !initiativeID.isEmpty {
                clauses.append("i.initiative_id = ?")
                arguments.append(initiativeID)
            }

            if let query = filter.query?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty {
                if query.count >= 3 {
                    let ftsQuery = Self.fts5Phrase(query)
                    clauses.append("""
                        (
                            i.rowid IN (SELECT rowid FROM issue_fts WHERE issue_fts MATCH ?)
                            OR EXISTS (
                                SELECT 1 FROM issue_activity a
                                WHERE a.issue_id = i.id
                                  AND a.rowid IN (SELECT rowid FROM activity_fts WHERE activity_fts MATCH ?)
                            )
                        )
                    """)
                    arguments.append(contentsOf: [ftsQuery, ftsQuery])
                } else {
                    let pattern = "%\(query)%"
                    clauses.append("""
                        (
                            i.title LIKE ?
                            OR i.body_markdown LIKE ?
                            OR EXISTS (
                                SELECT 1 FROM issue_activity a
                                WHERE a.issue_id = i.id AND a.kind = 'comment' AND a.body_markdown LIKE ?
                            )
                        )
                    """)
                    arguments.append(contentsOf: [pattern, pattern, pattern])
                }
            }

            if !filter.includeArchived {
                clauses.append("i.archived_at IS NULL")
            }

            var sql = """
                SELECT i.*, p.key AS project_key
                FROM issue i
                JOIN project p ON p.id = i.project_id
                JOIN project_column c ON c.id = i.column_id
            """
            if !clauses.isEmpty {
                sql += " WHERE " + clauses.joined(separator: " AND ")
            }
            sql += " ORDER BY i.project_id ASC, c.position ASC, i.position ASC, i.number ASC"

            if let limit = filter.limit {
                sql += " LIMIT ?"
                arguments.append(max(0, limit))
                if let offset = filter.offset {
                    sql += " OFFSET ?"
                    arguments.append(max(0, offset))
                }
            }

            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(arguments))
            return rows.map(Self.mapIssue)
        }
    }

    public func getIssueDetail(idOrKey: String) throws -> IssueDetail {
        try database.dbWriter.read { db in
            let issue = try Self.resolveIssue(idOrKey: idOrKey, in: db)

            let labelRows = try Row.fetchAll(
                db,
                sql: """
                SELECT l.* FROM label l
                JOIN issue_label il ON il.label_id = l.id
                WHERE il.issue_id = ?
                ORDER BY l.name ASC
                """,
                arguments: [issue.id]
            )
            let checklistRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM issue_checklist_item WHERE issue_id = ? ORDER BY position ASC",
                arguments: [issue.id]
            )
            let linkRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM issue_link WHERE source_issue_id = ? OR target_issue_id = ?",
                arguments: [issue.id, issue.id]
            )
            let attachmentRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM issue_attachment WHERE issue_id = ? ORDER BY created_at ASC",
                arguments: [issue.id]
            )
            let activityRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM issue_activity WHERE issue_id = ? ORDER BY created_at ASC",
                arguments: [issue.id]
            )
            let subtaskRows = try Row.fetchAll(
                db,
                sql: """
                SELECT i.*, p.key AS project_key
                FROM issue i
                JOIN project p ON p.id = i.project_id
                WHERE i.parent_id = ?
                ORDER BY i.position ASC, i.number ASC
                """,
                arguments: [issue.id]
            )

            let customFieldValueRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM issue_custom_field_value WHERE issue_id = ?",
                arguments: [issue.id]
            )

            return IssueDetail(
                issue: issue,
                labels: labelRows.map(Self.mapLabel),
                checklistItems: checklistRows.map(Self.mapChecklistItem),
                links: linkRows.map(Self.mapLink),
                attachments: attachmentRows.map(Self.mapAttachment),
                activities: activityRows.map(Self.mapActivity),
                subtasks: subtaskRows.map(Self.mapIssue),
                customFieldValues: customFieldValueRows.map(Self.mapCustomFieldValue)
            )
        }
    }

    public func updateIssue(idOrKey: String, input: UpdateIssueInput) throws -> Issue {
        let updated = try database.dbWriter.write { db -> Issue in
            var issue = try Self.resolveIssue(idOrKey: idOrKey, in: db)
            let oldColumnID = issue.columnID
            var newColumnName: String?

            if let title = input.title {
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw DomainError.invalidInput("Issue タイトルは空にできません。")
                }
                issue.title = trimmed
            }
            if let body = input.bodyMarkdown {
                issue.bodyMarkdown = body
            }
            if let colRef = input.columnIdentifier, !colRef.isEmpty {
                let column = try Self.resolveColumn(
                    identifier: colRef,
                    projectID: issue.projectID,
                    fallbackToDefault: false,
                    in: db
                )
                issue.columnID = column.id
                newColumnName = column.name
            }
            if input.clearIssueType {
                issue.issueTypeID = nil
            } else if let issueTypeID = input.issueTypeID {
                issue.issueTypeID = issueTypeID
            }
            if input.clearParent {
                issue.parentID = nil
            } else if let parentRef = input.parentIDOrKey, !parentRef.isEmpty {
                let parent = try Self.resolveIssue(idOrKey: parentRef, in: db)
                guard parent.id != issue.id else {
                    throw DomainError.invalidInput("Issue 自身を親に設定できません。")
                }
                issue.parentID = parent.id
            }
            if let priority = input.priority {
                issue.priority = priority
            }
            if input.clearStartDate {
                issue.startDate = nil
            } else if let startDate = input.startDate {
                issue.startDate = startDate
            }
            if input.clearDueDate {
                issue.dueDate = nil
            } else if let dueDate = input.dueDate {
                issue.dueDate = dueDate
            }
            if input.clearCycle {
                issue.cycleID = nil
            } else if let cycleID = input.cycleID {
                issue.cycleID = cycleID
            }
            if input.clearInitiative {
                issue.initiativeID = nil
            } else if let initiativeID = input.initiativeID {
                issue.initiativeID = initiativeID
            }
            if let position = input.position {
                issue.position = position
            }
            if let isArchived = input.isArchived {
                issue.archivedAt = isArchived ? (issue.archivedAt ?? Date()) : nil
            }

            let now = Date()
            issue.updatedAt = now

            try db.execute(
                sql: """
                UPDATE issue
                SET column_id = ?, issue_type_id = ?, parent_id = ?, title = ?, body_markdown = ?,
                    priority = ?, start_date = ?, due_date = ?, cycle_id = ?, initiative_id = ?,
                    position = ?, updated_at = ?, archived_at = ?
                WHERE id = ?
                """,
                arguments: [
                    issue.columnID,
                    issue.issueTypeID,
                    issue.parentID,
                    issue.title,
                    issue.bodyMarkdown,
                    issue.priority.rawValue,
                    issue.startDate.map(DateFormatting.string(from:)),
                    issue.dueDate.map(DateFormatting.string(from:)),
                    issue.cycleID,
                    issue.initiativeID,
                    issue.position,
                    DateFormatting.string(from: now),
                    issue.archivedAt.map(DateFormatting.string(from:)),
                    issue.id
                ]
            )

            if oldColumnID != issue.columnID {
                let oldName = try String.fetchOne(db, sql: "SELECT name FROM project_column WHERE id = ?", arguments: [oldColumnID]) ?? oldColumnID
                let targetName = newColumnName ?? issue.columnID
                try Self.insertActivity(
                    issueID: issue.id,
                    kind: .statusChanged,
                    bodyMarkdown: "ステータスを '\(oldName)' から '\(targetName)' へ変更しました。",
                    metadataJSON: Self.jsonString([
                        "fromColumnId": oldColumnID,
                        "fromColumnName": oldName,
                        "toColumnId": issue.columnID,
                        "toColumnName": targetName
                    ]),
                    now: now,
                    in: db
                )
                try Self.recordEvent(
                    in: db,
                    eventType: "issue.moved",
                    entityType: "issue",
                    entityID: issue.id,
                    projectID: issue.projectID,
                    payload: ["key": issue.key, "fromColumnId": oldColumnID, "toColumnId": issue.columnID],
                    now: now
                )
            } else {
                try Self.recordEvent(
                    in: db,
                    eventType: "issue.updated",
                    entityType: "issue",
                    entityID: issue.id,
                    projectID: issue.projectID,
                    payload: ["key": issue.key, "title": issue.title],
                    now: now
                )
            }

            return issue
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func moveIssue(idOrKey: String, toColumn: String, position: Double?) throws -> Issue {
        let targetPosition: Double?
        if let position {
            targetPosition = position
        } else {
            targetPosition = try database.dbWriter.read { db in
                let issue = try Self.resolveIssue(idOrKey: idOrKey, in: db)
                let col = try Self.resolveColumn(
                    identifier: toColumn,
                    projectID: issue.projectID,
                    fallbackToDefault: false,
                    in: db
                )
                let lastPos = try Double.fetchOne(
                    db,
                    sql: "SELECT MAX(position) FROM issue WHERE project_id = ? AND column_id = ?",
                    arguments: [issue.projectID, col.id]
                )
                return PositionOrdering.appendPosition(after: lastPos)
            }
        }
        return try updateIssue(
            idOrKey: idOrKey,
            input: UpdateIssueInput(columnIdentifier: toColumn, position: targetPosition)
        )
    }

    public func deleteIssue(idOrKey: String) throws {
        try database.dbWriter.write { db in
            let issue = try Self.resolveIssue(idOrKey: idOrKey, in: db)
            try db.execute(sql: "DELETE FROM issue WHERE id = ?", arguments: [issue.id])
            try Self.recordEvent(
                in: db,
                eventType: "issue.deleted",
                entityType: "issue",
                entityID: issue.id,
                projectID: issue.projectID,
                payload: ["key": issue.key],
                now: Date()
            )
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Labels

    public func listLabels(projectIDOrKey: String) throws -> [Label] {
        try database.dbWriter.read { db in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM label WHERE project_id = ? ORDER BY name ASC",
                arguments: [project.id]
            )
            return rows.map(Self.mapLabel)
        }
    }

    public func createLabel(projectIDOrKey: String, name: String, colorToken: String) throws -> Label {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("ラベル名は必須です。")
        }
        let label = try database.dbWriter.write { db -> Label in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let existing = try Row.fetchOne(
                db,
                sql: "SELECT * FROM label WHERE project_id = ? AND LOWER(name) = LOWER(?)",
                arguments: [project.id, trimmed]
            )
            if existing != nil {
                throw DomainError.conflict("ラベル '\(trimmed)' は既に存在します。")
            }
            let id = UUID().uuidString.lowercased()
            try db.execute(
                sql: "INSERT INTO label (id, project_id, name, color_token) VALUES (?, ?, ?, ?)",
                arguments: [id, project.id, trimmed, colorToken]
            )
            return Label(id: id, projectID: project.id, name: trimmed, colorToken: colorToken)
        }
        notifier?.notifyDatabaseDidChange()
        return label
    }

    public func attachLabel(issueIDOrKey: String, labelNameOrID: String) throws -> Label {
        let label = try database.dbWriter.write { db -> Label in
            let issue = try Self.resolveIssue(idOrKey: issueIDOrKey, in: db)
            let target: Label
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM label WHERE project_id = ? AND (id = ? OR LOWER(name) = LOWER(?))",
                arguments: [issue.projectID, labelNameOrID, labelNameOrID]
            ) {
                target = Self.mapLabel(row)
            } else {
                target = try Self.findOrCreateLabel(
                    projectID: issue.projectID,
                    name: labelNameOrID,
                    colorToken: "gray",
                    in: db
                )
            }
            try db.execute(
                sql: "INSERT OR IGNORE INTO issue_label (issue_id, label_id) VALUES (?, ?)",
                arguments: [issue.id, target.id]
            )
            return target
        }
        notifier?.notifyDatabaseDidChange()
        return label
    }

    public func detachLabel(issueIDOrKey: String, labelNameOrID: String) throws {
        try database.dbWriter.write { db in
            let issue = try Self.resolveIssue(idOrKey: issueIDOrKey, in: db)
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT id FROM label WHERE project_id = ? AND (id = ? OR LOWER(name) = LOWER(?))",
                arguments: [issue.projectID, labelNameOrID, labelNameOrID]
            ) {
                let labelID: String = row["id"]
                try db.execute(
                    sql: "DELETE FROM issue_label WHERE issue_id = ? AND label_id = ?",
                    arguments: [issue.id, labelID]
                )
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Checklists

    public func addChecklistItem(issueIDOrKey: String, title: String) throws -> IssueChecklistItem {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("チェックリスト項目のタイトルは必須です。")
        }
        let item = try database.dbWriter.write { db -> IssueChecklistItem in
            let issue = try Self.resolveIssue(idOrKey: issueIDOrKey, in: db)
            let lastPos = try Double.fetchOne(
                db,
                sql: "SELECT MAX(position) FROM issue_checklist_item WHERE issue_id = ?",
                arguments: [issue.id]
            )
            let position = PositionOrdering.appendPosition(after: lastPos)
            let id = UUID().uuidString.lowercased()
            try db.execute(
                sql: "INSERT INTO issue_checklist_item (id, issue_id, title, is_done, position) VALUES (?, ?, ?, 0, ?)",
                arguments: [id, issue.id, trimmed, position]
            )
            return IssueChecklistItem(id: id, issueID: issue.id, title: trimmed, isDone: false, position: position)
        }
        notifier?.notifyDatabaseDidChange()
        return item
    }

    public func updateChecklistItem(id: String, title: String?, isDone: Bool?, position: Double?) throws -> IssueChecklistItem {
        let updated = try database.dbWriter.write { db -> IssueChecklistItem in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM issue_checklist_item WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("Checklist item '\(id)' が見つかりません。")
            }
            var item = Self.mapChecklistItem(row)
            if let title {
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw DomainError.invalidInput("チェックリスト項目のタイトルは空にできません。")
                }
                item.title = trimmed
            }
            if let isDone { item.isDone = isDone }
            if let position { item.position = position }

            try db.execute(
                sql: "UPDATE issue_checklist_item SET title = ?, is_done = ?, position = ? WHERE id = ?",
                arguments: [item.title, item.isDone, item.position, item.id]
            )
            return item
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func deleteChecklistItem(id: String) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM issue_checklist_item WHERE id = ?", arguments: [id])
            if db.changesCount == 0 {
                throw DomainError.notFound("Checklist item '\(id)' が見つかりません。")
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Links

    public func addIssueLink(sourceIDOrKey: String, targetIDOrKey: String, kind: IssueLinkKind) throws -> IssueLink {
        let link = try database.dbWriter.write { db -> IssueLink in
            let source = try Self.resolveIssue(idOrKey: sourceIDOrKey, in: db)
            let target = try Self.resolveIssue(idOrKey: targetIDOrKey, in: db)
            guard source.id != target.id else {
                throw DomainError.selfLinkNotAllowed
            }
            let exists = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM issue_link WHERE source_issue_id = ? AND target_issue_id = ? AND kind = ?",
                arguments: [source.id, target.id, kind.rawValue]
            ) ?? 0
            if exists > 0 {
                throw DomainError.conflict("同一のリンクが既に存在します。")
            }

            let id = UUID().uuidString.lowercased()
            try db.execute(
                sql: "INSERT INTO issue_link (id, source_issue_id, target_issue_id, kind) VALUES (?, ?, ?, ?)",
                arguments: [id, source.id, target.id, kind.rawValue]
            )
            return IssueLink(id: id, sourceIssueID: source.id, targetIssueID: target.id, kind: kind)
        }
        notifier?.notifyDatabaseDidChange()
        return link
    }

    public func deleteIssueLink(id: String) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM issue_link WHERE id = ?", arguments: [id])
            if db.changesCount == 0 {
                throw DomainError.notFound("IssueLink '\(id)' が見つかりません。")
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Attachments (metadata)

    public func addAttachmentMetadata(
        issueIDOrKey: String,
        sha256: String,
        originalName: String,
        mimeType: String,
        byteSize: Int64
    ) throws -> IssueAttachment {
        let attachment = try database.dbWriter.write { db -> IssueAttachment in
            let issue = try Self.resolveIssue(idOrKey: issueIDOrKey, in: db)
            let id = UUID().uuidString.lowercased()
            let now = Date()
            let normalizedHash = sha256.lowercased()
            try db.execute(
                sql: """
                INSERT INTO issue_attachment (id, issue_id, sha256, original_name, mime_type, byte_size, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [id, issue.id, normalizedHash, originalName, mimeType, byteSize, DateFormatting.string(from: now)]
            )
            return IssueAttachment(
                id: id,
                issueID: issue.id,
                sha256: normalizedHash,
                originalName: originalName,
                mimeType: mimeType,
                byteSize: byteSize,
                createdAt: now
            )
        }
        notifier?.notifyDatabaseDidChange()
        return attachment
    }

    public func deleteAttachmentMetadata(id: String) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM issue_attachment WHERE id = ?", arguments: [id])
            if db.changesCount == 0 {
                throw DomainError.notFound("Attachment '\(id)' が見つかりません。")
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    public func allReferencedAttachmentSHA256s() throws -> Set<String> {
        try database.dbWriter.read { db in
            let hashes = try String.fetchAll(db, sql: "SELECT DISTINCT sha256 FROM issue_attachment")
            return Set(hashes.map { $0.lowercased() })
        }
    }

    // MARK: - Activities / Comments

    public func addComment(issueIDOrKey: String, bodyMarkdown: String) throws -> IssueActivity {
        let trimmed = bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("コメント本文は必須です。")
        }
        let activity = try database.dbWriter.write { db -> IssueActivity in
            let issue = try Self.resolveIssue(idOrKey: issueIDOrKey, in: db)
            let now = Date()
            let createdActivity = try Self.insertActivity(
                issueID: issue.id,
                kind: .comment,
                bodyMarkdown: trimmed,
                metadataJSON: nil,
                now: now,
                in: db
            )
            try Self.recordEvent(
                in: db,
                eventType: "comment.created",
                entityType: "comment",
                entityID: createdActivity.id,
                projectID: issue.projectID,
                payload: ["issueId": issue.id, "issueKey": issue.key],
                now: now
            )
            return createdActivity
        }
        notifier?.notifyDatabaseDidChange()
        return activity
    }

    public func updateComment(id: String, bodyMarkdown: String) throws -> IssueActivity {
        let trimmed = bodyMarkdown.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("コメント本文は空にできません。")
        }
        let updated = try database.dbWriter.write { db -> IssueActivity in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM issue_activity WHERE id = ? AND kind = ?",
                arguments: [id, IssueActivityKind.comment.rawValue]
            ) else {
                throw DomainError.notFound("Comment '\(id)' が見つかりません。")
            }
            var activity = Self.mapActivity(row)
            let now = Date()
            activity.bodyMarkdown = trimmed
            activity.updatedAt = now
            try db.execute(
                sql: "UPDATE issue_activity SET body_markdown = ?, updated_at = ? WHERE id = ?",
                arguments: [trimmed, DateFormatting.string(from: now), id]
            )
            return activity
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func deleteComment(id: String) throws {
        try database.dbWriter.write { db in
            try db.execute(
                sql: "DELETE FROM issue_activity WHERE id = ? AND kind = ?",
                arguments: [id, IssueActivityKind.comment.rawValue]
            )
            if db.changesCount == 0 {
                throw DomainError.notFound("Comment '\(id)' が見つかりません。")
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Cycles

    public func listCycles(projectIDOrKey: String) throws -> [Cycle] {
        try database.dbWriter.read { db in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM cycle WHERE project_id = ? ORDER BY start_date DESC, created_at DESC",
                arguments: [project.id]
            )
            return rows.map(Self.mapCycle)
        }
    }

    public func createCycle(
        projectIDOrKey: String,
        name: String,
        description: String,
        startDate: Date,
        endDate: Date,
        status: CycleStatus
    ) throws -> Cycle {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("Cycle 名は必須です。")
        }
        guard endDate >= startDate else {
            throw DomainError.invalidInput("Cycle の終了日は開始日以降を指定してください。")
        }
        let cycle = try database.dbWriter.write { db -> Cycle in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let now = Date()
            let nowText = DateFormatting.string(from: now)
            let id = UUID().uuidString.lowercased()
            try db.execute(
                sql: """
                INSERT INTO cycle (id, project_id, name, description, start_date, end_date, status, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    id, project.id, trimmed, description,
                    DateFormatting.string(from: startDate),
                    DateFormatting.string(from: endDate),
                    status.rawValue, nowText, nowText
                ]
            )
            try Self.recordEvent(
                in: db,
                eventType: "cycle.created",
                entityType: "cycle",
                entityID: id,
                projectID: project.id,
                payload: ["name": trimmed, "status": status.rawValue],
                now: now
            )
            return Cycle(
                id: id,
                projectID: project.id,
                name: trimmed,
                description: description,
                startDate: startDate,
                endDate: endDate,
                status: status,
                createdAt: now,
                updatedAt: now
            )
        }
        notifier?.notifyDatabaseDidChange()
        return cycle
    }

    public func updateCycle(
        id: String,
        name: String?,
        description: String?,
        startDate: Date?,
        endDate: Date?,
        status: CycleStatus?
    ) throws -> Cycle {
        let updated = try database.dbWriter.write { db -> Cycle in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM cycle WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("Cycle '\(id)' が見つかりません。")
            }
            var cycle = Self.mapCycle(row)
            if let name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw DomainError.invalidInput("Cycle 名は空にできません。")
                }
                cycle.name = trimmed
            }
            if let description { cycle.description = description }
            if let startDate { cycle.startDate = startDate }
            if let endDate { cycle.endDate = endDate }
            guard cycle.endDate >= cycle.startDate else {
                throw DomainError.invalidInput("Cycle の終了日は開始日以降を指定してください。")
            }
            if let status { cycle.status = status }
            let now = Date()
            cycle.updatedAt = now
            try db.execute(
                sql: """
                UPDATE cycle
                SET name = ?, description = ?, start_date = ?, end_date = ?, status = ?, updated_at = ?
                WHERE id = ?
                """,
                arguments: [
                    cycle.name, cycle.description,
                    DateFormatting.string(from: cycle.startDate),
                    DateFormatting.string(from: cycle.endDate),
                    cycle.status.rawValue,
                    DateFormatting.string(from: now),
                    cycle.id
                ]
            )
            return cycle
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func rolloverCycle(fromCycleID: String, toCycleID: String) throws -> CycleRolloverResult {
        guard fromCycleID != toCycleID else {
            throw DomainError.invalidInput("繰越元と繰越先に同じ Cycle は指定できません。")
        }
        let result = try database.dbWriter.write { db -> CycleRolloverResult in
            guard let fromRow = try Row.fetchOne(db, sql: "SELECT * FROM cycle WHERE id = ?", arguments: [fromCycleID]) else {
                throw DomainError.notFound("繰越元 Cycle '\(fromCycleID)' が見つかりません。")
            }
            guard let toRow = try Row.fetchOne(db, sql: "SELECT * FROM cycle WHERE id = ?", arguments: [toCycleID]) else {
                throw DomainError.notFound("繰越先 Cycle '\(toCycleID)' が見つかりません。")
            }
            let fromCycle = Self.mapCycle(fromRow)
            let toCycle = Self.mapCycle(toRow)
            guard fromCycle.projectID == toCycle.projectID else {
                throw DomainError.invalidInput("異なるプロジェクトの Cycle 間では繰越できません。")
            }

            let nowText = DateFormatting.string(from: Date())
            try db.execute(
                sql: """
                UPDATE issue
                SET cycle_id = ?, updated_at = ?
                WHERE cycle_id = ?
                  AND archived_at IS NULL
                  AND column_id IN (
                      SELECT id FROM project_column
                      WHERE project_id = ? AND category NOT IN ('done', 'canceled')
                  )
                """,
                arguments: [toCycleID, nowText, fromCycleID, fromCycle.projectID]
            )
            let movedCount = db.changesCount

            try db.execute(
                sql: "UPDATE cycle SET status = ?, updated_at = ? WHERE id = ?",
                arguments: [CycleStatus.completed.rawValue, nowText, fromCycleID]
            )
            try Self.recordEvent(
                in: db,
                eventType: "cycle.rollover",
                entityType: "cycle",
                entityID: fromCycleID,
                projectID: fromCycle.projectID,
                payload: ["fromCycleId": fromCycleID, "toCycleId": toCycleID, "movedIssueCount": "\(movedCount)"],
                now: Date()
            )
            return CycleRolloverResult(
                fromCycleID: fromCycleID,
                toCycleID: toCycleID,
                movedIssueCount: movedCount
            )
        }
        notifier?.notifyDatabaseDidChange()
        return result
    }

    // MARK: - Initiatives

    public func listInitiatives() throws -> [Initiative] {
        try database.dbWriter.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM initiative ORDER BY created_at DESC")
            return rows.map(Self.mapInitiative)
        }
    }

    public func createInitiative(
        name: String,
        description: String,
        status: InitiativeStatus,
        targetDate: Date?
    ) throws -> Initiative {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("Initiative 名は必須です。")
        }
        let initiative = try database.dbWriter.write { db -> Initiative in
            let now = Date()
            let nowText = DateFormatting.string(from: now)
            let id = UUID().uuidString.lowercased()
            try db.execute(
                sql: """
                INSERT INTO initiative (id, name, description, status, target_date, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [
                    id, trimmed, description, status.rawValue,
                    targetDate.map(DateFormatting.string(from:)),
                    nowText, nowText
                ]
            )
            return Initiative(
                id: id,
                name: trimmed,
                description: description,
                status: status,
                targetDate: targetDate,
                createdAt: now,
                updatedAt: now
            )
        }
        notifier?.notifyDatabaseDidChange()
        return initiative
    }

    public func updateInitiative(
        id: String,
        name: String?,
        description: String?,
        status: InitiativeStatus?,
        targetDate: Date?,
        clearTargetDate: Bool
    ) throws -> Initiative {
        let updated = try database.dbWriter.write { db -> Initiative in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM initiative WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("Initiative '\(id)' が見つかりません。")
            }
            var item = Self.mapInitiative(row)
            if let name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw DomainError.invalidInput("Initiative 名は空にできません。")
                }
                item.name = trimmed
            }
            if let description { item.description = description }
            if let status { item.status = status }
            if clearTargetDate {
                item.targetDate = nil
            } else if let targetDate {
                item.targetDate = targetDate
            }
            let now = Date()
            item.updatedAt = now
            try db.execute(
                sql: """
                UPDATE initiative
                SET name = ?, description = ?, status = ?, target_date = ?, updated_at = ?
                WHERE id = ?
                """,
                arguments: [
                    item.name, item.description, item.status.rawValue,
                    item.targetDate.map(DateFormatting.string(from:)),
                    DateFormatting.string(from: now),
                    item.id
                ]
            )
            return item
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func deleteInitiative(id: String) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM initiative WHERE id = ?", arguments: [id])
            if db.changesCount == 0 {
                throw DomainError.notFound("Initiative '\(id)' が見つかりません。")
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Custom Fields

    public func listCustomFields(projectIDOrKey: String) throws -> [CustomField] {
        try database.dbWriter.read { db in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM custom_field WHERE project_id = ? ORDER BY position ASC, name ASC",
                arguments: [project.id]
            )
            return rows.map(Self.mapCustomField)
        }
    }

    public func createCustomField(
        projectIDOrKey: String,
        name: String,
        fieldType: CustomFieldType,
        options: [String]
    ) throws -> CustomField {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("カスタムフィールド名は必須です。")
        }
        let field = try database.dbWriter.write { db -> CustomField in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let existing = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM custom_field WHERE project_id = ? AND LOWER(name) = LOWER(?)",
                arguments: [project.id, trimmed]
            ) ?? 0
            if existing > 0 {
                throw DomainError.conflict("カスタムフィールド '\(trimmed)' は既に存在します。")
            }
            let lastPos = try Double.fetchOne(
                db,
                sql: "SELECT MAX(position) FROM custom_field WHERE project_id = ?",
                arguments: [project.id]
            )
            let position = PositionOrdering.appendPosition(after: lastPos)
            let id = UUID().uuidString.lowercased()
            let cleanOptions = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let optionsData = (try? JSONEncoder().encode(cleanOptions)) ?? Data("[]".utf8)
            let optionsJSON = String(decoding: optionsData, as: UTF8.self)
            try db.execute(
                sql: """
                INSERT INTO custom_field (id, project_id, name, field_type, options_json, position)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                arguments: [id, project.id, trimmed, fieldType.rawValue, optionsJSON, position]
            )
            return CustomField(
                id: id,
                projectID: project.id,
                name: trimmed,
                fieldType: fieldType,
                options: cleanOptions,
                position: position
            )
        }
        notifier?.notifyDatabaseDidChange()
        return field
    }

    public func deleteCustomField(id: String) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM custom_field WHERE id = ?", arguments: [id])
            if db.changesCount == 0 {
                throw DomainError.notFound("CustomField '\(id)' が見つかりません。")
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    public func setCustomFieldValue(
        issueIDOrKey: String,
        customFieldID: String,
        valueText: String
    ) throws -> IssueCustomFieldValue {
        let value = try database.dbWriter.write { db -> IssueCustomFieldValue in
            let issue = try Self.resolveIssue(idOrKey: issueIDOrKey, in: db)
            let exists = try Int.fetchOne(
                db,
                sql: "SELECT COUNT(*) FROM custom_field WHERE id = ? AND project_id = ?",
                arguments: [customFieldID, issue.projectID]
            ) ?? 0
            guard exists > 0 else {
                throw DomainError.notFound("CustomField '\(customFieldID)' が見つかりません。")
            }
            try db.execute(
                sql: """
                INSERT OR REPLACE INTO issue_custom_field_value (issue_id, custom_field_id, value_text)
                VALUES (?, ?, ?)
                """,
                arguments: [issue.id, customFieldID, valueText]
            )
            return IssueCustomFieldValue(issueID: issue.id, customFieldID: customFieldID, valueText: valueText)
        }
        notifier?.notifyDatabaseDidChange()
        return value
    }

    // MARK: - Saved Views

    public func listSavedViews(projectIDOrKey: String) throws -> [SavedView] {
        try database.dbWriter.read { db in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM saved_view WHERE project_id = ? ORDER BY name ASC",
                arguments: [project.id]
            )
            return rows.map(Self.mapSavedView)
        }
    }

    public func saveView(
        projectIDOrKey: String,
        name: String,
        viewMode: WorkspaceViewMode,
        filter: IssueFilter
    ) throws -> SavedView {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("保存ビュー名は必須です。")
        }
        let view = try database.dbWriter.write { db -> SavedView in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let now = Date()
            let nowText = DateFormatting.string(from: now)
            let id = UUID().uuidString.lowercased()
            let filterData = try JSONEncoder().encode(filter)
            let filterJSON = String(decoding: filterData, as: UTF8.self)
            try db.execute(
                sql: """
                INSERT INTO saved_view (id, project_id, name, view_mode, filter_json, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [id, project.id, trimmed, viewMode.rawValue, filterJSON, nowText, nowText]
            )
            return SavedView(
                id: id,
                projectID: project.id,
                name: trimmed,
                viewMode: viewMode,
                filter: filter,
                createdAt: now,
                updatedAt: now
            )
        }
        notifier?.notifyDatabaseDidChange()
        return view
    }

    public func deleteSavedView(id: String) throws {
        try database.dbWriter.write { db in
            try db.execute(sql: "DELETE FROM saved_view WHERE id = ?", arguments: [id])
            if db.changesCount == 0 {
                throw DomainError.notFound("SavedView '\(id)' が見つかりません。")
            }
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Docs

    public func listDocuments(projectIDOrKey: String, query: String?) throws -> [Document] {
        try database.dbWriter.read { db in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let trimmed = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT * FROM document WHERE project_id = ? ORDER BY position ASC, created_at ASC",
                    arguments: [project.id]
                )
                return rows.map(Self.mapDocument)
            }

            if trimmed.count >= 3 {
                let phrase = Self.fts5Phrase(trimmed)
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT d.* FROM document d
                    WHERE d.project_id = ?
                      AND d.rowid IN (SELECT rowid FROM document_fts WHERE document_fts MATCH ?)
                    ORDER BY d.updated_at DESC
                    """,
                    arguments: [project.id, phrase]
                )
                return rows.map(Self.mapDocument)
            } else {
                let pattern = "%\(trimmed)%"
                let rows = try Row.fetchAll(
                    db,
                    sql: """
                    SELECT * FROM document
                    WHERE project_id = ? AND (title LIKE ? OR body_markdown LIKE ?)
                    ORDER BY updated_at DESC
                    """,
                    arguments: [project.id, pattern, pattern]
                )
                return rows.map(Self.mapDocument)
            }
        }
    }

    public func getDocumentDetail(id: String) throws -> DocumentDetail {
        try database.dbWriter.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM document WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("Document '\(id)' が見つかりません。")
            }
            let doc = Self.mapDocument(row)
            let revRows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM document_revision WHERE document_id = ? ORDER BY revision_number DESC",
                arguments: [id]
            )
            let issueRows = try Row.fetchAll(
                db,
                sql: """
                SELECT i.*, p.key AS project_key
                FROM issue i
                JOIN project p ON p.id = i.project_id
                JOIN document_issue_link dil ON dil.issue_id = i.id
                WHERE dil.document_id = ?
                ORDER BY i.number ASC
                """,
                arguments: [id]
            )
            return DocumentDetail(
                document: doc,
                revisions: revRows.map(Self.mapDocumentRevision),
                linkedIssues: issueRows.map(Self.mapIssue)
            )
        }
    }

    public func createDocument(
        projectIDOrKey: String,
        parentID: String?,
        title: String,
        bodyMarkdown: String
    ) throws -> Document {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("ドキュメントタイトルは必須です。")
        }
        let doc = try database.dbWriter.write { db -> Document in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            if let parentID {
                let exists = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM document WHERE id = ? AND project_id = ?",
                    arguments: [parentID, project.id]
                ) ?? 0
                guard exists > 0 else {
                    throw DomainError.notFound("親ドキュメント '\(parentID)' が見つかりません。")
                }
            }
            let lastPos = try Double.fetchOne(
                db,
                sql: "SELECT MAX(position) FROM document WHERE project_id = ?",
                arguments: [project.id]
            )
            let position = PositionOrdering.appendPosition(after: lastPos)
            let now = Date()
            let nowText = DateFormatting.string(from: now)
            let id = UUID().uuidString.lowercased()
            try db.execute(
                sql: """
                INSERT INTO document (id, project_id, parent_id, title, body_markdown, position, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
                arguments: [id, project.id, parentID, trimmed, bodyMarkdown, position, nowText, nowText]
            )
            try Self.recordEvent(
                in: db,
                eventType: "document.created",
                entityType: "document",
                entityID: id,
                projectID: project.id,
                payload: ["title": trimmed],
                now: now
            )
            return Document(
                id: id,
                projectID: project.id,
                parentID: parentID,
                title: trimmed,
                bodyMarkdown: bodyMarkdown,
                position: position,
                createdAt: now,
                updatedAt: now
            )
        }
        notifier?.notifyDatabaseDidChange()
        return doc
    }

    public func updateDocument(
        id: String,
        title: String?,
        bodyMarkdown: String?,
        parentID: String?,
        clearParent: Bool
    ) throws -> Document {
        let updated = try database.dbWriter.write { db -> Document in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM document WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("Document '\(id)' が見つかりません。")
            }
            let previous = Self.mapDocument(row)
            var next = previous
            var contentChanged = false

            if let title {
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw DomainError.invalidInput("ドキュメントタイトルは空にできません。")
                }
                if trimmed != previous.title {
                    contentChanged = true
                }
                next.title = trimmed
            }
            if let bodyMarkdown {
                if bodyMarkdown != previous.bodyMarkdown {
                    contentChanged = true
                }
                next.bodyMarkdown = bodyMarkdown
            }
            if clearParent {
                next.parentID = nil
            } else if let parentID {
                guard parentID != id else {
                    throw DomainError.invalidInput("ドキュメント自身を親に設定できません。")
                }
                let exists = try Int.fetchOne(
                    db,
                    sql: "SELECT COUNT(*) FROM document WHERE id = ? AND project_id = ?",
                    arguments: [parentID, previous.projectID]
                ) ?? 0
                guard exists > 0 else {
                    throw DomainError.notFound("親ドキュメント '\(parentID)' が見つかりません。")
                }
                next.parentID = parentID
            }

            let now = Date()
            let nowText = DateFormatting.string(from: now)
            if contentChanged {
                try Self.insertDocumentRevision(for: previous, now: now, in: db)
            }
            next.updatedAt = now

            try db.execute(
                sql: """
                UPDATE document
                SET parent_id = ?, title = ?, body_markdown = ?, updated_at = ?
                WHERE id = ?
                """,
                arguments: [next.parentID, next.title, next.bodyMarkdown, nowText, id]
            )
            try Self.recordEvent(
                in: db,
                eventType: "document.updated",
                entityType: "document",
                entityID: id,
                projectID: next.projectID,
                payload: ["title": next.title],
                now: now
            )
            return next
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func restoreDocumentRevision(documentID: String, revisionID: String) throws -> Document {
        let restored = try database.dbWriter.write { db -> Document in
            guard let docRow = try Row.fetchOne(db, sql: "SELECT * FROM document WHERE id = ?", arguments: [documentID]) else {
                throw DomainError.notFound("Document '\(documentID)' が見つかりません。")
            }
            guard let revRow = try Row.fetchOne(
                db,
                sql: "SELECT * FROM document_revision WHERE id = ? AND document_id = ?",
                arguments: [revisionID, documentID]
            ) else {
                throw DomainError.notFound("DocumentRevision '\(revisionID)' が見つかりません。")
            }
            var doc = Self.mapDocument(docRow)
            let rev = Self.mapDocumentRevision(revRow)
            let now = Date()

            try Self.insertDocumentRevision(for: doc, now: now, in: db)
            doc.title = rev.title
            doc.bodyMarkdown = rev.bodyMarkdown
            doc.updatedAt = now

            try db.execute(
                sql: "UPDATE document SET title = ?, body_markdown = ?, updated_at = ? WHERE id = ?",
                arguments: [doc.title, doc.bodyMarkdown, DateFormatting.string(from: now), doc.id]
            )
            try Self.recordEvent(
                in: db,
                eventType: "document.updated",
                entityType: "document",
                entityID: doc.id,
                projectID: doc.projectID,
                payload: ["title": doc.title, "restoredRevision": "\(rev.revisionNumber)"],
                now: now
            )
            return doc
        }
        notifier?.notifyDatabaseDidChange()
        return restored
    }

    public func deleteDocument(id: String) throws {
        try database.dbWriter.write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT project_id FROM document WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("Document '\(id)' が見つかりません。")
            }
            let projectID: String = row["project_id"]
            try db.execute(sql: "DELETE FROM document WHERE id = ?", arguments: [id])
            try Self.recordEvent(
                in: db,
                eventType: "document.deleted",
                entityType: "document",
                entityID: id,
                projectID: projectID,
                payload: [:],
                now: Date()
            )
        }
        notifier?.notifyDatabaseDidChange()
    }

    public func linkDocumentIssue(documentID: String, issueIDOrKey: String) throws {
        try database.dbWriter.write { db in
            guard let docRow = try Row.fetchOne(db, sql: "SELECT id FROM document WHERE id = ?", arguments: [documentID]) else {
                throw DomainError.notFound("Document '\(documentID)' が見つかりません。")
            }
            _ = docRow
            let issue = try Self.resolveIssue(idOrKey: issueIDOrKey, in: db)
            try db.execute(
                sql: "INSERT OR IGNORE INTO document_issue_link (document_id, issue_id) VALUES (?, ?)",
                arguments: [documentID, issue.id]
            )
        }
        notifier?.notifyDatabaseDidChange()
    }

    public func unlinkDocumentIssue(documentID: String, issueIDOrKey: String) throws {
        try database.dbWriter.write { db in
            let issue = try Self.resolveIssue(idOrKey: issueIDOrKey, in: db)
            try db.execute(
                sql: "DELETE FROM document_issue_link WHERE document_id = ? AND issue_id = ?",
                arguments: [documentID, issue.id]
            )
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Notes

    public func listNoteBoards(projectIDOrKey: String) throws -> [NoteBoard] {
        try database.dbWriter.read { db in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT * FROM note_board WHERE project_id = ? ORDER BY created_at ASC",
                arguments: [project.id]
            )
            return rows.map(Self.mapNoteBoard)
        }
    }

    public func createNoteBoard(projectIDOrKey: String, title: String) throws -> NoteBoard {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw DomainError.invalidInput("NoteBoard のタイトルは必須です。")
        }
        let board = try database.dbWriter.write { db -> NoteBoard in
            let project = try Self.resolveProject(idOrKey: projectIDOrKey, in: db)
            let now = Date()
            let nowText = DateFormatting.string(from: now)
            let id = UUID().uuidString.lowercased()
            try db.execute(
                sql: """
                INSERT INTO note_board (id, project_id, title, nodes_json, created_at, updated_at)
                VALUES (?, ?, ?, '[]', ?, ?)
                """,
                arguments: [id, project.id, trimmed, nowText, nowText]
            )
            try Self.recordEvent(
                in: db,
                eventType: "note_board.created",
                entityType: "note_board",
                entityID: id,
                projectID: project.id,
                payload: ["title": trimmed],
                now: now
            )
            return NoteBoard(
                id: id,
                projectID: project.id,
                title: trimmed,
                nodes: [],
                createdAt: now,
                updatedAt: now
            )
        }
        notifier?.notifyDatabaseDidChange()
        return board
    }

    public func updateNoteBoard(id: String, title: String?, nodes: [NoteStickyNode]?) throws -> NoteBoard {
        let updated = try database.dbWriter.write { db -> NoteBoard in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM note_board WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("NoteBoard '\(id)' が見つかりません。")
            }
            var board = Self.mapNoteBoard(row)
            if let title {
                let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    throw DomainError.invalidInput("NoteBoard のタイトルは空にできません。")
                }
                board.title = trimmed
            }
            if let nodes {
                board.nodes = nodes
            }
            let now = Date()
            board.updatedAt = now
            let nodesJSON = String(decoding: (try? JSONEncoder().encode(board.nodes)) ?? Data("[]".utf8), as: UTF8.self)
            try db.execute(
                sql: "UPDATE note_board SET title = ?, nodes_json = ?, updated_at = ? WHERE id = ?",
                arguments: [board.title, nodesJSON, DateFormatting.string(from: now), id]
            )
            try Self.recordEvent(
                in: db,
                eventType: "note_board.updated",
                entityType: "note_board",
                entityID: id,
                projectID: board.projectID,
                payload: ["title": board.title, "nodeCount": "\(board.nodes.count)"],
                now: now
            )
            return board
        }
        notifier?.notifyDatabaseDidChange()
        return updated
    }

    public func deleteNoteBoard(id: String) throws {
        try database.dbWriter.write { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT project_id FROM note_board WHERE id = ?", arguments: [id]) else {
                throw DomainError.notFound("NoteBoard '\(id)' が見つかりません。")
            }
            let projectID: String = row["project_id"]
            try db.execute(sql: "DELETE FROM note_board WHERE id = ?", arguments: [id])
            try Self.recordEvent(
                in: db,
                eventType: "note_board.deleted",
                entityType: "note_board",
                entityID: id,
                projectID: projectID,
                payload: [:],
                now: Date()
            )
        }
        notifier?.notifyDatabaseDidChange()
    }

    // MARK: - Workspace Events

    public func listWorkspaceEvents(
        afterSeq: Int64,
        projectIDOrKey: String?,
        eventTypes: [String]?,
        limit: Int
    ) throws -> [WorkspaceEvent] {
        try database.dbWriter.read { db in
            var clauses: [String] = ["seq > ?"]
            var args: [DatabaseValueConvertible] = [afterSeq]

            if let projectRef = projectIDOrKey?.trimmingCharacters(in: .whitespacesAndNewlines), !projectRef.isEmpty {
                let project = try Self.resolveProject(idOrKey: projectRef, in: db)
                clauses.append("project_id = ?")
                args.append(project.id)
            }

            if let eventTypes, !eventTypes.isEmpty {
                let placeholders = eventTypes.map { _ in "?" }.joined(separator: ", ")
                clauses.append("event_type IN (\(placeholders))")
                for eventType in eventTypes {
                    args.append(eventType)
                }
            }

            let clampedLimit = max(1, min(limit, 500))
            args.append(clampedLimit)

            let sql = """
            SELECT * FROM workspace_event
            WHERE \(clauses.joined(separator: " AND "))
            ORDER BY seq ASC
            LIMIT ?
            """
            let rows = try Row.fetchAll(db, sql: sql, arguments: StatementArguments(args))
            return rows.map(Self.mapWorkspaceEvent)
        }
    }

    public func latestWorkspaceEventSeq() throws -> Int64 {
        try database.dbWriter.read { db in
            try Int64.fetchOne(db, sql: "SELECT COALESCE(MAX(seq), 0) FROM workspace_event") ?? 0
        }
    }

    // MARK: - Helpers

    private static func insertDocumentRevision(for doc: Document, now: Date, in db: Database) throws {
        let nextNum = (try Int.fetchOne(
            db,
            sql: "SELECT COALESCE(MAX(revision_number), 0) + 1 FROM document_revision WHERE document_id = ?",
            arguments: [doc.id]
        )) ?? 1
        try db.execute(
            sql: """
            INSERT INTO document_revision (id, document_id, revision_number, title, body_markdown, created_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                UUID().uuidString.lowercased(),
                doc.id,
                nextNum,
                doc.title,
                doc.bodyMarkdown,
                DateFormatting.string(from: now)
            ]
        )
    }

    private static func recordEvent(
        in db: Database,
        eventType: String,
        entityType: String,
        entityID: String,
        projectID: String?,
        payload: [String: String],
        now: Date
    ) throws {
        guard try db.tableExists("workspace_event") else { return }
        let payloadJSON = jsonString(payload) ?? "{}"
        try db.execute(
            sql: """
            INSERT INTO workspace_event (event_type, entity_type, entity_id, project_id, payload_json, created_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            arguments: [eventType, entityType, entityID, projectID, payloadJSON, DateFormatting.string(from: now)]
        )
    }

    private static func resolveProject(idOrKey: String, in db: Database) throws -> Project {
        let trimmed = idOrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let row = try Row.fetchOne(
            db,
            sql: "SELECT * FROM project WHERE id = ? OR UPPER(key) = UPPER(?)",
            arguments: [trimmed, trimmed]
        ) else {
            throw DomainError.notFound("Project '\(trimmed)' が見つかりません。")
        }
        return mapProject(row)
    }

    private static func resolveColumn(
        identifier: String?,
        projectID: String,
        fallbackToDefault: Bool,
        in db: Database
    ) throws -> ProjectColumn {
        if let raw = identifier?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM project_column WHERE project_id = ? AND id = ?",
                arguments: [projectID, raw]
            ) {
                return mapColumn(row)
            }
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM project_column WHERE project_id = ? AND LOWER(name) = LOWER(?) ORDER BY position ASC LIMIT 1",
                arguments: [projectID, raw]
            ) {
                return mapColumn(row)
            }
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM project_column WHERE project_id = ? AND LOWER(category) = LOWER(?) ORDER BY position ASC LIMIT 1",
                arguments: [projectID, raw]
            ) {
                return mapColumn(row)
            }
            throw DomainError.notFound("Column '\(raw)' が見つかりません。")
        }

        if fallbackToDefault {
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM project_column WHERE project_id = ? AND category = 'todo' ORDER BY position ASC LIMIT 1",
                arguments: [projectID]
            ) {
                return mapColumn(row)
            }
            if let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM project_column WHERE project_id = ? ORDER BY position ASC LIMIT 1",
                arguments: [projectID]
            ) {
                return mapColumn(row)
            }
        }

        throw DomainError.notFound("利用可能なステータス列が見つかりません。")
    }

    private static func resolveIssue(idOrKey: String, in db: Database) throws -> Issue {
        let trimmed = idOrKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsed = ProjectKeyValidator.parseIssueKey(trimmed) {
            if let row = try Row.fetchOne(
                db,
                sql: """
                SELECT i.*, p.key AS project_key
                FROM issue i
                JOIN project p ON p.id = i.project_id
                WHERE UPPER(p.key) = ? AND i.number = ?
                """,
                arguments: [parsed.projectKey, parsed.number]
            ) {
                return mapIssue(row)
            }
            throw DomainError.notFound("Issue '\(parsed.projectKey)-\(parsed.number)' が見つかりません。")
        }

        return try fetchIssue(id: trimmed, in: db)
    }

    private static func fetchIssue(id: String, in db: Database) throws -> Issue {
        guard let row = try Row.fetchOne(
            db,
            sql: """
            SELECT i.*, p.key AS project_key
            FROM issue i
            JOIN project p ON p.id = i.project_id
            WHERE i.id = ?
            """,
            arguments: [id]
        ) else {
            throw DomainError.notFound("Issue '\(id)' が見つかりません。")
        }
        return mapIssue(row)
    }

    private static func findOrCreateLabel(
        projectID: String,
        name: String,
        colorToken: String,
        in db: Database
    ) throws -> Label {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let row = try Row.fetchOne(
            db,
            sql: "SELECT * FROM label WHERE project_id = ? AND LOWER(name) = LOWER(?)",
            arguments: [projectID, trimmed]
        ) {
            return mapLabel(row)
        }
        let id = UUID().uuidString.lowercased()
        try db.execute(
            sql: "INSERT INTO label (id, project_id, name, color_token) VALUES (?, ?, ?, ?)",
            arguments: [id, projectID, trimmed, colorToken]
        )
        return Label(id: id, projectID: projectID, name: trimmed, colorToken: colorToken)
    }

    @discardableResult
    private static func insertActivity(
        issueID: String,
        kind: IssueActivityKind,
        bodyMarkdown: String,
        metadataJSON: String?,
        now: Date,
        in db: Database
    ) throws -> IssueActivity {
        let id = UUID().uuidString.lowercased()
        let nowText = DateFormatting.string(from: now)
        try db.execute(
            sql: """
            INSERT INTO issue_activity (id, issue_id, kind, body_markdown, metadata_json, created_at, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            """,
            arguments: [id, issueID, kind.rawValue, bodyMarkdown, metadataJSON, nowText, nowText]
        )
        return IssueActivity(
            id: id,
            issueID: issueID,
            kind: kind,
            bodyMarkdown: bodyMarkdown,
            metadataJSON: metadataJSON,
            createdAt: now,
            updatedAt: now
        )
    }

    private static func jsonString(_ dict: [String: String]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]) else {
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Row Mappers

    private static func mapProject(_ row: Row) -> Project {
        Project(
            id: row["id"],
            key: row["key"],
            name: row["name"],
            description: row["description"],
            nextIssueNumber: row["next_issue_number"],
            isArchived: row["is_archived"],
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
            updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapColumn(_ row: Row) -> ProjectColumn {
        let rawCat: String = row["category"]
        return ProjectColumn(
            id: row["id"],
            projectID: row["project_id"],
            name: row["name"],
            category: ColumnCategory(rawValue: rawCat) ?? .backlog,
            position: row["position"],
            colorToken: row["color_token"]
        )
    }

    private static func mapIssueType(_ row: Row) -> IssueType {
        IssueType(
            id: row["id"],
            projectID: row["project_id"],
            name: row["name"],
            iconName: row["icon_name"],
            colorToken: row["color_token"],
            isDefault: row["is_default"]
        )
    }

    private static func fts5Phrase(_ raw: String) -> String {
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private static func mapIssue(_ row: Row) -> Issue {
        let rawPriority: Int = row["priority"]
        let startRaw: String? = row["start_date"]
        let dueRaw: String? = row["due_date"]
        let archivedRaw: String? = row["archived_at"]
        return Issue(
            id: row["id"],
            projectID: row["project_id"],
            projectKey: row["project_key"],
            number: row["number"],
            columnID: row["column_id"],
            issueTypeID: row["issue_type_id"],
            parentID: row["parent_id"],
            title: row["title"],
            bodyMarkdown: row["body_markdown"],
            priority: IssuePriority(rawValue: rawPriority) ?? .none,
            startDate: startRaw.flatMap(DateFormatting.parse),
            dueDate: dueRaw.flatMap(DateFormatting.parse),
            cycleID: row["cycle_id"],
            initiativeID: row["initiative_id"],
            position: row["position"],
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
            updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0),
            archivedAt: archivedRaw.flatMap(DateFormatting.parse)
        )
    }

    private static func mapCycle(_ row: Row) -> Cycle {
        let rawStatus: String = row["status"]
        return Cycle(
            id: row["id"],
            projectID: row["project_id"],
            name: row["name"],
            description: row["description"],
            startDate: DateFormatting.parse(row["start_date"]) ?? Date(timeIntervalSince1970: 0),
            endDate: DateFormatting.parse(row["end_date"]) ?? Date(timeIntervalSince1970: 0),
            status: CycleStatus(rawValue: rawStatus) ?? .planned,
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
            updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapInitiative(_ row: Row) -> Initiative {
        let rawStatus: String = row["status"]
        let targetRaw: String? = row["target_date"]
        return Initiative(
            id: row["id"],
            name: row["name"],
            description: row["description"],
            status: InitiativeStatus(rawValue: rawStatus) ?? .planned,
            targetDate: targetRaw.flatMap(DateFormatting.parse),
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
            updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapCustomField(_ row: Row) -> CustomField {
        let rawType: String = row["field_type"]
        let optionsJSON: String = row["options_json"]
        let options = (try? JSONDecoder().decode([String].self, from: Data(optionsJSON.utf8))) ?? []
        return CustomField(
            id: row["id"],
            projectID: row["project_id"],
            name: row["name"],
            fieldType: CustomFieldType(rawValue: rawType) ?? .text,
            options: options,
            position: row["position"]
        )
    }

    private static func mapCustomFieldValue(_ row: Row) -> IssueCustomFieldValue {
        IssueCustomFieldValue(
            issueID: row["issue_id"],
            customFieldID: row["custom_field_id"],
            valueText: row["value_text"]
        )
    }

    private static func mapSavedView(_ row: Row) -> SavedView {
        let rawMode: String = row["view_mode"]
        let filterJSON: String = row["filter_json"]
        let filter = (try? JSONDecoder().decode(IssueFilter.self, from: Data(filterJSON.utf8))) ?? IssueFilter()
        return SavedView(
            id: row["id"],
            projectID: row["project_id"],
            name: row["name"],
            viewMode: WorkspaceViewMode(rawValue: rawMode) ?? .kanban,
            filter: filter,
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
            updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapLabel(_ row: Row) -> Label {
        Label(
            id: row["id"],
            projectID: row["project_id"],
            name: row["name"],
            colorToken: row["color_token"]
        )
    }

    private static func mapChecklistItem(_ row: Row) -> IssueChecklistItem {
        IssueChecklistItem(
            id: row["id"],
            issueID: row["issue_id"],
            title: row["title"],
            isDone: row["is_done"],
            position: row["position"]
        )
    }

    private static func mapLink(_ row: Row) -> IssueLink {
        let rawKind: String = row["kind"]
        return IssueLink(
            id: row["id"],
            sourceIssueID: row["source_issue_id"],
            targetIssueID: row["target_issue_id"],
            kind: IssueLinkKind(rawValue: rawKind) ?? .relates
        )
    }

    private static func mapAttachment(_ row: Row) -> IssueAttachment {
        IssueAttachment(
            id: row["id"],
            issueID: row["issue_id"],
            sha256: row["sha256"],
            originalName: row["original_name"],
            mimeType: row["mime_type"],
            byteSize: row["byte_size"],
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapActivity(_ row: Row) -> IssueActivity {
        let rawKind: String = row["kind"]
        return IssueActivity(
            id: row["id"],
            issueID: row["issue_id"],
            kind: IssueActivityKind(rawValue: rawKind) ?? .updated,
            bodyMarkdown: row["body_markdown"],
            metadataJSON: row["metadata_json"],
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
            updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapDocument(_ row: Row) -> Document {
        Document(
            id: row["id"],
            projectID: row["project_id"],
            parentID: row["parent_id"],
            title: row["title"],
            bodyMarkdown: row["body_markdown"],
            position: row["position"],
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
            updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapDocumentRevision(_ row: Row) -> DocumentRevision {
        DocumentRevision(
            id: row["id"],
            documentID: row["document_id"],
            revisionNumber: row["revision_number"],
            title: row["title"],
            bodyMarkdown: row["body_markdown"],
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapNoteBoard(_ row: Row) -> NoteBoard {
        let nodesJSON: String = row["nodes_json"]
        let nodes = (try? JSONDecoder().decode([NoteStickyNode].self, from: Data(nodesJSON.utf8))) ?? []
        return NoteBoard(
            id: row["id"],
            projectID: row["project_id"],
            title: row["title"],
            nodes: nodes,
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
            updatedAt: DateFormatting.parse(row["updated_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }

    private static func mapWorkspaceEvent(_ row: Row) -> WorkspaceEvent {
        WorkspaceEvent(
            seq: row["seq"],
            eventType: row["event_type"],
            entityType: row["entity_type"],
            entityID: row["entity_id"],
            projectID: row["project_id"],
            payloadJSON: row["payload_json"],
            createdAt: DateFormatting.parse(row["created_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }
}
