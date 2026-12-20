import CoreDomain
import Foundation
import Storage

public struct MCPHandler: Sendable {
    private let repository: any WorkspaceRepository

    public init(repository: any WorkspaceRepository) {
        self.repository = repository
    }

    /// 1 行の JSON-RPC 2.0 リクエストを処理し、レスポンス JSON 文字列（通知の場合は `nil`）を返す。
    public func handleLine(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        guard let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return makeErrorResponse(id: nil, code: -32700, message: "Parse error")
        }

        let id = object["id"]
        guard let method = object["method"] as? String else {
            return makeErrorResponse(id: id, code: -32600, message: "Invalid Request: missing method")
        }

        // Notifications have no id and expect no response
        if method.hasPrefix("notifications/") && id == nil {
            return nil
        }

        let params = object["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": "2024-11-05",
                "capabilities": [
                    "tools": [:]
                ],
                "serverInfo": [
                    "name": "localplan",
                    "version": CLIRunner.version
                ]
            ]
            return makeSuccessResponse(id: id, result: result)

        case "notifications/initialized":
            return nil

        case "ping":
            return makeSuccessResponse(id: id, result: [:])

        case "tools/list":
            return makeSuccessResponse(id: id, result: ["tools": Self.toolDefinitions])

        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return makeErrorResponse(id: id, code: -32602, message: "Missing tool name")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            return handleToolCall(id: id, name: toolName, arguments: args)

        default:
            return makeErrorResponse(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func handleToolCall(id: Any?, name: String, arguments: [String: Any]) -> String? {
        do {
            let jsonText: String
            switch name {
            case "list_projects":
                let includeArchived = (arguments["include_archived"] as? Bool) ?? false
                jsonText = try encodeJSON(repository.listProjects(includeArchived: includeArchived))

            case "list_columns":
                let project = try requiredString("project", in: arguments)
                jsonText = try encodeJSON(repository.listColumns(projectIDOrKey: project))

            case "search_issues":
                let priority = try optionalPriority(in: arguments)
                let filter = IssueFilter(
                    projectKeyOrID: optionalString("project", in: arguments),
                    columnIdentifier: optionalString("column", in: arguments),
                    priority: priority,
                    labelNameOrID: optionalString("label", in: arguments),
                    cycleID: optionalString("cycle_id", in: arguments),
                    initiativeID: optionalString("initiative_id", in: arguments),
                    query: optionalString("query", in: arguments),
                    includeArchived: (arguments["include_archived"] as? Bool) ?? false,
                    limit: arguments["limit"] as? Int
                )
                jsonText = try encodeJSON(repository.listIssues(filter: filter))

            case "get_issue":
                let idOrKey = try requiredString("id_or_key", in: arguments)
                jsonText = try encodeJSON(repository.getIssueDetail(idOrKey: idOrKey))

            case "create_issue":
                let project = try requiredString("project", in: arguments)
                let title = try requiredString("title", in: arguments)
                let priority = try optionalPriority(in: arguments) ?? .none
                let labels = (arguments["labels"] as? [String]) ?? []
                let startDate = try optionalDate("start_date", in: arguments)
                let dueDate = try optionalDate("due_date", in: arguments)
                let result = try repository.createIssue(CreateIssueInput(
                    projectKeyOrID: project,
                    title: title,
                    bodyMarkdown: optionalString("body_markdown", in: arguments) ?? "",
                    columnIdentifier: optionalString("column", in: arguments),
                    parentIDOrKey: optionalString("parent", in: arguments),
                    priority: priority,
                    startDate: startDate,
                    dueDate: dueDate,
                    cycleID: optionalString("cycle_id", in: arguments),
                    initiativeID: optionalString("initiative_id", in: arguments),
                    labels: labels,
                    idempotencyKey: optionalString("idempotency_key", in: arguments)
                ))
                jsonText = try encodeJSON(result)

            case "update_issue":
                let idOrKey = try requiredString("id_or_key", in: arguments)
                let input = UpdateIssueInput(
                    title: optionalString("title", in: arguments),
                    bodyMarkdown: optionalString("body_markdown", in: arguments),
                    columnIdentifier: optionalString("column", in: arguments),
                    priority: try optionalPriority(in: arguments),
                    startDate: try optionalDate("start_date", in: arguments),
                    clearStartDate: (arguments["clear_start_date"] as? Bool) ?? false,
                    dueDate: try optionalDate("due_date", in: arguments),
                    clearDueDate: (arguments["clear_due_date"] as? Bool) ?? false,
                    cycleID: optionalString("cycle_id", in: arguments),
                    clearCycle: (arguments["clear_cycle"] as? Bool) ?? false,
                    initiativeID: optionalString("initiative_id", in: arguments),
                    clearInitiative: (arguments["clear_initiative"] as? Bool) ?? false
                )
                jsonText = try encodeJSON(repository.updateIssue(idOrKey: idOrKey, input: input))

            case "move_issue":
                let idOrKey = try requiredString("id_or_key", in: arguments)
                let column = try requiredString("column", in: arguments)
                jsonText = try encodeJSON(repository.moveIssue(idOrKey: idOrKey, toColumn: column, position: nil))

            case "add_issue_comment":
                let idOrKey = try requiredString("id_or_key", in: arguments)
                let body = try requiredString("body_markdown", in: arguments)
                jsonText = try encodeJSON(repository.addComment(issueIDOrKey: idOrKey, bodyMarkdown: body))

            case "list_cycles":
                let project = try requiredString("project", in: arguments)
                jsonText = try encodeJSON(repository.listCycles(projectIDOrKey: project))

            case "create_cycle":
                let project = try requiredString("project", in: arguments)
                let name = try requiredString("name", in: arguments)
                let startRaw = try requiredString("start_date", in: arguments)
                let endRaw = try requiredString("end_date", in: arguments)
                guard let startDate = DateFormatting.parse(startRaw),
                      let endDate = DateFormatting.parse(endRaw) else {
                    throw DomainError.invalidInput("start_date / end_date は ISO-8601 または YYYY-MM-DD 形式で指定してください。")
                }
                let rawStatus = optionalString("status", in: arguments) ?? "planned"
                let status = CycleStatus(rawValue: rawStatus) ?? .planned
                jsonText = try encodeJSON(repository.createCycle(
                    projectIDOrKey: project,
                    name: name,
                    description: optionalString("description", in: arguments) ?? "",
                    startDate: startDate,
                    endDate: endDate,
                    status: status
                ))

            case "rollover_cycle":
                let fromID = try requiredString("from_cycle_id", in: arguments)
                let toID = try requiredString("to_cycle_id", in: arguments)
                jsonText = try encodeJSON(repository.rolloverCycle(fromCycleID: fromID, toCycleID: toID))

            case "list_initiatives":
                jsonText = try encodeJSON(repository.listInitiatives())

            case "list_docs":
                let project = try requiredString("project", in: arguments)
                jsonText = try encodeJSON(repository.listDocuments(
                    projectIDOrKey: project,
                    query: optionalString("query", in: arguments)
                ))

            case "get_doc":
                let id = try requiredString("id", in: arguments)
                jsonText = try encodeJSON(repository.getDocumentDetail(id: id))

            case "create_doc":
                let project = try requiredString("project", in: arguments)
                let title = try requiredString("title", in: arguments)
                jsonText = try encodeJSON(repository.createDocument(
                    projectIDOrKey: project,
                    parentID: optionalString("parent_id", in: arguments),
                    title: title,
                    bodyMarkdown: optionalString("body_markdown", in: arguments) ?? ""
                ))

            case "update_doc":
                let id = try requiredString("id", in: arguments)
                jsonText = try encodeJSON(repository.updateDocument(
                    id: id,
                    title: optionalString("title", in: arguments),
                    bodyMarkdown: optionalString("body_markdown", in: arguments),
                    parentID: optionalString("parent_id", in: arguments),
                    clearParent: (arguments["clear_parent"] as? Bool) ?? false
                ))

            default:
                return makeSuccessResponse(id: id, result: [
                    "isError": true,
                    "content": [["type": "text", "text": "Unknown tool: \(name)"]]
                ])
            }

            return makeSuccessResponse(id: id, result: [
                "content": [["type": "text", "text": jsonText]]
            ])
        } catch {
            return makeSuccessResponse(id: id, result: [
                "isError": true,
                "content": [["type": "text", "text": error.localizedDescription]]
            ])
        }
    }

    private func requiredString(_ key: String, in dict: [String: Any]) throws -> String {
        guard let value = dict[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DomainError.invalidInput("必須パラメータ '\(key)' がありません。")
        }
        return value
    }

    private func optionalString(_ key: String, in dict: [String: Any]) -> String? {
        guard let value = dict[key] as? String, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    private func optionalPriority(in dict: [String: Any]) throws -> IssuePriority? {
        guard let raw = optionalString("priority", in: dict) else { return nil }
        guard let p = IssuePriority(label: raw) else {
            throw DomainError.invalidInput("不正な priority です: \(raw)")
        }
        return p
    }

    private func optionalDate(_ key: String, in dict: [String: Any]) throws -> Date? {
        guard let raw = optionalString(key, in: dict) else { return nil }
        guard let date = DateFormatting.parse(raw) else {
            throw DomainError.invalidInput("\(key) は ISO-8601 または YYYY-MM-DD 形式で指定してください。")
        }
        return date
    }

    private func encodeJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(value)
        return String(decoding: data, as: UTF8.self)
    }

    private func makeSuccessResponse(id: Any?, result: Any) -> String {
        var payload: [String: Any] = ["jsonrpc": "2.0", "result": result]
        payload["id"] = id ?? NSNull()
        return serialize(payload)
    }

    private func makeErrorResponse(id: Any?, code: Int, message: String) -> String {
        var payload: [String: Any] = [
            "jsonrpc": "2.0",
            "error": ["code": code, "message": message]
        ]
        payload["id"] = id ?? NSNull()
        return serialize(payload)
    }

    private func serialize(_ object: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else {
            return #"{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"Serialization error"}}"#
        }
        return String(decoding: data, as: UTF8.self)
    }

    public static var toolDefinitions: [[String: Any]] { [
        [
            "name": "list_projects",
            "description": "List LocalPlan projects.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "include_archived": ["type": "boolean"]
                ]
            ]
        ],
        [
            "name": "list_columns",
            "description": "List status columns for a project.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "project": ["type": "string", "description": "Project key or ID"]
                ],
                "required": ["project"]
            ]
        ],
        [
            "name": "search_issues",
            "description": "Search and filter issues (uses FTS5 trigram for >=3 chars, LIKE fallback for <=2 chars).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "project": ["type": "string"],
                    "column": ["type": "string"],
                    "priority": ["type": "string"],
                    "label": ["type": "string"],
                    "cycle_id": ["type": "string"],
                    "initiative_id": ["type": "string"],
                    "query": ["type": "string"],
                    "include_archived": ["type": "boolean"],
                    "limit": ["type": "integer"]
                ]
            ]
        ],
        [
            "name": "get_issue",
            "description": "Get detailed information for an issue by key (e.g. LP-1) or ID.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id_or_key": ["type": "string"]
                ],
                "required": ["id_or_key"]
            ]
        ],
        [
            "name": "create_issue",
            "description": "Create a new issue in a LocalPlan project.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "project": ["type": "string"],
                    "title": ["type": "string"],
                    "body_markdown": ["type": "string"],
                    "column": ["type": "string"],
                    "parent": ["type": "string"],
                    "priority": ["type": "string"],
                    "start_date": ["type": "string"],
                    "due_date": ["type": "string"],
                    "cycle_id": ["type": "string"],
                    "initiative_id": ["type": "string"],
                    "labels": ["type": "array", "items": ["type": "string"]],
                    "idempotency_key": ["type": "string"]
                ],
                "required": ["project", "title"]
            ]
        ],
        [
            "name": "update_issue",
            "description": "Update an existing issue.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id_or_key": ["type": "string"],
                    "title": ["type": "string"],
                    "body_markdown": ["type": "string"],
                    "column": ["type": "string"],
                    "priority": ["type": "string"],
                    "start_date": ["type": "string"],
                    "clear_start_date": ["type": "boolean"],
                    "due_date": ["type": "string"],
                    "clear_due_date": ["type": "boolean"],
                    "cycle_id": ["type": "string"],
                    "clear_cycle": ["type": "boolean"],
                    "initiative_id": ["type": "string"],
                    "clear_initiative": ["type": "boolean"]
                ],
                "required": ["id_or_key"]
            ]
        ],
        [
            "name": "move_issue",
            "description": "Move an issue to a different status column.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id_or_key": ["type": "string"],
                    "column": ["type": "string"]
                ],
                "required": ["id_or_key", "column"]
            ]
        ],
        [
            "name": "add_issue_comment",
            "description": "Add a Markdown comment to an issue.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id_or_key": ["type": "string"],
                    "body_markdown": ["type": "string"]
                ],
                "required": ["id_or_key", "body_markdown"]
            ]
        ],
        [
            "name": "list_cycles",
            "description": "List cycles for a project.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "project": ["type": "string"]
                ],
                "required": ["project"]
            ]
        ],
        [
            "name": "create_cycle",
            "description": "Create a new cycle in a project.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "project": ["type": "string"],
                    "name": ["type": "string"],
                    "description": ["type": "string"],
                    "start_date": ["type": "string"],
                    "end_date": ["type": "string"],
                    "status": ["type": "string"]
                ],
                "required": ["project", "name", "start_date", "end_date"]
            ]
        ],
        [
            "name": "rollover_cycle",
            "description": "Move incomplete unarchived issues from one cycle to another.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "from_cycle_id": ["type": "string"],
                    "to_cycle_id": ["type": "string"]
                ],
                "required": ["from_cycle_id", "to_cycle_id"]
            ]
        ],
        [
            "name": "list_initiatives",
            "description": "List cross-project initiatives.",
            "inputSchema": [
                "type": "object",
                "properties": [:]
            ]
        ],
        [
            "name": "list_docs",
            "description": "List or search Markdown documents in a project (FTS5 trigram for >=3 chars, LIKE for <=2 chars).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "project": ["type": "string"],
                    "query": ["type": "string"]
                ],
                "required": ["project"]
            ]
        ],
        [
            "name": "get_doc",
            "description": "Get document detail including revisions and linked issues.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string"]
                ],
                "required": ["id"]
            ]
        ],
        [
            "name": "create_doc",
            "description": "Create a new Markdown document in a project.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "project": ["type": "string"],
                    "title": ["type": "string"],
                    "body_markdown": ["type": "string"],
                    "parent_id": ["type": "string"]
                ],
                "required": ["project", "title"]
            ]
        ],
        [
            "name": "update_doc",
            "description": "Update an existing Markdown document (previous version is saved as a revision).",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "id": ["type": "string"],
                    "title": ["type": "string"],
                    "body_markdown": ["type": "string"],
                    "parent_id": ["type": "string"],
                    "clear_parent": ["type": "boolean"]
                ],
                "required": ["id"]
            ]
        ]
    ]
    }
}

public enum MCPStdioRunner {
    public static func run(repository: any WorkspaceRepository) {
        let handler = MCPHandler(repository: repository)
        while let line = readLine(strippingNewline: true) {
            if let response = handler.handleLine(line) {
                FileHandle.standardOutput.write(Data((response + "\n").utf8))
            }
        }
    }
}
