import Foundation

public enum DataDirectoryResolutionError: Error, Sendable, Equatable, LocalizedError {
    case notConfigured
    case invalidConfigFile(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "データディレクトリが未指定です。--data-dir、環境変数 LOCALPLAN_DATA_DIR、または設定ファイルで指定してください。"
        case .invalidConfigFile(let detail):
            return "設定ファイルの読み込みに失敗しました: \(detail)"
        }
    }
}

public struct DataDirectoryResolver: Sendable {
    public static let environmentKey = "LOCALPLAN_DATA_DIR"

    private struct ConfigPayload: Decodable {
        let dataDir: String?
    }

    public init() {}

    /// 優先順位: `--data-dir` > 環境変数 `LOCALPLAN_DATA_DIR` > 設定ファイル JSON `{"dataDir": "..."}` > `defaultURL`
    public func resolve(
        cliOption: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        configFileURL: URL? = nil,
        defaultURL: URL? = nil
    ) throws -> DataDirectoryLayout {
        if let raw = normalizedPath(cliOption) {
            return DataDirectoryLayout(rootURL: expandPath(raw))
        }

        if let raw = normalizedPath(environment[Self.environmentKey]) {
            return DataDirectoryLayout(rootURL: expandPath(raw))
        }

        if let configFileURL, FileManager.default.fileExists(atPath: configFileURL.path) {
            do {
                let data = try Data(contentsOf: configFileURL)
                let payload = try JSONDecoder().decode(ConfigPayload.self, from: data)
                if let raw = normalizedPath(payload.dataDir) {
                    return DataDirectoryLayout(rootURL: expandPath(raw))
                }
            } catch {
                throw DataDirectoryResolutionError.invalidConfigFile(error.localizedDescription)
            }
        }

        if let defaultURL {
            return DataDirectoryLayout(rootURL: defaultURL)
        }

        throw DataDirectoryResolutionError.notConfigured
    }

    private func normalizedPath(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private func expandPath(_ raw: String) -> URL {
        let expanded = (raw as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true).standardizedFileURL
    }
}
