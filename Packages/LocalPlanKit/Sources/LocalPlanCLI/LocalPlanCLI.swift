import CoreDomain
import Dispatch
import Foundation
import LocalPlanCLICore
import Storage

private final class SignalWaiter: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var intSource: (any DispatchSourceSignal)?
    private var termSource: (any DispatchSourceSignal)?

    func wait() async {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let queue = DispatchQueue(label: "dev.localplan.signals")
            let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: queue)
            let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)

            lock.withLock {
                self.continuation = continuation
                self.intSource = intSrc
                self.termSource = termSrc
            }

            intSrc.setEventHandler { [weak self] in self?.finish() }
            termSrc.setEventHandler { [weak self] in self?.finish() }
            intSrc.resume()
            termSrc.resume()
        }
    }

    private func finish() {
        lock.lock()
        let cont = continuation
        let intSrc = intSource
        let termSrc = termSource
        continuation = nil
        intSource = nil
        termSource = nil
        lock.unlock()

        intSrc?.cancel()
        termSrc?.cancel()
        cont?.resume()
    }
}

@main
struct LocalPlanCommand {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        let environment = ProcessInfo.processInfo.environment
        let runner = CLIRunner()

        if arguments.first == "serve" {
            await runServe(runner: runner, arguments: Array(arguments.dropFirst()), environment: environment)
            return
        }

        if arguments.first == "mcp" {
            runMCP(arguments: Array(arguments.dropFirst()), environment: environment)
            return
        }

        if arguments.first == "watch" {
            await runWatch(runner: runner, arguments: Array(arguments.dropFirst()), environment: environment)
            return
        }

        let result = runner.run(arguments: arguments, environment: environment)
        if !result.stdout.isEmpty {
            FileHandle.standardOutput.write(Data(result.stdout.utf8))
        }
        if !result.stderr.isEmpty {
            FileHandle.standardError.write(Data(result.stderr.utf8))
        }
        exit(result.exitCode)
    }

    private static func runServe(
        runner: CLIRunner,
        arguments: [String],
        environment: [String: String]
    ) async {
        let options: ServeOptions
        switch runner.parseServeOptions(arguments: arguments) {
        case .success(let parsed):
            options = parsed
        case .failure(let result):
            if !result.stdout.isEmpty { FileHandle.standardOutput.write(Data(result.stdout.utf8)) }
            if !result.stderr.isEmpty { FileHandle.standardError.write(Data(result.stderr.utf8)) }
            exit(result.exitCode)
        }

        do {
            let layout = try DataDirectoryResolver().resolve(
                cliOption: options.dataDirectory,
                environment: environment
            )
            let db = try AppDatabase.open(layout: layout)
            let repo = GRDBWorkspaceRepository(database: db, notifier: DarwinDatabaseChangeNotifier())
            let token = try ServeTokenStore.loadOrCreateToken(layout: layout, environment: environment)
            let server = LocalHTTPServer(database: db, repository: repo, token: token, port: options.port)
            let boundPort = try await server.start()

            let info = "localplan serve listening on http://127.0.0.1:\(boundPort)\n"
            FileHandle.standardOutput.write(Data(info.utf8))
            let tokenHint = "Bearer token file: \(layout.serveTokenURL.path)\n"
            FileHandle.standardOutput.write(Data(tokenHint.utf8))

            let waiter = SignalWaiter()
            await waiter.wait()
            server.stop()
            exit(0)
        } catch {
            let msg = "error[serve_failed]: \(error.localizedDescription)\n"
            FileHandle.standardError.write(Data(msg.utf8))
            exit(5)
        }
    }

    private static func runMCP(arguments: [String], environment: [String: String]) {
        var dataDir: String?
        var i = 0
        while i < arguments.count {
            if arguments[i] == "--data-dir", i + 1 < arguments.count {
                i += 1
                dataDir = arguments[i]
            } else {
                let msg = "error[invalid_arguments]: 不明なオプションです: \(arguments[i])\n"
                FileHandle.standardError.write(Data(msg.utf8))
                exit(2)
            }
            i += 1
        }

        do {
            let layout = try DataDirectoryResolver().resolve(cliOption: dataDir, environment: environment)
            let db = try AppDatabase.open(layout: layout)
            let repo = GRDBWorkspaceRepository(database: db, notifier: DarwinDatabaseChangeNotifier())
            MCPStdioRunner.run(repository: repo)
            exit(0)
        } catch {
            let msg = "error[mcp_failed]: \(error.localizedDescription)\n"
            FileHandle.standardError.write(Data(msg.utf8))
            exit(5)
        }
    }

    private static func runWatch(
        runner: CLIRunner,
        arguments: [String],
        environment: [String: String]
    ) async {
        let options: WatchOptions
        switch runner.parseWatchOptions(arguments: arguments) {
        case .success(let parsed):
            options = parsed
        case .failure(let result):
            if !result.stdout.isEmpty { FileHandle.standardOutput.write(Data(result.stdout.utf8)) }
            if !result.stderr.isEmpty { FileHandle.standardError.write(Data(result.stderr.utf8)) }
            exit(result.exitCode)
        }

        do {
            let layout = try DataDirectoryResolver().resolve(
                cliOption: options.dataDirectory,
                environment: environment
            )
            let db = try AppDatabase.open(layout: layout)
            let repo = GRDBWorkspaceRepository(database: db)
            let watcher = try EventStreamWatcher(repository: repo, options: options)

            let emitLock = NSLock()
            let emitPending: @Sendable () -> Void = {
                emitLock.withLock {
                    do {
                        let lines = try watcher.drainNextLines()
                        for line in lines {
                            FileHandle.standardOutput.write(Data((line + "\n").utf8))
                        }
                    } catch {
                        let msg = "error[watch_read_failed]: \(error.localizedDescription)\n"
                        FileHandle.standardError.write(Data(msg.utf8))
                    }
                }
            }

            emitPending()
            if options.once {
                exit(0)
            }

            let observer = DatabaseChangeObserver(dataDirectoryURL: layout.rootURL, debounceMilliseconds: 100)
            observer.start {
                emitPending()
            }

            let pollQueue = DispatchQueue(label: "dev.localplan.watch-poll")
            let timer = DispatchSource.makeTimerSource(queue: pollQueue)
            timer.schedule(
                deadline: .now() + .milliseconds(options.pollIntervalMilliseconds),
                repeating: .milliseconds(options.pollIntervalMilliseconds)
            )
            timer.setEventHandler {
                emitPending()
            }
            timer.resume()

            let waiter = SignalWaiter()
            await waiter.wait()

            timer.cancel()
            observer.stop()
            emitPending()
            exit(0)
        } catch {
            let msg = "error[watch_failed]: \(error.localizedDescription)\n"
            FileHandle.standardError.write(Data(msg.utf8))
            exit(5)
        }
    }
}
