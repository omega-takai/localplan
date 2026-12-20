import CoreDomain
import Foundation
import Security

public enum ServeTokenStore {
    public static let environmentKey = "LOCALPLAN_API_TOKEN"

    public static func loadOrCreateToken(
        layout: DataDirectoryLayout,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws -> String {
        if let raw = environment[environmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !raw.isEmpty {
            return raw
        }

        let tokenURL = layout.serveTokenURL
        let fm = FileManager.default
        if fm.fileExists(atPath: tokenURL.path) {
            let text = try String(contentsOf: tokenURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenURL.path)
                return text
            }
        }

        let token = generateTokenHex(byteCount: 32)
        try Data((token + "\n").utf8).write(to: tokenURL, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenURL.path)
        return token
    }

    public static func generateTokenHex(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        if status != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            for i in 0..<byteCount {
                bytes[i] = UInt8.random(in: 0...255, using: &rng)
            }
        }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    public static func constantTimeEquals(_ lhs: String, _ rhs: String) -> Bool {
        let a = Array(lhs.utf8)
        let b = Array(rhs.utf8)
        if a.count != b.count {
            return false
        }
        var diff: UInt8 = 0
        for i in 0..<a.count {
            diff |= a[i] ^ b[i]
        }
        return diff == 0
    }
}
