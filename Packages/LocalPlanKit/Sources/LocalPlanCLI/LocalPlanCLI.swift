import Foundation
import LocalPlanCLICore

@main
struct LocalPlanCommand {
    static func main() {
        let runner = CLIRunner()
        let result = runner.run(
            arguments: Array(CommandLine.arguments.dropFirst()),
            environment: ProcessInfo.processInfo.environment
        )

        if !result.stdout.isEmpty {
            FileHandle.standardOutput.write(Data(result.stdout.utf8))
        }
        if !result.stderr.isEmpty {
            FileHandle.standardError.write(Data(result.stderr.utf8))
        }

        exit(result.exitCode)
    }
}
