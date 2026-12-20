import Foundation

public struct Document: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public var parentID: String?
    public var title: String
    public var bodyMarkdown: String
    public var position: Double
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        projectID: String,
        parentID: String? = nil,
        title: String,
        bodyMarkdown: String = "",
        position: Double = 1024.0,
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.projectID = projectID
        self.parentID = parentID
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.position = position
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct DocumentRevision: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let documentID: String
    public let revisionNumber: Int
    public let title: String
    public let bodyMarkdown: String
    public let createdAt: Date

    public init(
        id: String,
        documentID: String,
        revisionNumber: Int,
        title: String,
        bodyMarkdown: String,
        createdAt: Date
    ) {
        self.id = id
        self.documentID = documentID
        self.revisionNumber = revisionNumber
        self.title = title
        self.bodyMarkdown = bodyMarkdown
        self.createdAt = createdAt
    }
}

public struct DocumentIssueLink: Sendable, Equatable, Codable {
    public let documentID: String
    public let issueID: String

    public init(documentID: String, issueID: String) {
        self.documentID = documentID
        self.issueID = issueID
    }
}

public struct DocumentDetail: Sendable, Equatable, Codable {
    public let document: Document
    public let revisions: [DocumentRevision]
    public let linkedIssues: [Issue]

    public init(
        document: Document,
        revisions: [DocumentRevision],
        linkedIssues: [Issue]
    ) {
        self.document = document
        self.revisions = revisions
        self.linkedIssues = linkedIssues
    }
}

public struct NoteStickyNode: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public var text: String
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var colorToken: String

    public init(
        id: String = UUID().uuidString.lowercased(),
        text: String = "",
        x: Double = 40,
        y: Double = 40,
        width: Double = 220,
        height: Double = 160,
        colorToken: String = "yellow"
    ) {
        self.id = id
        self.text = text
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.colorToken = colorToken
    }
}

public struct NoteBoard: Identifiable, Sendable, Equatable, Codable {
    public let id: String
    public let projectID: String
    public var title: String
    public var nodes: [NoteStickyNode]
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: String,
        projectID: String,
        title: String,
        nodes: [NoteStickyNode] = [],
        createdAt: Date,
        updatedAt: Date
    ) {
        self.id = id
        self.projectID = projectID
        self.title = title
        self.nodes = nodes
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public struct WorkspaceEvent: Identifiable, Sendable, Equatable, Codable {
    public var id: Int64 { seq }
    public let seq: Int64
    public let eventType: String
    public let entityType: String
    public let entityID: String
    public let projectID: String?
    public let payloadJSON: String
    public let createdAt: Date

    public init(
        seq: Int64,
        eventType: String,
        entityType: String,
        entityID: String,
        projectID: String? = nil,
        payloadJSON: String = "{}",
        createdAt: Date
    ) {
        self.seq = seq
        self.eventType = eventType
        self.entityType = entityType
        self.entityID = entityID
        self.projectID = projectID
        self.payloadJSON = payloadJSON
        self.createdAt = createdAt
    }
}

public struct CycleProgressMetric: Identifiable, Sendable, Equatable {
    public var id: String { cycleID }
    public let cycleID: String
    public let cycleName: String
    public let status: CycleStatus
    public let totalIssues: Int
    public let doneIssues: Int
    public let completionRate: Double
    public let endDate: Date

    public init(
        cycleID: String,
        cycleName: String,
        status: CycleStatus,
        totalIssues: Int,
        doneIssues: Int,
        completionRate: Double,
        endDate: Date
    ) {
        self.cycleID = cycleID
        self.cycleName = cycleName
        self.status = status
        self.totalIssues = totalIssues
        self.doneIssues = doneIssues
        self.completionRate = completionRate
        self.endDate = endDate
    }
}

public struct DashboardMetrics: Sendable, Equatable {
    public let totalIssues: Int
    public let openIssues: Int
    public let doneIssues: Int
    public let overdueIssues: Int
    public let completionRate: Double
    public let countsByCategory: [ColumnCategory: Int]
    public let countsByPriority: [IssuePriority: Int]
    public let cycleProgress: [CycleProgressMetric]
    public let upcomingDueIssues: [Issue]

    public init(
        totalIssues: Int,
        openIssues: Int,
        doneIssues: Int,
        overdueIssues: Int,
        completionRate: Double,
        countsByCategory: [ColumnCategory: Int],
        countsByPriority: [IssuePriority: Int],
        cycleProgress: [CycleProgressMetric],
        upcomingDueIssues: [Issue]
    ) {
        self.totalIssues = totalIssues
        self.openIssues = openIssues
        self.doneIssues = doneIssues
        self.overdueIssues = overdueIssues
        self.completionRate = completionRate
        self.countsByCategory = countsByCategory
        self.countsByPriority = countsByPriority
        self.cycleProgress = cycleProgress
        self.upcomingDueIssues = upcomingDueIssues
    }

    public static func compute(
        columns: [ProjectColumn],
        issues: [Issue],
        cycles: [Cycle],
        now: Date = Date()
    ) -> DashboardMetrics {
        let activeIssues = issues.filter { $0.archivedAt == nil }
        let columnCategoryByID = Dictionary(uniqueKeysWithValues: columns.map { ($0.id, $0.category) })

        var countsByCategory: [ColumnCategory: Int] = [:]
        for category in ColumnCategory.allCases {
            countsByCategory[category] = 0
        }
        var countsByPriority: [IssuePriority: Int] = [:]
        for priority in IssuePriority.allCases {
            countsByPriority[priority] = 0
        }

        let startOfToday = Calendar(identifier: .gregorian).startOfDay(for: now)
        var doneCount = 0
        var openCount = 0
        var overdueCount = 0
        var upcomingCandidates: [Issue] = []

        for issue in activeIssues {
            let category = columnCategoryByID[issue.columnID] ?? .backlog
            countsByCategory[category, default: 0] += 1
            countsByPriority[issue.priority, default: 0] += 1

            let isClosed = (category == .done || category == .canceled)
            if category == .done {
                doneCount += 1
            }
            if !isClosed {
                openCount += 1
                if let due = issue.dueDate {
                    if Calendar(identifier: .gregorian).startOfDay(for: due) < startOfToday {
                        overdueCount += 1
                    }
                    upcomingCandidates.append(issue)
                }
            }
        }

        let total = activeIssues.count
        let rate = total > 0 ? Double(doneCount) / Double(total) : 0

        let cycleProgress = cycles.map { cycle in
            let cycleIssues = activeIssues.filter { $0.cycleID == cycle.id }
            let cycleDone = cycleIssues.filter { (columnCategoryByID[$0.columnID] ?? .backlog) == .done }.count
            let cycleRate = cycleIssues.isEmpty ? 0 : Double(cycleDone) / Double(cycleIssues.count)
            return CycleProgressMetric(
                cycleID: cycle.id,
                cycleName: cycle.name,
                status: cycle.status,
                totalIssues: cycleIssues.count,
                doneIssues: cycleDone,
                completionRate: cycleRate,
                endDate: cycle.endDate
            )
        }

        let upcoming = Array(
            upcomingCandidates
                .sorted { lhs, rhs in
                    let lDue = lhs.dueDate ?? .distantFuture
                    let rDue = rhs.dueDate ?? .distantFuture
                    if lDue != rDue { return lDue < rDue }
                    return lhs.number < rhs.number
                }
                .prefix(8)
        )

        return DashboardMetrics(
            totalIssues: total,
            openIssues: openCount,
            doneIssues: doneCount,
            overdueIssues: overdueCount,
            completionRate: rate,
            countsByCategory: countsByCategory,
            countsByPriority: countsByPriority,
            cycleProgress: cycleProgress,
            upcomingDueIssues: upcoming
        )
    }
}
