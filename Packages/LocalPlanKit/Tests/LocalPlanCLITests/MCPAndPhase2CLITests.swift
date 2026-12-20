import CoreDomain
import Foundation
import LocalPlanCLICore
import Storage
import Testing

@Suite("MCPAndPhase2CLI")
struct MCPAndPhase2CLITests {
    private func parseJSON(_ text: String) throws -> [String: Any] {
        let data = Data(text.utf8)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func decodeIssues(_ text: String) throws -> [CoreDomain.Issue] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([CoreDomain.Issue].self, from: Data(text.utf8))
    }

    @Test("MCPHandler handles initialize, tools/list, issue/cycle tools, FTS5 search, and errors")
    func mcpFullFlow() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        let handler = MCPHandler(repository: repo)
        _ = try repo.createProject(CreateProjectInput(key: "MC", name: "MCP"))

        // initialize
        let initResp = try #require(handler.handleLine(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}"#))
        let initObj = try parseJSON(initResp)
        let initResult = try #require(initObj["result"] as? [String: Any])
        #expect(initResult["protocolVersion"] as? String == "2024-11-05")

        // notification returns nil
        #expect(handler.handleLine(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)

        // tools/list returns 16 tools
        let listResp = try #require(handler.handleLine(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        let listObj = try parseJSON(listResp)
        let tools = try #require((listObj["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.count == 16)

        // create_cycle x2
        let c1Resp = try #require(handler.handleLine(#"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"create_cycle","arguments":{"project":"MC","name":"S1","start_date":"2026-12-01","end_date":"2026-12-14","status":"active"}}}"#))
        let c1Text = try #require((((try parseJSON(c1Resp)["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        let c1ID = try #require((try parseJSON(c1Text))["id"] as? String)

        let c2Resp = try #require(handler.handleLine(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"create_cycle","arguments":{"project":"MC","name":"S2","start_date":"2026-12-15","end_date":"2026-12-28"}}}"#))
        let c2Text = try #require((((try parseJSON(c2Resp)["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        let c2ID = try #require((try parseJSON(c2Text))["id"] as? String)

        // create_issue
        let createLine = """
        {"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"create_issue","arguments":{"project":"MC","title":"MCP経由の設計確認","priority":"high","cycle_id":"\(c1ID)"}}}
        """
        let createResp = try #require(handler.handleLine(createLine))
        let createResult = try #require(try parseJSON(createResp)["result"] as? [String: Any])
        #expect(createResult["isError"] == nil)

        // search_issues with Japanese FTS5 (>= 3 chars)
        let searchResp = try #require(handler.handleLine(#"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"search_issues","arguments":{"project":"MC","query":"設計確認"}}}"#))
        let searchText = try #require((((try parseJSON(searchResp)["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        let searchIssues = try decodeIssues(searchText)
        #expect(searchIssues.map(\.key) == ["MC-1"])

        // move_issue & add_issue_comment
        _ = handler.handleLine(#"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"move_issue","arguments":{"id_or_key":"MC-1","column":"in_progress"}}}"#)
        _ = handler.handleLine(#"{"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"add_issue_comment","arguments":{"id_or_key":"MC-1","body_markdown":"Claude Codeから追記"}}}"#)

        // rollover_cycle
        let rollLine = """
        {"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"rollover_cycle","arguments":{"from_cycle_id":"\(c1ID)","to_cycle_id":"\(c2ID)"}}}
        """
        let rollResp = try #require(handler.handleLine(rollLine))
        let rollText = try #require((((try parseJSON(rollResp)["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)?["text"] as? String)
        #expect((try parseJSON(rollText))["movedIssueCount"] as? Int == 1)

        // unknown tool returns isError=true
        let errResp = try #require(handler.handleLine(#"{"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"nonexistent","arguments":{}}}"#))
        let errResult = try #require(try parseJSON(errResp)["result"] as? [String: Any])
        #expect(errResult["isError"] as? Bool == true)
    }

    @Test("CLI cycle, initiative, export json/markdown, and import json round-trip")
    func cliPhase2Commands() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-p2cli-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let src = root.appendingPathComponent("src", isDirectory: true)
        let dst = root.appendingPathComponent("dst", isDirectory: true)
        let jsonOut = root.appendingPathComponent("json-out", isDirectory: true)
        let mdOut = root.appendingPathComponent("md-out", isDirectory: true)
        let runner = CLIRunner()

        #expect(runner.run(arguments: ["project", "create", "--key", "P2", "--name", "Phase2", "--data-dir", src.path, "--json"], environment: [:]).exitCode == 0)
        #expect(runner.run(arguments: ["cycle", "create", "--project", "P2", "--name", "C1", "--start", "2026-12-01", "--end", "2026-12-14", "--data-dir", src.path, "--json"], environment: [:]).exitCode == 0)
        #expect(runner.run(arguments: ["initiative", "create", "--name", "Init1", "--target", "2027-03-31", "--data-dir", src.path, "--json"], environment: [:]).exitCode == 0)
        #expect(runner.run(arguments: ["issue", "create", "--project", "P2", "--title", "CLIエクスポート", "--start", "2026-12-02", "--due", "2026-12-05", "--data-dir", src.path, "--json"], environment: [:]).exitCode == 0)

        let expJSON = runner.run(arguments: ["export", "json", "--output", jsonOut.path, "--data-dir", src.path, "--json"], environment: [:])
        #expect(expJSON.exitCode == 0)

        let impJSON = runner.run(arguments: ["import", "json", "--input", jsonOut.path, "--data-dir", dst.path, "--json"], environment: [:])
        #expect(impJSON.exitCode == 0)

        let checkList = runner.run(arguments: ["issue", "list", "--project", "P2", "--query", "エクスポート", "--data-dir", dst.path, "--json"], environment: [:])
        #expect(checkList.exitCode == 0)
        let listedIssues = try decodeIssues(checkList.stdout)
        #expect(listedIssues.map(\.key) == ["P2-1"])

        let expMD = runner.run(arguments: ["export", "markdown", "--output", mdOut.path, "--project", "P2", "--data-dir", dst.path, "--json"], environment: [:])
        #expect(expMD.exitCode == 0)
    }

    @Test("HTTPAPIRouter serves Phase 2 cycles, initiatives, and custom fields endpoints")
    func httpPhase2Endpoints() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        let router = HTTPAPIRouter(database: db, repository: repo, expectedToken: "tok", expectedPort: 47821)
        let baseHeaders = ["Host": "127.0.0.1:47821", "Authorization": "Bearer tok", "Content-Type": "application/json"]

        _ = try repo.createProject(CreateProjectInput(key: "HP", name: "HTTP2"))

        let c1 = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/projects/HP/cycles",
            headers: baseHeaders,
            body: Data(#"{"name":"S1","startDate":"2026-12-01","endDate":"2026-12-14","status":"active"}"#.utf8)
        ))
        #expect(c1.statusCode == 201)

        let initResp = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/initiatives",
            headers: baseHeaders,
            body: Data(#"{"name":"Growth","status":"active"}"#.utf8)
        ))
        #expect(initResp.statusCode == 201)

        let cfResp = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/projects/HP/custom-fields",
            headers: baseHeaders,
            body: Data(#"{"name":"Estimate","fieldType":"number"}"#.utf8)
        ))
        #expect(cfResp.statusCode == 201)

        let cfList = router.handle(HTTPRequest(
            method: "GET",
            target: "/v1/projects/HP/custom-fields",
            headers: baseHeaders
        ))
        #expect(cfList.statusCode == 200)
        #expect(String(decoding: cfList.body, as: UTF8.self).contains("Estimate"))
    }
}
