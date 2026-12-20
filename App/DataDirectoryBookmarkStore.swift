import Foundation

@MainActor
final class DataDirectoryBookmarkStore {
    private static let bookmarkKey = "localplan.dataDirectory.securityScopedBookmark"

    private let userDefaults: UserDefaults
    private var activeURL: URL?

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    func save(url: URL) throws {
        let data = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        userDefaults.set(data, forKey: Self.bookmarkKey)
        updateActiveAccess(to: url)
    }

    func restore() -> URL? {
        guard let data = userDefaults.data(forKey: Self.bookmarkKey) else {
            return nil
        }

        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else {
            return nil
        }

        updateActiveAccess(to: url)

        if isStale {
            try? save(url: url)
        }

        return url
    }

    func stopAccessing() {
        activeURL?.stopAccessingSecurityScopedResource()
        activeURL = nil
    }

    private func updateActiveAccess(to newURL: URL) {
        if activeURL?.standardizedFileURL == newURL.standardizedFileURL {
            return
        }
        activeURL?.stopAccessingSecurityScopedResource()
        _ = newURL.startAccessingSecurityScopedResource()
        activeURL = newURL
    }
}
