import AppState
import CoreDomain
import Foundation
import Testing

private struct MockStatusProvider: DatabaseStatusProviding {
    let result: Result<DatabaseStatus, any Error>

    func loadStatus() throws -> DatabaseStatus {
        try result.get()
    }
}

private final class MockObserver: DatabaseChangeObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var callback: (@Sendable () -> Void)?
    private(set) var stopped = false

    func start(onChange: @escaping @Sendable () -> Void) {
        lock.lock()
        callback = onChange
        lock.unlock()
    }

    func stop() {
        lock.lock()
        stopped = true
        callback = nil
        lock.unlock()
    }

    func trigger() {
        lock.lock()
        let cb = callback
        lock.unlock()
        cb?()
    }
}

private final class MockAttachmentManager: AttachmentManaging, @unchecked Sendable {
    var importedFiles: [URL] = []

    func fileURL(forSHA256 sha256: String) -> URL {
        URL(fileURLWithPath: "/tmp/att/\(sha256)")
    }

    func importFile(at sourceURL: URL) throws -> AttachmentImportResult {
        importedFiles.append(sourceURL)
        return AttachmentImportResult(
            sha256: "abc123",
            byteSize: 42,
            deduplicated: false,
            storedPath: "/tmp/att/abc123"
        )
    }

    func collectGarbage(
        referencedSHA256s: Set<String>,
        gracePeriod: TimeInterval,
        now: Date
    ) throws -> AttachmentGCReport {
        AttachmentGCReport(deletedCount: 1, freedBytes: 100, skippedWithinGraceCount: 0)
    }
}

private final class MockWorkspaceExporter: WorkspaceExporting, @unchecked Sendable {
    var exportedJSONURLs: [URL] = []
    var importedJSONURLs: [URL] = []
    var exportedMarkdownRequests: [(URL, String?)] = []

    func exportJSON(to directoryURL: URL) throws -> ExportReport {
        exportedJSONURLs.append(directoryURL)
        return ExportReport(outputDirectory: directoryURL.path, projectCount: 1, issueCount: 2, attachmentCount: 1, fileCount: 3)
    }

    func importJSON(from directoryURL: URL) throws -> ImportReport {
        importedJSONURLs.append(directoryURL)
        return ImportReport(projectCount: 1, issueCount: 2, attachmentCount: 1)
    }

    func exportMarkdown(to directoryURL: URL, projectIDOrKey: String?) throws -> ExportReport {
        exportedMarkdownRequests.append((directoryURL, projectIDOrKey))
        return ExportReport(outputDirectory: directoryURL.path, projectCount: 1, issueCount: 2, attachmentCount: 1, fileCount: 2)
    }
}

private final class InMemoryWorkspaceRepository: WorkspaceRepository, @unchecked Sendable {
    var projects: [Project] = []
    var columns: [ProjectColumn] = []
    var types: [IssueType] = []
    var labels: [Label] = []
    var issues: [CoreDomain.Issue] = []
    var issueLabels: [String: Set<String>] = [:]
    var checklist: [IssueChecklistItem] = []
    var links: [IssueLink] = []
    var attachments: [IssueAttachment] = []
    var activities: [IssueActivity] = []
    private var nextNumber: [String: Int] = [:]

    func createProject(_ input: CreateProjectInput) throws -> Project {
        let key = try ProjectKeyValidator.normalize(input.key)
        let now = Date()
        let p = Project(
            id: UUID().uuidString.lowercased(),
            key: key,
            name: input.name,
            description: input.description,
            nextIssueNumber: 1,
            isArchived: false,
            createdAt: now,
            updatedAt: now
        )
        projects.append(p)
        nextNumber[p.id] = 1
        columns.append(ProjectColumn(id: "\(p.id)-todo", projectID: p.id, name: "Todo", category: .todo, position: 1024, colorToken: "blue"))
        columns.append(ProjectColumn(id: "\(p.id)-prog", projectID: p.id, name: "In Progress", category: .inProgress, position: 2048, colorToken: "orange"))
        types.append(IssueType(id: "\(p.id)-task", projectID: p.id, name: "Task", iconName: "checkmark.circle", colorToken: "blue", isDefault: true))
        return p
    }

    func listProjects(includeArchived: Bool) throws -> [Project] {
        includeArchived ? projects : projects.filter { !$0.isArchived }
    }

    func getProject(idOrKey: String) throws -> Project {
        guard let p = projects.first(where: { $0.id == idOrKey || $0.key.lowercased() == idOrKey.lowercased() }) else {
            throw DomainError.notFound("project not found")
        }
        return p
    }

    func updateProject(idOrKey: String, input: UpdateProjectInput) throws -> Project {
        let p = try getProject(idOrKey: idOrKey)
        guard let idx = projects.firstIndex(where: { $0.id == p.id }) else { throw DomainError.notFound("missing") }
        if let name = input.name { projects[idx].name = name }
        if let desc = input.description { projects[idx].description = desc }
        if let archived = input.isArchived { projects[idx].isArchived = archived }
        return projects[idx]
    }

    func archiveProject(idOrKey: String) throws -> Project {
        try updateProject(idOrKey: idOrKey, input: UpdateProjectInput(isArchived: true))
    }

    func listColumns(projectIDOrKey: String) throws -> [ProjectColumn] {
        let p = try getProject(idOrKey: projectIDOrKey)
        return columns.filter { $0.projectID == p.id }.sorted { $0.position < $1.position }
    }

    func createColumn(projectIDOrKey: String, name: String, category: ColumnCategory, colorToken: String) throws -> ProjectColumn {
        let p = try getProject(idOrKey: projectIDOrKey)
        let c = ProjectColumn(id: UUID().uuidString.lowercased(), projectID: p.id, name: name, category: category, position: 3072, colorToken: colorToken)
        columns.append(c)
        return c
    }

    func updateColumn(id: String, name: String?, category: ColumnCategory?, position: Double?, colorToken: String?) throws -> ProjectColumn {
        guard let idx = columns.firstIndex(where: { $0.id == id }) else { throw DomainError.notFound("col") }
        if let name { columns[idx].name = name }
        if let category { columns[idx].category = category }
        if let position { columns[idx].position = position }
        if let colorToken { columns[idx].colorToken = colorToken }
        return columns[idx]
    }

    func deleteColumn(id: String) throws { columns.removeAll { $0.id == id } }

    func listIssueTypes(projectIDOrKey: String) throws -> [IssueType] {
        let p = try getProject(idOrKey: projectIDOrKey)
        return types.filter { $0.projectID == p.id }
    }

    func createIssue(_ input: CreateIssueInput) throws -> CreateIssueResult {
        let p = try getProject(idOrKey: input.projectKeyOrID)
        let cols = try listColumns(projectIDOrKey: p.id)
        let col = cols.first { $0.id == input.columnIdentifier || $0.category.rawValue == input.columnIdentifier } ?? cols[0]
        let num = nextNumber[p.id, default: 1]
        nextNumber[p.id] = num + 1
        let now = Date()
        let issue = CoreDomain.Issue(
            id: UUID().uuidString.lowercased(),
            projectID: p.id,
            projectKey: p.key,
            number: num,
            columnID: col.id,
            title: input.title,
            bodyMarkdown: input.bodyMarkdown,
            priority: input.priority,
            startDate: input.startDate,
            dueDate: input.dueDate,
            cycleID: input.cycleID,
            initiativeID: input.initiativeID,
            position: Double(num) * 1024,
            createdAt: now,
            updatedAt: now
        )
        issues.append(issue)
        for labelName in input.labels {
            _ = try attachLabel(issueIDOrKey: issue.id, labelNameOrID: labelName)
        }
        activities.append(IssueActivity(id: UUID().uuidString.lowercased(), issueID: issue.id, kind: .created, bodyMarkdown: "created", createdAt: now, updatedAt: now))
        return CreateIssueResult(issue: issue, deduplicated: false)
    }

    func listIssues(filter: IssueFilter) throws -> [CoreDomain.Issue] {
        issues.filter { issue in
            if let proj = filter.projectKeyOrID, issue.projectID != proj && issue.projectKey != proj { return false }
            if let priority = filter.priority, issue.priority != priority { return false }
            if let cycleID = filter.cycleID, issue.cycleID != cycleID { return false }
            if let initiativeID = filter.initiativeID, issue.initiativeID != initiativeID { return false }
            if let q = filter.query, !q.isEmpty, !issue.title.localizedCaseInsensitiveContains(q) && !issue.bodyMarkdown.localizedCaseInsensitiveContains(q) { return false }
            if let labelFilter = filter.labelNameOrID {
                let ids = issueLabels[issue.id] ?? []
                let matching = labels.filter { ids.contains($0.id) && ($0.id == labelFilter || $0.name == labelFilter) }
                if matching.isEmpty { return false }
            }
            if !filter.includeArchived && issue.archivedAt != nil { return false }
            return true
        }
    }

    func getIssueDetail(idOrKey: String) throws -> IssueDetail {
        guard let issue = issues.first(where: { $0.id == idOrKey || $0.key.lowercased() == idOrKey.lowercased() }) else {
            throw DomainError.notFound("issue not found")
        }
        let ids = issueLabels[issue.id] ?? []
        return IssueDetail(
            issue: issue,
            labels: labels.filter { ids.contains($0.id) },
            checklistItems: checklist.filter { $0.issueID == issue.id },
            links: links.filter { $0.sourceIssueID == issue.id || $0.targetIssueID == issue.id },
            attachments: attachments.filter { $0.issueID == issue.id },
            activities: activities.filter { $0.issueID == issue.id },
            subtasks: issues.filter { $0.parentID == issue.id },
            customFieldValues: customFieldValues.filter { $0.issueID == issue.id }
        )
    }

    func updateIssue(idOrKey: String, input: UpdateIssueInput) throws -> CoreDomain.Issue {
        guard let idx = issues.firstIndex(where: { $0.id == idOrKey || $0.key.lowercased() == idOrKey.lowercased() }) else {
            throw DomainError.notFound("issue")
        }
        if let title = input.title { issues[idx].title = title }
        if let body = input.bodyMarkdown { issues[idx].bodyMarkdown = body }
        if let col = input.columnIdentifier {
            let cols = try listColumns(projectIDOrKey: issues[idx].projectID)
            if let found = cols.first(where: { $0.id == col || $0.category.rawValue == col }) {
                issues[idx].columnID = found.id
            }
        }
        if let priority = input.priority { issues[idx].priority = priority }
        if input.clearStartDate {
            issues[idx].startDate = nil
        } else if let startDate = input.startDate {
            issues[idx].startDate = startDate
        }
        if input.clearDueDate {
            issues[idx].dueDate = nil
        } else if let dueDate = input.dueDate {
            issues[idx].dueDate = dueDate
        }
        if input.clearCycle {
            issues[idx].cycleID = nil
        } else if let cycleID = input.cycleID {
            issues[idx].cycleID = cycleID
        }
        if input.clearInitiative {
            issues[idx].initiativeID = nil
        } else if let initiativeID = input.initiativeID {
            issues[idx].initiativeID = initiativeID
        }
        if let pos = input.position { issues[idx].position = pos }
        if let archived = input.isArchived { issues[idx].archivedAt = archived ? Date() : nil }
        return issues[idx]
    }

    func moveIssue(idOrKey: String, toColumn: String, position: Double?) throws -> CoreDomain.Issue {
        try updateIssue(idOrKey: idOrKey, input: UpdateIssueInput(columnIdentifier: toColumn, position: position))
    }

    func deleteIssue(idOrKey: String) throws {
        issues.removeAll { $0.id == idOrKey || $0.key.lowercased() == idOrKey.lowercased() }
    }

    func listLabels(projectIDOrKey: String) throws -> [Label] {
        let p = try getProject(idOrKey: projectIDOrKey)
        return labels.filter { $0.projectID == p.id }
    }

    func createLabel(projectIDOrKey: String, name: String, colorToken: String) throws -> Label {
        let p = try getProject(idOrKey: projectIDOrKey)
        let l = Label(id: UUID().uuidString.lowercased(), projectID: p.id, name: name, colorToken: colorToken)
        labels.append(l)
        return l
    }

    func attachLabel(issueIDOrKey: String, labelNameOrID: String) throws -> Label {
        let detail = try getIssueDetail(idOrKey: issueIDOrKey)
        let existing = labels.first { $0.projectID == detail.issue.projectID && ($0.id == labelNameOrID || $0.name == labelNameOrID) }
        let target = try existing ?? createLabel(projectIDOrKey: detail.issue.projectID, name: labelNameOrID, colorToken: "gray")
        issueLabels[detail.issue.id, default: []].insert(target.id)
        return target
    }

    func detachLabel(issueIDOrKey: String, labelNameOrID: String) throws {
        let detail = try getIssueDetail(idOrKey: issueIDOrKey)
        let matching = labels.filter { $0.id == labelNameOrID || $0.name == labelNameOrID }.map(\.id)
        for id in matching {
            issueLabels[detail.issue.id]?.remove(id)
        }
    }

    func addChecklistItem(issueIDOrKey: String, title: String) throws -> IssueChecklistItem {
        let detail = try getIssueDetail(idOrKey: issueIDOrKey)
        let item = IssueChecklistItem(id: UUID().uuidString.lowercased(), issueID: detail.issue.id, title: title, isDone: false, position: 1024)
        checklist.append(item)
        return item
    }

    func updateChecklistItem(id: String, title: String?, isDone: Bool?, position: Double?) throws -> IssueChecklistItem {
        guard let idx = checklist.firstIndex(where: { $0.id == id }) else { throw DomainError.notFound("item") }
        if let title { checklist[idx].title = title }
        if let isDone { checklist[idx].isDone = isDone }
        if let position { checklist[idx].position = position }
        return checklist[idx]
    }

    func deleteChecklistItem(id: String) throws { checklist.removeAll { $0.id == id } }

    func addIssueLink(sourceIDOrKey: String, targetIDOrKey: String, kind: IssueLinkKind) throws -> IssueLink {
        let src = try getIssueDetail(idOrKey: sourceIDOrKey).issue
        let dst = try getIssueDetail(idOrKey: targetIDOrKey).issue
        if src.id == dst.id { throw DomainError.selfLinkNotAllowed }
        let link = IssueLink(id: UUID().uuidString.lowercased(), sourceIssueID: src.id, targetIssueID: dst.id, kind: kind)
        links.append(link)
        return link
    }

    func deleteIssueLink(id: String) throws { links.removeAll { $0.id == id } }

    func addAttachmentMetadata(issueIDOrKey: String, sha256: String, originalName: String, mimeType: String, byteSize: Int64) throws -> IssueAttachment {
        let detail = try getIssueDetail(idOrKey: issueIDOrKey)
        let att = IssueAttachment(id: UUID().uuidString.lowercased(), issueID: detail.issue.id, sha256: sha256, originalName: originalName, mimeType: mimeType, byteSize: byteSize, createdAt: Date())
        attachments.append(att)
        return att
    }

    func deleteAttachmentMetadata(id: String) throws { attachments.removeAll { $0.id == id } }

    func allReferencedAttachmentSHA256s() throws -> Set<String> { Set(attachments.map(\.sha256)) }

    func addComment(issueIDOrKey: String, bodyMarkdown: String) throws -> IssueActivity {
        let detail = try getIssueDetail(idOrKey: issueIDOrKey)
        let now = Date()
        let act = IssueActivity(id: UUID().uuidString.lowercased(), issueID: detail.issue.id, kind: .comment, bodyMarkdown: bodyMarkdown, createdAt: now, updatedAt: now)
        activities.append(act)
        return act
    }

    func updateComment(id: String, bodyMarkdown: String) throws -> IssueActivity {
        guard let idx = activities.firstIndex(where: { $0.id == id }) else { throw DomainError.notFound("comment") }
        activities[idx].bodyMarkdown = bodyMarkdown
        return activities[idx]
    }

    func deleteComment(id: String) throws { activities.removeAll { $0.id == id } }

    var cycles: [Cycle] = []
    var initiatives: [Initiative] = []
    var customFields: [CustomField] = []
    var customFieldValues: [IssueCustomFieldValue] = []
    var savedViews: [SavedView] = []

    func listCycles(projectIDOrKey: String) throws -> [Cycle] { cycles }
    func createCycle(projectIDOrKey: String, name: String, description: String, startDate: Date, endDate: Date, status: CycleStatus) throws -> Cycle {
        let p = try getProject(idOrKey: projectIDOrKey)
        let c = Cycle(id: UUID().uuidString.lowercased(), projectID: p.id, name: name, description: description, startDate: startDate, endDate: endDate, status: status, createdAt: Date(), updatedAt: Date())
        cycles.append(c)
        return c
    }
    func updateCycle(id: String, name: String?, description: String?, startDate: Date?, endDate: Date?, status: CycleStatus?) throws -> Cycle {
        guard let idx = cycles.firstIndex(where: { $0.id == id }) else { throw DomainError.notFound("cycle") }
        if let name { cycles[idx].name = name }
        if let status { cycles[idx].status = status }
        return cycles[idx]
    }
    func rolloverCycle(fromCycleID: String, toCycleID: String) throws -> CycleRolloverResult {
        var moved = 0
        for i in issues.indices where issues[i].cycleID == fromCycleID {
            issues[i].cycleID = toCycleID
            moved += 1
        }
        return CycleRolloverResult(fromCycleID: fromCycleID, toCycleID: toCycleID, movedIssueCount: moved)
    }

    func listInitiatives() throws -> [Initiative] { initiatives }
    func createInitiative(name: String, description: String, status: InitiativeStatus, targetDate: Date?) throws -> Initiative {
        let item = Initiative(id: UUID().uuidString.lowercased(), name: name, description: description, status: status, targetDate: targetDate, createdAt: Date(), updatedAt: Date())
        initiatives.append(item)
        return item
    }
    func updateInitiative(id: String, name: String?, description: String?, status: InitiativeStatus?, targetDate: Date?, clearTargetDate: Bool) throws -> Initiative {
        guard let idx = initiatives.firstIndex(where: { $0.id == id }) else { throw DomainError.notFound("initiative") }
        if let name { initiatives[idx].name = name }
        if let status { initiatives[idx].status = status }
        return initiatives[idx]
    }
    func deleteInitiative(id: String) throws { initiatives.removeAll { $0.id == id } }

    func listCustomFields(projectIDOrKey: String) throws -> [CustomField] { customFields }
    func createCustomField(projectIDOrKey: String, name: String, fieldType: CustomFieldType, options: [String]) throws -> CustomField {
        let p = try getProject(idOrKey: projectIDOrKey)
        let f = CustomField(id: UUID().uuidString.lowercased(), projectID: p.id, name: name, fieldType: fieldType, options: options)
        customFields.append(f)
        return f
    }
    func deleteCustomField(id: String) throws { customFields.removeAll { $0.id == id } }
    func setCustomFieldValue(issueIDOrKey: String, customFieldID: String, valueText: String) throws -> IssueCustomFieldValue {
        let d = try getIssueDetail(idOrKey: issueIDOrKey)
        let val = IssueCustomFieldValue(issueID: d.issue.id, customFieldID: customFieldID, valueText: valueText)
        customFieldValues.removeAll { $0.issueID == d.issue.id && $0.customFieldID == customFieldID }
        customFieldValues.append(val)
        return val
    }

    func listSavedViews(projectIDOrKey: String) throws -> [SavedView] { savedViews }
    func saveView(projectIDOrKey: String, name: String, viewMode: WorkspaceViewMode, filter: IssueFilter) throws -> SavedView {
        let p = try getProject(idOrKey: projectIDOrKey)
        let v = SavedView(id: UUID().uuidString.lowercased(), projectID: p.id, name: name, viewMode: viewMode, filter: filter, createdAt: Date(), updatedAt: Date())
        savedViews.append(v)
        return v
    }
    func deleteSavedView(id: String) throws { savedViews.removeAll { $0.id == id } }

    // Docs, Notes, Events
    var documents: [Document] = []
    var documentRevisions: [DocumentRevision] = []
    var documentIssueLinks: [DocumentIssueLink] = []
    var noteBoards: [NoteBoard] = []
    var workspaceEvents: [WorkspaceEvent] = []

    func listDocuments(projectIDOrKey: String, query: String?) throws -> [Document] {
        let p = try getProject(idOrKey: projectIDOrKey)
        return documents.filter { doc in
            guard doc.projectID == p.id else { return false }
            if let q = query?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty {
                return doc.title.localizedCaseInsensitiveContains(q) || doc.bodyMarkdown.localizedCaseInsensitiveContains(q)
            }
            return true
        }
    }

    func getDocumentDetail(id: String) throws -> DocumentDetail {
        guard let doc = documents.first(where: { $0.id == id }) else { throw DomainError.notFound("doc") }
        let revs = documentRevisions.filter { $0.documentID == id }.sorted { $0.revisionNumber > $1.revisionNumber }
        let linkedIDs = Set(documentIssueLinks.filter { $0.documentID == id }.map(\.issueID))
        let linked = issues.filter { linkedIDs.contains($0.id) }
        return DocumentDetail(document: doc, revisions: revs, linkedIssues: linked)
    }

    func createDocument(projectIDOrKey: String, parentID: String?, title: String, bodyMarkdown: String) throws -> Document {
        let p = try getProject(idOrKey: projectIDOrKey)
        let now = Date()
        let doc = Document(id: UUID().uuidString.lowercased(), projectID: p.id, parentID: parentID, title: title, bodyMarkdown: bodyMarkdown, createdAt: now, updatedAt: now)
        documents.append(doc)
        return doc
    }

    func updateDocument(id: String, title: String?, bodyMarkdown: String?, parentID: String?, clearParent: Bool) throws -> Document {
        guard let idx = documents.firstIndex(where: { $0.id == id }) else { throw DomainError.notFound("doc") }
        let prev = documents[idx]
        var changed = false
        if let title, title != prev.title {
            documents[idx].title = title
            changed = true
        }
        if let bodyMarkdown, bodyMarkdown != prev.bodyMarkdown {
            documents[idx].bodyMarkdown = bodyMarkdown
            changed = true
        }
        if clearParent {
            documents[idx].parentID = nil
        } else if let parentID {
            documents[idx].parentID = parentID
        }
        if changed {
            let nextRev = (documentRevisions.filter { $0.documentID == id }.map(\.revisionNumber).max() ?? 0) + 1
            documentRevisions.append(DocumentRevision(id: UUID().uuidString.lowercased(), documentID: id, revisionNumber: nextRev, title: prev.title, bodyMarkdown: prev.bodyMarkdown, createdAt: Date()))
        }
        documents[idx].updatedAt = Date()
        return documents[idx]
    }

    func restoreDocumentRevision(documentID: String, revisionID: String) throws -> Document {
        guard let idx = documents.firstIndex(where: { $0.id == documentID }),
              let rev = documentRevisions.first(where: { $0.id == revisionID && $0.documentID == documentID }) else {
            throw DomainError.notFound("rev")
        }
        return try updateDocument(id: documents[idx].id, title: rev.title, bodyMarkdown: rev.bodyMarkdown, parentID: nil, clearParent: false)
    }

    func deleteDocument(id: String) throws {
        documents.removeAll { $0.id == id }
        documentRevisions.removeAll { $0.documentID == id }
        documentIssueLinks.removeAll { $0.documentID == id }
    }

    func linkDocumentIssue(documentID: String, issueIDOrKey: String) throws {
        let issue = try getIssueDetail(idOrKey: issueIDOrKey).issue
        if !documentIssueLinks.contains(where: { $0.documentID == documentID && $0.issueID == issue.id }) {
            documentIssueLinks.append(DocumentIssueLink(documentID: documentID, issueID: issue.id))
        }
    }

    func unlinkDocumentIssue(documentID: String, issueIDOrKey: String) throws {
        let issue = try getIssueDetail(idOrKey: issueIDOrKey).issue
        documentIssueLinks.removeAll { $0.documentID == documentID && $0.issueID == issue.id }
    }

    func listNoteBoards(projectIDOrKey: String) throws -> [NoteBoard] {
        let p = try getProject(idOrKey: projectIDOrKey)
        return noteBoards.filter { $0.projectID == p.id }
    }

    func createNoteBoard(projectIDOrKey: String, title: String) throws -> NoteBoard {
        let p = try getProject(idOrKey: projectIDOrKey)
        let now = Date()
        let board = NoteBoard(id: UUID().uuidString.lowercased(), projectID: p.id, title: title, nodes: [], createdAt: now, updatedAt: now)
        noteBoards.append(board)
        return board
    }

    func updateNoteBoard(id: String, title: String?, nodes: [NoteStickyNode]?) throws -> NoteBoard {
        guard let idx = noteBoards.firstIndex(where: { $0.id == id }) else { throw DomainError.notFound("board") }
        if let title { noteBoards[idx].title = title }
        if let nodes { noteBoards[idx].nodes = nodes }
        noteBoards[idx].updatedAt = Date()
        return noteBoards[idx]
    }

    func deleteNoteBoard(id: String) throws {
        noteBoards.removeAll { $0.id == id }
    }

    func listWorkspaceEvents(afterSeq: Int64, projectIDOrKey: String?, eventTypes: [String]?, limit: Int) throws -> [WorkspaceEvent] {
        Array(workspaceEvents.filter { $0.seq > afterSeq }.prefix(limit))
    }

    func latestWorkspaceEventSeq() throws -> Int64 {
        workspaceEvents.map(\.seq).max() ?? 0
    }
}

private enum MockFailure: LocalizedError {
    case boom
    var errorDescription: String? { "mock failure" }
}

@Suite("AppStore")
@MainActor
struct AppStoreTests {
    private let sampleStatus = DatabaseStatus(
        databasePath: "/tmp/localplan.sqlite",
        schemaVersion: "v1_core_schema",
        sqliteVersion: "3.54.0",
        journalMode: "wal",
        foreignKeysEnabled: true,
        busyTimeoutMilliseconds: 5000,
        fts5Enabled: true
    )

    @Test("configures directory, manages projects/issues/details, and handles external changes")
    func fullWorkflow() async throws {
        let repo = InMemoryWorkspaceRepository()
        let observer = MockObserver()
        let attachments = MockAttachmentManager()

        let store = AppStore { _ in
            WorkspaceSession(
                statusProvider: MockStatusProvider(result: .success(self.sampleStatus)),
                repository: repo,
                attachments: attachments,
                changeObserver: observer
            )
        }

        store.send(.configureDataDirectory(URL(fileURLWithPath: "/tmp/data", isDirectory: true)))
        #expect(store.databaseStatus == sampleStatus)
        #expect(store.projects.isEmpty)

        // Create project
        store.send(.createProject(CreateProjectInput(key: "LP", name: "LocalPlan")))
        #expect(store.projects.count == 1)
        #expect(store.selectedProject?.key == "LP")
        #expect(store.columns.count == 2)

        // Create & move issue
        store.send(.createIssue(CreateIssueInput(projectKeyOrID: "LP", title: "Alpha", priority: .high, labels: ["mvp"])))
        #expect(store.issues.count == 1)
        let issueID = try #require(store.selectedIssueID)
        store.send(.moveIssue(idOrKey: issueID, toColumn: "in_progress", position: 2048))
        #expect(store.issues.first?.columnID.hasSuffix("-prog") == true)

        // Checklist, attachment, comment
        store.send(.addChecklistItem(issueIDOrKey: issueID, title: "Verify UI"))
        let itemID = try #require(store.selectedIssueDetail?.checklistItems.first?.id)
        store.send(.toggleChecklistItem(id: itemID, isDone: true))
        #expect(store.selectedIssueDetail?.checklistItems.first?.isDone == true)

        store.send(.attachFile(issueIDOrKey: issueID, fileURL: URL(fileURLWithPath: "/tmp/note.txt")))
        #expect(store.selectedIssueDetail?.attachments.count == 1)
        store.send(.runAttachmentGC)
        #expect(store.lastGCReport?.deletedCount == 1)

        store.send(.addComment(issueIDOrKey: issueID, body: "メモ"))
        #expect(store.selectedIssueDetail?.activities.contains { $0.kind == .comment } == true)

        // Filter
        store.send(.setSearchQuery("NonExistent"))
        #expect(store.issues.isEmpty)
        store.send(.clearFilters)
        #expect(store.issues.count == 1)

        // External DB change reloads workspace
        _ = try repo.createIssue(CreateIssueInput(projectKeyOrID: "LP", title: "From CLI"))
        observer.trigger()
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.issues.count == 2)
    }

    @Test("records error message and clears on dismissError")
    func errorHandling() {
        let store = AppStore { _ in
            WorkspaceSession(
                statusProvider: MockStatusProvider(result: .failure(MockFailure.boom)),
                repository: InMemoryWorkspaceRepository(),
                attachments: MockAttachmentManager(),
                changeObserver: nil
            )
        }
        store.send(.configureDataDirectory(URL(fileURLWithPath: "/tmp/bad", isDirectory: true)))

        #expect(store.databaseStatus == nil)
        #expect(store.errorMessage == "mock failure")

        store.send(.dismissError)
        #expect(store.errorMessage == nil)
    }

    @Test("manages cycles, initiatives, custom fields, saved views, and export/import actions")
    func phase2PlanningAndExportWorkflow() throws {
        let repo = InMemoryWorkspaceRepository()
        let exporter = MockWorkspaceExporter()

        let store = AppStore { _ in
            WorkspaceSession(
                statusProvider: MockStatusProvider(result: .success(self.sampleStatus)),
                repository: repo,
                attachments: MockAttachmentManager(),
                changeObserver: nil,
                exporter: exporter
            )
        }

        store.send(.configureDataDirectory(URL(fileURLWithPath: "/tmp/data", isDirectory: true)))
        store.send(.createProject(CreateProjectInput(key: "LP", name: "LocalPlan")))

        // Cycles: create, filter, rollover
        let d0 = Date(timeIntervalSince1970: 1_796_083_200)
        let d1 = d0.addingTimeInterval(86_400 * 14)
        let d2 = d1.addingTimeInterval(86_400 * 14)
        store.send(.createCycle(name: "S1", description: "", startDate: d0, endDate: d1, status: .active))
        store.send(.createCycle(name: "S2", description: "", startDate: d1, endDate: d2, status: .planned))
        #expect(store.cycles.count == 2)
        let c1ID = store.cycles[0].id
        let c2ID = store.cycles[1].id

        store.send(.createIssue(CreateIssueInput(projectKeyOrID: "LP", title: "Cycle Issue", cycleID: c1ID)))
        let issueID = try #require(store.selectedIssueID)
        store.send(.createIssue(CreateIssueInput(projectKeyOrID: "LP", title: "Backlog Issue")))
        #expect(store.issues.count == 2)

        store.send(.setCycleFilter(c1ID))
        #expect(store.issues.count == 1)
        #expect(store.issues.first?.id == issueID)

        store.send(.rolloverCycle(fromCycleID: c1ID, toCycleID: c2ID))
        #expect(store.statusMessage?.contains("1") == true)
        #expect(store.issues.isEmpty) // c1ID filter no longer matches moved issue
        store.send(.setCycleFilter(c2ID))
        #expect(store.issues.count == 1)
        store.send(.dismissStatusMessage)
        #expect(store.statusMessage == nil)

        // Initiatives: create, filter, delete
        store.send(.setCycleFilter(nil))
        store.send(.createInitiative(name: "Q1 Launch", description: "Launch", status: .active, targetDate: d2))
        let initID = try #require(store.initiatives.first?.id)
        store.send(.updateIssue(idOrKey: issueID, input: UpdateIssueInput(initiativeID: initID)))
        store.send(.setInitiativeFilter(initID))
        #expect(store.issues.count == 1)
        store.send(.deleteInitiative(initID))
        #expect(store.initiatives.isEmpty)
        #expect(store.initiativeFilter == nil)

        // Custom fields: create, set value, delete
        store.send(.createCustomField(name: "Estimate", fieldType: .select, options: ["S", "M", "L"]))
        let fieldID = try #require(store.customFields.first?.id)
        store.send(.selectIssue(issueID))
        store.send(.setCustomFieldValue(issueIDOrKey: issueID, customFieldID: fieldID, valueText: "M"))
        #expect(store.selectedIssueDetail?.customFieldValues.first?.valueText == "M")
        store.send(.deleteCustomField(fieldID))
        #expect(store.customFields.isEmpty)

        // Saved views: save, apply, delete
        store.send(.setViewMode(.timeline))
        store.send(.setPriorityFilter(.high))
        store.send(.saveCurrentView(name: "High Timeline"))
        let saved = try #require(store.savedViews.first)
        store.send(.clearFilters)
        store.send(.setViewMode(.kanban))
        store.send(.applySavedView(saved))
        #expect(store.viewMode == .timeline)
        #expect(store.priorityFilter == .high)
        store.send(.deleteSavedView(saved.id))
        #expect(store.savedViews.isEmpty)

        // Export / Import
        let exportURL = URL(fileURLWithPath: "/tmp/exp", isDirectory: true)
        let importURL = URL(fileURLWithPath: "/tmp/imp", isDirectory: true)
        let mdURL = URL(fileURLWithPath: "/tmp/md", isDirectory: true)
        store.send(.exportJSON(exportURL))
        #expect(exporter.exportedJSONURLs == [exportURL])
        #expect(store.statusMessage?.contains("JSON バックアップ完了") == true)

        store.send(.importJSON(importURL))
        #expect(exporter.importedJSONURLs == [importURL])
        #expect(store.statusMessage?.contains("JSON 復元完了") == true)

        store.send(.exportMarkdown(mdURL))
        #expect(exporter.exportedMarkdownRequests.first?.0 == mdURL)
        #expect(exporter.exportedMarkdownRequests.first?.1 == "LP")
        #expect(store.statusMessage?.contains("Markdown 出力完了") == true)
    }

    @Test("manages Docs, revisions, NoteBoards, and Dashboard metrics")
    func phase3KnowledgeAndDashboardWorkflow() throws {
        let repo = InMemoryWorkspaceRepository()
        let store = AppStore { _ in
            WorkspaceSession(
                statusProvider: MockStatusProvider(result: .success(self.sampleStatus)),
                repository: repo,
                attachments: MockAttachmentManager(),
                changeObserver: nil
            )
        }

        store.send(.configureDataDirectory(URL(fileURLWithPath: "/tmp/data", isDirectory: true)))
        store.send(.createProject(CreateProjectInput(key: "LP", name: "LocalPlan")))

        // Issue for linking & dashboard metrics
        store.send(.createIssue(CreateIssueInput(projectKeyOrID: "LP", title: "Overdue Task", priority: .urgent, dueDate: Date(timeIntervalSinceNow: -86_400 * 2))))
        let issueID = try #require(store.selectedIssueID)

        // Dashboard metrics
        let metrics = store.dashboardMetrics
        #expect(metrics.totalIssues == 1)
        #expect(metrics.openIssues == 1)
        #expect(metrics.overdueIssues == 1)
        #expect(metrics.upcomingDueIssues.map(\.id) == [issueID])

        // Docs create / update / revision restore / link / delete
        store.send(.createDocument(title: "設計書", parentID: nil, bodyMarkdown: "v1"))
        let docID = try #require(store.selectedDocumentID)
        store.send(.updateDocument(id: docID, title: "設計書改", bodyMarkdown: "v2", parentID: nil, clearParent: false))
        #expect(store.selectedDocumentDetail?.document.title == "設計書改")
        let revID = try #require(store.selectedDocumentDetail?.revisions.first?.id)

        store.send(.restoreDocumentRevision(documentID: docID, revisionID: revID))
        #expect(store.selectedDocumentDetail?.document.title == "設計書")
        #expect(store.selectedDocumentDetail?.document.bodyMarkdown == "v1")

        store.send(.linkDocumentIssue(documentID: docID, issueIDOrKey: "LP-1"))
        #expect(store.selectedDocumentDetail?.linkedIssues.map(\.key) == ["LP-1"])
        store.send(.unlinkDocumentIssue(documentID: docID, issueIDOrKey: "LP-1"))
        #expect(store.selectedDocumentDetail?.linkedIssues.isEmpty == true)

        store.send(.deleteDocument(docID))
        #expect(store.documents.isEmpty)
        #expect(store.selectedDocumentID == nil)

        // NoteBoards create / update / delete
        store.send(.createNoteBoard(title: "アイデア"))
        let boardID = try #require(store.selectedNoteBoardID)
        let node = NoteStickyNode(text: "メモ", x: 100, y: 80, colorToken: "blue")
        store.send(.updateNoteBoard(id: boardID, title: nil, nodes: [node]))
        #expect(store.selectedNoteBoard?.nodes.count == 1)
        store.send(.deleteNoteBoard(boardID))
        #expect(store.noteBoards.isEmpty)
    }
}
