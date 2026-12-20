import Foundation

public enum ColumnCategory: String, Sendable, Equatable, Codable, CaseIterable {
    case backlog
    case todo
    case inProgress = "in_progress"
    case done
    case canceled
}

public enum IssuePriority: Int, Sendable, Equatable, Codable, CaseIterable, Comparable {
    case none = 0
    case low = 1
    case medium = 2
    case high = 3
    case urgent = 4

    public static func < (lhs: IssuePriority, rhs: IssuePriority) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public var label: String {
        switch self {
        case .none: return "none"
        case .low: return "low"
        case .medium: return "medium"
        case .high: return "high"
        case .urgent: return "urgent"
        }
    }

    public init?(label: String) {
        switch label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "none", "0": self = .none
        case "low", "1": self = .low
        case "medium", "2": self = .medium
        case "high", "3": self = .high
        case "urgent", "4": self = .urgent
        default: return nil
        }
    }
}

public enum IssueLinkKind: String, Sendable, Equatable, Codable, CaseIterable {
    case blocks
    case relates
    case duplicates
}

public enum IssueActivityKind: String, Sendable, Equatable, Codable, CaseIterable {
    case comment
    case created
    case statusChanged = "status_changed"
    case updated
}

public struct Project: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var key: String
    public var name: String
    public var description: String
    public var nextIssueNumber: Int
    public var isArchived: Bool
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        key: String,
        name: String,
        description: String,
        nextIssueNumber: Int,
        isArchived: Bool,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.key = key
        self.name = name
        self.description = description
        self.nextIssueNumber = nextIssueNumber
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct ProjectColumn: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public var name: String
    public var category: ColumnCategory
    public var position: Double
    public var colorToken: String

    public init(
        id: String,
        projectID: String,
        name: String,
        category: ColumnCategory,
        position: Double,
        colorToken: String
    ) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.category = category
        self.position = position
        self.colorToken = colorToken
    }
}

public struct IssueType: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public var name: String
    public var iconName: String
    public var colorToken: String
    public var isDefault: Bool

    public init(
        id: String,
        projectID: String,
        name: String,
        iconName: String,
        colorToken: String,
        isDefault: Bool
    ) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.iconName = iconName
        self.colorToken = colorToken
        self.isDefault = isDefault
    }
}

public struct Issue: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public let projectKey: String
    public let number: Int
    public var columnID: String
    public var issueTypeID: String?
    public var parentID: String?
    public var title: String
    public var bodyMarkdown: String
    public var priority: IssuePriority
    public var startDate: Date?
    public var dueDate: Date?
    public var cycleID: String?
    public var initiativeID: String?
    public var position: Double
    public let createdAt: Date
    public var updatedAt: Date
    public var archivedAt: Date?

    public var key: String {
        "\(projectKey)-\(number)"
    }

    public init(
        id: String,
        projectID: String,
        projectKey: String,
        number: Int,
        columnID: String,
        issueTypeID: String? = nil,
        parentID: String? = nil,
        title: String,
        bodyMarkdown: String = "",
        priority: IssuePriority = .none,
        startDate: Date? = nil,
        dueDate: Date? = nil,
        cycleID: String? = nil,
        initiativeID: String? = nil,
        position: Double = 1024.0,
        createdAt: Date,
        updatedAt: Date,
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.projectID = projectID
        self.projectKey = projectKey
        self.number = number
        self.columnID = columnID
        self.issueTypeID = issueTypeID
        self.parentID = parentID
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.priority = priority
        self.startDate = startDate
        self.dueDate = dueDate
        self.cycleID = cycleID
        self.initiativeID = initiativeID
        self.position = position
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.archivedAt = archivedAt
    }
}

public struct Label: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public var name: String
    public var colorToken: String

    public init(id: String, projectID: String, name: String, colorToken: String) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.colorToken = colorToken
    }
}

public struct IssueChecklistItem: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let issueID: String
    public var title: String
    public var isDone: Bool
    public var position: Double

    public init(id: String, issueID: String, title: String, isDone: Bool, position: Double) {
        self.id = id
        self.issueID = issueID
        self.title = title
        self.isDone = isDone
        self.position = position
    }
}

public struct IssueLink: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let sourceIssueID: String
    public let targetIssueID: String
    public let kind: IssueLinkKind

    public init(id: String, sourceIssueID: String, targetIssueID: String, kind: IssueLinkKind) {
        self.id = id
        self.sourceIssueID = sourceIssueID
        self.targetIssueID = targetIssueID
        self.kind = kind
    }
}

public struct IssueAttachment: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let issueID: String
    public let sha256: String
    public let originalName: String
    public let mimeType: String
    public let byteSize: Int64
    public let createdAt: Date

    public init(
        id: String,
        issueID: String,
        sha256: String,
        originalName: String,
        mimeType: String,
        byteSize: Int64,
        createdAt: Date
    ) {
        self.id = id
        self.issueID = issueID
        self.sha256 = sha256
        self.originalName = originalName
        self.mimeType = mimeType
        self.byteSize = byteSize
        self.createdAt = createdAt
    }
}

public struct IssueActivity: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let issueID: String
    public let kind: IssueActivityKind
    public var bodyMarkdown: String
    public var metadataJSON: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        issueID: String,
        kind: IssueActivityKind,
        bodyMarkdown: String,
        metadataJSON: String? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.issueID = issueID
        self.kind = kind
        self.bodyMarkdown = bodyMarkdown
        self.metadataJSON = metadataJSON
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct IssueDetail: Sendable, Equatable, Codable {
    public let issue: Issue
    public let labels: [Label]
    public let checklistItems: [IssueChecklistItem]
    public let links: [IssueLink]
    public let attachments: [IssueAttachment]
    public let activities: [IssueActivity]
    public let subtasks: [Issue]
    public let customFieldValues: [IssueCustomFieldValue]

    public init(
        issue: Issue,
        labels: [Label],
        checklistItems: [IssueChecklistItem],
        links: [IssueLink],
        attachments: [IssueAttachment],
        activities: [IssueActivity],
        subtasks: [Issue],
        customFieldValues: [IssueCustomFieldValue] = []
    ) {
        self.issue = issue
        self.labels = labels
        self.checklistItems = checklistItems
        self.links = links
        self.attachments = attachments
        self.activities = activities
        self.subtasks = subtasks
        self.customFieldValues = customFieldValues
    }
}

public struct IssueFilter: Sendable, Equatable, Codable {
    public var projectKeyOrID: String?
    public var columnIdentifier: String?
    public var priority: IssuePriority?
    public var labelNameOrID: String?
    public var cycleID: String?
    public var initiativeID: String?
    public var query: String?
    public var includeArchived: Bool
    public var limit: Int?
    public var offset: Int?

    public init(
        projectKeyOrID: String? = nil,
        columnIdentifier: String? = nil,
        priority: IssuePriority? = nil,
        labelNameOrID: String? = nil,
        cycleID: String? = nil,
        initiativeID: String? = nil,
        query: String? = nil,
        includeArchived: Bool = false,
        limit: Int? = nil,
        offset: Int? = nil
    ) {
        self.projectKeyOrID = projectKeyOrID
        self.columnIdentifier = columnIdentifier
        self.priority = priority
        self.labelNameOrID = labelNameOrID
        self.cycleID = cycleID
        self.initiativeID = initiativeID
        self.query = query
        self.includeArchived = includeArchived
        self.limit = limit
        self.offset = offset
    }
}

public struct CreateProjectInput: Sendable, Equatable, Codable {
    public let key: String
    public let name: String
    public let description: String

    public init(key: String, name: String, description: String = "") {
        self.key = key
        self.name = name
        self.description = description
    }
}

public struct UpdateProjectInput: Sendable, Equatable, Codable {
    public var name: String?
    public var description: String?
    public var isArchived: Bool?

    public init(name: String? = nil, description: String? = nil, isArchived: Bool? = nil) {
        self.name = name
        self.description = description
        self.isArchived = isArchived
    }
}

public struct CreateIssueInput: Sendable, Equatable, Codable {
    public let projectKeyOrID: String
    public let title: String
    public let bodyMarkdown: String
    public let columnIdentifier: String?
    public let issueTypeID: String?
    public let parentIDOrKey: String?
    public let priority: IssuePriority
    public let startDate: Date?
    public let dueDate: Date?
    public let cycleID: String?
    public let initiativeID: String?
    public let labels: [String]
    public let idempotencyKey: String?

    public init(
        projectKeyOrID: String,
        title: String,
        bodyMarkdown: String = "",
        columnIdentifier: String? = nil,
        issueTypeID: String? = nil,
        parentIDOrKey: String? = nil,
        priority: IssuePriority = .none,
        startDate: Date? = nil,
        dueDate: Date? = nil,
        cycleID: String? = nil,
        initiativeID: String? = nil,
        labels: [String] = [],
        idempotencyKey: String? = nil
    ) {
        self.projectKeyOrID = projectKeyOrID
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.columnIdentifier = columnIdentifier
        self.issueTypeID = issueTypeID
        self.parentIDOrKey = parentIDOrKey
        self.priority = priority
        self.startDate = startDate
        self.dueDate = dueDate
        self.cycleID = cycleID
        self.initiativeID = initiativeID
        self.labels = labels
        self.idempotencyKey = idempotencyKey
    }
}

public struct UpdateIssueInput: Sendable, Equatable, Codable {
    public var title: String?
    public var bodyMarkdown: String?
    public var columnIdentifier: String?
    public var issueTypeID: String?
    public var clearIssueType: Bool
    public var parentIDOrKey: String?
    public var clearParent: Bool
    public var priority: IssuePriority?
    public var startDate: Date?
    public var clearStartDate: Bool
    public var dueDate: Date?
    public var clearDueDate: Bool
    public var cycleID: String?
    public var clearCycle: Bool
    public var initiativeID: String?
    public var clearInitiative: Bool
    public var position: Double?
    public var isArchived: Bool?

    public init(
        title: String? = nil,
        bodyMarkdown: String? = nil,
        columnIdentifier: String? = nil,
        issueTypeID: String? = nil,
        clearIssueType: Bool = false,
        parentIDOrKey: String? = nil,
        clearParent: Bool = false,
        priority: IssuePriority? = nil,
        startDate: Date? = nil,
        clearStartDate: Bool = false,
        dueDate: Date? = nil,
        clearDueDate: Bool = false,
        cycleID: String? = nil,
        clearCycle: Bool = false,
        initiativeID: String? = nil,
        clearInitiative: Bool = false,
        position: Double? = nil,
        isArchived: Bool? = nil
    ) {
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.columnIdentifier = columnIdentifier
        self.issueTypeID = issueTypeID
        self.clearIssueType = clearIssueType
        self.parentIDOrKey = parentIDOrKey
        self.clearParent = clearParent
        self.priority = priority
        self.startDate = startDate
        self.clearStartDate = clearStartDate
        self.dueDate = dueDate
        self.clearDueDate = clearDueDate
        self.cycleID = cycleID
        self.clearCycle = clearCycle
        self.initiativeID = initiativeID
        self.clearInitiative = clearInitiative
        self.position = position
        self.isArchived = isArchived
    }
}

public struct CreateIssueResult: Sendable, Equatable, Codable {
    public let issue: Issue
    public let deduplicated: Bool

    public init(issue: Issue, deduplicated: Bool) {
        self.issue = issue
        self.deduplicated = deduplicated
    }
}

public struct AttachmentImportResult: Sendable, Equatable, Codable {
    public let sha256: String
    public let byteSize: Int64
    public let deduplicated: Bool
    public let storedPath: String

    public init(sha256: String, byteSize: Int64, deduplicated: Bool, storedPath: String) {
        self.sha256 = sha256
        self.byteSize = byteSize
        self.deduplicated = deduplicated
        self.storedPath = storedPath
    }
}

public struct AttachmentGCReport: Sendable, Equatable, Codable {
    public let deletedCount: Int
    public let freedBytes: Int64
    public let skippedWithinGraceCount: Int

    public init(deletedCount: Int, freedBytes: Int64, skippedWithinGraceCount: Int) {
        self.deletedCount = deletedCount
        self.freedBytes = freedBytes
        self.skippedWithinGraceCount = skippedWithinGraceCount
    }
}

public enum DomainError: Error, Sendable, Equatable, LocalizedError {
    case notFound(String)
    case conflict(String)
    case invalidInput(String)
    case selfLinkNotAllowed
    case idempotencyConflict(String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let message): return message
        case .conflict(let message): return message
        case .invalidInput(let message): return message
        case .selfLinkNotAllowed: return "Issue は自分自身にリンクできません。"
        case .idempotencyConflict(let message): return message
        }
    }

    public var errorCode: String {
        switch self {
        case .notFound: return "not_found"
        case .conflict: return "conflict"
        case .invalidInput: return "invalid_input"
        case .selfLinkNotAllowed: return "self_link_not_allowed"
        case .idempotencyConflict: return "idempotency_conflict"
        }
    }
}
