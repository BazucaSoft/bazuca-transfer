import CSSH2
import Foundation

struct HostKeyInfo: Sendable, Equatable {
    let host: String
    let port: Int
    let type: String          // "ED25519", "ECDSA", "RSA"… like `ssh-keygen -l` prints it
    let fingerprint: String   // "SHA256:…" like OpenSSH prints it
}

enum SSHError: LocalizedError {
    case connect(String)
    case authentication(String)
    case unknownHost(HostKeyInfo)
    case hostKeyChanged(HostKeyInfo)
    case sftp(String)
    case connectionLost(String)

    var errorDescription: String? {
        switch self {
        case let .connect(message), let .authentication(message), let .sftp(message), let .connectionLost(message):
            return message
        case let .unknownHost(info):
            return "The authenticity of \(info.host) can’t be established. \(info.type) key fingerprint \(info.fingerprint)."
        case let .hostKeyChanged(info):
            return "The host key for \(info.host) has CHANGED (now \(info.type) \(info.fingerprint)). This could mean someone is intercepting the connection. If the server was reinstalled, remove its old entry from ~/.ssh/known_hosts."
        }
    }
}

/// Our own known_hosts (OpenSSH format); ~/.ssh/known_hosts is also honoured.
enum KnownHosts {
    static let file: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bazuca Transfer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("known_hosts")
    }()

    static let ssh = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/known_hosts")

    /// Fingerprints the user accepted this session; written on next connect.
    nonisolated(unsafe) private static var trusted: Set<String> = []
    private static let lock = NSLock()

    static func trust(_ info: HostKeyInfo) {
        lock.withLock { _ = trusted.insert("\(info.host):\(info.port) \(info.fingerprint)") }
    }

    static func isTrusted(_ info: HostKeyInfo) -> Bool {
        lock.withLock { trusted.contains("\(info.host):\(info.port) \(info.fingerprint)") }
    }
}

/// SFTP over libssh2. Blocking; all calls go through `run` on a serial queue.
final class SFTPConnection: RemoteConnection, @unchecked Sendable {
    private static let globalInit: Void = { libssh2_init(0) }()

    let config: ServerConfig
    private let password: String
    private let label: String
    private let queue: DispatchQueue
    private let log: ConnectionLog
    private var socket: Int32 = -1
    private var session: OpaquePointer?
    private var sftp: OpaquePointer?

    init(config: ServerConfig, password: String, label: String) {
        _ = Self.globalInit
        self.config = config
        self.password = password
        self.label = label
        self.queue = DispatchQueue(label: "sftp.\(config.host).\(label)", qos: .userInitiated)
        self.log = ConnectionLog(host: config.host)
    }

    deinit { disconnect() }

    func run<T>(_ work: @escaping (any RemoteConnection) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work(self) }) }
        }
    }

    // MARK: Connection

    private func note(_ prefix: String, _ text: String) { log.write(prefix, text, label: label) }

    private func connect() throws {
        note("*", "Connecting to \(config.host) port \(config.port) (SFTP)")
        var error = [CChar](repeating: 0, count: 256)
        let fd = ct_tcp_connect(config.host, Int32(config.port), 15_000, &error, 256)
        guard fd >= 0 else { throw SSHError.connect(String(cString: error)) }
        socket = fd

        guard let session = libssh2_session_init_ex(nil, nil, nil, nil) else {
            disconnect()
            throw SSHError.connect("Couldn’t start an SSH session.")
        }
        self.session = session
        libssh2_session_set_blocking(session, 1)
        libssh2_session_set_timeout(session, 30_000)

        guard libssh2_session_handshake(session, fd) == 0 else {
            let message = lastError
            disconnect()
            throw SSHError.connect("SSH handshake failed: \(message)")
        }
        try verifyHostKey(session)
        try authenticate(session)

        guard let sftp = libssh2_sftp_init(session) else {
            let message = lastError
            disconnect()
            throw SSHError.connect("The server doesn’t offer SFTP: \(message)")
        }
        self.sftp = sftp
        note("*", "SFTP session ready")
    }

    private func disconnect() {
        if let sftp { libssh2_sftp_shutdown(sftp) }
        if let session {
            libssh2_session_disconnect_ex(session, SSH_DISCONNECT_BY_APPLICATION, "Bye", "")
            libssh2_session_free(session)
        }
        if socket >= 0 { close(socket) }
        sftp = nil
        session = nil
        socket = -1
    }

    private var lastError: String {
        guard let session else { return "Not connected" }
        return String(cString: ct_ssh_last_error(session))
    }

    private func verifyHostKey(_ session: OpaquePointer) throws {
        guard let hash = libssh2_hostkey_hash(session, LIBSSH2_HOSTKEY_HASH_SHA256) else {
            disconnect()
            throw SSHError.connect("The server didn’t send a host key.")
        }
        let digest = Data(bytes: hash, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")
        var length = 0
        var keyType: Int32 = 0
        _ = libssh2_session_hostkey(session, &length, &keyType)
        let info = HostKeyInfo(host: config.host, port: config.port, type: Self.keyTypeName(keyType),
                               fingerprint: "SHA256:" + digest)
        note("*", "Host key \(info.type) \(info.fingerprint)")

        let ssh = FileManager.default.fileExists(atPath: KnownHosts.ssh.path) ? KnownHosts.ssh.path : nil
        let own = FileManager.default.fileExists(atPath: KnownHosts.file.path) ? KnownHosts.file.path : nil
        let result = ct_knownhost_check(session, config.host, Int32(config.port), ssh, own)
        switch result {
        case LIBSSH2_KNOWNHOST_CHECK_MATCH:
            return
        case LIBSSH2_KNOWNHOST_CHECK_MISMATCH:
            disconnect()
            throw SSHError.hostKeyChanged(info)
        default:
            if KnownHosts.isTrusted(info) {
                ct_knownhost_add(session, config.host, Int32(config.port), KnownHosts.file.path)
                return
            }
            disconnect()
            throw SSHError.unknownHost(info)
        }
    }

    private static func keyTypeName(_ type: Int32) -> String {
        switch type {
        case LIBSSH2_HOSTKEY_TYPE_RSA: return "RSA"
        case LIBSSH2_HOSTKEY_TYPE_DSS: return "DSA"
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_256, LIBSSH2_HOSTKEY_TYPE_ECDSA_384, LIBSSH2_HOSTKEY_TYPE_ECDSA_521: return "ECDSA"
        case LIBSSH2_HOSTKEY_TYPE_ED25519: return "ED25519"
        default: return "Unknown"
        }
    }

    private func authenticate(_ session: OpaquePointer) throws {
        let user = config.username
        let userLength = UInt32(user.utf8.count)
        let methods = libssh2_userauth_list(session, user, userLength).map { String(cString: $0) } ?? ""
        if libssh2_userauth_authenticated(session) != 0 { return }
        note("*", "Server accepts: \(methods)")

        if methods.contains("publickey") {
            let passphrase = password.isEmpty ? nil : password
            if let key = config.privateKeyPath, !key.isEmpty {
                let path = (key as NSString).expandingTildeInPath
                if libssh2_userauth_publickey_fromfile_ex(session, user, userLength, nil, path, passphrase) == 0 {
                    note("*", "Authenticated with key \(key)")
                    return
                }
                note("!", "Key \(key) was rejected: \(lastError)")
            } else {
                if ct_ssh_auth_agent(session, user) == 0 {
                    note("*", "Authenticated with ssh-agent")
                    return
                }
                let sshDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
                for name in ["id_ed25519", "id_ecdsa", "id_rsa"] {
                    let path = sshDir.appendingPathComponent(name).path
                    guard FileManager.default.fileExists(atPath: path) else { continue }
                    if libssh2_userauth_publickey_fromfile_ex(session, user, userLength, nil, path, passphrase) == 0 {
                        note("*", "Authenticated with ~/.ssh/\(name)")
                        return
                    }
                }
            }
        }
        if !password.isEmpty {
            if methods.contains("password"),
               libssh2_userauth_password_ex(session, user, userLength, password, UInt32(password.utf8.count), nil) == 0 {
                note("*", "Authenticated with password")
                return
            }
            if methods.contains("keyboard-interactive"), ct_ssh_auth_kbdint(session, user, password) == 0 {
                note("*", "Authenticated with password (keyboard-interactive)")
                return
            }
        }
        note("!", "Authentication failed")
        disconnect()
        throw SSHError.authentication(password.isEmpty
            ? "The server didn’t accept any of your SSH keys. Enter a password or choose a key."
            : "The server rejected the user name, password or key.")
    }

    /// Runs `body` with a live SFTP handle, reconnecting once if the
    /// connection dropped (servers close idle sessions).
    private func withSFTP<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        if sftp == nil { try connect() }
        do {
            return try body(sftp!)
        } catch SSHError.connectionLost {
            note("*", "Connection lost, reconnecting")
            disconnect()
            try connect()
            return try body(sftp!)
        }
    }

    /// Turns a failed libssh2 call into an error with a useful message.
    private func failure(_ rc: Int, _ what: String) -> Error {
        let lost: Set<Int> = [-7, -9, -13, -43] // send, timeout, disconnect, recv
        if lost.contains(rc) || session == nil { return SSHError.connectionLost(lastError) }
        if rc == Int(LIBSSH2_ERROR_SFTP_PROTOCOL), let sftp {
            let code = libssh2_sftp_last_error(sftp)
            let reason: String
            switch code {
            case 2: reason = "No such file or folder"
            case 3: reason = "Permission denied"
            case 11: reason = "It already exists"
            case 18: reason = "The folder isn’t empty"
            case 14: reason = "The disk is full"
            default: reason = "Server error \(code)"
            }
            return SSHError.sftp("\(what): \(reason).")
        }
        return SSHError.sftp("\(what): \(lastError)")
    }

    private var sftpErrorCode: UInt { sftp.map { libssh2_sftp_last_error($0) } ?? 0 }

    // MARK: Operations

    func homeDirectory() throws -> String {
        try withSFTP { sftp in
            var buffer = [CChar](repeating: 0, count: 4096)
            let n = libssh2_sftp_symlink_ex(sftp, ".", 1, &buffer, 4096, LIBSSH2_SFTP_REALPATH)
            guard n > 0 else { throw failure(Int(n), "Couldn’t find your home folder") }
            return Path.normalize(String(decoding: buffer.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
    }

    func list(_ path: String) throws -> [FileItem] {
        note(">", "LIST \(path)")
        return try withSFTP { sftp in
            guard let handle = libssh2_sftp_open_ex(sftp, path, UInt32(path.utf8.count), 0, 0, LIBSSH2_SFTP_OPENDIR) else {
                throw failure(Int(libssh2_session_last_errno(session)), "Couldn’t open “\(path)”")
            }
            defer { libssh2_sftp_close_handle(handle) }

            var items: [FileItem] = []
            var name = [CChar](repeating: 0, count: 1024)
            var longEntry = [CChar](repeating: 0, count: 1024)
            var attrs = LIBSSH2_SFTP_ATTRIBUTES()
            while true {
                let n = libssh2_sftp_readdir_ex(handle, &name, 1024, &longEntry, 1024, &attrs)
                if n == 0 { break }
                guard n > 0 else { throw failure(Int(n), "Couldn’t list “\(path)”") }
                let filename = String(decoding: name.prefix(Int(n)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
                if filename == "." || filename == ".." { continue }

                let full = Path.join(path, filename)
                let hasPerms = attrs.flags & UInt(LIBSSH2_SFTP_ATTR_PERMISSIONS) != 0
                let type = hasPerms ? Int(attrs.permissions) & 0o170000 : 0
                let isLink = type == 0o120000
                var isDir = type == 0o040000
                if isLink {
                    var target = LIBSSH2_SFTP_ATTRIBUTES()
                    if libssh2_sftp_stat_ex(sftp, full, UInt32(full.utf8.count), LIBSSH2_SFTP_STAT, &target) == 0 {
                        isDir = Int(target.permissions) & 0o170000 == 0o040000
                    }
                }
                let hasSize = attrs.flags & UInt(LIBSSH2_SFTP_ATTR_SIZE) != 0
                let hasTime = attrs.flags & UInt(LIBSSH2_SFTP_ATTR_ACMODTIME) != 0
                items.append(FileItem(
                    name: filename,
                    path: full,
                    isDirectory: isDir,
                    isSymlink: isLink,
                    size: hasSize ? Int64(attrs.filesize) : 0,
                    modified: hasTime ? Date(timeIntervalSince1970: TimeInterval(attrs.mtime)) : nil,
                    permissions: hasPerms ? Int(attrs.permissions) & 0o777 : nil
                ))
            }
            return items
        }
    }

    func makeDirectory(_ path: String) throws {
        note(">", "MKDIR \(path)")
        try withSFTP { sftp in
            let rc = libssh2_sftp_mkdir_ex(sftp, path, UInt32(path.utf8.count), 0o755)
            if rc != 0 { throw failure(Int(rc), "Couldn’t create “\(Path.name(path))”") }
        }
    }

    func makeDirectories(_ paths: [String]) throws {
        try withSFTP { sftp in
            for path in paths {
                _ = libssh2_sftp_mkdir_ex(sftp, path, UInt32(path.utf8.count), 0o755)
            }
        }
    }

    func rename(_ from: String, to: String) throws {
        note(">", "RENAME \(from) -> \(to)")
        try withSFTP { sftp in
            let flags = Int(LIBSSH2_SFTP_RENAME_OVERWRITE | LIBSSH2_SFTP_RENAME_ATOMIC | LIBSSH2_SFTP_RENAME_NATIVE)
            let rc = libssh2_sftp_rename_ex(sftp, from, UInt32(from.utf8.count), to, UInt32(to.utf8.count), flags)
            if rc != 0 { throw failure(Int(rc), "Couldn’t rename “\(Path.name(from))”") }
        }
    }

    func delete(_ item: FileItem) throws {
        if item.isDirectory && !item.isSymlink {
            for child in try list(item.path) { try delete(child) }
            note(">", "RMDIR \(item.path)")
            try withSFTP { sftp in
                let rc = libssh2_sftp_rmdir_ex(sftp, item.path, UInt32(item.path.utf8.count))
                if rc != 0 { throw failure(Int(rc), "Couldn’t delete “\(item.name)”") }
            }
        } else {
            note(">", "DELETE \(item.path)")
            try withSFTP { sftp in
                let rc = libssh2_sftp_unlink_ex(sftp, item.path, UInt32(item.path.utf8.count))
                if rc != 0 { throw failure(Int(rc), "Couldn’t delete “\(item.name)”") }
            }
        }
    }

    func chmod(_ path: String, mode: Int) throws {
        note(">", "CHMOD \(Permissions.octal(mode)) \(path)")
        try withSFTP { sftp in
            var attrs = LIBSSH2_SFTP_ATTRIBUTES()
            attrs.flags = UInt(LIBSSH2_SFTP_ATTR_PERMISSIONS)
            attrs.permissions = UInt(mode)
            let rc = libssh2_sftp_stat_ex(sftp, path, UInt32(path.utf8.count), LIBSSH2_SFTP_SETSTAT, &attrs)
            if rc != 0 { throw failure(Int(rc), "Couldn’t change permissions of “\(Path.name(path))”") }
        }
    }

    private static let chunk = 256 * 1024

    func download(_ remotePath: String, to localURL: URL, progress: @escaping (Int64) -> Bool) throws {
        note(">", "GET \(remotePath)")
        try withSFTP { sftp in
            guard let handle = libssh2_sftp_open_ex(sftp, remotePath, UInt32(remotePath.utf8.count),
                                                    UInt(LIBSSH2_FXF_READ), 0, LIBSSH2_SFTP_OPENFILE) else {
                throw failure(Int(libssh2_session_last_errno(session)), "Couldn’t open “\(Path.name(remotePath))”")
            }
            defer { libssh2_sftp_close_handle(handle) }
            let destination = try DownloadDestination(localURL)
            do {
                var buffer = [CChar](repeating: 0, count: Self.chunk)
                var total: Int64 = 0
                while true {
                    let n = libssh2_sftp_read(handle, &buffer, Self.chunk)
                    if n == 0 { break }
                    guard n > 0 else { throw failure(Int(n), "Download of “\(Path.name(remotePath))” failed") }
                    try buffer.withUnsafeBytes { try destination.handle.write(contentsOf: UnsafeRawBufferPointer(rebasing: $0.prefix(n))) }
                    total += Int64(n)
                    guard progress(total) else { throw CurlError.cancelled }
                }
                try destination.commit()
            } catch {
                destination.discard()
                throw error
            }
        }
    }

    func upload(_ localURL: URL, to remotePath: String, progress: @escaping (Int64) -> Bool) throws {
        note(">", "PUT \(remotePath)")
        guard let input = try? FileHandle(forReadingFrom: localURL) else {
            throw CurlError.io("Can’t read \(localURL.path)")
        }
        defer { try? input.close() }
        try withSFTP { sftp in
            let flags = UInt(LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_TRUNC)
            func open() -> OpaquePointer? {
                libssh2_sftp_open_ex(sftp, remotePath, UInt32(remotePath.utf8.count), flags, 0o644, LIBSSH2_SFTP_OPENFILE)
            }
            var handle = open()
            if handle == nil && sftpErrorCode == 2 {
                // Parent folder missing: create the chain, then retry.
                for dir in Path.chain(Path.parent(remotePath)).dropFirst() {
                    _ = libssh2_sftp_mkdir_ex(sftp, dir, UInt32(dir.utf8.count), 0o755)
                }
                handle = open()
            }
            guard let handle else {
                throw failure(Int(libssh2_session_last_errno(session)), "Couldn’t create “\(Path.name(remotePath))”")
            }
            defer { libssh2_sftp_close_handle(handle) }

            var total: Int64 = 0
            while let data = try input.read(upToCount: Self.chunk), !data.isEmpty {
                try data.withUnsafeBytes { raw in
                    var offset = 0
                    while offset < raw.count {
                        let base = raw.baseAddress!.advanced(by: offset).assumingMemoryBound(to: CChar.self)
                        let n = libssh2_sftp_write(handle, base, raw.count - offset)
                        guard n > 0 else { throw failure(Int(n), "Upload of “\(localURL.lastPathComponent)” failed") }
                        offset += n
                    }
                }
                total += Int64(data.count)
                guard progress(total) else { throw CurlError.cancelled }
            }
        }
    }
}
