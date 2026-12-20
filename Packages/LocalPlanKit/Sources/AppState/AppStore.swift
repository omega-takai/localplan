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
    public private(set) var statusMessage: String?
    public private(set) var lastGCReport: AttachmentGCReport?

    // Workspace data
    public private(set) var projects: [Project] = []
    public private(set) var selectedProjectID: String?
    public private(set) var columns: [ProjectColumn] = []
    public private(set) var issueTypes: [IssueType] = []
    public private(set) var labels: [Label] = []
    public private(set) var cycles: [Cycle] = []
    public private(set) var initiatives: [Initiative] = []
    public private(set) var customFields: [CustomField] = []
    public private(set) var savedViews: [SavedView] = []
    public private(set) var issues: [Issue] = []
    public private(set) var documents: [Document] = []
    public private(set) var noteBoards: [NoteBoard] = []

    // Selection & detail
    public private(set) var selectedIssueID: String?
    public private(set) var selectedIssueDetail: IssueDetail?
    public private(set) var selectedDocumentID: String?
    public private(set) var selectedDocumentDetail: DocumentDetail?
    public private(set) var selectedNoteBoardID: String?

    // View & filters
    public var viewMode: WorkspaceViewMode = .kanban
    public var searchQuery: String = ""
    public var documentSearchQuery: String = ""
    public var priorityFilter: IssuePriority?
    public var labelFilter: String?
    public var cycleFilter: String?
    public var initiativeFilter: String?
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

    public var selectedNoteBoard: NoteBoard? {
        guard let selectedNoteBoardID else { return noteBoards.first }
        return noteBoards.first { $0.id == selectedNoteBoardID }
    }

    public var dashboardMetrics: DashboardMetrics {
        DashboardMetrics.compute(columns: columns, issues: issues, cycles: cycles)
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
        case .dismissStatusMessage:
            statusMessage = nil

        case .selectProject(let projectID):
            selectedProjectID = projectID
            selectedIssueID = nil
            selectedIssueDetail = nil
            selectedDocumentID = nil
            selectedDocumentDetail = nil
            selectedNoteBoardID = nil
            cycleFilter = nil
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
        case .setCycleFilter(let cycleID):
            cycleFilter = cycleID
            reloadIssues()
        case .setInitiativeFilter(let initiativeID):
            initiativeFilter = initiativeID
            reloadIssues()
        case .setIncludeArchived(let include):
            includeArchived = include
            reloadIssues()
        case .clearFilters:
            searchQuery = ""
            priorityFilter = nil
            labelFilter = nil
            cycleFilter = nil
            initiativeFilter = nil
            includeArchived = false
            reloadIssues()

        case .createCycle(let name, let description, let startDate, let endDate, let status):
            guard let projectID = selectedProjectID else {
                errorMessage = "プロジェクトが選択されていません。"
                return
            }
            performWrite { repo in
                _ = try repo.createCycle(
                    projectIDOrKey: projectID,
                    name: name,
                    description: description,
                    startDate: startDate,
                    endDate: endDate,
                    status: status
                )
            }
        case .rolloverCycle(let fromCycleID, let toCycleID):
            performWrite { repo in
                let result = try repo.rolloverCycle(fromCycleID: fromCycleID, toCycleID: toCycleID)
                self.statusMessage = "\(result.movedIssueCount) 件の未完了 Issue を移動しました。"
            }
        case .createInitiative(let name, let description, let status, let targetDate):
            performWrite { repo in
                _ = try repo.createInitiative(
                    name: name,
                    description: description,
                    status: status,
                    targetDate: targetDate
                )
            }
        case .deleteInitiative(let id):
            performWrite { repo in
                try repo.deleteInitiative(id: id)
                if self.initiativeFilter == id {
                    self.initiativeFilter = nil
                }
            }
        case .createCustomField(let name, let fieldType, let options):
            guard let projectID = selectedProjectID else {
                errorMessage = "プロジェクトが選択されていません。"
                return
            }
            performWrite { repo in
                _ = try repo.createCustomField(
                    projectIDOrKey: projectID,
                    name: name,
                    fieldType: fieldType,
                    options: options
                )
            }
        case .deleteCustomField(let id):
            performWrite { repo in
                try repo.deleteCustomField(id: id)
            }
        case .setCustomFieldValue(let issueIDOrKey, let customFieldID, let valueText):
            performWrite { repo in
                _ = try repo.setCustomFieldValue(
                    issueIDOrKey: issueIDOrKey,
                    customFieldID: customFieldID,
                    valueText: valueText
                )
            }
        case .saveCurrentView(let name):
            guard let projectID = selectedProjectID else {
                errorMessage = "プロジェクトが選択されていません。"
                return
            }
            let currentFilter = currentIssueFilter(forProjectID: projectID)
            let currentMode = viewMode
            performWrite { repo in
                _ = try repo.saveView(
                    projectIDOrKey: projectID,
                    name: name,
                    viewMode: currentMode,
                    filter: currentFilter
                )
                self.statusMessage = "ビュー「\(name)」を保存しました。"
            }
        case .applySavedView(let view):
            if selectedProjectID != view.projectID {
                selectedProjectID = view.projectID
                selectedIssueID = nil
                selectedIssueDetail = nil
            }
            viewMode = view.viewMode
            searchQuery = view.filter.query ?? ""
            priorityFilter = view.filter.priority
            labelFilter = view.filter.labelNameOrID
            cycleFilter = view.filter.cycleID
            initiativeFilter = view.filter.initiativeID
            includeArchived = view.filter.includeArchived
            reloadSelectedProjectData()
        case .deleteSavedView(let id):
            performWrite { repo in
                try repo.deleteSavedView(id: id)
            }

        case .exportJSON(let url):
            runExportJSON(to: url)
        case .importJSON(let url):
            runImportJSON(from: url)
        case .exportMarkdown(let url):
            runExportMarkdown(to: url)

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

        case .selectDocument(let documentID):
            selectedDocumentID = documentID
            reloadSelectedDocumentDetail()
        case .setDocumentSearchQuery(let query):
            documentSearchQuery = query
            reloadDocuments()
        case .createDocument(let title, let parentID, let bodyMarkdown):
            guard let projectID = selectedProjectID else {
                errorMessage = "プロジェクトが選択されていません。"
                return
            }
            performWrite { repo in
                let doc = try repo.createDocument(
                    projectIDOrKey: projectID,
                    parentID: parentID,
                    title: title,
                    bodyMarkdown: bodyMarkdown
                )
                self.selectedDocumentID = doc.id
            }
        case .updateDocument(let id, let title, let bodyMarkdown, let parentID, let clearParent):
            performWrite { repo in
                _ = try repo.updateDocument(
                    id: id,
                    title: title,
                    bodyMarkdown: bodyMarkdown,
                    parentID: parentID,
                    clearParent: clearParent
                )
            }
        case .restoreDocumentRevision(let documentID, let revisionID):
            performWrite { repo in
                _ = try repo.restoreDocumentRevision(documentID: documentID, revisionID: revisionID)
                self.statusMessage = "リビジョンを復元しました。"
            }
        case .deleteDocument(let id):
            performWrite { repo in
                try repo.deleteDocument(id: id)
                if self.selectedDocumentID == id {
                    self.selectedDocumentID = nil
                    self.selectedDocumentDetail = nil
                }
            }
        case .linkDocumentIssue(let documentID, let issueIDOrKey):
            performWrite { repo in
                try repo.linkDocumentIssue(documentID: documentID, issueIDOrKey: issueIDOrKey)
            }
        case .unlinkDocumentIssue(let documentID, let issueIDOrKey):
            performWrite { repo in
                try repo.unlinkDocumentIssue(documentID: documentID, issueIDOrKey: issueIDOrKey)
            }

        case .selectNoteBoard(let boardID):
            selectedNoteBoardID = boardID
        case .createNoteBoard(let title):
            guard let projectID = selectedProjectID else {
                errorMessage = "プロジェクトが選択されていません。"
                return
            }
            performWrite { repo in
                let board = try repo.createNoteBoard(projectIDOrKey: projectID, title: title)
                self.selectedNoteBoardID = board.id
            }
        case .updateNoteBoard(let id, let title, let nodes):
            performWrite { repo in
                _ = try repo.updateNoteBoard(id: id, title: title, nodes: nodes)
            }
        case .deleteNoteBoard(let id):
            performWrite { repo in
                try repo.deleteNoteBoard(id: id)
                if self.selectedNoteBoardID == id {
                    self.selectedNoteBoardID = nil
                }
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
        guard let session else {
            columns = []
            issueTypes = []
            labels = []
            cycles = []
            initiatives = []
            customFields = []
            savedViews = []
            issues = []
            documents = []
            noteBoards = []
            selectedIssueDetail = nil
            selectedDocumentDetail = nil
            return
        }

        do {
            initiatives = try session.repository.listInitiatives()
        } catch {
            self.errorMessage = error.localizedDescription
        }

        guard let selectedProjectID else {
            columns = []
            issueTypes = []
            labels = []
            cycles = []
            customFields = []
            savedViews = []
            issues = []
            documents = []
            noteBoards = []
            selectedIssueDetail = nil
            selectedDocumentDetail = nil
            return
        }

        do {
            columns = try session.repository.listColumns(projectIDOrKey: selectedProjectID)
            issueTypes = try session.repository.listIssueTypes(projectIDOrKey: selectedProjectID)
            labels = try session.repository.listLabels(projectIDOrKey: selectedProjectID)
            cycles = try session.repository.listCycles(projectIDOrKey: selectedProjectID)
            customFields = try session.repository.listCustomFields(projectIDOrKey: selectedProjectID)
            savedViews = try session.repository.listSavedViews(projectIDOrKey: selectedProjectID)
            noteBoards = try session.repository.listNoteBoards(projectIDOrKey: selectedProjectID)
            if let currentBoardID = selectedNoteBoardID, noteBoards.contains(where: { $0.id == currentBoardID }) {
                // keep
            } else {
                selectedNoteBoardID = noteBoards.first?.id
            }
            reloadIssues()
            reloadSelectedIssueDetail()
            reloadDocuments()
            reloadSelectedDocumentDetail()
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func currentIssueFilter(forProjectID projectID: String) -> IssueFilter {
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return IssueFilter(
            projectKeyOrID: projectID,
            columnIdentifier: nil,
            priority: priorityFilter,
            labelNameOrID: labelFilter,
            cycleID: cycleFilter,
            initiativeID: initiativeFilter,
            query: trimmedQuery.isEmpty ? nil : trimmedQuery,
            includeArchived: includeArchived
        )
    }

    private func reloadIssues() {
        guard let session, let selectedProjectID else {
            issues = []
            return
        }

        do {
            let filter = currentIssueFilter(forProjectID: selectedProjectID)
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

    private func reloadDocuments() {
        guard let session, let selectedProjectID else {
            documents = []
            return
        }
        do {
            let trimmed = documentSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
            documents = try session.repository.listDocuments(
                projectIDOrKey: selectedProjectID,
                query: trimmed.isEmpty ? nil : trimmed
            )
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func reloadSelectedDocumentDetail() {
        guard let session, let selectedDocumentID else {
            selectedDocumentDetail = nil
            return
        }
        do {
            selectedDocumentDetail = try session.repository.getDocumentDetail(id: selectedDocumentID)
        } catch {
            selectedDocumentDetail = nil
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

    private func withSecurityScope<T>(for url: URL, _ body: () throws -> T) rethrows -> T {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }
        return try body()
    }

    private func runExportJSON(to directoryURL: URL) {
        guard let exporter = session?.exporter else {
            errorMessage = "エクスポータが設定されていません。"
            return
        }
        do {
            let report = try withSecurityScope(for: directoryURL) {
                try exporter.exportJSON(to: directoryURL)
            }
            errorMessage = nil
            statusMessage = "JSON バックアップ完了: \(report.projectCount) プロジェクト / \(report.issueCount) Issue / \(report.attachmentCount) 添付"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runImportJSON(from directoryURL: URL) {
        guard let exporter = session?.exporter else {
            errorMessage = "エクスポータが設定されていません。"
            return
        }
        do {
            let report = try withSecurityScope(for: directoryURL) {
                try exporter.importJSON(from: directoryURL)
            }
            errorMessage = nil
            statusMessage = "JSON 復元完了: \(report.projectCount) プロジェクト / \(report.issueCount) Issue / \(report.attachmentCount) 添付"
            refreshWorkspace()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runExportMarkdown(to directoryURL: URL) {
        guard let exporter = session?.exporter else {
            errorMessage = "エクスポータが設定されていません。"
            return
        }
        let projectKey = selectedProject?.key
        do {
            let report = try withSecurityScope(for: directoryURL) {
                try exporter.exportMarkdown(to: directoryURL, projectIDOrKey: projectKey)
            }
            errorMessage = nil
            statusMessage = "Markdown 出力完了: \(report.fileCount) ファイル / \(report.attachmentCount) 添付"
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
