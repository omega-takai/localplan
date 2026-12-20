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

    public init(
        statusProvider: any DatabaseStatusProviding,
        repository: any WorkspaceRepository,
        attachments: any AttachmentManaging,
        changeObserver: (any DatabaseChangeObserving)? = nil
    ) {
        self.statusProvider = statusProvider
        self.repository = repository
        self.attachments = attachments
        self.changeObserver = changeObserver
    }
}

public enum WorkspaceViewMode: String, Sendable, Equatable, Codable, CaseIterable {
    case kanban
    case table
    case timeline
    case calendar

    public var title: String {
        switch self {
        case .kanban: return "Kanban"
        case .table: return "Table"
        case .timeline: return "Timeline"
        case .calendar: return "Calendar"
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

    // Projects
    case selectProject(String?)
    case createProject(CreateProjectInput)
    case archiveProject(String)

    // View & filters
    case setViewMode(WorkspaceViewMode)
    case setSearchQuery(String)
    case setPriorityFilter(IssuePriority?)
    case setLabelFilter(String?)
    case setIncludeArchived(Bool)
    case clearFilters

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

    // Sheets / overlays
    case setQuickInputPresented(Bool)
    case setCreateProjectPresented(Bool)
}
