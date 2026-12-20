import Foundation

public protocol DatabaseStatusProviding: Sendable {
    func loadStatus() throws -> DatabaseStatus
}

public protocol AttachmentManaging: Sendable {
    func fileURL(forSHA256 sha256: String) -> URL
    func importFile(at sourceURL: URL) throws -> AttachmentImportResult
    func collectGarbage(
        referencedSHA256s: Set<String>,
        gracePeriod: TimeInterval,
        now: Date
    ) throws -> AttachmentGCReport
}

public extension AttachmentManaging {
    func collectGarbage(referencedSHA256s: Set<String>) throws -> AttachmentGCReport {
        try collectGarbage(referencedSHA256s: referencedSHA256s, gracePeriod: 86_400, now: Date())
    }
}

public protocol DatabaseChangeObserving: Sendable {
    func start(onChange: @escaping @Sendable () -> Void)
    func stop()
}

public struct WorkspaceSession: Sendable {
    public let statusProvider: any DatabaseStatusProviding
    public let repository: any WorkspaceRepository
    public let attachments: any AttachmentManaging
    public let changeObserver: (any DatabaseChangeObserving)?
    public let exporter: (any WorkspaceExporting)?

    public init(
        statusProvider: any DatabaseStatusProviding,
        repository: any WorkspaceRepository,
        attachments: any AttachmentManaging,
        changeObserver: (any DatabaseChangeObserving)? = nil,
        exporter: (any WorkspaceExporting)? = nil
    ) {
        self.statusProvider = statusProvider
        self.repository = repository
        self.attachments = attachments
        self.changeObserver = changeObserver
        self.exporter = exporter
    }
}

public enum WorkspaceViewMode: String, Sendable, Equatable, Codable, CaseIterable {
    case kanban
    case table
    case timeline
    case calendar
    case docs
    case notes
    case dashboard

    public var title: String {
        switch self {
        case .kanban: return "Kanban"
        case .table: return "Table"
        case .timeline: return "Timeline"
        case .calendar: return "Calendar"
        case .docs: return "Docs"
        case .notes: return "Notes"
        case .dashboard: return "Dashboard"
        }
    }

    public var systemImageName: String {
        switch self {
        case .kanban: return "rectangle.split.3x1"
        case .table: return "tablecells"
        case .timeline: return "calendar.day.timeline.left"
        case .calendar: return "calendar"
        case .docs: return "doc.text"
        case .notes: return "note.text"
        case .dashboard: return "chart.bar"
        }
    }

    public var isIssueView: Bool {
        switch self {
        case .kanban, .table, .timeline, .calendar: return true
        case .docs, .notes, .dashboard: return false
        }
    }
}

public enum AppAction: Sendable, Equatable {
    // Lifecycle & sync
    case configureDataDirectory(URL)
    case refreshStatus
    case refreshWorkspace
    case externalDatabaseDidChange
    case dismissError
    case dismissStatusMessage

    // Projects
    case selectProject(String?)
    case createProject(CreateProjectInput)
    case archiveProject(String)

    // View & filters
    case setViewMode(WorkspaceViewMode)
    case setSearchQuery(String)
    case setPriorityFilter(IssuePriority?)
    case setLabelFilter(String?)
    case setCycleFilter(String?)
    case setInitiativeFilter(String?)
    case setIncludeArchived(Bool)
    case clearFilters

    // Planning (Cycles, Initiatives, Custom Fields, Saved Views)
    case createCycle(name: String, description: String, startDate: Date, endDate: Date, status: CycleStatus)
    case rolloverCycle(fromCycleID: String, toCycleID: String)
    case createInitiative(name: String, description: String, status: InitiativeStatus, targetDate: Date?)
    case deleteInitiative(String)
    case createCustomField(name: String, fieldType: CustomFieldType, options: [String])
    case deleteCustomField(String)
    case setCustomFieldValue(issueIDOrKey: String, customFieldID: String, valueText: String)
    case saveCurrentView(name: String)
    case applySavedView(SavedView)
    case deleteSavedView(String)

    // Export / Import
    case exportJSON(URL)
    case importJSON(URL)
    case exportMarkdown(URL)

    // Issues
    case selectIssue(String?)
    case createIssue(CreateIssueInput)
    case updateIssue(idOrKey: String, input: UpdateIssueInput)
    case moveIssue(idOrKey: String, toColumn: String, position: Double?)
    case deleteIssue(String)

    // Labels
    case attachLabel(issueIDOrKey: String, name: String)
    case detachLabel(issueIDOrKey: String, labelID: String)

    // Checklists
    case addChecklistItem(issueIDOrKey: String, title: String)
    case toggleChecklistItem(id: String, isDone: Bool)
    case deleteChecklistItem(id: String)

    // Links
    case addIssueLink(sourceIDOrKey: String, targetIDOrKey: String, kind: IssueLinkKind)
    case deleteIssueLink(id: String)

    // Attachments
    case attachFile(issueIDOrKey: String, fileURL: URL)
    case deleteAttachment(id: String)
    case runAttachmentGC

    // Comments
    case addComment(issueIDOrKey: String, body: String)
    case deleteComment(id: String)

    // Docs
    case selectDocument(String?)
    case setDocumentSearchQuery(String)
    case createDocument(title: String, parentID: String?, bodyMarkdown: String)
    case updateDocument(id: String, title: String?, bodyMarkdown: String?, parentID: String?, clearParent: Bool)
    case restoreDocumentRevision(documentID: String, revisionID: String)
    case deleteDocument(String)
    case linkDocumentIssue(documentID: String, issueIDOrKey: String)
    case unlinkDocumentIssue(documentID: String, issueIDOrKey: String)

    // Notes
    case selectNoteBoard(String?)
    case createNoteBoard(title: String)
    case updateNoteBoard(id: String, title: String?, nodes: [NoteStickyNode]?)
    case deleteNoteBoard(String)

    // Sheets / overlays
    case setQuickInputPresented(Bool)
    case setCreateProjectPresented(Bool)
}
