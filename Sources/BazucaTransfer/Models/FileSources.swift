import AppKit
import Foundation

/// Something a pane can browse: the local disk or a remote server.
@MainActor
protocol FileSource: AnyObject {
    var isRemote: Bool { get }
    var title: String { get }
    var homePath: String { get }
    func list(_ path: String, force: Bool) async throws -> [FileItem]
    func cached(_ path: String) -> [FileItem]?
    func makeDirectory(_ path: String) async throws
    func delete(_ items: [FileItem]) async throws
    func rename(_ item: FileItem, to newName: String) async throws
    func move(_ items: [FileItem], into dir: String) async throws
    func chmod(_ items: [FileItem], mode: Int) async throws
    func permissions(of item: FileItem) async -> Int?
    func invalidate(_ path: String)
}

// MARK: - Local

@MainActor
final class LocalSource: FileSource {
    let isRemote = false
    let title = Host.current().localizedName ?? "This Mac"
    let homePath = Home.url.path

    nonisolated private static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey,
    ]

    func cached(_ path: String) -> [FileItem]? { nil }
    func invalidate(_ path: String) {}

    func list(_ path: String, force: Bool) async throws -> [FileItem] {
        try await Task.detached(priority: .userInitiated) {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            let urls = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: Self.keys, options: []
            )
            return urls.map { u in
                let v = try? u.resourceValues(forKeys: Set(Self.keys))
                var isDir = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
                if v?.isSymbolicLink == true {
                    // Follow links so linked folders open like folders.
                    let target = try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
                    isDir = (target?.isDirectory ?? false) && !(target?.isPackage ?? false)
                }
                return FileItem(
                    name: u.lastPathComponent,
                    path: u.path,
                    isDirectory: isDir,
                    isSymlink: v?.isSymbolicLink ?? false,
                    size: Int64(v?.fileSize ?? 0),
                    modified: v?.contentModificationDate
                )
            }
        }.value
    }

    func makeDirectory(_ path: String) async throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
    }

    func delete(_ items: [FileItem]) async throws {
        for item in items {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
        }
    }

    func rename(_ item: FileItem, to newName: String) async throws {
        try FileManager.default.moveItem(atPath: item.path, toPath: Path.join(Path.parent(item.path), newName))
    }

    func move(_ items: [FileItem], into dir: String) async throws {
        for item in items where Path.parent(item.path) != dir {
            try FileManager.default.moveItem(atPath: item.path, toPath: Path.join(dir, item.name))
        }
    }

    func chmod(_ items: [FileItem], mode: Int) async throws {
        for item in items {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: item.path)
        }
    }

    func permissions(of item: FileItem) async -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: item.path)[.posixPermissions] as? Int).map { $0 & 0o777 }
    }
}

// MARK: - Remote

/// A connected server. Browsing uses one dedicated connection so it stays
/// responsive while transfers run on their own connections.
@MainActor
final class RemoteSession: FileSource {
    let isRemote = true
    let config: ServerConfig
    let password: String
    let browser: any RemoteConnection
    /// Resolved on connect (SFTP servers start in the user's home folder).
    private(set) var homePath: String
    var title: String { config.displayName }

    private var cache: [String: (items: [FileItem], at: Date)] = [:]
    private var inflight: [String: Task<[FileItem], Error>] = [:]

    init(config: ServerConfig, password: String) {
        self.config = config
        self.password = password
        self.browser = Connections.make(config, password: password, label: "browse")
        self.homePath = config.initialPath.isEmpty ? "/" : config.initialPath
    }

    /// Opens the connection, finds the start folder and lists it.
    func connect() async throws {
        if config.initialPath.isEmpty {
            homePath = try await browser.run { try $0.homeDirectory() }
        }
        _ = try await list(homePath, force: true)
    }

    func makeTransferConnection(index: Int) -> any RemoteConnection {
        Connections.make(config, password: password, label: "transfer\(index)")
    }

    func cached(_ path: String) -> [FileItem]? { cache[path]?.items }

    func invalidate(_ path: String) { cache[path] = nil }

    func list(_ path: String, force: Bool) async throws -> [FileItem] {
        if !force, let hit = cache[path], Date().timeIntervalSince(hit.at) < 120 { return hit.items }
        if let running = inflight[path] { return try await running.value }
        let task = Task { [browser] in try await browser.run { try $0.list(path) } }
        inflight[path] = task
        defer { inflight[path] = nil }
        let items = try await task.value
        cache[path] = (items, Date())
        return items
    }

    func makeDirectory(_ path: String) async throws {
        try await browser.run { try $0.makeDirectory(path) }
        invalidate(Path.parent(path))
    }

    func delete(_ items: [FileItem]) async throws {
        for item in items {
            try await browser.run { try $0.delete(item) }
            invalidate(Path.parent(item.path))
            invalidate(item.path)
        }
    }

    func rename(_ item: FileItem, to newName: String) async throws {
        let target = Path.join(Path.parent(item.path), newName)
        try await browser.run { try $0.rename(item.path, to: target) }
        invalidate(Path.parent(item.path))
    }

    func move(_ items: [FileItem], into dir: String) async throws {
        for item in items where Path.parent(item.path) != dir && item.path != dir {
            let target = Path.join(dir, item.name)
            try await browser.run { try $0.rename(item.path, to: target) }
            invalidate(Path.parent(item.path))
        }
        invalidate(dir)
    }

    func chmod(_ items: [FileItem], mode: Int) async throws {
        for item in items {
            try await browser.run { try $0.chmod(item.path, mode: mode) }
            invalidate(Path.parent(item.path))
        }
    }

    func permissions(of item: FileItem) async -> Int? { item.permissions }
}

/// The user's home folder and name as the panes show them. Debug builds can stand in a demo
/// (BT_DEMO_HOME=/some/folder, BT_DEMO_USER=name) for screenshots without anyone's own files.
enum Home {
    static let url: URL = {
        #if DEBUG
        if let demo = ProcessInfo.processInfo.environment["BT_DEMO_HOME"] { return URL(fileURLWithPath: demo, isDirectory: true) }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
    }()

    static let name: String = {
        #if DEBUG
        if let demo = ProcessInfo.processInfo.environment["BT_DEMO_USER"] { return demo }
        #endif
        return NSUserName()
    }()
}
