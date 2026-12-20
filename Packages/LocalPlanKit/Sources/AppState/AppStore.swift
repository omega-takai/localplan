import CoreDomain
import Foundation
import Observation

@MainActor
@Observable
public final class AppStore {
    public private(set) var dataDirectoryURL: URL?
    public private(set) var databaseStatus: DatabaseStatus?
    public private(set) var errorMessage: String?
    public var isInspectorPresented: Bool = true

    private let statusProviderFactory: @Sendable (URL) throws -> any DatabaseStatusProviding
    private var statusProvider: (any DatabaseStatusProviding)?

    public init(
        statusProviderFactory: @escaping @Sendable (URL) throws -> any DatabaseStatusProviding
    ) {
        self.statusProviderFactory = statusProviderFactory
    }

    public func send(_ action: AppAction) {
        switch action {
        case .configureDataDirectory(let url):
            configureDirectory(url)
        case .refreshStatus:
            refresh()
        case .dismissError:
            errorMessage = nil
        }
    }

    private func configureDirectory(_ url: URL) {
        do {
            let provider = try statusProviderFactory(url)
            let status = try provider.loadStatus()
            self.dataDirectoryURL = url.standardizedFileURL
            self.statusProvider = provider
            self.databaseStatus = status
            self.errorMessage = nil
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    private func refresh() {
        guard let statusProvider else { return }
        do {
            self.databaseStatus = try statusProvider.loadStatus()
            self.errorMessage = nil
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }
}
