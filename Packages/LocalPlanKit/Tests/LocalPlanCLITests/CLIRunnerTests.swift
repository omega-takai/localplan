import CoreDomain
import Foundation
import LocalPlanCLICore
import Testing

@Suite("CLIRunner")
struct CLIRunnerTests {
    @Test("--version prints localplan version")
    func versionCommand() {
        let result = CLIRunner().run(arguments: ["--version"], environment: [:])
        #expect(result.exitCode == 0)
        #expect(result.stdout == "localplan \(CLIRunner.version)\n")
        #expect(result.stderr.isEmpty)
    }

    @Test("--help prints usage")
    func helpCommand() {
        let result = CLIRunner().run(arguments: ["--help"], environment: [:])
        #expect(result.exitCode == 0)
        #expect(result.stdout.contains("USAGE:"))
        #expect(result.stderr.isEmpty)
    }

    @Test("status --data-dir --json returns valid DatabaseStatus JSON")
    func statusJSON() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-cli-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let result = CLIRunner().run(
            arguments: ["status", "--data-dir", tempDir.path, "--json"],
            environment: [:]
        )

        #expect(result.exitCode == 0)
        #expect(result.stderr.isEmpty)

        let status = try JSONDecoder().decode(DatabaseStatus.self, from: Data(result.stdout.utf8))
        #expect(status.journalMode == "wal")
        #expect(status.foreignKeysEnabled == true)
        #expect(status.busyTimeoutMilliseconds == 5000)
        #expect(status.fts5Enabled == true)
        #expect(status.schemaVersion == "v3_knowledge_and_events")
    }

    @Test("unknown command exits with code 2")
    func unknownCommand() {
        let result = CLIRunner().run(arguments: ["nope"], environment: [:])
        #expect(result.exitCode == 2)
        #expect(!result.stderr.isEmpty)
    }
}
