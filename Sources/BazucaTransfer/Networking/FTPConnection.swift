import CCurl
import Foundation

/// A single FTP control connection. All requests run on a private serial queue
/// so the underlying curl handle (and its open connection) is reused.
final class FTPConnection: RemoteConnection, @unchecked Sendable {
    let config: ServerConfig
    private let password: String
    private let curl = CurlHandle()
    private let queue: DispatchQueue
    private var supportsMLSD: Bool?
    private let log: ConnectionLog
    private let label: String

    init(config: ServerConfig, password: String, label: String) {
        self.config = config
        self.password = password
        self.queue = DispatchQueue(label: "ftp.\(config.host).\(label)", qos: .userInitiated)
        self.log = ConnectionLog(host: config.host)
        self.label = label
    }

    private func makeBox() -> CurlRequestBox {
        let box = CurlRequestBox()
        box.log = log
        box.logLabel = label
        return box
    }

    // MARK: Async entry points

    func run<T>(_ work: @escaping (any RemoteConnection) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try work(self) }) }
        }
    }

    // MARK: URLs

    private static let componentAllowed: CharacterSet = {
        var set = CharacterSet.urlPathAllowed
        set.remove(charactersIn: "/;?#%")
        return set
    }()

    private var baseURL: String {
        let scheme = config.proto == .ftps ? "ftps" : "ftp"
        return "\(scheme)://\(config.host):\(config.port)"
    }

    private func url(for path: String, directory: Bool) -> String {
        let encoded = path.split(separator: "/", omittingEmptySubsequences: true)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: Self.componentAllowed) ?? String($0) }
            .joined(separator: "/")
        var url = baseURL + "/" + encoded
        if directory && !url.hasSuffix("/") { url += "/" }
        return url
    }

    private func applyCommon(_ h: CurlHandle) {
        h.set(CURLOPT_USERNAME, config.username)
        h.set(CURLOPT_PASSWORD, password)
        h.set(CURLOPT_FTP_FILEMETHOD, Int(CURLFTPMETHOD_SINGLECWD.rawValue))
        h.set(CURLOPT_FTP_USE_EPSV, true)
        h.set(CURLOPT_FTP_SKIP_PASV_IP, true)
        h.set(CURLOPT_SERVER_RESPONSE_TIMEOUT, 30)
        if config.proto == .ftpes {
            h.set(CURLOPT_USE_SSL, Int(CURLUSESSL_ALL.rawValue))
        }
        if config.proto != .ftp {
            h.set(CURLOPT_SSL_VERIFYPEER, config.verifyCertificate)
            h.set(CURLOPT_SSL_VERIFYHOST, config.verifyCertificate ? 2 : 0)
        }
    }

    // MARK: Operations (call inside `run`)

    func homeDirectory() throws -> String {
        config.initialPath.isEmpty ? "/" : config.initialPath
    }

    func list(_ path: String) throws -> [FileItem] {
        if supportsMLSD != false {
            let box = makeBox()
            do {
                try curl.perform(box: box) { h in
                    applyCommon(h)
                    h.set(CURLOPT_URL, url(for: path, directory: true))
                    h.set(CURLOPT_CUSTOMREQUEST, "MLSD")
                }
                supportsMLSD = true
                return ListingParser.parseMLSD(box.data, in: path)
            } catch let CurlError.failed(code, message, reply) {
                let unsupported = reply.map { $0.hasPrefix("500") || $0.hasPrefix("501") || $0.hasPrefix("502") } ?? false
                guard supportsMLSD == nil, unsupported else {
                    throw CurlError.failed(code: code, message: message, serverReply: reply)
                }
                supportsMLSD = false
            }
        }
        let box = makeBox()
        try curl.perform(box: box) { h in
            applyCommon(h)
            h.set(CURLOPT_URL, url(for: path, directory: true))
        }
        return ListingParser.parseLIST(box.data, in: path)
    }

    func command(_ commands: [String]) throws {
        let box = makeBox()
        try curl.perform(box: box, configure: { h in
            applyCommon(h)
            h.set(CURLOPT_URL, baseURL + "/")
            h.set(CURLOPT_NOBODY, true)
        }, quote: commands)
    }

    func chmod(_ path: String, mode: Int) throws {
        try command(["SITE CHMOD \(Permissions.octal(mode)) \(path)"])
    }

    func makeDirectory(_ path: String) throws {
        try command(["MKD \(path)"])
    }

    func makeDirectories(_ paths: [String]) throws {
        // "*" makes curl ignore failures (folder already exists).
        for start in stride(from: 0, to: paths.count, by: 200) {
            try command(paths[start..<min(start + 200, paths.count)].map { "*MKD \($0)" })
        }
    }

    func rename(_ from: String, to: String) throws {
        try command(["RNFR \(from)", "RNTO \(to)"])
    }

    func delete(_ item: FileItem) throws {
        guard item.isDirectory && !item.isSymlink else {
            try command(["DELE \(item.path)"])
            return
        }
        let contents = try listRecursive(item.path)
        let files = contents.filter { !$0.isDirectory || $0.isSymlink }.map { "DELE \($0.path)" }
        // Deepest directories first.
        let dirs = contents.filter { $0.isDirectory && !$0.isSymlink }
            .sorted { $0.path.count > $1.path.count }
            .map { "RMD \($0.path)" }
        // Chunk so one huge folder doesn't build an enormous command list.
        let all = files + dirs + ["RMD \(item.path)"]
        for start in stride(from: 0, to: all.count, by: 200) {
            try command(Array(all[start..<min(start + 200, all.count)]))
        }
    }

    func download(_ remotePath: String, to localURL: URL, progress: @escaping (Int64) -> Bool) throws {
        let destination = try DownloadDestination(localURL)
        let box = makeBox()
        box.output = destination.handle
        box.progress = { downloaded, _ in progress(downloaded) }
        do {
            try curl.perform(box: box) { h in
                applyCommon(h)
                h.set(CURLOPT_URL, url(for: remotePath, directory: false))
            }
            try destination.commit()
        } catch {
            destination.discard()
            throw error
        }
    }

    func upload(_ localURL: URL, to remotePath: String, progress: @escaping (Int64) -> Bool) throws {
        guard let input = try? FileHandle(forReadingFrom: localURL) else {
            throw CurlError.io("Can’t read \(localURL.path)")
        }
        defer { try? input.close() }
        let size = (try? localURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        let box = makeBox()
        box.input = input
        box.progress = { _, uploaded in progress(uploaded) }
        try curl.perform(box: box) { h in
            applyCommon(h)
            h.set(CURLOPT_URL, url(for: remotePath, directory: false))
            h.set(CURLOPT_UPLOAD, true)
            h.set(CURLOPT_INFILESIZE_LARGE, int64: size)
            // Missing folders can only be created one level at a time.
            h.set(CURLOPT_FTP_FILEMETHOD, Int(CURLFTPMETHOD_MULTICWD.rawValue))
            h.set(CURLOPT_FTP_CREATE_MISSING_DIRS, Int(CURLFTP_CREATE_DIR_RETRY.rawValue))
        }
    }
}

// MARK: - Listing parsers

enum ListingParser {
    private static let mlsdDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()

    static func parseMLSD(_ data: Data, in dir: String) -> [FileItem] {
        lines(data).compactMap { line in
            guard let space = line.firstIndex(of: " ") else { return nil }
            let name = String(line[line.index(after: space)...])
            guard !name.isEmpty, name != ".", name != ".." else { return nil }
            var facts: [String: String] = [:]
            for fact in line[..<space].split(separator: ";") {
                let kv = fact.split(separator: "=", maxSplits: 1)
                if kv.count == 2 { facts[kv[0].lowercased()] = String(kv[1]) }
            }
            let type = facts["type"]?.lowercased() ?? "file"
            if type == "cdir" || type == "pdir" { return nil }
            let isLink = type.hasPrefix("os.unix=slink") || type.hasPrefix("os.unix=symlink")
            let isDir = type == "dir"
            let mode = facts["unix.mode"].flatMap { Int($0, radix: 8) }.map { $0 & 0o777 }
            let modified = facts["modify"].flatMap { mlsdDate.date(from: String($0.prefix(14))) }
            return FileItem(
                name: name,
                path: Path.join(dir, name),
                isDirectory: isDir,
                isSymlink: isLink,
                size: Int64(facts["size"] ?? facts["sizd"] ?? "") ?? 0,
                modified: modified,
                permissions: mode
            )
        }
    }

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun",
                                 "jul", "aug", "sep", "oct", "nov", "dec"]

    static func parseLIST(_ data: Data, in dir: String) -> [FileItem] {
        lines(data).compactMap { line in
            if line.lowercased().hasPrefix("total") { return nil }
            if let first = line.first, first.isNumber { return parseWindows(line, in: dir) }
            return parseUnix(line, in: dir)
        }
    }

    private static func parseUnix(_ line: String, in dir: String) -> FileItem? {
        let tokens = tokenize(line)
        guard tokens.count >= 6, let perms = tokens.first?.text, perms.count >= 10 else { return nil }
        guard let monthIndex = tokens.indices.dropFirst(2).first(where: {
            months.contains(tokens[$0].text.lowercased())
        }), monthIndex + 2 < tokens.count else { return nil }

        let size = Int64(tokens[monthIndex - 1].text) ?? 0
        let month = months.firstIndex(of: tokens[monthIndex].text.lowercased())! + 1
        let day = Int(tokens[monthIndex + 1].text) ?? 1
        let timeOrYear = tokens[monthIndex + 2]
        guard monthIndex + 3 < tokens.count else { return nil }
        var name = String(line[tokens[monthIndex + 3].range.lowerBound...])

        let isLink = perms.hasPrefix("l")
        if isLink, let arrow = name.range(of: " -> ") { name = String(name[..<arrow.lowerBound]) }
        guard name != ".", name != ".." else { return nil }

        var comps = DateComponents(month: month, day: day)
        let cal = Calendar.current
        if timeOrYear.text.contains(":") {
            let hm = timeOrYear.text.split(separator: ":")
            comps.hour = Int(hm[0]); comps.minute = Int(hm.count > 1 ? hm[1] : "0")
            let now = Date()
            comps.year = cal.component(.year, from: now)
            if let d = cal.date(from: comps), d > now.addingTimeInterval(86400 * 2) { comps.year! -= 1 }
        } else {
            comps.year = Int(timeOrYear.text)
        }

        return FileItem(
            name: name,
            path: Path.join(dir, name),
            isDirectory: perms.hasPrefix("d") || isLink && !name.contains("."),
            isSymlink: isLink,
            size: size,
            modified: cal.date(from: comps),
            permissions: Permissions.parse(perms)
        )
    }

    private static let windowsDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd-yy hh:mma"
        return f
    }()

    private static func parseWindows(_ line: String, in dir: String) -> FileItem? {
        let tokens = tokenize(line)
        guard tokens.count >= 4 else { return nil }
        let name = String(line[tokens[3].range.lowerBound...])
        let isDir = tokens[2].text.uppercased() == "<DIR>"
        return FileItem(
            name: name,
            path: Path.join(dir, name),
            isDirectory: isDir,
            size: isDir ? 0 : Int64(tokens[2].text) ?? 0,
            modified: windowsDate.date(from: "\(tokens[0].text) \(tokens[1].text)")
        )
    }

    private struct Token { let text: String; let range: Range<String.Index> }

    private static func tokenize(_ line: String) -> [Token] {
        var tokens: [Token] = []
        var start: String.Index?
        for i in line.indices {
            if line[i] == " " || line[i] == "\t" {
                if let s = start { tokens.append(Token(text: String(line[s..<i]), range: s..<i)); start = nil }
            } else if start == nil {
                start = i
            }
        }
        if let s = start { tokens.append(Token(text: String(line[s...]), range: s..<line.endIndex)) }
        return tokens
    }

    private static func lines(_ data: Data) -> [String] {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        return text.components(separatedBy: CharacterSet.newlines).filter { !$0.isEmpty }
    }
}
