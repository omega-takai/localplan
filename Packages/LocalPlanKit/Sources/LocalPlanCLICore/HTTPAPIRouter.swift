import CoreDomain
import Foundation
import Storage

public struct HTTPAPIRouter: Sendable {
    private let database: AppDatabase
    private let repository: any WorkspaceRepository
    private let expectedToken: String
    private let expectedPort: UInt16

    public init(
        database: AppDatabase,
        repository: any WorkspaceRepository,
        expectedToken: String,
        expectedPort: UInt16
    ) {
        self.database = database
        self.repository = repository
        self.expectedToken = expectedToken
        self.expectedPort = expectedPort
    }

    public func handle(_ request: HTTPRequest) -> HTTPResponse {
        // 1. Host ヘッダ厳格検証（DNS Rebinding 対策）
        guard isAllowedHostHeader(request.header("host")) else {
            return .error(
                statusCode: 403,
                code: "forbidden_host",
                message: "不正な Host ヘッダです。127.0.0.1:\(expectedPort) または localhost:\(expectedPort) のみ許可されます。"
            )
        }

        // 2. Bearer トークン認証（全 /v1/* エンドポイント必須）
        guard isAuthorized(request.header("authorization")) else {
            return .error(
                statusCode: 401,
                code: "unauthorized",
                message: "有効な Bearer トークンが必要です。"
            )
        }

        // 3. 書き込みメソッドの Content-Type 検証（CSRF 対策）
        if request.method == "POST" || request.method == "PATCH" {
            let contentType = request.header("content-type")?.lowercased() ?? ""
            guard contentType.contains("application/json") else {
                return .error(
                    statusCode: 415,
                    code: "unsupported_media_type",
                    message: "Content-Type: application/json を指定してください。"
                )
            }
        }

        let segments = request.path
            .split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).removingPercentEncoding ?? String($0) }

        do {
            if segments == ["v1", "health"] && request.method == "GET" {
                return try handleHealth()
            } else if segments == ["v1", "projects"] && request.method == "GET" {
                let includeArchived = request.queryItems["include_archived"] == "true"
                let projects = try repository.listProjects(includeArchived: includeArchived)
                return .json(projects, statusCode: 200)
            } else if segments == ["v1", "projects"] && request.method == "POST" {
                return try handleCreateProject(request)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "projects" && segments[3] == "columns" && request.method == "GET" {
                let columns = try repository.listColumns(projectIDOrKey: segments[2])
                return .json(columns, statusCode: 200)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "projects" && segments[3] == "cycles" && request.method == "GET" {
                let cycles = try repository.listCycles(projectIDOrKey: segments[2])
                return .json(cycles, statusCode: 200)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "projects" && segments[3] == "cycles" && request.method == "POST" {
                return try handleCreateCycle(projectIDOrKey: segments[2], request: request)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "cycles" && segments[3] == "rollover" && request.method == "POST" {
                return try handleRolloverCycle(fromCycleID: segments[2], request: request)
            } else if segments == ["v1", "initiatives"] && request.method == "GET" {
                let items = try repository.listInitiatives()
                return .json(items, statusCode: 200)
            } else if segments == ["v1", "initiatives"] && request.method == "POST" {
                return try handleCreateInitiative(request)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "projects" && segments[3] == "custom-fields" && request.method == "GET" {
                let fields = try repository.listCustomFields(projectIDOrKey: segments[2])
                return .json(fields, statusCode: 200)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "projects" && segments[3] == "custom-fields" && request.method == "POST" {
                return try handleCreateCustomField(projectIDOrKey: segments[2], request: request)
            } else if segments == ["v1", "issues"] && request.method == "GET" {
                return try handleListIssues(request)
            } else if segments == ["v1", "issues"] && request.method == "POST" {
                return try handleCreateIssue(request)
            } else if segments.count == 3 && segments[0] == "v1" && segments[1] == "issues" && request.method == "GET" {
                let detail = try repository.getIssueDetail(idOrKey: segments[2])
                return .json(detail, statusCode: 200)
            } else if segments.count == 3 && segments[0] == "v1" && segments[1] == "issues" && request.method == "PATCH" {
                return try handleUpdateIssue(idOrKey: segments[2], request: request)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "issues" && segments[3] == "comments" && request.method == "POST" {
                return try handleCreateComment(idOrKey: segments[2], request: request)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "projects" && segments[3] == "docs" && request.method == "GET" {
                let docs = try repository.listDocuments(projectIDOrKey: segments[2], query: request.queryItems["q"])
                return .json(docs, statusCode: 200)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "projects" && segments[3] == "docs" && request.method == "POST" {
                return try handleCreateDoc(projectIDOrKey: segments[2], request: request)
            } else if segments.count == 3 && segments[0] == "v1" && segments[1] == "docs" && request.method == "GET" {
                let detail = try repository.getDocumentDetail(id: segments[2])
                return .json(detail, statusCode: 200)
            } else if segments.count == 3 && segments[0] == "v1" && segments[1] == "docs" && request.method == "PATCH" {
                return try handleUpdateDoc(id: segments[2], request: request)
            } else if segments.count == 3 && segments[0] == "v1" && segments[1] == "docs" && request.method == "DELETE" {
                try repository.deleteDocument(id: segments[2])
                return .json(["deleted": segments[2]], statusCode: 200)
            } else if segments.count == 4 && segments[0] == "v1" && segments[1] == "docs" && segments[3] == "issues" && request.method == "POST" {
                return try handleLinkDocIssue(documentID: segments[2], request: request)
            } else if segments.count == 5 && segments[0] == "v1" && segments[1] == "docs" && segments[3] == "issues" && request.method == "DELETE" {
                try repository.unlinkDocumentIssue(documentID: segments[2], issueIDOrKey: segments[4])
                return .json(["unlinked": true], statusCode: 200)
            } else if segments == ["v1", "events"] && request.method == "GET" {
                return try handleListEvents(request)
            } else {
                return .error(statusCode: 404, code: "not_found", message: "エンドポイントが見つかりません。")
            }
        } catch let error as DomainError {
            return mapDomainError(error)
        } catch let error as DecodingError {
            return .error(statusCode: 400, code: "invalid_json", message: error.localizedDescription)
        } catch {
            return .error(statusCode: 500, code: "internal_error", message: error.localizedDescription)
        }
    }

    private func handleHealth() throws -> HTTPResponse {
        struct HealthPayload: Encodable {
            let status: String
            let version: String
            let schemaVersion: String
            let sqliteVersion: String
            let journalMode: String
        }
        let status = try database.fetchStatus()
        return .json(HealthPayload(
            status: "ok",
            version: CLIRunner.version,
            schemaVersion: status.schemaVersion,
            sqliteVersion: status.sqliteVersion,
            journalMode: status.journalMode
        ))
    }

    private func handleCreateProject(_ request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let key: String
            let name: String
            let description: String?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        let project = try repository.createProject(CreateProjectInput(
            key: body.key,
            name: body.name,
            description: body.description ?? ""
        ))
        return .json(project, statusCode: 201)
    }

    private func handleListIssues(_ request: HTTPRequest) throws -> HTTPResponse {
        var priority: IssuePriority?
        if let rawPriority = request.queryItems["priority"], !rawPriority.isEmpty {
            guard let parsed = IssuePriority(label: rawPriority) else {
                throw DomainError.invalidInput("不正な priority 指定です: \(rawPriority)")
            }
            priority = parsed
        }
        let filter = IssueFilter(
            projectKeyOrID: request.queryItems["project"],
            columnIdentifier: request.queryItems["column"],
            priority: priority,
            labelNameOrID: request.queryItems["label"],
            cycleID: request.queryItems["cycle"],
            initiativeID: request.queryItems["initiative"],
            query: request.queryItems["q"],
            includeArchived: request.queryItems["include_archived"] == "true",
            limit: request.queryItems["limit"].flatMap(Int.init),
            offset: request.queryItems["offset"].flatMap(Int.init)
        )
        let issues = try repository.listIssues(filter: filter)
        return .json(issues, statusCode: 200)
    }

    private func handleCreateIssue(_ request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let project: String
            let title: String
            let bodyMarkdown: String?
            let body: String?
            let column: String?
            let issueTypeID: String?
            let parent: String?
            let priority: String?
            let startDate: String?
            let dueDate: String?
            let cycleId: String?
            let initiativeId: String?
            let labels: [String]?
            let idempotencyKey: String?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)

        let priority: IssuePriority
        if let rawPriority = body.priority, !rawPriority.isEmpty {
            guard let parsed = IssuePriority(label: rawPriority) else {
                throw DomainError.invalidInput("不正な priority 指定です: \(rawPriority)")
            }
            priority = parsed
        } else {
            priority = .none
        }

        let startDate: Date?
        if let rawStart = body.startDate, !rawStart.isEmpty {
            guard let parsed = DateFormatting.parse(rawStart) else {
                throw DomainError.invalidInput("startDate は ISO-8601 または YYYY-MM-DD 形式で指定してください。")
            }
            startDate = parsed
        } else {
            startDate = nil
        }

        let dueDate: Date?
        if let rawDue = body.dueDate, !rawDue.isEmpty {
            guard let parsed = DateFormatting.parse(rawDue) else {
                throw DomainError.invalidInput("dueDate は ISO-8601 または YYYY-MM-DD 形式で指定してください。")
            }
            dueDate = parsed
        } else {
            dueDate = nil
        }

        let idempotencyKey = request.header("idempotency-key") ?? body.idempotencyKey
        let result = try repository.createIssue(CreateIssueInput(
            projectKeyOrID: body.project,
            title: body.title,
            bodyMarkdown: body.bodyMarkdown ?? body.body ?? "",
            columnIdentifier: body.column,
            issueTypeID: body.issueTypeID,
            parentIDOrKey: body.parent,
            priority: priority,
            startDate: startDate,
            dueDate: dueDate,
            cycleID: body.cycleId,
            initiativeID: body.initiativeId,
            labels: body.labels ?? [],
            idempotencyKey: idempotencyKey
        ))

        let statusCode = result.deduplicated ? 200 : 201
        return .json(result, statusCode: statusCode)
    }

    private func handleUpdateIssue(idOrKey: String, request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let title: String?
            let bodyMarkdown: String?
            let body: String?
            let column: String?
            let priority: String?
            let startDate: String?
            let clearStartDate: Bool?
            let dueDate: String?
            let clearDueDate: Bool?
            let cycleId: String?
            let clearCycle: Bool?
            let initiativeId: String?
            let clearInitiative: Bool?
            let position: Double?
            let isArchived: Bool?
            let parent: String?
            let clearParent: Bool?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)

        var priority: IssuePriority?
        if let rawPriority = body.priority, !rawPriority.isEmpty {
            guard let parsed = IssuePriority(label: rawPriority) else {
                throw DomainError.invalidInput("不正な priority 指定です: \(rawPriority)")
            }
            priority = parsed
        }

        var startDate: Date?
        if let rawStart = body.startDate, !rawStart.isEmpty {
            guard let parsed = DateFormatting.parse(rawStart) else {
                throw DomainError.invalidInput("startDate は ISO-8601 または YYYY-MM-DD 形式で指定してください。")
            }
            startDate = parsed
        }

        var dueDate: Date?
        if let rawDue = body.dueDate, !rawDue.isEmpty {
            guard let parsed = DateFormatting.parse(rawDue) else {
                throw DomainError.invalidInput("dueDate は ISO-8601 または YYYY-MM-DD 形式で指定してください。")
            }
            dueDate = parsed
        }

        let updated = try repository.updateIssue(
            idOrKey: idOrKey,
            input: UpdateIssueInput(
                title: body.title,
                bodyMarkdown: body.bodyMarkdown ?? body.body,
                columnIdentifier: body.column,
                parentIDOrKey: body.parent,
                clearParent: body.clearParent ?? false,
                priority: priority,
                startDate: startDate,
                clearStartDate: body.clearStartDate ?? false,
                dueDate: dueDate,
                clearDueDate: body.clearDueDate ?? false,
                cycleID: body.cycleId,
                clearCycle: body.clearCycle ?? false,
                initiativeID: body.initiativeId,
                clearInitiative: body.clearInitiative ?? false,
                position: body.position,
                isArchived: body.isArchived
            )
        )
        return .json(updated, statusCode: 200)
    }

    private func handleCreateCycle(projectIDOrKey: String, request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let name: String
            let description: String?
            let startDate: String
            let endDate: String
            let status: String?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        guard let startDate = DateFormatting.parse(body.startDate),
              let endDate = DateFormatting.parse(body.endDate) else {
            throw DomainError.invalidInput("startDate / endDate は ISO-8601 または YYYY-MM-DD 形式で指定してください。")
        }
        let status = CycleStatus(rawValue: body.status ?? "planned") ?? .planned
        let cycle = try repository.createCycle(
            projectIDOrKey: projectIDOrKey,
            name: body.name,
            description: body.description ?? "",
            startDate: startDate,
            endDate: endDate,
            status: status
        )
        return .json(cycle, statusCode: 201)
    }

    private func handleRolloverCycle(fromCycleID: String, request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let toCycleId: String
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        let result = try repository.rolloverCycle(fromCycleID: fromCycleID, toCycleID: body.toCycleId)
        return .json(result, statusCode: 200)
    }

    private func handleCreateInitiative(_ request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let name: String
            let description: String?
            let status: String?
            let targetDate: String?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        let status = InitiativeStatus(rawValue: body.status ?? "planned") ?? .planned
        let targetDate = body.targetDate.flatMap(DateFormatting.parse)
        let item = try repository.createInitiative(
            name: body.name,
            description: body.description ?? "",
            status: status,
            targetDate: targetDate
        )
        return .json(item, statusCode: 201)
    }

    private func handleCreateCustomField(projectIDOrKey: String, request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let name: String
            let fieldType: String
            let options: [String]?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        guard let fieldType = CustomFieldType(rawValue: body.fieldType) else {
            throw DomainError.invalidInput("不正な fieldType です: \(body.fieldType)")
        }
        let field = try repository.createCustomField(
            projectIDOrKey: projectIDOrKey,
            name: body.name,
            fieldType: fieldType,
            options: body.options ?? []
        )
        return .json(field, statusCode: 201)
    }

    private func handleCreateComment(idOrKey: String, request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let bodyMarkdown: String?
            let body: String?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        let text = body.bodyMarkdown ?? body.body ?? ""
        let activity = try repository.addComment(issueIDOrKey: idOrKey, bodyMarkdown: text)
        return .json(activity, statusCode: 201)
    }

    private func handleCreateDoc(projectIDOrKey: String, request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let title: String
            let bodyMarkdown: String?
            let body: String?
            let parentID: String?
            let parentId: String?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        let doc = try repository.createDocument(
            projectIDOrKey: projectIDOrKey,
            parentID: body.parentID ?? body.parentId,
            title: body.title,
            bodyMarkdown: body.bodyMarkdown ?? body.body ?? ""
        )
        return .json(doc, statusCode: 201)
    }

    private func handleUpdateDoc(id: String, request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let title: String?
            let bodyMarkdown: String?
            let body: String?
            let parentID: String?
            let parentId: String?
            let clearParent: Bool?
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        let doc = try repository.updateDocument(
            id: id,
            title: body.title,
            bodyMarkdown: body.bodyMarkdown ?? body.body,
            parentID: body.parentID ?? body.parentId,
            clearParent: body.clearParent ?? false
        )
        return .json(doc, statusCode: 200)
    }

    private func handleLinkDocIssue(documentID: String, request: HTTPRequest) throws -> HTTPResponse {
        struct Body: Decodable {
            let issue: String
        }
        struct Response: Encodable {
            let linked: Bool
            let documentID: String
            let issue: String
        }
        let body = try JSONDecoder().decode(Body.self, from: request.body)
        try repository.linkDocumentIssue(documentID: documentID, issueIDOrKey: body.issue)
        return .json(Response(linked: true, documentID: documentID, issue: body.issue), statusCode: 201)
    }

    private func handleListEvents(_ request: HTTPRequest) throws -> HTTPResponse {
        let since = request.queryItems["since"].flatMap(Int64.init) ?? 0
        let limit = request.queryItems["limit"].flatMap(Int.init) ?? 100
        let project = request.queryItems["project"]
        let eventFilter = request.queryItems["event"].map { [$0] }
        let events = try repository.listWorkspaceEvents(
            afterSeq: since,
            projectIDOrKey: project,
            eventTypes: eventFilter,
            limit: limit
        )
        return .json(events, statusCode: 200)
    }

    private func isAllowedHostHeader(_ raw: String?) -> Bool {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else {
            return false
        }
        let allowed = Set([
            "127.0.0.1:\(expectedPort)",
            "localhost:\(expectedPort)"
        ])
        return allowed.contains(raw)
    }

    private func isAuthorized(_ raw: String?) -> Bool {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        let prefix = "Bearer "
        guard raw.count > prefix.count,
              raw.prefix(prefix.count).caseInsensitiveCompare(prefix) == .orderedSame else {
            return false
        }
        let supplied = String(raw.dropFirst(prefix.count))
        return ServeTokenStore.constantTimeEquals(supplied, expectedToken)
    }

    private func mapDomainError(_ error: DomainError) -> HTTPResponse {
        switch error {
        case .notFound(let message):
            return .error(statusCode: 404, code: error.errorCode, message: message)
        case .conflict(let message), .idempotencyConflict(let message):
            return .error(statusCode: 409, code: error.errorCode, message: message)
        case .invalidInput(let message):
            return .error(statusCode: 400, code: error.errorCode, message: message)
        case .selfLinkNotAllowed:
            return .error(statusCode: 400, code: error.errorCode, message: error.localizedDescription)
        }
    }
}
