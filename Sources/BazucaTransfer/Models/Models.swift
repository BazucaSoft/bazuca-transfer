import Foundation
import UniformTypeIdentifiers

enum ServerProtocol: String, Codable, CaseIterable, Identifiable {
    case ftp
    case ftpes   // explicit TLS (AUTH TLS) — Cyberduck calls this "ftps"
    case ftps    // implicit TLS on port 990
    case sftp    // SSH File Transfer Protocol (libssh2)

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ftp: "FTP"
        case .ftpes: "FTP with TLS/SSL"
        case .ftps: "FTP with Implicit SSL"
        case .sftp: "SFTP"
        }
    }

    var shortLabel: String {
        switch self {
        case .ftp: "FTP"
        case .ftpes: "FTPES"
        case .ftps: "FTPS"
        case .sftp: "SFTP"
        }
    }

    var defaultPort: Int {
        switch self {
        case .ftp, .ftpes: 21
        case .ftps: 990
        case .sftp: 22
        }
    }

    var symbol: String {
        switch self {
        case .ftp: "arrow.up.arrow.down"
        case .ftpes, .ftps: "lock.shield.fill"
        case .sftp: "terminal.fill"
        }
    }

    /// Tile gradient (top, bottom): grey for plain FTP, blue for TLS, green for SSH.
    var tint: [(Double, Double, Double)] {
        switch self {
        case .ftp: [(0.66, 0.68, 0.73), (0.45, 0.47, 0.53)]
        case .ftpes: [(0.35, 0.72, 1.0), (0.16, 0.48, 0.92)]
        case .ftps: [(0.45, 0.60, 1.0), (0.30, 0.36, 0.90)]
        case .sftp: [(0.42, 0.86, 0.48), (0.18, 0.66, 0.32)]
        }
    }
}

struct ServerConfig: Codable, Identifiable, Hashable {
    var id = UUID()
    var nickname: String
    var proto: ServerProtocol = .ftp
    var host: String
    var port: Int = 21
    var username: String
    var initialPath: String = "/"
    var verifyCertificate: Bool = true
    var colorIndex: Int = 0
    var importedFrom: String?
    var lastUsed: Date?
    /// SFTP: private key file to log in with (otherwise ssh-agent / ~/.ssh keys).
    var privateKeyPath: String?
    /// File name of a custom icon image in the app's Icons folder.
    var iconFile: String?

    var displayName: String { nickname.isEmpty ? host : nickname }

    /// Empty means "home folder" for SFTP and "/" for FTP.
    static func normalizedStartPath(_ path: String, proto: ServerProtocol) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty || trimmed == "~" { return proto == .sftp ? "" : "/" }
        return Path.normalize(trimmed)
    }
}

struct FileItem: Identifiable, Hashable, Sendable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
    var isSymlink: Bool = false
    var size: Int64 = 0
    var modified: Date?
    /// POSIX permission bits (e.g. 0o755) when the listing provides them.
    var permissions: Int?

    var isHidden: Bool { name.hasPrefix(".") }
    var modifiedSort: Date { modified ?? .distantPast }
    var sizeSort: Int64 { isDirectory ? -1 : size }

    var kindDescription: String {
        if isDirectory { return "Folder" }
        let ext = (name as NSString).pathExtension
        if ext.isEmpty { return "Document" }
        return UTType(filenameExtension: ext)?.localizedDescription ?? ext.uppercased()
    }

    /// The same item after `old` (itself or a folder above it) was renamed to `new`.
    func renamed(_ old: String, to new: String) -> FileItem {
        guard let newPath = Path.replacingPrefix(old, with: new, in: path) else { return self }
        return FileItem(name: Path.name(newPath), path: newPath, isDirectory: isDirectory, isSymlink: isSymlink,
                        size: size, modified: modified, permissions: permissions)
    }
}

enum Path {
    static func join(_ dir: String, _ name: String) -> String {
        dir.hasSuffix("/") ? dir + name : dir + "/" + name
    }

    static func parent(_ path: String) -> String {
        let p = (path as NSString).deletingLastPathComponent
        return p.isEmpty ? "/" : p
    }

    static func name(_ path: String) -> String {
        path == "/" ? "/" : (path as NSString).lastPathComponent
    }

    /// "/a/b/c" -> ["/", "/a", "/a/b", "/a/b/c"]
    static func chain(_ path: String) -> [String] {
        var result = ["/"]
        var current = ""
        for part in path.split(separator: "/") {
            current += "/" + part
            result.append(current)
        }
        return result
    }

    /// `path` with its `old` prefix swapped for `new` (after `old` was renamed), or nil if it isn't inside `old`.
    static func replacingPrefix(_ old: String, with new: String, in path: String) -> String? {
        if path == old { return new }
        guard path.hasPrefix(old + "/") else { return nil }
        return new + path.dropFirst(old.count)
    }

    static func normalize(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return "/" }
        var p = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        return p
    }
}

enum Permissions {
    /// "drwxr-xr-x" -> 0o755
    static func parse(_ text: String) -> Int? {
        let chars = Array(text.dropFirst())
        guard chars.count >= 9 else { return nil }
        var value = 0
        for i in 0..<9 {
            value <<= 1
            let c = chars[i]
            if c != "-" && c != "S" && c != "T" { value |= 1 }
        }
        return value
    }

    static func octal(_ value: Int) -> String { String(value, radix: 8).leftPadded(to: 3) }
}

private extension String {
    func leftPadded(to length: Int) -> String {
        count >= length ? self : String(repeating: "0", count: length - count) + self
    }
}

enum Format {
    private static let en = Locale(identifier: "en_US")

    static let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    static func size(_ value: Int64) -> String { bytes.string(fromByteCount: value) }

    private static let durationFormatter: DateComponentsFormatter = {
        let f = DateComponentsFormatter()
        f.unitsStyle = .full
        f.maximumUnitCount = 1
        f.allowedUnits = [.hour, .minute, .second]
        var cal = Calendar.current
        cal.locale = en
        f.calendar = cal
        return f
    }()

    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 1 else { return "a second" }
        return durationFormatter.string(from: seconds) ?? ""
    }

    private static let shortDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = en
        f.dateFormat = "M/d/yy, h:mm a"
        return f
    }()

    static func date(_ date: Date?) -> String {
        guard let date else { return "—" }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return "Today, " + date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(en))
        }
        if cal.isDateInYesterday(date) {
            return "Yesterday, " + date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(en))
        }
        return shortDate.string(from: date)
    }
}
