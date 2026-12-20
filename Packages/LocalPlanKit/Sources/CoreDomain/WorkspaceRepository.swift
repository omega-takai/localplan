import Foundation

public protocol DatabaseChangeNotifying: Sendable {
    func notifyDatabaseDidChange()
}

public protocol WorkspaceRepository: Sendable {
    // Projects
    func createProject(_ input: CreateProjectInput) throws -> Project
    func listProjects(includeArchived: Bool) throws -> [Project]
    func getProject(idOrKey: String) throws -> Project
    func updateProject(idOrKey: String, input: UpdateProjectInput) throws -> Project
    func archiveProject(idOrKey: String) throws -> Project

    // Columns & Issue Types
    func listColumns(projectIDOrKey: String) throws -> [ProjectColumn]
    func createColumn(projectIDOrKey: String, name: String, category: ColumnCategory, colorToken: String) throws -> ProjectColumn
    func updateColumn(id: String, name: String?, category: ColumnCategory?, position: Double?, colorToken: String?) throws -> ProjectColumn
    func deleteColumn(id: String) throws
    func listIssueTypes(projectIDOrKey: String) throws -> [IssueType]

    // Issues
    func createIssue(_ input: CreateIssueInput) throws -> CreateIssueResult
    func listIssues(filter: IssueFilter) throws -> [Issue]
    func getIssueDetail(idOrKey: String) throws -> IssueDetail
    func updateIssue(idOrKey: String, input: UpdateIssueInput) throws -> Issue
    func moveIssue(idOrKey: String, toColumn: String, position: Double?) throws -> Issue
    func deleteIssue(idOrKey: String) throws

    // Labels
    func listLabels(projectIDOrKey: String) throws -> [Label]
    func createLabel(projectIDOrKey: String, name: String, colorToken: String) throws -> Label
    func attachLabel(issueIDOrKey: String, labelNameOrID: String) throws -> Label
    func detachLabel(issueIDOrKey: String, labelNameOrID: String) throws

    // Checklists
    func addChecklistItem(issueIDOrKey: String, title: String) throws -> IssueChecklistItem
    func updateChecklistItem(id: String, title: String?, isDone: Bool?, position: Double?) throws -> IssueChecklistItem
    func deleteChecklistItem(id: String) throws

    // Links
    func addIssueLink(sourceIDOrKey: String, targetIDOrKey: String, kind: IssueLinkKind) throws -> IssueLink
    func deleteIssueLink(id: String) throws

    // Attachments (metadata)
    func addAttachmentMetadata(issueIDOrKey: String, sha256: String, originalName: String, mimeType: String, byteSize: Int64) throws -> IssueAttachment
    func deleteAttachmentMetadata(id: String) throws
    func allReferencedAttachmentSHA256s() throws -> Set<String>

    // Activities / Comments
    func addComment(issueIDOrKey: String, bodyMarkdown: String) throws -> IssueActivity
    func updateComment(id: String, bodyMarkdown: String) throws -> IssueActivity
    func deleteComment(id: String) throws

    // Cycles
    func listCycles(projectIDOrKey: String) throws -> [Cycle]
    func createCycle(
        projectIDOrKey: String,
        name: String,
        description: String,
        startDate: Date,
        endDate: Date,
        status: CycleStatus
    ) throws -> Cycle
    func updateCycle(
        id: String,
        name: String?,
        description: String?,
        startDate: Date?,
        endDate: Date?,
        status: CycleStatus?
    ) throws -> Cycle
    func rolloverCycle(fromCycleID: String, toCycleID: String) throws -> CycleRolloverResult

    // Initiatives
    func listInitiatives() throws -> [Initiative]
    func createInitiative(
        name: String,
        description: String,
        status: InitiativeStatus,
        targetDate: Date?
    ) throws -> Initiative
    func updateInitiative(
        id: String,
        name: String?,
        description: String?,
        status: InitiativeStatus?,
        targetDate: Date?,
        clearTargetDate: Bool
    ) throws -> Initiative
    func deleteInitiative(id: String) throws

    // Custom Fields
    func listCustomFields(projectIDOrKey: String) throws -> [CustomField]
    func createCustomField(
        projectIDOrKey: String,
        name: String,
        fieldType: CustomFieldType,
        options: [String]
    ) throws -> CustomField
    func deleteCustomField(id: String) throws
    func setCustomFieldValue(issueIDOrKey: String, customFieldID: String, valueText: String) throws -> IssueCustomFieldValue

    // Saved Views
    func listSavedViews(projectIDOrKey: String) throws -> [SavedView]
    func saveView(
        projectIDOrKey: String,
        name: String,
        viewMode: WorkspaceViewMode,
        filter: IssueFilter
    ) throws -> SavedView
    func deleteSavedView(id: String) throws

    // Docs
    func listDocuments(projectIDOrKey: String, query: String?) throws -> [Document]
    func getDocumentDetail(id: String) throws -> DocumentDetail
    func createDocument(
        projectIDOrKey: String,
        parentID: String?,
        title: String,
        bodyMarkdown: String
    ) throws -> Document
    func updateDocument(
        id: String,
        title: String?,
        bodyMarkdown: String?,
        parentID: String?,
        clearParent: Bool
    ) throws -> Document
    func restoreDocumentRevision(documentID: String, revisionID: String) throws -> Document
    func deleteDocument(id: String) throws
    func linkDocumentIssue(documentID: String, issueIDOrKey: String) throws
    func unlinkDocumentIssue(documentID: String, issueIDOrKey: String) throws

    // Notes
    func listNoteBoards(projectIDOrKey: String) throws -> [NoteBoard]
    func createNoteBoard(projectIDOrKey: String, title: String) throws -> NoteBoard
    func updateNoteBoard(id: String, title: String?, nodes: [NoteStickyNode]?) throws -> NoteBoard
    func deleteNoteBoard(id: String) throws

    // Workspace Events
    func listWorkspaceEvents(
        afterSeq: Int64,
        projectIDOrKey: String?,
        eventTypes: [String]?,
        limit: Int
    ) throws -> [WorkspaceEvent]
    func latestWorkspaceEventSeq() throws -> Int64
}
