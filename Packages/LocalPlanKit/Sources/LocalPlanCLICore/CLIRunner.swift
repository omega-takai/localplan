import CoreDomain
import Foundation
import Storage

public struct CLIResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String = "", stderr: String = "") {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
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
        default:
            return CLIResult(
                exitCode: 2,
                stderr: "不明なコマンドです: \(first)\n\n\(Self.helpText)"
            )
        }
    }

    private func runStatus(arguments: [String], environment: [String: String]) -> CLIResult {
        var dataDirOption: String?
        var outputJSON = false

        var index = 0
        while index < arguments.count {
            let arg = arguments[index]
            switch arg {
            case "--json":
                outputJSON = true
            case "--data-dir":
                guard index + 1 < arguments.count else {
                    return errorResult(
                        code: "invalid_arguments",
                        message: "--data-dir にはパスが必要です。",
                        exitCode: 2,
                        asJSON: outputJSON
                    )
                }
                index += 1
                dataDirOption = arguments[index]
            case "--help", "-h":
                return CLIResult(exitCode: 0, stdout: Self.helpText)
            default:
                return errorResult(
                    code: "invalid_arguments",
                    message: "不明なオプションです: \(arg)",
                    exitCode: 2,
                    asJSON: outputJSON
                )
            }
            index += 1
        }

        let resolver = DataDirectoryResolver()
        let layout: DataDirectoryLayout
        do {
            layout = try resolver.resolve(cliOption: dataDirOption, environment: environment)
        } catch {
            return errorResult(
                code: "data_dir_not_configured",
                message: error.localizedDescription,
                exitCode: 2,
                asJSON: outputJSON
            )
        }

        do {
            let database = try AppDatabase.open(layout: layout)
            let status = try database.fetchStatus()

            if outputJSON {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                let data = try encoder.encode(status)
                let text = String(decoding: data, as: UTF8.self) + "\n"
                return CLIResult(exitCode: 0, stdout: text)
            } else {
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
        } catch {
            return errorResult(
                code: "database_error",
                message: error.localizedDescription,
                exitCode: 5,
                asJSON: outputJSON
            )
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
    localplan - LocalPlan headless CLI (Phase 0)

    USAGE:
      localplan --version
      localplan --help
      localplan status [--data-dir <path>] [--json]

    ENVIRONMENT:
      LOCALPLAN_DATA_DIR   共有データディレクトリのパス
    """ + "\n"
}
