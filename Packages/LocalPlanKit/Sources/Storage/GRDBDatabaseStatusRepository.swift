import CoreDomain
import Foundation

public struct GRDBDatabaseStatusRepository: DatabaseStatusProviding {
    private let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }

    public func loadStatus() throws -> DatabaseStatus {
        try database.fetchStatus()
    }
}
