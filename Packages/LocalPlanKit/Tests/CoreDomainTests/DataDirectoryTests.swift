import CoreDomain
import Foundation
import Testing

@Suite("DataDirectory")
struct DataDirectoryTests {
    @Test("layout builds expected child paths")
    func layoutPaths() {
        let root = URL(fileURLWithPath: "/tmp/localplan-test", isDirectory: true)
        let layout = DataDirectoryLayout(rootURL: root)

        #expect(layout.databaseURL.lastPathComponent == "localplan.sqlite")
        #expect(layout.attachmentsDirectoryURL.lastPathComponent == "attachments")
        #expect(layout.backupsDirectoryURL.lastPathComponent == "backups")
        #expect(layout.serveTokenURL.lastPathComponent == "serve.token")
    }

    @Test("resolver prioritizes CLI option over environment and config")
    func resolverPriority() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-config-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let configURL = tempDir.appendingPathComponent("config.json")
        try Data(#"{"dataDir":"/tmp/from-config"}"#.utf8).write(to: configURL)

        let resolver = DataDirectoryResolver()

        let fromCLI = try resolver.resolve(
            cliOption: "/tmp/from-cli",
            environment: [DataDirectoryResolver.environmentKey: "/tmp/from-env"],
            configFileURL: configURL
        )
        #expect(fromCLI.rootURL.path == "/tmp/from-cli")

        let fromEnv = try resolver.resolve(
            cliOption: nil,
            environment: [DataDirectoryResolver.environmentKey: "/tmp/from-env"],
            configFileURL: configURL
        )
        #expect(fromEnv.rootURL.path == "/tmp/from-env")

        let fromConfig = try resolver.resolve(
            cliOption: nil,
            environment: [:],
            configFileURL: configURL
        )
        #expect(fromConfig.rootURL.path == "/tmp/from-config")
    }

    @Test("resolver throws when unconfigured")
    func resolverThrowsWhenMissing() {
        let resolver = DataDirectoryResolver()
        #expect(throws: DataDirectoryResolutionError.notConfigured) {
            _ = try resolver.resolve(cliOption: nil, environment: [:], configFileURL: nil, defaultURL: nil)
        }
    }
}
