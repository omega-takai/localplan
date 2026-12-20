import CoreDomain
import CryptoKit
import Foundation

public struct AttachmentStore: AttachmentManaging, Sendable {
    public let attachmentsDirectoryURL: URL

    public init(layout: DataDirectoryLayout) {
        self.attachmentsDirectoryURL = layout.attachmentsDirectoryURL
    }

    public init(attachmentsDirectoryURL: URL) {
        self.attachmentsDirectoryURL = attachmentsDirectoryURL
    }

    public func fileURL(forSHA256 sha256: String) -> URL {
        let normalized = sha256.lowercased()
        let prefix = String(normalized.prefix(2))
        return attachmentsDirectoryURL
            .appendingPathComponent(prefix, isDirectory: true)
            .appendingPathComponent(normalized, isDirectory: false)
    }

    public func importData(_ data: Data) throws -> AttachmentImportResult {
        let digest = SHA256.hash(data: data)
        let sha256 = digest.map { String(format: "%02x", $0) }.joined()
        let destination = fileURL(forSHA256: sha256)
        let parent = destination.deletingLastPathComponent()

        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            return AttachmentImportResult(
                sha256: sha256,
                byteSize: Int64(data.count),
                deduplicated: true,
                storedPath: destination.path
            )
        }

        if !fm.fileExists(atPath: parent.path) {
            try fm.createDirectory(
                at: parent,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }

        try data.write(to: destination, options: [.atomic])
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)

        return AttachmentImportResult(
            sha256: sha256,
            byteSize: Int64(data.count),
            deduplicated: false,
            storedPath: destination.path
        )
    }

    public func importFile(at sourceURL: URL) throws -> AttachmentImportResult {
        let data = try Data(contentsOf: sourceURL)
        return try importData(data)
    }

    public func collectGarbage(
        referencedSHA256s: Set<String>,
        gracePeriod: TimeInterval = 86_400,
        now: Date = Date()
    ) throws -> AttachmentGCReport {
        let fm = FileManager.default
        guard fm.fileExists(atPath: attachmentsDirectoryURL.path) else {
            return AttachmentGCReport(deletedCount: 0, freedBytes: 0, skippedWithinGraceCount: 0)
        }

        let normalizedRefs = Set(referencedSHA256s.map { $0.lowercased() })
        let cutoff = now.addingTimeInterval(-gracePeriod)

        var deletedCount = 0
        var freedBytes: Int64 = 0
        var skippedWithinGraceCount = 0

        let prefixDirs = try fm.contentsOfDirectory(
            at: attachmentsDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )

        for prefixDir in prefixDirs {
            let values = try prefixDir.resourceValues(forKeys: [.isDirectoryKey])
            guard values.isDirectory == true else { continue }

            let files = try fm.contentsOfDirectory(
                at: prefixDir,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            )

            for file in files {
                let attrs = try file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey])
                guard attrs.isRegularFile == true else { continue }

                let hash = file.lastPathComponent.lowercased()
                if normalizedRefs.contains(hash) {
                    continue
                }

                let modified = attrs.contentModificationDate ?? now
                if modified > cutoff {
                    skippedWithinGraceCount += 1
                    continue
                }

                let size = Int64(attrs.fileSize ?? 0)
                try fm.removeItem(at: file)
                deletedCount += 1
                freedBytes += size
            }
        }

        return AttachmentGCReport(
            deletedCount: deletedCount,
            freedBytes: freedBytes,
            skippedWithinGraceCount: skippedWithinGraceCount
        )
    }
}
