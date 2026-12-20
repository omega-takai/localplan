import CoreDomain
import Foundation
import Network
import Storage

private final class OnceContinuation<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, any Error>?

    init(_ continuation: CheckedContinuation<T, any Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(returning: value)
    }

    func resume(throwing error: any Error) {
        lock.lock()
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(throwing: error)
    }
}

private final class HTTPConnectionSession: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let routerProvider: @Sendable () -> HTTPAPIRouter?
    private let onClose: @Sendable () -> Void
    private let lock = NSLock()
    private var buffer = Data()
    private var finished = false
    private var timeoutWork: DispatchWorkItem?

    init(
        connection: NWConnection,
        queue: DispatchQueue,
        routerProvider: @escaping @Sendable () -> HTTPAPIRouter?,
        onClose: @escaping @Sendable () -> Void
    ) {
        self.connection = connection
        self.queue = queue
        self.routerProvider = routerProvider
        self.onClose = onClose
    }

    func start() {
        connection.start(queue: queue)

        let timeout = DispatchWorkItem { [weak self] in
            self?.cancelIfNeeded()
        }
        lock.lock()
        timeoutWork = timeout
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 10, execute: timeout)

        receiveNext()
    }

    private func cancelIfNeeded() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        timeoutWork = nil
        lock.unlock()
        connection.cancel()
        onClose()
    }

    private func finish(with response: HTTPResponse) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let timeout = timeoutWork
        timeoutWork = nil
        lock.unlock()

        timeout?.cancel()
        let payload = response.serialize()
        let close = onClose
        connection.send(content: payload, completion: .contentProcessed { [connection] _ in
            connection.cancel()
            close()
        })
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] content, _, isComplete, error in
            guard let self else { return }

            if let error {
                self.finish(with: .error(statusCode: 400, code: "connection_error", message: error.localizedDescription))
                return
            }

            let parseState: HTTPParseState
            let oversized: Bool
            self.lock.lock()
            guard !self.finished else {
                self.lock.unlock()
                return
            }
            if let content, !content.isEmpty {
                self.buffer.append(content)
            }
            parseState = HTTPParser.parse(self.buffer)
            oversized = self.buffer.count > (HTTPParser.maxHeaderBytes + HTTPParser.maxBodyBytes)
            self.lock.unlock()

            switch parseState {
            case .incomplete:
                if isComplete || oversized {
                    self.finish(with: .error(statusCode: 400, code: "incomplete_request", message: "不完全なリクエストです。"))
                } else {
                    self.receiveNext()
                }
            case .payloadTooLarge:
                self.finish(with: .error(statusCode: 413, code: "payload_too_large", message: "リクエストボディが上限（1MB）を超えています。"))
            case .badRequest(let reason):
                self.finish(with: .error(statusCode: 400, code: "bad_request", message: reason))
            case .complete(let request):
                if let router = self.routerProvider() {
                    self.finish(with: router.handle(request))
                } else {
                    self.finish(with: .error(statusCode: 500, code: "server_not_ready", message: "サーバが初期化されていません。"))
                }
            }
        }
    }
}

public final class LocalHTTPServer: @unchecked Sendable {
    public static let defaultPort: UInt16 = 47821

    private let database: AppDatabase
    private let repository: any WorkspaceRepository
    private let token: String
    private let requestedPort: UInt16
    private let queue = DispatchQueue(label: "dev.localplan.local-http-server")
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var router: HTTPAPIRouter?
    private var activeSessions: [UUID: HTTPConnectionSession] = [:]
    public private(set) var boundPort: UInt16?

    public init(
        database: AppDatabase,
        repository: any WorkspaceRepository,
        token: String,
        port: UInt16 = LocalHTTPServer.defaultPort
    ) {
        self.database = database
        self.repository = repository
        self.token = token
        self.requestedPort = port
    }

    public func start() async throws -> UInt16 {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort = requestedPort == 0 ? NWEndpoint.Port.any : (NWEndpoint.Port(rawValue: requestedPort) ?? .any)
        // 127.0.0.1（IPv4 ループバック）に固定バインド。0.0.0.0 / :: には決してバインドしない。
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: nwPort)

        let listener = try NWListener(using: params)
        stateLock.withLock {
            self.listener = listener
        }

        return try await withCheckedThrowingContinuation { continuation in
            let once = OnceContinuation(continuation)

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue {
                        self.stateLock.lock()
                        self.boundPort = port
                        self.router = HTTPAPIRouter(
                            database: self.database,
                            repository: self.repository,
                            expectedToken: self.token,
                            expectedPort: port
                        )
                        self.stateLock.unlock()
                        once.resume(returning: port)
                    }
                case .failed(let error):
                    once.resume(throwing: error)
                case .cancelled:
                    once.resume(throwing: CancellationError())
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                guard let self else { return }
                let sessionID = UUID()
                let session = HTTPConnectionSession(
                    connection: connection,
                    queue: self.queue,
                    routerProvider: { [weak self] in
                        guard let self else { return nil }
                        self.stateLock.lock()
                        defer { self.stateLock.unlock() }
                        return self.router
                    },
                    onClose: { [weak self] in
                        guard let self else { return }
                        self.stateLock.lock()
                        self.activeSessions.removeValue(forKey: sessionID)
                        self.stateLock.unlock()
                    }
                )
                self.stateLock.lock()
                self.activeSessions[sessionID] = session
                self.stateLock.unlock()
                session.start()
            }

            listener.start(queue: self.queue)
        }
    }

    public func stop() {
        stateLock.lock()
        let activeListener = listener
        listener = nil
        stateLock.unlock()
        activeListener?.cancel()
    }
}
