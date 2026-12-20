import Foundation

public protocol DatabaseStatusProviding: Sendable {
    func loadStatus() throws -> DatabaseStatus
}

public enum AppAction: Sendable, Equatable {
    case configureDataDirectory(URL)
    case refreshStatus
    case dismissError
}
