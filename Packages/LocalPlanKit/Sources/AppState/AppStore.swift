import CoreDomain
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
public final class AppStore {
    // Connection & status
    public private(set) var dataDirectoryURL: URL?
    public private(set) var databaseStatus: DatabaseStatus?
    public private(set) var errorMessage: String?
    public private(set) var lastGCReport: AttachmentGCReport?

    // Workspace data
    public private(set) var projects: [Project] = []
    public private(set) var selectedProjectID: String?
    public private(set) var columns: [ProjectColumn] = []
    public private(set) var issueTypes: [IssueType] = []
    public private(set) var labels: [Label] = []
    public private(set) var issues: [Issue] = []

    // Selection & detail
    public private(set) var selectedIssueID: String?
    public private(set) var selectedIssueDetail: IssueDetail?

    // View & filters
    public var viewMode: WorkspaceViewMode = .kanban
    public var searchQuery: String = ""
    public var priorityFilter: IssuePriority?
    public var labelFilter: String?
    public var includeArchived: Bool = false

    // UI state
    public var isInspectorPresented: Bool = true
    public var isQuickInputPresented: Bool = false
    public var isCreateProjectPresented: Bool = false

    private let sessionFactory: @Sendable (URL) throws -> WorkspaceSession
    private var session: WorkspaceSession?

    public init(
        sessionFactory: @escaping @Sendable (URL) throws -> WorkspaceSession
    ) {
        self.sessionFactory = sessionFactory
    }

    public var selectedProject: Project? {
        guard let selectedProjectID else { return nil }
        return projects.first { $0.id == selectedProjectID }
    }

    public func issues(inColumnID columnID: String) -> [Issue] {
        issues
            .filter { $0.columnID == columnID }
            .sorted {
                if $0.position != $1.position { return $0.position < $1.position }
                return $0.number < $1.number
            }
    }

    public func column(forID columnID: String) -> ProjectColumn? {
        columns.first { $0.id == columnID }
    }

    public func loadIssueDetail(idOrKey: String) -> IssueDetail? {
        guard let session else { return nil }
        return try? session.repository.getIssueDetail(idOrKey: idOrKey)
    }

    public func attachmentFileURL(forSHA256 sha256: String) -> URL? {
        session?.attachments.fileURL(forSHA256: sha256)
    }

    public func send(_ action: AppAction) {
        switch action {
        case .configureDataDirectory(let url):
            configureDirectory(url)
        case .refreshStatus:
            refreshStatus()
        case .refreshWorkspace, .externalDatabaseDidChange:
            refreshWorkspace()
        case .dismissError:
            errorMessage = nil

        case .selectProject(let projectID):
            selectedProjectID = projectID
            selectedIssueID = nil
            selectedIssueDetail = nil
            reloadSelectedProjectData()
        case .createProject(let input):
            performWrite { repo in
                let project = try repo.createProject(input)
                self.isCreateProjectPresented = false
                self.selectedProjectID = project.id
                self.selectedIssueID = nil
                self.selectedIssueDetail = nil
            }
        case .archiveProject(let idOrKey):
            performWrite { repo in
                let archived = try repo.archiveProject(idOrKey: idOrKey)
                if self.selectedProjectID == archived.id {
                    self.selectedProjectID = nil
                    self.selectedIssueID = nil
                    self.selectedIssueDetail = nil
                }
            }

        case .setViewMode(let mode):
            viewMode = mode
        case .setSearchQuery(let query):
            searchQuery = query
            reloadIssues()
        case .setPriorityFilter(let priority):
            priorityFilter = priority
            reloadIssues()
        case .setLabelFilter(let label):
            labelFilter = label
            reloadIssues()
        case .setIncludeArchived(let include):
            includeArchived = include
            reloadIssues()
        case .clearFilters:
            searchQuery = ""
            priorityFilter = nil
            labelFilter = nil
            includeArchived = false
            reloadIssues()

        case .selectIssue(let issueID):
            selectedIssueID = issueID
            reloadSelectedIssueDetail()
            if issueID != nil {
                isInspectorPresented = true
            }
        case .createIssue(let input):
            performWrite { repo in
                let result = try repo.createIssue(input)
                self.selectedIssueID = result.issue.id
                self.isQuickInputPresented = false
            }
        case .updateIssue(let idOrKey, let input):
            performWrite { repo in
                let updated = try repo.updateIssue(idOrKey: idOrKey, input: input)
                if self.selectedIssueID == updated.id {
                    self.selectedIssueID = updated.id
                }
            }
        case .moveIssue(let idOrKey, let toColumn, let position):
            performWrite { repo in
                _ = try repo.moveIssue(idOrKey: idOrKey, toColumn: toColumn, position: position)
            }
        case .deleteIssue(let idOrKey):
            performWrite { repo in
                let detail = try? repo.getIssueDetail(idOrKey: idOrKey)
                try repo.deleteIssue(idOrKey: idOrKey)
                if let deletedID = detail?.issue.id, self.selectedIssueID == deletedID {
                    self.selectedIssueID = nil
                    self.selectedIssueDetail = nil
                }
            }

        case .attachLabel(let issueIDOrKey, let name):
            performWrite { repo in
                _ = try repo.attachLabel(issueIDOrKey: issueIDOrKey, labelNameOrID: name)
            }
        case .detachLabel(let issueIDOrKey, let labelID):
            performWrite { repo in
                try repo.detachLabel(issueIDOrKey: issueIDOrKey, labelNameOrID: labelID)
            }

        case .addChecklistItem(let issueIDOrKey, let title):
            performWrite { repo in
                _ = try repo.addChecklistItem(issueIDOrKey: issueIDOrKey, title: title)
            }
        case .toggleChecklistItem(let id, let isDone):
            performWrite { repo in
                _ = try repo.updateChecklistItem(id: id, title: nil, isDone: isDone, position: nil)
            }
        case .deleteChecklistItem(let id):
            performWrite { repo in
                try repo.deleteChecklistItem(id: id)
            }

        case .addIssueLink(let sourceIDOrKey, let targetIDOrKey, let kind):
            performWrite { repo in
                _ = try repo.addIssueLink(sourceIDOrKey: sourceIDOrKey, targetIDOrKey: targetIDOrKey, kind: kind)
            }
        case .deleteIssueLink(let id):
            performWrite { repo in
                try repo.deleteIssueLink(id: id)
            }

        case .attachFile(let issueIDOrKey, let fileURL):
            attachFile(issueIDOrKey: issueIDOrKey, fileURL: fileURL)
        case .deleteAttachment(let id):
            performWrite { repo in
                try repo.deleteAttachmentMetadata(id: id)
            }
        case .runAttachmentGC:
            runAttachmentGC()

        case .addComment(let issueIDOrKey, let body):
            performWrite { repo in
                _ = try repo.addComment(issueIDOrKey: issueIDOrKey, bodyMarkdown: body)
            }
        case .deleteComment(let id):
            performWrite { repo in
                try repo.deleteComment(id: id)
            }

        case .setQuickInputPresented(let presented):
            isQuickInputPresented = presented
        case .setCreateProjectPresented(let presented):
            isCreateProjectPresented = presented
        }
    }

    // MARK: - Private helpers

    private func configureDirectory(_ url: URL) {
        session?.changeObserver?.stop()

        do {
            let newSession = try sessionFactory(url)
            let status = try newSession.statusProvider.loadStatus()

            self.dataDirectoryURL = url.standardizedFileURL
            self.session = newSession
            self.databaseStatus = status
            self.errorMessage = nil

            newSession.changeObserver?.start { [weak self] in
                Task { @MainActor [weak self] in
                    self?.send(.externalDatabaseDidChange)
                }
            }

            refreshWorkspace()
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func refreshStatus() {
        guard let session else { return }
        do {
            self.databaseStatus = try session.statusProvider.loadStatus()
            self.errorMessage = nil
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func refreshWorkspace() {
        guard let session else { return }
        do {
            self.databaseStatus = try session.statusProvider.loadStatus()
            self.projects = try session.repository.listProjects(includeArchived: false)

            if let currentID = selectedProjectID, projects.contains(where: { $0.id == currentID }) {
                // 既存の選択を維持
            } else {
                selectedProjectID = projects.first?.id
                selectedIssueID = nil
                selectedIssueDetail = nil
            }

            reloadSelectedProjectData()
            self.errorMessage = nil
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func reloadSelectedProjectData() {
        guard let session, let selectedProjectID else {
            columns = []
            issueTypes = []
            labels = []
            issues = []
            selectedIssueDetail = nil
            return
        }

        do {
            columns = try session.repository.listColumns(projectIDOrKey: selectedProjectID)
            issueTypes = try session.repository.listIssueTypes(projectIDOrKey: selectedProjectID)
            labels = try session.repository.listLabels(projectIDOrKey: selectedProjectID)
            reloadIssues()
            reloadSelectedIssueDetail()
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func reloadIssues() {
        guard let session, let selectedProjectID else {
            issues = []
            return
        }

        do {
            let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            let filter = IssueFilter(
                projectKeyOrID: selectedProjectID,
                columnIdentifier: nil,
                priority: priorityFilter,
                labelNameOrID: labelFilter,
                query: trimmedQuery.isEmpty ? nil : trimmedQuery,
                includeArchived: includeArchived
            )
            issues = try session.repository.listIssues(filter: filter)
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func reloadSelectedIssueDetail() {
        guard let session, let selectedIssueID else {
            selectedIssueDetail = nil
            return
        }

        do {
            selectedIssueDetail = try session.repository.getIssueDetail(idOrKey: selectedIssueID)
        } catch {
            selectedIssueDetail = nil
        }
    }

    private func performWrite(_ operation: (any WorkspaceRepository) throws -> Void) {
        guard let session else {
            errorMessage = "共有データディレクトリが未設定です。"
            return
        }
        do {
            try operation(session.repository)
            errorMessage = nil
            refreshWorkspace()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func attachFile(issueIDOrKey: String, fileURL: URL) {
        guard let session else {
            errorMessage = "共有データディレクトリが未設定です。"
            return
        }

        let didAccess = fileURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                fileURL.stopAccessingSecurityScopedResource()
            }
        }

        do {
            let imported = try session.attachments.importFile(at: fileURL)
            let mimeType = UTType(filenameExtension: fileURL.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            _ = try session.repository.addAttachmentMetadata(
                issueIDOrKey: issueIDOrKey,
                sha256: imported.sha256,
                originalName: fileURL.lastPathComponent,
                mimeType: mimeType,
                byteSize: imported.byteSize
            )
            errorMessage = nil
            refreshWorkspace()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runAttachmentGC() {
        guard let session else { return }
        do {
            let referenced = try session.repository.allReferencedAttachmentSHA256s()
            lastGCReport = try session.attachments.collectGarbage(referencedSHA256s: referenced)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
