import CoreDomain
import Foundation
import LocalPlanCLICore
import Network
import Storage
import Testing

@Suite("CLICommandsAndHTTP")
struct CLICommandsAndHTTPTests {
    private func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    @Test("CLI project and issue commands work end-to-end with JSON output")
    func cliEndToEnd() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-cli-e2e-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let runner = CLIRunner()
        let decoder = makeDecoder()

        let createProj = runner.run(arguments: [
            "project", "create", "--key", "LP", "--name", "LocalPlan",
            "--data-dir", tempDir.path, "--json"
        ], environment: [:])
        #expect(createProj.exitCode == 0)
        let project = try decoder.decode(Project.self, from: Data(createProj.stdout.utf8))
        #expect(project.key == "LP")

        let create1 = runner.run(arguments: [
            "issue", "create", "--project", "LP", "--title", "API経由タスク",
            "--priority", "high", "--label", "slack", "--idempotency-key", "msg-100",
            "--data-dir", tempDir.path, "--json"
        ], environment: [:])
        #expect(create1.exitCode == 0)
        let res1 = try decoder.decode(CreateIssueResult.self, from: Data(create1.stdout.utf8))
        #expect(res1.deduplicated == false)
        #expect(res1.issue.key == "LP-1")

        let create2 = runner.run(arguments: [
            "issue", "create", "--project", "LP", "--title", "重複送信",
            "--idempotency-key", "msg-100", "--data-dir", tempDir.path, "--json"
        ], environment: [:])
        #expect(create2.exitCode == 0)
        let res2 = try decoder.decode(CreateIssueResult.self, from: Data(create2.stdout.utf8))
        #expect(res2.deduplicated == true)
        #expect(res2.issue.id == res1.issue.id)

        let move = runner.run(arguments: [
            "issue", "move", "LP-1", "--column", "in_progress",
            "--data-dir", tempDir.path, "--json"
        ], environment: [:])
        #expect(move.exitCode == 0)

        let comment = runner.run(arguments: [
            "issue", "comment", "add", "LP-1", "--body", "Chatworkから連携",
            "--data-dir", tempDir.path, "--json"
        ], environment: [:])
        #expect(comment.exitCode == 0)

        let get = runner.run(arguments: [
            "issue", "get", "LP-1", "--data-dir", tempDir.path, "--json"
        ], environment: [:])
        #expect(get.exitCode == 0)
        let detail = try decoder.decode(IssueDetail.self, from: Data(get.stdout.utf8))
        #expect(detail.labels.map(\.name) == ["slack"])
        #expect(detail.activities.contains { $0.kind == .statusChanged })
        #expect(detail.activities.contains { $0.kind == .comment && $0.bodyMarkdown == "Chatworkから連携" })
    }

    @Test("serve refuses non-loopback host binding")
    func serveRejectsNonLoopback() {
        let runner = CLIRunner()
        let result = runner.run(arguments: ["serve", "--host", "0.0.0.0"], environment: [:])
        #expect(result.exitCode == 2)
        #expect(result.stderr.contains("127.0.0.1"))
    }

    @Test("HTTPAPIRouter enforces Host, Bearer auth, Content-Type, no CORS, and CRUD")
    func routerSecurityAndCRUD() throws {
        let db = try AppDatabase.openInMemory()
        let repo = GRDBWorkspaceRepository(database: db)
        let token = "test-secret-token"
        let port: UInt16 = 47821
        let router = HTTPAPIRouter(database: db, repository: repo, expectedToken: token, expectedPort: port)
        let decoder = makeDecoder()

        // Invalid Host -> 403
        let badHost = router.handle(HTTPRequest(
            method: "GET",
            target: "/v1/projects",
            headers: ["Host": "evil.example", "Authorization": "Bearer \(token)"]
        ))
        #expect(badHost.statusCode == 403)

        // Missing auth -> 401
        let noAuth = router.handle(HTTPRequest(
            method: "GET",
            target: "/v1/projects",
            headers: ["Host": "127.0.0.1:\(port)"]
        ))
        #expect(noAuth.statusCode == 401)

        // Wrong token -> 401
        let wrongAuth = router.handle(HTTPRequest(
            method: "GET",
            target: "/v1/projects",
            headers: ["Host": "127.0.0.1:\(port)", "Authorization": "Bearer wrong"]
        ))
        #expect(wrongAuth.statusCode == 401)

        // Non-JSON POST -> 415
        let nonJSON = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/projects",
            headers: [
                "Host": "127.0.0.1:\(port)",
                "Authorization": "Bearer \(token)",
                "Content-Type": "text/plain"
            ],
            body: Data("hello".utf8)
        ))
        #expect(nonJSON.statusCode == 415)

        // Create project -> 201 and no CORS header
        let projResp = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/projects",
            headers: [
                "Host": "localhost:\(port)",
                "Authorization": "Bearer \(token)",
                "Content-Type": "application/json"
            ],
            body: Data(#"{"key":"API","name":"API Project"}"#.utf8)
        ))
        #expect(projResp.statusCode == 201)
        let serialized = String(decoding: projResp.serialize(), as: UTF8.self)
        #expect(!serialized.lowercased().contains("access-control-allow-origin"))

        // Create issue -> 201, retry with same Idempotency-Key -> 200
        let issueBody = Data(#"{"project":"API","title":"HTTP Issue","priority":"urgent"}"#.utf8)
        let create1 = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/issues",
            headers: [
                "Host": "127.0.0.1:\(port)",
                "Authorization": "Bearer \(token)",
                "Content-Type": "application/json",
                "Idempotency-Key": "http-idem-1"
            ],
            body: issueBody
        ))
        #expect(create1.statusCode == 201)
        let create1Result = try decoder.decode(CreateIssueResult.self, from: create1.body)
        #expect(create1Result.issue.key == "API-1")

        let create2 = router.handle(HTTPRequest(
            method: "POST",
            target: "/v1/issues",
            headers: [
                "Host": "127.0.0.1:\(port)",
                "Authorization": "Bearer \(token)",
                "Content-Type": "application/json",
                "Idempotency-Key": "http-idem-1"
            ],
            body: issueBody
        ))
        #expect(create2.statusCode == 200)
        let create2Result = try decoder.decode(CreateIssueResult.self, from: create2.body)
        #expect(create2Result.deduplicated == true)
        #expect(create2Result.issue.id == create1Result.issue.id)

        // Payload > 1MB rejected by parser
        let huge = Data("POST /v1/issues HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nContent-Length: 2000000\r\n\r\n".utf8)
        #expect(HTTPParser.parse(huge) == .payloadTooLarge)
    }

    @Test("ServeTokenStore creates token file with 0600 permissions")
    func tokenStorePermissions() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-tok-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        let layout = DataDirectoryLayout(rootURL: tempDir)
        let t1 = try ServeTokenStore.loadOrCreateToken(layout: layout, environment: [:])
        let t2 = try ServeTokenStore.loadOrCreateToken(layout: layout, environment: [:])
        #expect(t1 == t2)
        #expect(t1.count == 64)

        let attrs = try FileManager.default.attributesOfItem(atPath: layout.serveTokenURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)
    }

    @Test("LocalHTTPServer binds loopback and serves authenticated requests")
    func localHTTPServerIntegration() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("localplan-srv-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let layout = DataDirectoryLayout(rootURL: tempDir)
        let db = try AppDatabase.open(layout: layout)
        let repo = GRDBWorkspaceRepository(database: db)
        let token = "integration-token-123"
        let server = LocalHTTPServer(database: db, repository: repo, token: token, port: 0)
        let port = try await server.start()
        defer { server.stop() }

        let unauthRaw = try await sendRawHTTP(
            port: port,
            request: "GET /v1/health HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\n\r\n"
        )
        #expect(unauthRaw.hasPrefix("HTTP/1.1 401"))

        let badHostRaw = try await sendRawHTTP(
            port: port,
            request: "GET /v1/health HTTP/1.1\r\nHost: evil.example\r\nAuthorization: Bearer \(token)\r\n\r\n"
        )
        #expect(badHostRaw.hasPrefix("HTTP/1.1 403"))

        let okRaw = try await sendRawHTTP(
            port: port,
            request: "GET /v1/health HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nAuthorization: Bearer \(token)\r\n\r\n"
        )
        #expect(okRaw.hasPrefix("HTTP/1.1 200"))
        #expect(okRaw.contains("\"status\":\"ok\""))
        #expect(!okRaw.lowercased().contains("access-control-allow-origin"))
    }

    private func sendRawHTTP(port: UInt16, request: String) async throws -> String {
        let nwPort = NWEndpoint.Port(rawValue: port)!
        let connection = NWConnection(host: .ipv4(.loopback), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "dev.localplan.test-client")

        return try await withCheckedThrowingContinuation { continuation in
            let state = TestHTTPClientState(connection: connection, request: Data(request.utf8), continuation: continuation)
            state.start(on: queue)
        }
    }
}

private final class TestHTTPClientState: @unchecked Sendable {
    private let connection: NWConnection
    private let request: Data
    private let lock = NSLock()
    private var buffer = Data()
    private var continuation: CheckedContinuation<String, any Error>?
    private var selfRetain: TestHTTPClientState?

    init(connection: NWConnection, request: Data, continuation: CheckedContinuation<String, any Error>) {
        self.connection = connection
        self.request = request
        self.continuation = continuation
    }

    func start(on queue: DispatchQueue) {
        lock.lock()
        selfRetain = self
        lock.unlock()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                self.connection.send(content: self.request, completion: .contentProcessed { [weak self] error in
                    if let error {
                        self?.finish(.failure(error))
                    } else {
                        self?.readLoop()
                    }
                })
            case .failed(let error):
                self.finish(.failure(error))
            case .cancelled:
                self.finish(.failure(CancellationError()))
            default:
                break
            }
        }
        connection.start(queue: queue)
    }

    private func readLoop() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data {
                self.lock.lock()
                self.buffer.append(data)
                self.lock.unlock()
            }
            if isComplete {
                self.lock.lock()
                let result = String(decoding: self.buffer, as: UTF8.self)
                self.lock.unlock()
                self.finish(.success(result))
            } else if let error {
                self.finish(.failure(error))
            } else {
                self.readLoop()
            }
        }
    }

    private func finish(_ result: Result<String, any Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        selfRetain = nil
        lock.unlock()
        guard let cont else { return }
        connection.stateUpdateHandler = nil
        connection.cancel()
        cont.resume(with: result)
    }
}
