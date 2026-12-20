import Foundation

public enum CycleStatus: String, Sendable, Equatable, Codable, CaseIterable {
    case planned
    case active
    case completed
}

public struct Cycle: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public var name: String
    public var description: String
    public var startDate: Date
    public var endDate: Date
    public var status: CycleStatus
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        projectID: String,
        name: String,
        description: String = "",
        startDate: Date,
        endDate: Date,
        status: CycleStatus = .planned,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.description = description
        self.startDate = startDate
        self.endDate = endDate
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct CycleRolloverResult: Sendable, Equatable, Codable {
    public let fromCycleID: String
    public let toCycleID: String
    public let movedIssueCount: Int

    public init(fromCycleID: String, toCycleID: String, movedIssueCount: Int) {
        self.fromCycleID = fromCycleID
        self.toCycleID = toCycleID
        self.movedIssueCount = movedIssueCount
    }
}

public enum InitiativeStatus: String, Sendable, Equatable, Codable, CaseIterable {
    case planned
    case active
    case completed
    case canceled
}

public struct Initiative: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var name: String
    public var description: String
    public var status: InitiativeStatus
    public var targetDate: Date?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        name: String,
        description: String = "",
        status: InitiativeStatus = .planned,
        targetDate: Date? = nil,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.name = name
        self.description = description
        self.status = status
        self.targetDate = targetDate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum CustomFieldType: String, Sendable, Equatable, Codable, CaseIterable {
    case text
    case number
    case date
    case select
}

public struct CustomField: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public var name: String
    public var fieldType: CustomFieldType
    public var options: [String]
    public var position: Double

    public init(
        id: String,
        projectID: String,
        name: String,
        fieldType: CustomFieldType,
        options: [String] = [],
        position: Double = 1024.0
    ) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.fieldType = fieldType
        self.options = options
        self.position = position
    }
}

public struct IssueCustomFieldValue: Sendable, Equatable, Codable {
    public let issueID: String
    public let customFieldID: String
    public var valueText: String

    public init(issueID: String, customFieldID: String, valueText: String) {
        self.issueID = issueID
        self.customFieldID = customFieldID
        self.valueText = valueText
    }
}

public struct SavedView: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public var name: String
    public var viewMode: WorkspaceViewMode
    public var filter: IssueFilter
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        projectID: String,
        name: String,
        viewMode: WorkspaceViewMode,
        filter: IssueFilter,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.projectID = projectID
        self.name = name
        self.viewMode = viewMode
        self.filter = filter
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
