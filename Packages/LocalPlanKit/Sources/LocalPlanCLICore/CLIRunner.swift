import CoreDomain
import Foundation
import Storage

public struct CLIResult: Error, Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public struct ServeOptions: Sendable, Equatable {
    public let dataDirectory: String?
    public let port: UInt16
    public let host: String

    public init(dataDirectory: String?, port: UInt16, host: String) {
        self.dataDirectory = dataDirectory
        self.port = port
        self.host = host
    }
}

public struct CLIRunner: Sendable {
    public static let version = "0.1.0"

    private struct ErrorPayload: Codable {
        struct Detail: Codable {
            let code: String
            let message: String
        }
        let error: Detail
    }

    public init() {}

    public func run(
        arguments: [String],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> CLIResult {
        guard let first = arguments.first else {
            return CLIResult(exitCode: 0, stdout: Self.helpText)
        }

        switch first {
        case "--version", "-v":
            return CLIResult(exitCode: 0, stdout: "localplan \(Self.version)\n")
        case "--help", "-h", "help":
            return CLIResult(exitCode: 0, stdout: Self.helpText)
        case "status":
            return runStatus(arguments: Array(arguments.dropFirst()), environment: environment)
        case "project":
            return runProject(arguments: Array(arguments.dropFirst()), environment: environment)
        case "column":
            return runColumn(arguments: Array(arguments.dropFirst()), environment: environment)
        case "issue":
            return runIssue(arguments: Array(arguments.dropFirst()), environment: environment)
        case "cycle":
            return runCycle(arguments: Array(arguments.dropFirst()), environment: environment)
        case "initiative":
            return runInitiative(arguments: Array(arguments.dropFirst()), environment: environment)
        case "export":
            return runExport(arguments: Array(arguments.dropFirst()), environment: environment)
        case "import":
            return runImport(arguments: Array(arguments.dropFirst()), environment: environment)
        case "doc":
            return runDoc(arguments: Array(arguments.dropFirst()), environment: environment)
        case "event":
            return runEvent(arguments: Array(arguments.dropFirst()), environment: environment)
        case "watch":
            switch parseWatchOptions(arguments: Array(arguments.dropFirst())) {
            case .failure(let result):
                return result
            case .success:
                return CLIResult(exitCode: 2, stderr: "error[invalid_context]: watch は CLI エントリポイント経由で実行してください。\n")
            }
        case "mcp":
            return CLIResult(exitCode: 2, stderr: "error[invalid_context]: mcp は CLI エントリポイント経由で実行してください。\n")
        case "serve":
            switch parseServeOptions(arguments: Array(arguments.dropFirst())) {
            case .failure(let result):
                return result
            case .success:
                return CLIResult(exitCode: 2, stderr: "error[invalid_context]: serve は CLI エントリポイント経由で実行してください。\n")
            }
        default:
            return CLIResult(
                exitCode: 2,
                stderr: "不明なコマンドです: \(first)\n\n\(Self.helpText)"
            )
        }
    }

    public func parseServeOptions(arguments: [String]) -> Result<ServeOptions, CLIResult> {
        var dataDir: String?
        var port: UInt16 = LocalHTTPServer.defaultPort
        var host = "127.0.0.1"

        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            switch arg {
            case "--data-dir":
                guard i + 1 < arguments.count else {
                    return .failure(errorResult(code: "invalid_arguments", message: "--data-dir にはパスが必要です。", exitCode: 2, asJSON: false))
                }
                i += 1
                dataDir = arguments[i]
            case "--port":
                guard i + 1 < arguments.count, let parsed = UInt16(arguments[i + 1]) else {
                    return .failure(errorResult(code: "invalid_arguments", message: "--port には 0〜65535 の数値を指定してください。", exitCode: 2, asJSON: false))
                }
                i += 1
                port = parsed
            case "--host":
                guard i + 1 < arguments.count else {
                    return .failure(errorResult(code: "invalid_arguments", message: "--host には値が必要です。", exitCode: 2, asJSON: false))
                }
                i += 1
                host = arguments[i]
            case "--help", "-h":
                return .failure(CLIResult(exitCode: 0, stdout: Self.helpText))
            default:
                return .failure(errorResult(code: "invalid_arguments", message: "不明なオプションです: \(arg)", exitCode: 2, asJSON: false))
            }
            i += 1
        }

        // セキュリティ上、127.0.0.1 以外のバインドを厳格に拒否する
        guard host == "127.0.0.1" else {
            return .failure(errorResult(
                code: "forbidden_host_bind",
                message: "localplan serve はセキュリティのため 127.0.0.1 にのみバインドできます（指定値: \(host)）。",
                exitCode: 2,
                asJSON: false
            ))
        }

        return .success(ServeOptions(dataDirectory: dataDir, port: port, host: host))
    }

    public func parseWatchOptions(arguments: [String]) -> Result<WatchOptions, CLIResult> {
        var dataDir: String?
        var sinceSeq: Int64?
        var fromStart = false
        var project: String?
        var eventTypes: [String] = []
        var once = false
        var pollMs = 1000

        var i = 0
        while i < arguments.count {
            let arg = arguments[i]
            switch arg {
            case "--data-dir":
                guard i + 1 < arguments.count else {
                    return .failure(errorResult(code: "invalid_arguments", message: "--data-dir にはパスが必要です。", exitCode: 2, asJSON: false))
                }
                i += 1
                dataDir = arguments[i]
            case "--since":
                guard i + 1 < arguments.count, let parsed = Int64(arguments[i + 1]) else {
                    return .failure(errorResult(code: "invalid_arguments", message: "--since には整数のシーケンス番号を指定してください。", exitCode: 2, asJSON: false))
                }
                i += 1
                sinceSeq = parsed
            case "--from-start":
                fromStart = true
            case "--project":
                guard i + 1 < arguments.count else {
                    return .failure(errorResult(code: "invalid_arguments", message: "--project にはキーまたは ID が必要です。", exitCode: 2, asJSON: false))
                }
                i += 1
                project = arguments[i]
            case "--event":
                guard i + 1 < arguments.count else {
                    return .failure(errorResult(code: "invalid_arguments", message: "--event にはイベント種別が必要です。", exitCode: 2, asJSON: false))
                }
                i += 1
                eventTypes.append(arguments[i])
            case "--once":
                once = true
            case "--poll-ms":
                guard i + 1 < arguments.count, let parsed = Int(arguments[i + 1]), parsed >= 100 else {
                    return .failure(errorResult(code: "invalid_arguments", message: "--poll-ms には 100 以上の整数を指定してください。", exitCode: 2, asJSON: false))
                }
                i += 1
                pollMs = parsed
            case "--help", "-h":
                return .failure(CLIResult(exitCode: 0, stdout: Self.helpText))
            default:
                return .failure(errorResult(code: "invalid_arguments", message: "不明なオプションです: \(arg)", exitCode: 2, asJSON: false))
            }
            i += 1
        }

        return .success(WatchOptions(
            dataDirectory: dataDir,
            sinceSeq: sinceSeq,
            fromStart: fromStart,
            project: project,
            eventTypes: eventTypes,
            once: once,
            pollIntervalMilliseconds: pollMs
        ))
    }

    // MARK: - status

    private func runStatus(arguments: [String], environment: [String: String]) -> CLIResult {
        guard case .success(let parsed) = parseCommon(arguments: arguments, allowFlags: [], allowOptions: ["--data-dir"]) else {
            if case .failure(let result) = parseCommon(arguments: arguments, allowFlags: [], allowOptions: ["--data-dir"]) {
                return result
            }
            return errorResult(code: "invalid_arguments", message: "引数が不正です。", exitCode: 2, asJSON: false)
        }

        return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { db, _ in
            let status = try db.fetchStatus()
            if parsed.asJSON {
                return self.jsonResult(status)
            }
            let lines = [
                "databasePath: \(status.databasePath)",
                "schemaVersion: \(status.schemaVersion)",
                "sqliteVersion: \(status.sqliteVersion)",
                "journalMode: \(status.journalMode)",
                "foreignKeysEnabled: \(status.foreignKeysEnabled)",
                "busyTimeoutMilliseconds: \(status.busyTimeoutMilliseconds)",
                "fts5Enabled: \(status.fts5Enabled)"
            ]
            return CLIResult(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n")
        }
    }

    // MARK: - project

    private func runProject(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let sub = arguments.first else {
            return errorResult(code: "invalid_arguments", message: "project のサブコマンド（list / create）を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())

        switch sub {
        case "list":
            switch parseCommon(arguments: rest, allowFlags: ["--include-archived"], allowOptions: ["--data-dir"]) {
            case .failure(let r): return r
            case .success(let parsed):
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let projects = try repo.listProjects(includeArchived: parsed.flags.contains("--include-archived"))
                    if parsed.asJSON { return self.jsonResult(projects) }
                    if projects.isEmpty { return CLIResult(exitCode: 0, stdout: "(no projects)\n") }
                    let lines = projects.map { "\($0.key)\t\($0.name)" + ($0.isArchived ? " [archived]" : "") }
                    return CLIResult(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n")
                }
            }

        case "create":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--key", "--name", "--description"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let key = parsed.singleOption("--key"), let name = parsed.singleOption("--name") else {
                    return errorResult(code: "invalid_arguments", message: "--key と --name は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let project = try repo.createProject(CreateProjectInput(
                        key: key,
                        name: name,
                        description: parsed.singleOption("--description") ?? ""
                    ))
                    if parsed.asJSON { return self.jsonResult(project) }
                    return CLIResult(exitCode: 0, stdout: "Created project \(project.key) (\(project.name))\n")
                }
            }

        default:
            return errorResult(code: "invalid_arguments", message: "不明な project サブコマンドです: \(sub)", exitCode: 2, asJSON: false)
        }
    }

    // MARK: - column

    private func runColumn(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let sub = arguments.first, sub == "list" else {
            return errorResult(code: "invalid_arguments", message: "column list --project <KEY|ID> を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())
        switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--project"]) {
        case .failure(let r): return r
        case .success(let parsed):
            guard let project = parsed.singleOption("--project") else {
                return errorResult(code: "invalid_arguments", message: "--project は必須です。", exitCode: 2, asJSON: parsed.asJSON)
            }
            return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                let columns = try repo.listColumns(projectIDOrKey: project)
                if parsed.asJSON { return self.jsonResult(columns) }
                let lines = columns.map { "\($0.category.rawValue)\t\($0.name)\t\($0.id)" }
                return CLIResult(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n")
            }
        }
    }

    // MARK: - issue

    private func runIssue(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let sub = arguments.first else {
            return errorResult(code: "invalid_arguments", message: "issue のサブコマンド（list / get / create / update / move / comment）を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())

        switch sub {
        case "list":
            switch parseCommon(
                arguments: rest,
                allowFlags: ["--include-archived"],
                allowOptions: ["--data-dir", "--project", "--column", "--priority", "--label", "--cycle", "--initiative", "--query"]
            ) {
            case .failure(let r): return r
            case .success(let parsed):
                var priority: IssuePriority?
                if let rawPriority = parsed.singleOption("--priority") {
                    guard let p = IssuePriority(label: rawPriority) else {
                        return errorResult(code: "invalid_arguments", message: "不正な --priority です: \(rawPriority)", exitCode: 2, asJSON: parsed.asJSON)
                    }
                    priority = p
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let issues = try repo.listIssues(filter: IssueFilter(
                        projectKeyOrID: parsed.singleOption("--project"),
                        columnIdentifier: parsed.singleOption("--column"),
                        priority: priority,
                        labelNameOrID: parsed.singleOption("--label"),
                        cycleID: parsed.singleOption("--cycle"),
                        initiativeID: parsed.singleOption("--initiative"),
                        query: parsed.singleOption("--query"),
                        includeArchived: parsed.flags.contains("--include-archived")
                    ))
                    if parsed.asJSON { return self.jsonResult(issues) }
                    if issues.isEmpty { return CLIResult(exitCode: 0, stdout: "(no issues)\n") }
                    let lines = issues.map { "\($0.key)\t[\($0.priority.label)]\t\($0.title)" }
                    return CLIResult(exitCode: 0, stdout: lines.joined(separator: "\n") + "\n")
                }
            }

        case "get":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let idOrKey = parsed.positionals.first else {
                    return errorResult(code: "invalid_arguments", message: "Issue キーまたは ID を指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let detail = try repo.getIssueDetail(idOrKey: idOrKey)
                    if parsed.asJSON { return self.jsonResult(detail) }
                    let text = "\(detail.issue.key) [\(detail.issue.priority.label)] \(detail.issue.title)\n"
                    return CLIResult(exitCode: 0, stdout: text)
                }
            }

        case "create":
            switch parseCommon(
                arguments: rest,
                allowFlags: [],
                allowOptions: ["--data-dir", "--project", "--title", "--body", "--column", "--priority", "--start", "--due", "--cycle", "--initiative", "--parent", "--idempotency-key"],
                allowMultiOptions: ["--label"]
            ) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let project = parsed.singleOption("--project"),
                      let title = parsed.singleOption("--title") else {
                    return errorResult(code: "invalid_arguments", message: "--project と --title は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                var priority: IssuePriority = .none
                if let rawPriority = parsed.singleOption("--priority") {
                    guard let p = IssuePriority(label: rawPriority) else {
                        return errorResult(code: "invalid_arguments", message: "不正な --priority です: \(rawPriority)", exitCode: 2, asJSON: parsed.asJSON)
                    }
                    priority = p
                }
                var startDate: Date?
                if let rawStart = parsed.singleOption("--start") {
                    guard let d = DateFormatting.parse(rawStart) else {
                        return errorResult(code: "invalid_arguments", message: "--start は ISO-8601 または YYYY-MM-DD 形式で指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                    }
                    startDate = d
                }
                var dueDate: Date?
                if let rawDue = parsed.singleOption("--due") {
                    guard let d = DateFormatting.parse(rawDue) else {
                        return errorResult(code: "invalid_arguments", message: "--due は ISO-8601 または YYYY-MM-DD 形式で指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                    }
                    dueDate = d
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let result = try repo.createIssue(CreateIssueInput(
                        projectKeyOrID: project,
                        title: title,
                        bodyMarkdown: parsed.singleOption("--body") ?? "",
                        columnIdentifier: parsed.singleOption("--column"),
                        parentIDOrKey: parsed.singleOption("--parent"),
                        priority: priority,
                        startDate: startDate,
                        dueDate: dueDate,
                        cycleID: parsed.singleOption("--cycle"),
                        initiativeID: parsed.singleOption("--initiative"),
                        labels: parsed.multiOptions["--label"] ?? [],
                        idempotencyKey: parsed.singleOption("--idempotency-key")
                    ))
                    if parsed.asJSON { return self.jsonResult(result) }
                    let suffix = result.deduplicated ? " (deduplicated)" : ""
                    return CLIResult(exitCode: 0, stdout: "\(result.issue.key) \(result.issue.title)\(suffix)\n")
                }
            }

        case "update":
            switch parseCommon(
                arguments: rest,
                allowFlags: ["--clear-due", "--clear-start", "--clear-cycle", "--clear-initiative"],
                allowOptions: ["--data-dir", "--title", "--body", "--column", "--priority", "--start", "--due", "--cycle", "--initiative"]
            ) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let idOrKey = parsed.positionals.first else {
                    return errorResult(code: "invalid_arguments", message: "Issue キーまたは ID を指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                }
                var priority: IssuePriority?
                if let rawPriority = parsed.singleOption("--priority") {
                    guard let p = IssuePriority(label: rawPriority) else {
                        return errorResult(code: "invalid_arguments", message: "不正な --priority です: \(rawPriority)", exitCode: 2, asJSON: parsed.asJSON)
                    }
                    priority = p
                }
                var startDate: Date?
                if let rawStart = parsed.singleOption("--start") {
                    guard let d = DateFormatting.parse(rawStart) else {
                        return errorResult(code: "invalid_arguments", message: "--start は ISO-8601 または YYYY-MM-DD 形式で指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                    }
                    startDate = d
                }
                var dueDate: Date?
                if let rawDue = parsed.singleOption("--due") {
                    guard let d = DateFormatting.parse(rawDue) else {
                        return errorResult(code: "invalid_arguments", message: "--due は ISO-8601 または YYYY-MM-DD 形式で指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                    }
                    dueDate = d
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let issue = try repo.updateIssue(
                        idOrKey: idOrKey,
                        input: UpdateIssueInput(
                            title: parsed.singleOption("--title"),
                            bodyMarkdown: parsed.singleOption("--body"),
                            columnIdentifier: parsed.singleOption("--column"),
                            priority: priority,
                            startDate: startDate,
                            clearStartDate: parsed.flags.contains("--clear-start"),
                            dueDate: dueDate,
                            clearDueDate: parsed.flags.contains("--clear-due"),
                            cycleID: parsed.singleOption("--cycle"),
                            clearCycle: parsed.flags.contains("--clear-cycle"),
                            initiativeID: parsed.singleOption("--initiative"),
                            clearInitiative: parsed.flags.contains("--clear-initiative")
                        )
                    )
                    if parsed.asJSON { return self.jsonResult(issue) }
                    return CLIResult(exitCode: 0, stdout: "Updated \(issue.key) \(issue.title)\n")
                }
            }

        case "move":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--column"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let idOrKey = parsed.positionals.first,
                      let column = parsed.singleOption("--column") else {
                    return errorResult(code: "invalid_arguments", message: "Issue キー/ID と --column は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let issue = try repo.moveIssue(idOrKey: idOrKey, toColumn: column, position: nil)
                    if parsed.asJSON { return self.jsonResult(issue) }
                    return CLIResult(exitCode: 0, stdout: "Moved \(issue.key) to \(column)\n")
                }
            }

        case "comment":
            guard let action = rest.first, action == "add" else {
                return errorResult(code: "invalid_arguments", message: "issue comment add <KEY|ID> --body <TEXT> を指定してください。", exitCode: 2, asJSON: false)
            }
            let commentArgs = Array(rest.dropFirst())
            switch parseCommon(arguments: commentArgs, allowFlags: [], allowOptions: ["--data-dir", "--body"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let idOrKey = parsed.positionals.first,
                      let body = parsed.singleOption("--body") else {
                    return errorResult(code: "invalid_arguments", message: "Issue キー/ID と --body は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let activity = try repo.addComment(issueIDOrKey: idOrKey, bodyMarkdown: body)
                    if parsed.asJSON { return self.jsonResult(activity) }
                    return CLIResult(exitCode: 0, stdout: "Added comment \(activity.id)\n")
                }
            }

        default:
            return errorResult(code: "invalid_arguments", message: "不明な issue サブコマンドです: \(sub)", exitCode: 2, asJSON: false)
        }
    }

    // MARK: - cycle / initiative / export / import

    private func runCycle(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let sub = arguments.first else {
            return errorResult(code: "invalid_arguments", message: "cycle のサブコマンド（list / create / rollover）を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())
        switch sub {
        case "list":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--project"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let project = parsed.singleOption("--project") else {
                    return errorResult(code: "invalid_arguments", message: "--project は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let cycles = try repo.listCycles(projectIDOrKey: project)
                    if parsed.asJSON { return self.jsonResult(cycles) }
                    if cycles.isEmpty { return CLIResult(exitCode: 0, stdout: "(no cycles)\n") }
                    return CLIResult(exitCode: 0, stdout: cycles.map { "\($0.id)\t[\($0.status.rawValue)]\t\($0.name)" }.joined(separator: "\n") + "\n")
                }
            }
        case "create":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--project", "--name", "--description", "--start", "--end", "--status"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let project = parsed.singleOption("--project"),
                      let name = parsed.singleOption("--name"),
                      let rawStart = parsed.singleOption("--start"),
                      let rawEnd = parsed.singleOption("--end"),
                      let startDate = DateFormatting.parse(rawStart),
                      let endDate = DateFormatting.parse(rawEnd) else {
                    return errorResult(code: "invalid_arguments", message: "--project, --name, --start, --end（ISO-8601/YYYY-MM-DD）は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                let status = CycleStatus(rawValue: parsed.singleOption("--status") ?? "planned") ?? .planned
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let cycle = try repo.createCycle(projectIDOrKey: project, name: name, description: parsed.singleOption("--description") ?? "", startDate: startDate, endDate: endDate, status: status)
                    if parsed.asJSON { return self.jsonResult(cycle) }
                    return CLIResult(exitCode: 0, stdout: "Created cycle \(cycle.name) (\(cycle.id))\n")
                }
            }
        case "rollover":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--from", "--to"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let fromID = parsed.singleOption("--from"), let toID = parsed.singleOption("--to") else {
                    return errorResult(code: "invalid_arguments", message: "--from と --to は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let result = try repo.rolloverCycle(fromCycleID: fromID, toCycleID: toID)
                    if parsed.asJSON { return self.jsonResult(result) }
                    return CLIResult(exitCode: 0, stdout: "Moved \(result.movedIssueCount) issues\n")
                }
            }
        default:
            return errorResult(code: "invalid_arguments", message: "不明な cycle サブコマンドです: \(sub)", exitCode: 2, asJSON: false)
        }
    }

    private func runInitiative(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let sub = arguments.first else {
            return errorResult(code: "invalid_arguments", message: "initiative のサブコマンド（list / create）を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())
        switch sub {
        case "list":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir"]) {
            case .failure(let r): return r
            case .success(let parsed):
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let items = try repo.listInitiatives()
                    if parsed.asJSON { return self.jsonResult(items) }
                    if items.isEmpty { return CLIResult(exitCode: 0, stdout: "(no initiatives)\n") }
                    return CLIResult(exitCode: 0, stdout: items.map { "\($0.id)\t[\($0.status.rawValue)]\t\($0.name)" }.joined(separator: "\n") + "\n")
                }
            }
        case "create":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--name", "--description", "--status", "--target"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let name = parsed.singleOption("--name") else {
                    return errorResult(code: "invalid_arguments", message: "--name は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                let targetDate = parsed.singleOption("--target").flatMap(DateFormatting.parse)
                let status = InitiativeStatus(rawValue: parsed.singleOption("--status") ?? "planned") ?? .planned
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let item = try repo.createInitiative(name: name, description: parsed.singleOption("--description") ?? "", status: status, targetDate: targetDate)
                    if parsed.asJSON { return self.jsonResult(item) }
                    return CLIResult(exitCode: 0, stdout: "Created initiative \(item.name) (\(item.id))\n")
                }
            }
        default:
            return errorResult(code: "invalid_arguments", message: "不明な initiative サブコマンドです: \(sub)", exitCode: 2, asJSON: false)
        }
    }

    private func runExport(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let format = arguments.first else {
            return errorResult(code: "invalid_arguments", message: "export json|markdown --output <DIR> を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())
        switch format {
        case "json":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--output"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let output = parsed.singleOption("--output") else {
                    return errorResult(code: "invalid_arguments", message: "--output は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { db, _ in
                    guard let layout = db.layout else { throw DomainError.invalidInput("layout unavailable") }
                    let exporter = WorkspaceExporter(database: db, attachmentStore: AttachmentStore(layout: layout))
                    let outURL = URL(fileURLWithPath: (output as NSString).expandingTildeInPath, isDirectory: true)
                    let report = try exporter.exportJSON(to: outURL)
                    if parsed.asJSON { return self.jsonResult(report) }
                    return CLIResult(exitCode: 0, stdout: "Exported \(report.projectCount) projects, \(report.issueCount) issues, \(report.attachmentCount) attachments to \(report.outputDirectory)\n")
                }
            }
        case "markdown":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--output", "--project"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let output = parsed.singleOption("--output") else {
                    return errorResult(code: "invalid_arguments", message: "--output は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { db, _ in
                    guard let layout = db.layout else { throw DomainError.invalidInput("layout unavailable") }
                    let exporter = WorkspaceExporter(database: db, attachmentStore: AttachmentStore(layout: layout))
                    let outURL = URL(fileURLWithPath: (output as NSString).expandingTildeInPath, isDirectory: true)
                    let report = try exporter.exportMarkdown(to: outURL, projectIDOrKey: parsed.singleOption("--project"))
                    if parsed.asJSON { return self.jsonResult(report) }
                    return CLIResult(exitCode: 0, stdout: "Exported \(report.issueCount) markdown issues to \(report.outputDirectory)\n")
                }
            }
        default:
            return errorResult(code: "invalid_arguments", message: "不明な export 形式です: \(format)", exitCode: 2, asJSON: false)
        }
    }

    private func runImport(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let format = arguments.first, format == "json" else {
            return errorResult(code: "invalid_arguments", message: "import json --input <DIR> を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())
        switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--input"]) {
        case .failure(let r): return r
        case .success(let parsed):
            guard let input = parsed.singleOption("--input") else {
                return errorResult(code: "invalid_arguments", message: "--input は必須です。", exitCode: 2, asJSON: parsed.asJSON)
            }
            return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { db, _ in
                guard let layout = db.layout else { throw DomainError.invalidInput("layout unavailable") }
                let exporter = WorkspaceExporter(database: db, attachmentStore: AttachmentStore(layout: layout), notifier: DarwinDatabaseChangeNotifier())
                let inURL = URL(fileURLWithPath: (input as NSString).expandingTildeInPath, isDirectory: true)
                let report = try exporter.importJSON(from: inURL)
                if parsed.asJSON { return self.jsonResult(report) }
                return CLIResult(exitCode: 0, stdout: "Imported \(report.projectCount) projects, \(report.issueCount) issues, \(report.attachmentCount) attachments\n")
            }
        }
    }

    // MARK: - doc & event

    private func runDoc(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let sub = arguments.first else {
            return errorResult(code: "invalid_arguments", message: "doc のサブコマンド（list / get / create / update / delete / link / unlink）を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())
        switch sub {
        case "list":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--project", "--query"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let project = parsed.singleOption("--project") else {
                    return errorResult(code: "invalid_arguments", message: "--project は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let docs = try repo.listDocuments(projectIDOrKey: project, query: parsed.singleOption("--query"))
                    if parsed.asJSON { return self.jsonResult(docs) }
                    if docs.isEmpty { return CLIResult(exitCode: 0, stdout: "(no documents)\n") }
                    return CLIResult(exitCode: 0, stdout: docs.map { "\($0.id)\t\($0.title)" }.joined(separator: "\n") + "\n")
                }
            }
        case "get":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let id = parsed.positionals.first else {
                    return errorResult(code: "invalid_arguments", message: "ドキュメント ID を指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let detail = try repo.getDocumentDetail(id: id)
                    if parsed.asJSON { return self.jsonResult(detail) }
                    return CLIResult(exitCode: 0, stdout: "# \(detail.document.title)\n\n\(detail.document.bodyMarkdown)\n")
                }
            }
        case "create":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--project", "--title", "--body", "--parent"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let project = parsed.singleOption("--project"), let title = parsed.singleOption("--title") else {
                    return errorResult(code: "invalid_arguments", message: "--project と --title は必須です。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let doc = try repo.createDocument(
                        projectIDOrKey: project,
                        parentID: parsed.singleOption("--parent"),
                        title: title,
                        bodyMarkdown: parsed.singleOption("--body") ?? ""
                    )
                    if parsed.asJSON { return self.jsonResult(doc) }
                    return CLIResult(exitCode: 0, stdout: "Created document \(doc.title) (\(doc.id))\n")
                }
            }
        case "update":
            switch parseCommon(arguments: rest, allowFlags: ["--clear-parent"], allowOptions: ["--data-dir", "--title", "--body", "--parent"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let id = parsed.positionals.first else {
                    return errorResult(code: "invalid_arguments", message: "ドキュメント ID を指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    let doc = try repo.updateDocument(
                        id: id,
                        title: parsed.singleOption("--title"),
                        bodyMarkdown: parsed.singleOption("--body"),
                        parentID: parsed.singleOption("--parent"),
                        clearParent: parsed.flags.contains("--clear-parent")
                    )
                    if parsed.asJSON { return self.jsonResult(doc) }
                    return CLIResult(exitCode: 0, stdout: "Updated document \(doc.title) (\(doc.id))\n")
                }
            }
        case "delete":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let id = parsed.positionals.first else {
                    return errorResult(code: "invalid_arguments", message: "ドキュメント ID を指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    try repo.deleteDocument(id: id)
                    if parsed.asJSON { return self.jsonResult(["deleted": id]) }
                    return CLIResult(exitCode: 0, stdout: "Deleted document \(id)\n")
                }
            }
        case "link":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--issue"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let docID = parsed.positionals.first, let issueRef = parsed.singleOption("--issue") else {
                    return errorResult(code: "invalid_arguments", message: "doc link <DOC_ID> --issue <KEY|ID> を指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    try repo.linkDocumentIssue(documentID: docID, issueIDOrKey: issueRef)
                    if parsed.asJSON { return self.jsonResult(["linked": "true", "documentID": docID, "issue": issueRef]) }
                    return CLIResult(exitCode: 0, stdout: "Linked \(docID) <-> \(issueRef)\n")
                }
            }
        case "unlink":
            switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--issue"]) {
            case .failure(let r): return r
            case .success(let parsed):
                guard let docID = parsed.positionals.first, let issueRef = parsed.singleOption("--issue") else {
                    return errorResult(code: "invalid_arguments", message: "doc unlink <DOC_ID> --issue <KEY|ID> を指定してください。", exitCode: 2, asJSON: parsed.asJSON)
                }
                return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                    try repo.unlinkDocumentIssue(documentID: docID, issueIDOrKey: issueRef)
                    if parsed.asJSON { return self.jsonResult(["unlinked": "true", "documentID": docID, "issue": issueRef]) }
                    return CLIResult(exitCode: 0, stdout: "Unlinked \(docID) <-> \(issueRef)\n")
                }
            }
        default:
            return errorResult(code: "invalid_arguments", message: "不明な doc サブコマンドです: \(sub)", exitCode: 2, asJSON: false)
        }
    }

    private func runEvent(arguments: [String], environment: [String: String]) -> CLIResult {
        guard let sub = arguments.first, sub == "list" else {
            return errorResult(code: "invalid_arguments", message: "event list を指定してください。", exitCode: 2, asJSON: false)
        }
        let rest = Array(arguments.dropFirst())
        switch parseCommon(arguments: rest, allowFlags: [], allowOptions: ["--data-dir", "--since", "--project", "--limit"], allowMultiOptions: ["--event"]) {
        case .failure(let r): return r
        case .success(let parsed):
            let since = parsed.singleOption("--since").flatMap(Int64.init) ?? 0
            let limit = parsed.singleOption("--limit").flatMap(Int.init) ?? 100
            let eventTypes = parsed.multiOptions["--event"]
            return withDatabase(dataDir: parsed.singleOption("--data-dir"), environment: environment, asJSON: parsed.asJSON) { _, repo in
                let events = try repo.listWorkspaceEvents(
                    afterSeq: since,
                    projectIDOrKey: parsed.singleOption("--project"),
                    eventTypes: eventTypes,
                    limit: limit
                )
                if parsed.asJSON { return self.jsonResult(events) }
                if events.isEmpty { return CLIResult(exitCode: 0, stdout: "(no events)\n") }
                return CLIResult(exitCode: 0, stdout: events.map { "\($0.seq)\t\($0.eventType)\t\($0.entityID)" }.joined(separator: "\n") + "\n")
            }
        }
    }

    // MARK: - Helpers

    private struct ParsedArgs {
        var asJSON = false
        var flags = Set<String>()
        var options: [String: String] = [:]
        var multiOptions: [String: [String]] = [:]
        var positionals: [String] = []

        func singleOption(_ key: String) -> String? {
            options[key]
        }
    }

    private func parseCommon(
        arguments: [String],
        allowFlags: Set<String>,
        allowOptions: Set<String>,
        allowMultiOptions: Set<String> = []
    ) -> Result<ParsedArgs, CLIResult> {
        var parsed = ParsedArgs()
        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            if arg == "--json" {
                parsed.asJSON = true
            } else if arg == "--help" || arg == "-h" {
                return .failure(CLIResult(exitCode: 0, stdout: Self.helpText))
            } else if allowFlags.contains(arg) {
                parsed.flags.insert(arg)
            } else if allowOptions.contains(arg) {
                guard index + 1 < arguments.count else {
                    return .failure(errorResult(code: "invalid_arguments", message: "\(arg) には値が必要です。", exitCode: 2, asJSON: parsed.asJSON))
                }
                index += 1
                parsed.options[arg] = arguments[index]
            } else if allowMultiOptions.contains(arg) {
                guard index + 1 < arguments.count else {
                    return .failure(errorResult(code: "invalid_arguments", message: "\(arg) には値が必要です。", exitCode: 2, asJSON: parsed.asJSON))
                }
                index += 1
                parsed.multiOptions[arg, default: []].append(arguments[index])
            } else if arg.hasPrefix("-") {
                return .failure(errorResult(code: "invalid_arguments", message: "不明なオプションです: \(arg)", exitCode: 2, asJSON: parsed.asJSON))
            } else {
                parsed.positionals.append(arg)
            }
            index += 1
        }
        return .success(parsed)
    }

    private func withDatabase(
        dataDir: String?,
        environment: [String: String],
        asJSON: Bool,
        action: (AppDatabase, GRDBWorkspaceRepository) throws -> CLIResult
    ) -> CLIResult {
        let resolver = DataDirectoryResolver()
        let layout: DataDirectoryLayout
        do {
            layout = try resolver.resolve(cliOption: dataDir, environment: environment)
        } catch {
            return errorResult(
                code: "data_dir_not_configured",
                message: error.localizedDescription,
                exitCode: 2,
                asJSON: asJSON
            )
        }

        do {
            let db = try AppDatabase.open(layout: layout)
            let repo = GRDBWorkspaceRepository(database: db, notifier: DarwinDatabaseChangeNotifier())
            return try action(db, repo)
        } catch let error as DomainError {
            let exitCode: Int32
            switch error {
            case .notFound: exitCode = 3
            case .conflict, .idempotencyConflict: exitCode = 4
            case .invalidInput, .selfLinkNotAllowed: exitCode = 2
            }
            return errorResult(code: error.errorCode, message: error.localizedDescription, exitCode: exitCode, asJSON: asJSON)
        } catch {
            return errorResult(code: "database_error", message: error.localizedDescription, exitCode: 5, asJSON: asJSON)
        }
    }

    private func jsonResult<T: Encodable>(_ value: T) -> CLIResult {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        do {
            let data = try encoder.encode(value)
            return CLIResult(exitCode: 0, stdout: String(decoding: data, as: UTF8.self) + "\n")
        } catch {
            return errorResult(code: "encoding_error", message: error.localizedDescription, exitCode: 5, asJSON: true)
        }
    }

    private func errorResult(
        code: String,
        message: String,
        exitCode: Int32,
        asJSON: Bool
    ) -> CLIResult {
        if asJSON {
            let payload = ErrorPayload(error: .init(code: code, message: message))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            if let data = try? encoder.encode(payload) {
                let text = String(decoding: data, as: UTF8.self) + "\n"
                return CLIResult(exitCode: exitCode, stdout: text, stderr: "")
            }
        }
        return CLIResult(exitCode: exitCode, stderr: "error[\(code)]: \(message)\n")
    }

    private static let helpText = """
    localplan - LocalPlan headless CLI (Phase 3)

    USAGE:
      localplan --version
      localplan --help
      localplan status [--data-dir <path>] [--json]
      localplan project list [--data-dir <path>] [--include-archived] [--json]
      localplan project create --key <KEY> --name <NAME> [--description <TEXT>] [--data-dir <path>] [--json]
      localplan column list --project <KEY|ID> [--data-dir <path>] [--json]
      localplan issue list [--project <KEY|ID>] [--column <COL>] [--priority <P>] [--label <NAME>] [--cycle <ID>] [--initiative <ID>] [--query <Q>] [--include-archived] [--data-dir <path>] [--json]
      localplan issue get <KEY|ID> [--data-dir <path>] [--json]
      localplan issue create --project <KEY|ID> --title <TITLE> [--body <MD>] [--column <COL>] [--priority <P>] [--start <DATE>] [--due <DATE>] [--cycle <ID>] [--initiative <ID>] [--label <NAME>...] [--parent <KEY|ID>] [--idempotency-key <KEY>] [--data-dir <path>] [--json]
      localplan issue update <KEY|ID> [--title <TITLE>] [--body <MD>] [--column <COL>] [--priority <P>] [--start <DATE>] [--clear-start] [--due <DATE>] [--clear-due] [--cycle <ID>] [--clear-cycle] [--initiative <ID>] [--clear-initiative] [--data-dir <path>] [--json]
      localplan issue move <KEY|ID> --column <COL> [--data-dir <path>] [--json]
      localplan issue comment add <KEY|ID> --body <MD> [--data-dir <path>] [--json]
      localplan cycle list --project <KEY|ID> [--data-dir <path>] [--json]
      localplan cycle create --project <KEY|ID> --name <NAME> --start <DATE> --end <DATE> [--status <S>] [--data-dir <path>] [--json]
      localplan cycle rollover --from <ID> --to <ID> [--data-dir <path>] [--json]
      localplan initiative list [--data-dir <path>] [--json]
      localplan initiative create --name <NAME> [--target <DATE>] [--status <S>] [--data-dir <path>] [--json]
      localplan doc list --project <KEY|ID> [--query <Q>] [--data-dir <path>] [--json]
      localplan doc get <DOC_ID> [--data-dir <path>] [--json]
      localplan doc create --project <KEY|ID> --title <TITLE> [--body <MD>] [--parent <DOC_ID>] [--data-dir <path>] [--json]
      localplan doc update <DOC_ID> [--title <TITLE>] [--body <MD>] [--parent <DOC_ID>] [--clear-parent] [--data-dir <path>] [--json]
      localplan doc delete <DOC_ID> [--data-dir <path>] [--json]
      localplan doc link <DOC_ID> --issue <KEY|ID> [--data-dir <path>] [--json]
      localplan doc unlink <DOC_ID> --issue <KEY|ID> [--data-dir <path>] [--json]
      localplan event list [--since <SEQ>] [--project <KEY|ID>] [--event <TYPE>...] [--limit <N>] [--data-dir <path>] [--json]
      localplan export json --output <DIR> [--data-dir <path>] [--json]
      localplan export markdown --output <DIR> [--project <KEY|ID>] [--data-dir <path>] [--json]
      localplan import json --input <DIR> [--data-dir <path>] [--json]
      localplan watch [--data-dir <path>] [--since <SEQ> | --from-start] [--project <KEY|ID>] [--event <TYPE>...] [--once] [--poll-ms <MS>]
      localplan mcp [--data-dir <path>]
      localplan serve [--data-dir <path>] [--port <PORT>] [--host 127.0.0.1]

    ENVIRONMENT:
      LOCALPLAN_DATA_DIR    共有データディレクトリのパス
      LOCALPLAN_API_TOKEN   localplan serve の Bearer トークン上書き
    """ + "\n"
}
