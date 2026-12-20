import CoreDomain
import Foundation
import GRDB
import Storage
import Testing

private final class CallbackFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _hitCount = 0

    var hitCount: Int {
        lock.withLock { _hitCount }
    }

    func increment() {
        lock.withLock { _hitCount += 1 }
    }
}

@Suite("PerformanceAndRealtime")
struct PerformanceAndRealtimeTests {
    @Test("3,000 issues bulk insert, list, filter, and Japanese LIKE search respond under 1 second")
    func threeThousandIssuesBenchmark() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-bench-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let layout = DataDirectoryLayout(rootURL: tempDir)
        let db = try AppDatabase.open(layout: layout)
        let repo = GRDBWorkspaceRepository(database: db)

        let project = try repo.createProject(CreateProjectInput(key: "BM", name: "Benchmark"))
        let columns = try repo.listColumns(projectIDOrKey: project.id)
        let issueType = try repo.listIssueTypes(projectIDOrKey: project.id).first

        let totalCount = 3_000
        let nowText = DateFormatting.string(from: Date())

        let insertStart = ContinuousClock.now
        try db.dbWriter.write { sqlite in
            for i in 1...totalCount {
                let col = columns[i % columns.count]
                let priority = (i / columns.count) % 5
                let isTarget = (i % 100 == 0)
                let title = isTarget
                    ? "緊急レビュー対象タスク #\(i) 設計確認"
                    : "通常実装タスク #\(i) モジュール整備"
                let body = isTarget
                    ? "社外秘データのローカル保存と検証メモ \(i)"
                    : "ダミー本文データ \(i)"

                try sqlite.execute(
                    sql: """
                    INSERT INTO issue (
                        id, project_id, number, column_id, issue_type_id, parent_id,
                        title, body_markdown, priority, due_date, position, created_at, updated_at, archived_at
                    ) VALUES (?, ?, ?, ?, ?, NULL, ?, ?, ?, NULL, ?, ?, ?, NULL)
                    """,
                    arguments: [
                        UUID().uuidString.lowercased(),
                        project.id,
                        i,
                        col.id,
                        issueType?.id,
                        title,
                        body,
                        priority,
                        Double(i) * 1024.0,
                        nowText,
                        nowText
                    ]
                )
            }
            try sqlite.execute(
                sql: "UPDATE project SET next_issue_number = ? WHERE id = ?",
                arguments: [totalCount + 1, project.id]
            )
        }
        let insertElapsed = ContinuousClock.now - insertStart

        let listStart = ContinuousClock.now
        let allIssues = try repo.listIssues(filter: IssueFilter(projectKeyOrID: project.id))
        let listElapsed = ContinuousClock.now - listStart

        let filterStart = ContinuousClock.now
        let urgentInTodo = try repo.listIssues(filter: IssueFilter(
            projectKeyOrID: project.id,
            columnIdentifier: "todo",
            priority: .urgent
        ))
        let filterElapsed = ContinuousClock.now - filterStart

        let searchStart = ContinuousClock.now
        let japaneseMatches = try repo.listIssues(filter: IssueFilter(
            projectKeyOrID: project.id,
            query: "緊急レビュー"
        ))
        let searchElapsed = ContinuousClock.now - searchStart

        let shortSearchStart = ContinuousClock.now
        let twoCharMatches = try repo.listIssues(filter: IssueFilter(
            projectKeyOrID: project.id,
            query: "緊急"
        ))
        let shortSearchElapsed = ContinuousClock.now - shortSearchStart

        print(
            """
            [Benchmark 3,000 issues]
              insert: \(insertElapsed)
              list all (\(allIssues.count)): \(listElapsed)
              filter todo+urgent (\(urgentInTodo.count)): \(filterElapsed)
              FTS5 search '緊急レビュー' (\(japaneseMatches.count)): \(searchElapsed)
              LIKE fallback '緊急' (\(twoCharMatches.count)): \(shortSearchElapsed)
            """
        )

        #expect(allIssues.count == totalCount)
        #expect(japaneseMatches.count == 30)
        #expect(twoCharMatches.count == 30)
        #expect(!urgentInTodo.isEmpty)
        #expect(listElapsed < .seconds(1))
        #expect(filterElapsed < .seconds(1))
        #expect(searchElapsed < .seconds(1))
        #expect(shortSearchElapsed < .seconds(1))
    }

    @Test("DatabaseChangeObserver fires when another connection writes and notifies")
    func realtimeObserverDetectsExternalWrite() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-rt-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let layout = DataDirectoryLayout(rootURL: tempDir)
        let db1 = try AppDatabase.open(layout: layout)
        let db2 = try AppDatabase.open(layout: layout)
        let repo2 = GRDBWorkspaceRepository(database: db2, notifier: DarwinDatabaseChangeNotifier())

        // Ensure db1 stays open as reader while observer listens
        #expect(try db1.fetchStatus().journalMode == "wal")

        let flag = CallbackFlag()
        let observer = DatabaseChangeObserver(
            dataDirectoryURL: layout.rootURL,
            debounceMilliseconds: 30
        )
        observer.start {
            flag.increment()
        }
        defer { observer.stop() }

        _ = try repo2.createProject(CreateProjectInput(key: "RT", name: "Realtime"))

        let deadline = ContinuousClock.now.advanced(by: .seconds(3))
        while flag.hitCount == 0 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(flag.hitCount > 0)
    }
}
