import CoreDomain
import CoreFoundation
import Darwin
import Dispatch
import Foundation

public final class DatabaseChangeObserver: DatabaseChangeObserving, @unchecked Sendable {
    private let dataDirectoryURL: URL
    private let notificationName: String
    private let debounceInterval: DispatchTimeInterval
    private let queue = DispatchQueue(label: "dev.localplan.db-change-observer")
    private let lock = NSLock()

    private var onChange: (@Sendable () -> Void)?
    private var isStarted = false
    private var debounceWorkItem: DispatchWorkItem?
    private var fileSource: (any DispatchSourceFileSystemObject)?
    private var directoryFD: Int32 = -1

    public init(
        dataDirectoryURL: URL,
        notificationName: String = DarwinDatabaseChangeNotifier.defaultNotificationName,
        debounceMilliseconds: Int = 150
    ) {
        self.dataDirectoryURL = dataDirectoryURL
        self.notificationName = notificationName
        self.debounceInterval = .milliseconds(max(10, debounceMilliseconds))
    }

    deinit {
        stop()
    }

    public func start(onChange: @escaping @Sendable () -> Void) {
        lock.lock()
        guard !isStarted else {
            lock.unlock()
            return
        }
        isStarted = true
        self.onChange = onChange
        lock.unlock()

        startDarwinObserver()
        startDirectoryWatcher()
    }

    public func stop() {
        lock.lock()
        guard isStarted else {
            lock.unlock()
            return
        }
        isStarted = false
        onChange = nil
        let pending = debounceWorkItem
        debounceWorkItem = nil
        let source = fileSource
        fileSource = nil
        directoryFD = -1
        lock.unlock()

        pending?.cancel()

        let observerPointer = Unmanaged.passUnretained(self).toOpaque()
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            observerPointer,
            CFNotificationName(notificationName as CFString),
            nil
        )

        source?.cancel()
    }

    fileprivate func handleSignal() {
        lock.lock()
        guard isStarted else {
            lock.unlock()
            return
        }
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.fireCallback()
        }
        debounceWorkItem = work
        lock.unlock()

        queue.asyncAfter(deadline: .now() + debounceInterval, execute: work)
    }

    private func fireCallback() {
        lock.lock()
        guard isStarted, let callback = onChange else {
            lock.unlock()
            return
        }
        debounceWorkItem = nil
        lock.unlock()
        callback()
    }

    private func startDarwinObserver() {
        let observerPointer = Unmanaged.passUnretained(self).toOpaque()
        let callback: CFNotificationCallback = { _, observer, _, _, _ in
            guard let observer else { return }
            let instance = Unmanaged<DatabaseChangeObserver>.fromOpaque(observer).takeUnretainedValue()
            instance.handleSignal()
        }

        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            observerPointer,
            callback,
            notificationName as CFString,
            nil,
            .deliverImmediately
        )
    }

    private func startDirectoryWatcher() {
        let fd = open(dataDirectoryURL.path, O_EVTONLY)
        guard fd >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .attrib, .rename],
            queue: queue
        )
        source.setEventHandler { [weak self] in
            self?.handleSignal()
        }
        source.setCancelHandler {
            close(fd)
        }

        lock.lock()
        guard isStarted else {
            lock.unlock()
            source.cancel()
            return
        }
        directoryFD = fd
        fileSource = source
        lock.unlock()

        source.resume()
    }
}
