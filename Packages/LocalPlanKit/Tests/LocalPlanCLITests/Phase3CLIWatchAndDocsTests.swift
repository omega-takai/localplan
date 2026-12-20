import CoreDomain
import Foundation
import LocalPlanCLICore
import Storage
import Testing

@Suite("Phase3CLIWatchAndDocs")
struct Phase3CLIWatchAndDocsTests {
    private func parseJSON(_ text: String) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test("CLI doc CRUD, FTS5 search, link/unlink, and event list")
    func cliDocsAndEvents() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-p3cli-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let runner = CLIRunner()
        #expect(runner.run(arguments: ["project", "create", "--key", "DC", "--name", "Docs", "--data-dir", root.path, "--json"], environment: [:]).exitCode == 0)
        #expect(runner.run(arguments: ["issue", "create", "--project", "DC", "--title", "仕様検討", "--data-dir", root.path, "--json"], environment: [:]).exitCode == 0)

        let created = runner.run(arguments: ["doc", "create", "--project", "DC", "--title", "設計書", "--body", "イベント駆動設計", "--data-dir", root.path, "--json"], environment: [:])
        #expect(created.exitCode == 0)
        let docID = try #require((try parseJSON(created.stdout))["id"] as? String)

        let updated = runner.run(arguments: ["doc", "update", docID, "--body", "イベント駆動設計 v2", "--data-dir", root.path, "--json"], environment: [:])
        #expect(updated.exitCode == 0)

        let linked = runner.run(arguments: ["doc", "link", docID, "--issue", "DC-1", "--data-dir", root.path, "--json"], environment: [:])
        #expect(linked.exitCode == 0)

        let list = runner.run(arguments: ["doc", "list", "--project", "DC", "--query", "イベント駆動", "--data-dir", root.path, "--json"], environment: [:])
        #expect(list.exitCode == 0)
        #expect(list.stdout.contains(docID))

        let get = runner.run(arguments: ["doc", "get", docID, "--data-dir", root.path, "--json"], environment: [:])
        #expect(get.exitCode == 0)
        #expect(get.stdout.contains("revisions"))

        let unlinked = runner.run(arguments: ["doc", "unlink", docID, "--issue", "DC-1", "--data-dir", root.path, "--json"], environment: [:])
        #expect(unlinked.exitCode == 0)

        let events = runner.run(arguments: ["event", "list", "--project", "DC", "--data-dir", root.path, "--json"], environment: [:])
        #expect(events.exitCode == 0)
        #expect(events.stdout.contains("document.created"))
        #expect(events.stdout.contains("document.updated"))

        let deleted = runner.run(arguments: ["doc", "delete", docID, "--data-dir", root.path, "--json"], environment: [:])
        #expect(deleted.exitCode == 0)
    }

    @Test("EventStreamWatcher emits monotonic compact JSON Lines")
    func watchStreamIncremental() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)

        _ = try repo.createProject(CreateProjectInput(key: "WT", name: "Watch"))
        let watcher = try EventStreamWatcher(repository: repo, options: WatchOptions(fromStart: true, once: true))

        let firstBatch = try watcher.drainNextLines()
        #expect(firstBatch.count == 1)
        let firstObj = try parseJSON(firstBatch[0])
        #expect(firstObj["eventType"] as? String == "project.created")
        #expect(!firstBatch[0].contains("\n"))

        // Empty when no new events
        #expect(try watcher.drainNextLines().isEmpty)

        // Emit new issue + doc events
        _ = try repo.createIssue(CreateIssueInput(projectKeyOrID: "WT", title: "New Ticket"))
        _ = try repo.createDocument(projectIDOrKey: "WT", parentID: nil, title: "New Doc", bodyMarkdown: "hello")

        let secondBatch = try watcher.drainNextLines()
        #expect(secondBatch.count == 2)
        let seq0 = try #require((try parseJSON(firstBatch[0]))["seq"] as? Int64)
        let seq1 = try #require((try parseJSON(secondBatch[0]))["seq"] as? Int64)
        let seq2 = try #require((try parseJSON(secondBatch[1]))["seq"] as? Int64)
        #expect(seq0 < seq1 && seq1 < seq2)
        #expect(watcher.currentSeq() == seq2)
    }

    @Test("HTTPAPIRouter serves docs and events endpoints")
    func httpDocsAndEvents() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        let router = HTTPAPIRouter(database: db, repository: repo, expectedToken: "tok", expectedPort: 47821)
        let headers = ["Host": "127.0.0.1:47821", "Authorization": "Bearer tok", "Content-Type": "application/json"]

        _ = try repo.createProject(CreateProjectInput(key: "HD", name: "HTTPDocs"))
        _ = try repo.createIssue(CreateIssueInput(projectKeyOrID: "HD", title: "Linked"))

        let createDoc = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/projects/HD/docs",
            headers: headers,
            body: Data(#"{"title":"API仕様","bodyMarkdown":"詳細説明"}"#.utf8)
        ))
        #expect(createDoc.statusCode == 201)
        let docID = try #require((try parseJSON(String(decoding: createDoc.body, as: UTF8.self)))["id"] as? String)

        let link = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/docs/\(docID)/issues",
            headers: headers,
            body: Data(#"{"issue":"HD-1"}"#.utf8)
        ))
        #expect(link.statusCode == 201)

        let listDocs = router.handle(HTTPRequest(
            method: "GET",
            target: "/v1/projects/HD/docs?q=API",
            headers: headers
        ))
        #expect(listDocs.statusCode == 200)
        #expect(String(decoding: listDocs.body, as: UTF8.self).contains(docID))

        let events = router.handle(HTTPRequest(
            method: "GET",
            target: "/v1/events?since=0&project=HD",
            headers: headers
        ))
        #expect(events.statusCode == 200)
        #expect(String(decoding: events.body, as: UTF8.self).contains("document.created"))

        let del = router.handle(HTTPRequest(
            method: "DELETE",
            target: "/v1/docs/\(docID)",
            headers: headers
        ))
        #expect(del.statusCode == 200)
    }

    @Test("MCPHandler executes create_doc, list_docs, get_doc, and update_doc")
    func mcpDocsTools() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        let handler = MCPHandler(repository: repo)
        _ = try repo.createProject(CreateProjectInput(key: "MD", name: "MCPDocs"))

        let createResp = try #require(handler.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"create_doc","arguments":{"project":"MD","title":"手順書","body_markdown":"v1"}}}"#))
        let createText = try #require((((try parseJSON(createResp)["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        let docID = try #require((try parseJSON(createText))["id"] as? String)

        let updateLine = """
        {"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"update_doc","arguments":{"id":"\(docID)","body_markdown":"v2"}}}
        """
        _ = handler.handleLine(updateLine)

        let getLine = """
        {"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"get_doc","arguments":{"id":"\(docID)"}}}
        """
        let getResp = try #require(handler.handleLine(getLine))
        let getText = try #require((((try parseJSON(getResp)["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        #expect(getText.contains("revisions"))
        #expect(getText.contains("v2"))
    }
}
