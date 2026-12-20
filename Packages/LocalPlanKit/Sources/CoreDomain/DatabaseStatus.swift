import Foundation

public struct DatabaseStatus: Sendable, Equatable, Codable {
    public let databasePath: String
    public let schemaVersion: String
    public let sqliteVersion: String
    public let journalMode: String
    public let foreignKeysEnabled: Bool
    public let busyTimeoutMilliseconds: Int
    public let fts5Enabled: Bool

    public init(
        databasePath: String,
        schemaVersion: String,
        sqliteVersion: String,
        journalMode: String,
        foreignKeysEnabled: Bool,
        busyTimeoutMilliseconds: Int,
        fts5Enabled: Bool
    ) {
        self.databasePath = databasePath
        self.schemaVersion = schemaVersion
        self.sqliteVersion = sqliteVersion
        self.journalMode = journalMode
        self.foreignKeysEnabled = foreignKeysEnabled
        self.busyTimeoutMilliseconds = busyTimeoutMilliseconds
        self.fts5Enabled = fts5Enabled
    }
}
