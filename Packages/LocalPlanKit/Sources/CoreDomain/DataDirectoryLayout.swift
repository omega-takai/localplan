import Foundation

public struct DataDirectoryLayout: Sendable, Equatable {
    public let rootURL: URL

    public init(rootURL: URL) {
        self.rootURL = rootURL.standardizedFileURL
    }

    public var databaseURL: URL {
        rootURL.appendingPathComponent("localplan.sqlite", isDirectory: false)
    }

    public var attachmentsDirectoryURL: URL {
        rootURL.appendingPathComponent("attachments", isDirectory: true)
    }

    public var backupsDirectoryURL: URL {
        rootURL.appendingPathComponent("backups", isDirectory: true)
    }

    public var serveTokenURL: URL {
        rootURL.appendingPathComponent("serve.token", isDirectory: false)
    }
}
