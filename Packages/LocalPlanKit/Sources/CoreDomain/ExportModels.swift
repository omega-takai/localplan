import Foundation

public struct ExportAttachmentEntry: Sendable, Equatable, Codable {
    public let sha256: String
    public let byteSize: Int64
    public let relativePath: String

    public init(sha256: String, byteSize: Int64, relativePath: String) {
        self.sha256 = sha256
        self.byteSize = byteSize
        self.relativePath = relativePath
    }
}

public struct ExportCounts: Sendable, Equatable, Codable {
    public let projects: Int
    public let columns: Int
    public let issueTypes: Int
    public let cycles: Int
    public let initiatives: Int
    public let customFields: Int
    public let issues: Int
    public let labels: Int
    public let checklistItems: Int
    public let links: Int
    public let attachments: Int
    public let activities: Int
    public let savedViews: Int

    public init(
        projects: Int,
        columns: Int,
        issueTypes: Int,
        cycles: Int,
        initiatives: Int,
        customFields: Int,
        issues: Int,
        labels: Int,
        checklistItems: Int,
        links: Int,
        attachments: Int,
        activities: Int,
        savedViews: Int
    ) {
        self.projects = projects
        self.columns = columns
        self.issueTypes = issueTypes
        self.cycles = cycles
        self.initiatives = initiatives
        self.customFields = customFields
        self.issues = issues
        self.labels = labels
        self.checklistItems = checklistItems
        self.links = links
        self.attachments = attachments
        self.activities = activities
        self.savedViews = savedViews
    }
}

public struct ExportManifest: Sendable, Equatable, Codable {
    public let formatVersion: Int
    public let schemaVersion: String
    public let exportedAt: Date
    public let counts: ExportCounts
    public let attachments: [ExportAttachmentEntry]

    public init(
        formatVersion: Int = 1,
        schemaVersion: String,
        exportedAt: Date,
        counts: ExportCounts,
        attachments: [ExportAttachmentEntry]
    ) {
        self.formatVersion = formatVersion
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.counts = counts
        self.attachments = attachments
    }
}

public struct ExportReport: Sendable, Equatable, Codable {
    public let outputDirectory: String
    public let projectCount: Int
    public let issueCount: Int
    public let attachmentCount: Int
    public let fileCount: Int

    public init(
        outputDirectory: String,
        projectCount: Int,
        issueCount: Int,
        attachmentCount: Int,
        fileCount: Int
    ) {
        self.outputDirectory = outputDirectory
        self.projectCount = projectCount
        self.issueCount = issueCount
        self.attachmentCount = attachmentCount
        self.fileCount = fileCount
    }
}

public struct ImportReport: Sendable, Equatable, Codable {
    public let projectCount: Int
    public let issueCount: Int
    public let attachmentCount: Int

    public init(projectCount: Int, issueCount: Int, attachmentCount: Int) {
        self.projectCount = projectCount
        self.issueCount = issueCount
        self.attachmentCount = attachmentCount
    }
}

public protocol WorkspaceExporting: Sendable {
    func exportJSON(to directoryURL: URL) throws -> ExportReport
    func importJSON(from directoryURL: URL) throws -> ImportReport
    func exportMarkdown(to directoryURL: URL, projectIDOrKey: String?) throws -> ExportReport
}
