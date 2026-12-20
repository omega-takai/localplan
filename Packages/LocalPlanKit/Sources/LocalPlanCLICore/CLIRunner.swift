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
                allowOptions: ["--data-dir", "--project", "--column", "--priority", "--label", "--query"]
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
                allowOptions: ["--data-dir", "--project", "--title", "--body", "--column", "--priority", "--due", "--parent", "--idempotency-key"],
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
                        dueDate: dueDate,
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
                allowFlags: ["--clear-due"],
                allowOptions: ["--data-dir", "--title", "--body", "--column", "--priority", "--due"]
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
                            dueDate: dueDate,
                            clearDueDate: parsed.flags.contains("--clear-due")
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
    localplan - LocalPlan headless CLI (Phase 1-A)

    USAGE:
      localplan --version
      localplan --help
      localplan status [--data-dir <path>] [--json]
      localplan project list [--data-dir <path>] [--include-archived] [--json]
      localplan project create --key <KEY> --name <NAME> [--description <TEXT>] [--data-dir <path>] [--json]
      localplan column list --project <KEY|ID> [--data-dir <path>] [--json]
      localplan issue list [--project <KEY|ID>] [--column <COL>] [--priority <P>] [--label <NAME>] [--query <Q>] [--include-archived] [--data-dir <path>] [--json]
      localplan issue get <KEY|ID> [--data-dir <path>] [--json]
      localplan issue create --project <KEY|ID> --title <TITLE> [--body <MD>] [--column <COL>] [--priority <P>] [--due <DATE>] [--label <NAME>...] [--parent <KEY|ID>] [--idempotency-key <KEY>] [--data-dir <path>] [--json]
      localplan issue update <KEY|ID> [--title <TITLE>] [--body <MD>] [--column <COL>] [--priority <P>] [--due <DATE>] [--clear-due] [--data-dir <path>] [--json]
      localplan issue move <KEY|ID> --column <COL> [--data-dir <path>] [--json]
      localplan issue comment add <KEY|ID> --body <MD> [--data-dir <path>] [--json]
      localplan serve [--data-dir <path>] [--port <PORT>] [--host 127.0.0.1]

    ENVIRONMENT:
      LOCALPLAN_DATA_DIR    共有データディレクトリのパス
      LOCALPLAN_API_TOKEN   localplan serve の Bearer トークン上書き
    """ + "\n"
}
