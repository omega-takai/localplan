import CoreDomain
import Foundation

public struct WatchOptions: Sendable, Equatable {
    public let dataDirectory: String?
    public let sinceSeq: Int64?
    public let fromStart: Bool
    public let project: String?
    public let eventTypes: [String]
    public let once: Bool
    public let pollIntervalMilliseconds: Int

    public init(
        dataDirectory: String? = nil,
        sinceSeq: Int64? = nil,
        fromStart: Bool = false,
        project: String? = nil,
        eventTypes: [String] = [],
        once: Bool = false,
        pollIntervalMilliseconds: Int = 1000
    ) {
        self.dataDirectory = dataDirectory
        self.sinceSeq = sinceSeq
        self.fromStart = fromStart
        self.project = project
        self.eventTypes = eventTypes
        self.once = once
        self.pollIntervalMilliseconds = max(100, pollIntervalMilliseconds)
    }
}

public final class EventStreamWatcher: @unchecked Sendable {
    private let repository: any WorkspaceRepository
    private let options: WatchOptions
    private let lock = NSLock()
    private var lastSeq: Int64

    public init(repository: any WorkspaceRepository, options: WatchOptions) throws {
        self.repository = repository
        self.options = options
        if options.fromStart {
            self.lastSeq = 0
        } else if let sinceSeq = options.sinceSeq {
            self.lastSeq = max(0, sinceSeq)
        } else {
            self.lastSeq = try repository.latestWorkspaceEventSeq()
        }
    }

    public func currentSeq() -> Int64 {
        lock.withLock { lastSeq }
    }

    /// 新規イベントを取得し、1 イベント 1 行のコンパクト JSON Lines 文字列として返す。
    public func drainNextLines(batchLimit: Int = 200) throws -> [String] {
        let startSeq = lock.withLock { lastSeq }
        let events = try repository.listWorkspaceEvents(
            afterSeq: startSeq,
            projectIDOrKey: options.project,
            eventTypes: options.eventTypes.isEmpty ? nil : options.eventTypes,
            limit: batchLimit
        )
        guard !events.isEmpty else { return [] }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        var lines: [String] = []
        lines.reserveCapacity(events.count)
        var maxSeq = startSeq

        for event in events {
            let data = try encoder.encode(event)
            let line = String(decoding: data, as: UTF8.self)
            lines.append(line)
            if event.seq > maxSeq {
                maxSeq = event.seq
            }
        }

        lock.withLock {
            if maxSeq > lastSeq {
                lastSeq = maxSeq
            }
        }
        return lines
    }
}
