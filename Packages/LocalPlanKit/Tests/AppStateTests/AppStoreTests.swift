import AppState
import CoreDomain
import Foundation
import Testing

private struct MockStatusProvider: DatabaseStatusProviding {
    let result: Result<DatabaseStatus, any Error>

    func loadStatus() throws -> DatabaseStatus {
        try result.get()
    }
}

private enum MockFailure: LocalizedError {
    case boom
    var errorDescription: String? { "mock failure" }
}

@Suite("AppStore")
@MainActor
struct AppStoreTests {
    @Test("configures directory and refreshes status")
    func configureAndRefresh() {
        let sample = DatabaseStatus(
            databasePath: "/tmp/localplan.sqlite",
            schemaVersion: "v0_meta",
            sqliteVersion: "3.54.0",
            journalMode: "wal",
            foreignKeysEnabled: true,
            busyTimeoutMilliseconds: 5000,
            fts5Enabled: true
        )
        let store = AppStore { _ in MockStatusProvider(result: .success(sample)) }

        let dir = URL(fileURLWithPath: "/tmp/data", isDirectory: true)
        store.send(.configureDataDirectory(dir))

        #expect(store.dataDirectoryURL == dir.standardizedFileURL)
        #expect(store.databaseStatus == sample)
        #expect(store.errorMessage == nil)

        store.send(.refreshStatus)
        #expect(store.databaseStatus == sample)
    }

    @Test("records error message and clears on dismissError")
    func errorHandling() {
        let store = AppStore { _ in MockStatusProvider(result: .failure(MockFailure.boom)) }
        store.send(.configureDataDirectory(URL(fileURLWithPath: "/tmp/bad", isDirectory: true)))

        #expect(store.databaseStatus == nil)
        #expect(store.errorMessage == "mock failure")

        store.send(.dismissError)
        #expect(store.errorMessage == nil)
    }
}
