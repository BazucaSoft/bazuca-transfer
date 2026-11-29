import Foundation

/// One connection to a server (FTP or SFTP). Implementations are blocking and
/// not thread safe; callers go through `run`, which serialises work on the
/// connection's own queue so the underlying socket is reused.
protocol RemoteConnection: AnyObject, Sendable {
    var config: ServerConfig { get }

    func run<T>(_ work: @escaping (any RemoteConnection) throws -> T) async throws -> T

    /// Absolute path of the folder the server puts us in after login.
    func homeDirectory() throws -> String
    func list(_ path: String) throws -> [FileItem]
    func makeDirectory(_ path: String) throws
    /// Best effort: folders that already exist are ignored.
    func makeDirectories(_ paths: [String]) throws
    func rename(_ from: String, to: String) throws
    func delete(_ item: FileItem) throws
    func chmod(_ path: String, mode: Int) throws
    func download(_ remotePath: String, to localURL: URL, progress: @escaping (Int64) -> Bool) throws
    func upload(_ localURL: URL, to remotePath: String, progress: @escaping (Int64) -> Bool) throws
}

extension RemoteConnection {
    /// Returns every item below `path`, parents before their contents.
    func listRecursive(_ path: String) throws -> [FileItem] {
        var result: [FileItem] = []
        for item in try list(path) {
            result.append(item)
            if item.isDirectory && !item.isSymlink {
                result.append(contentsOf: try listRecursive(item.path))
            }
        }
        return result
    }
}

enum Connections {
    static func make(_ config: ServerConfig, password: String, label: String) -> any RemoteConnection {
        switch config.proto {
        case .sftp: SFTPConnection(config: config, password: password, label: label)
        default: FTPConnection(config: config, password: password, label: label)
        }
    }

    /// True when the server refused the credentials (so we should ask again).
    static func isAuthenticationFailure(_ error: Error) -> Bool {
        if case let CurlError.failed(code, _, _) = error { return code == 67 } // CURLE_LOGIN_DENIED
        if case SSHError.authentication = error { return true }
        return false
    }
}

/// Writes a download to a hidden temporary file next to the destination and
/// moves it into place only once complete.
struct DownloadDestination {
    let final: URL
    let temp: URL
    let handle: FileHandle

    init(_ url: URL) throws {
        final = url
        temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).bazuca-transfer")
        FileManager.default.createFile(atPath: temp.path, contents: nil)
        guard let handle = try? FileHandle(forWritingTo: temp) else {
            throw CurlError.io("Can’t write to \(url.deletingLastPathComponent().path)")
        }
        self.handle = handle
    }

    func commit() throws {
        try handle.close()
        let fm = FileManager.default
        if fm.fileExists(atPath: final.path) { try fm.removeItem(at: final) }
        try fm.moveItem(at: temp, to: final)
    }

    func discard() {
        try? handle.close()
        try? FileManager.default.removeItem(at: temp)
    }
}
