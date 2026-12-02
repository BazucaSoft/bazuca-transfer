import Foundation
import Observation

typealias TransferJob = @Sendable (any RemoteConnection, TransferReporter) throws -> Void

@MainActor
@Observable
final class TransferTask: Identifiable {
    enum Direction { case upload, download }
    enum State: Equatable {
        case queued, running, done, cancelled
        case failed(String)
    }

    let id = UUID()
    let name: String
    let direction: Direction
    let serverID: UUID
    let serverName: String
    let destination: String
    var state: State = .queued
    var totalBytes: Int64 = 0
    var doneBytes: Int64 = 0
    var fileCount = 0
    var filesDone = 0
    var currentFile = ""
    var startedAt: Date?
    var finishedAt: Date?

    @ObservationIgnored let job: TransferJob
    @ObservationIgnored let reporter = TransferReporter()
    @ObservationIgnored var onSuccess: (@MainActor () -> Void)?
    /// Called once it ends however it ends (done, failed, cancelled).
    @ObservationIgnored var onFinish: (@MainActor (State) -> Void)?

    init(name: String, direction: Direction, server: ServerConfig, destination: String, job: @escaping TransferJob) {
        self.name = name
        self.direction = direction
        self.serverID = server.id
        self.serverName = server.displayName
        self.destination = destination
        self.job = job
        reporter.task = self
    }

    var fraction: Double {
        guard totalBytes > 0 else { return state == .done ? 1 : 0 }
        return min(1, Double(doneBytes) / Double(totalBytes))
    }

    var bytesPerSecond: Double {
        guard let startedAt else { return 0 }
        let elapsed = (finishedAt ?? Date()).timeIntervalSince(startedAt)
        return elapsed > 0.2 ? Double(doneBytes) / elapsed : 0
    }

    var isActive: Bool { state == .queued || state == .running }

    func cancel() {
        reporter.cancel()
        if state == .queued {
            state = .cancelled
            onFinish?(state)
        }
    }
}

/// Thread-safe bridge from a transfer running on a connection queue to its
/// main-actor TransferTask. UI updates are throttled.
final class TransferReporter: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var finishedBytes: Int64 = 0
    private var currentBytes: Int64 = 0
    private var total: Int64 = 0
    private var files = 0
    private var filesDone = 0
    private var currentName = ""
    private var lastPush = Date.distantPast
    @MainActor weak var task: TransferTask?

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() { lock.withLock { cancelled = true } }

    func begin(totalBytes: Int64, fileCount: Int) {
        lock.withLock { total = totalBytes; files = fileCount }
        push(force: true)
    }

    func startFile(_ name: String) throws {
        if isCancelled { throw CurlError.cancelled }
        lock.withLock { currentName = name; currentBytes = 0 }
        push(force: true)
    }

    /// Progress callback for the current file; returns false to cancel.
    func fileProgress(_ bytes: Int64) -> Bool {
        lock.withLock { currentBytes = bytes }
        push(force: false)
        return !isCancelled
    }

    func finishFile(size: Int64) {
        lock.withLock { finishedBytes += size; currentBytes = 0; filesDone += 1 }
        push(force: false)
    }

    private func push(force: Bool) {
        let snapshot: (Int64, Int64, Int, Int, String)? = lock.withLock {
            let now = Date()
            guard force || now.timeIntervalSince(lastPush) > 0.08 else { return nil }
            lastPush = now
            return (finishedBytes + currentBytes, total, filesDone, files, currentName)
        }
        guard let (done, total, filesDone, files, name) = snapshot else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let task = self?.task else { return }
                task.doneBytes = done
                task.totalBytes = total
                task.filesDone = filesDone
                task.fileCount = files
                task.currentFile = name
            }
        }
    }
}

@MainActor
@Observable
final class TransferManager {
    /// Shared by every window so all transfers show in one Activity list.
    static let shared = TransferManager()

    private(set) var tasks: [TransferTask] = []
    var maxConnectionsPerServer: Int {
        let value = UserDefaults.standard.integer(forKey: "transferConnections")
        return value > 0 ? value : 3
    }

    @ObservationIgnored private var pools: [UUID: [any RemoteConnection]] = [:]
    @ObservationIgnored private var busy: Set<ObjectIdentifier> = []
    @ObservationIgnored private var sessions: [UUID: RemoteSession] = [:]
    @ObservationIgnored private var listeners: [ListenerBox] = []

    private final class ListenerBox {
        weak var owner: AnyObject?
        let handler: (TransferTask) -> Void
        init(owner: AnyObject, handler: @escaping (TransferTask) -> Void) { self.owner = owner; self.handler = handler }
    }

    /// Calls `handler` whenever a transfer finishes, for as long as `owner` lives.
    func addListener(_ owner: AnyObject, handler: @escaping (TransferTask) -> Void) {
        listeners.append(ListenerBox(owner: owner, handler: handler))
    }

    var current: TransferTask? { tasks.last(where: { $0.state == .running }) }

    var activeCount: Int { tasks.filter(\.isActive).count }

    var overallFraction: Double {
        let active = tasks.filter(\.isActive)
        let total = active.reduce(Int64(0)) { $0 + $1.totalBytes }
        guard total > 0 else { return 0 }
        return Double(active.reduce(Int64(0)) { $0 + $1.doneBytes }) / Double(total)
    }

    func enqueue(_ task: TransferTask, session: RemoteSession) {
        sessions[session.config.id] = session
        tasks.insert(task, at: 0)
        pump()
    }

    func clearFinished() {
        tasks.removeAll { !$0.isActive }
    }

    func remove(_ task: TransferTask) {
        task.cancel()
        tasks.removeAll { $0.id == task.id }
    }

    /// Drops idle pooled connections for a server (on disconnect).
    func forget(serverID: UUID) {
        pools[serverID] = pools[serverID]?.filter { busy.contains(ObjectIdentifier($0)) }
    }

    private func pump() {
        for task in tasks.reversed() where task.state == .queued {
            guard let session = sessions[task.serverID], let conn = idleConnection(for: session) else { continue }
            start(task, on: conn)
        }
    }

    private func idleConnection(for session: RemoteSession) -> (any RemoteConnection)? {
        var pool = pools[session.config.id] ?? []
        if let idle = pool.first(where: { !busy.contains(ObjectIdentifier($0)) }) { return idle }
        guard pool.count < maxConnectionsPerServer else { return nil }
        let conn = session.makeTransferConnection(index: pool.count)
        pool.append(conn)
        pools[session.config.id] = pool
        return conn
    }

    private func start(_ task: TransferTask, on conn: any RemoteConnection) {
        busy.insert(ObjectIdentifier(conn))
        task.state = .running
        task.startedAt = Date()
        let job = task.job
        let reporter = task.reporter
        Task {
            do {
                try await conn.run { try job($0, reporter) }
                task.doneBytes = max(task.doneBytes, task.totalBytes)
                task.state = .done
            } catch let error as CurlError where error.isCancelled {
                task.state = .cancelled
            } catch {
                task.state = .failed(error.localizedDescription)
            }
            task.finishedAt = Date()
            busy.remove(ObjectIdentifier(conn))
            if task.state == .done { task.onSuccess?() }
            task.onFinish?(task.state)
            listeners.removeAll { $0.owner == nil }
            for listener in listeners { listener.handler(task) }
            pump()
        }
    }
}

// MARK: - Jobs

enum TransferJobs {
    static func upload(_ localURL: URL, toDirectory remoteDir: String) -> TransferJob {
        { conn, reporter in
            let fm = FileManager.default
            let remoteRoot = Path.join(remoteDir, localURL.lastPathComponent)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: localURL.path, isDirectory: &isDir) else {
                throw CurlError.io("The file no longer exists: \(localURL.path)")
            }

            if !isDir.boolValue {
                let size = (try? fm.attributesOfItem(atPath: localURL.path)[.size] as? Int64) ?? 0
                reporter.begin(totalBytes: size, fileCount: 1)
                try reporter.startFile(localURL.lastPathComponent)
                try conn.upload(localURL, to: remoteRoot, progress: reporter.fileProgress)
                reporter.finishFile(size: size)
                return
            }

            var dirs = [remoteRoot]
            var files: [(url: URL, remote: String, size: Int64)] = []
            if let walker = fm.enumerator(atPath: localURL.path) {
                while let rel = walker.nextObject() as? String {
                    let attrs = walker.fileAttributes ?? [:]
                    let remote = Path.join(remoteRoot, rel)
                    if attrs[.type] as? FileAttributeType == .typeDirectory {
                        dirs.append(remote)
                    } else if (rel as NSString).lastPathComponent != ".DS_Store" {
                        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                        files.append((localURL.appendingPathComponent(rel), remote, size))
                    }
                }
            }
            reporter.begin(totalBytes: files.reduce(0) { $0 + $1.size }, fileCount: files.count)
            // Parents first; existing folders are ignored.
            dirs = Path.chain(remoteDir).dropFirst().map { $0 } + dirs
            try conn.makeDirectories(dirs)
            for file in files {
                try reporter.startFile(file.url.lastPathComponent)
                try conn.upload(file.url, to: file.remote, progress: reporter.fileProgress)
                reporter.finishFile(size: file.size)
            }
        }
    }

    static func download(_ item: FileItem, toDirectory localDir: URL) -> TransferJob {
        { conn, reporter in
            let fm = FileManager.default
            let dest = localDir.appendingPathComponent(item.name)

            if !item.isDirectory {
                reporter.begin(totalBytes: item.size, fileCount: 1)
                try reporter.startFile(item.name)
                try conn.download(item.path, to: dest, progress: reporter.fileProgress)
                reporter.finishFile(size: item.size)
                return
            }

            try reporter.startFile("Listing \(item.name)…")
            let contents = try conn.listRecursive(item.path)
            try fm.createDirectory(at: dest, withIntermediateDirectories: true)
            let files = contents.filter { !$0.isDirectory }
            reporter.begin(totalBytes: files.reduce(0) { $0 + $1.size }, fileCount: files.count)
            for entry in contents {
                let rel = String(entry.path.dropFirst(item.path.count + 1))
                let target = dest.appendingPathComponent(rel)
                if entry.isDirectory {
                    try fm.createDirectory(at: target, withIntermediateDirectories: true)
                } else {
                    try reporter.startFile(entry.name)
                    try conn.download(entry.path, to: target, progress: reporter.fileProgress)
                    reporter.finishFile(size: entry.size)
                }
            }
        }
    }
}
