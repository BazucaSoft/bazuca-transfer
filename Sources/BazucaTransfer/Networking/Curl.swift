import CCurl
import Foundation

enum CurlError: LocalizedError {
    case failed(code: Int, message: String, serverReply: String?)
    case cancelled
    case io(String)

    var errorDescription: String? {
        switch self {
        case let .failed(_, message, reply):
            if let reply, !reply.isEmpty { return "\(message)\n\(reply)" }
            return message
        case .cancelled: return "Cancelled"
        case let .io(msg): return msg
        }
    }

    var isCancelled: Bool { if case .cancelled = self { return true } else { return false } }
}

/// Per-request state shared with the C callbacks through an opaque pointer.
final class CurlRequestBox {
    var data = Data()
    var output: FileHandle?
    var input: FileHandle?
    var replies: [String] = []
    var writeError: Error?
    /// Return false to abort the transfer.
    var progress: ((_ downloaded: Int64, _ uploaded: Int64) -> Bool)?
    var log: ConnectionLog?
    var logLabel = ""
}

/// Protocol conversation log in ~/Library/Logs/Bazuca Transfer/<host>.log.
/// Passwords are never written.
final class ConnectionLog: @unchecked Sendable {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Bazuca Transfer", isDirectory: true)

    let url: URL
    private let lock = NSLock()
    private var handle: FileHandle?
    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    init(host: String) {
        url = Self.directory.appendingPathComponent("\(host).log")
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        // Keep the log small: start over once it passes 1 MB.
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        if size > 1_000_000 || !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        handle = try? FileHandle(forWritingTo: url)
        _ = try? handle?.seekToEnd()
    }

    func write(_ prefix: String, _ text: String, label: String) {
        let stamp = Self.stamp.string(from: Date())
        let lines = text.split(whereSeparator: \.isNewline).map { line -> String in
            var line = String(line)
            if line.uppercased().hasPrefix("PASS ") { line = "PASS ********" }
            return "\(stamp) [\(label)] \(prefix) \(line)\n"
        }
        lock.withLock { try? handle?.write(contentsOf: Data(lines.joined().utf8)) }
    }
}

private let debugCallback: ct_debug_cb = { _, type, data, size, userdata in
    guard let data, let userdata else { return 0 }
    let box = Unmanaged<CurlRequestBox>.fromOpaque(userdata).takeUnretainedValue()
    guard let log = box.log else { return 0 }
    let prefix: String
    switch type {
    case CURLINFO_TEXT: prefix = "*"
    case CURLINFO_HEADER_IN: prefix = "<"
    case CURLINFO_HEADER_OUT: prefix = ">"
    default: return 0
    }
    let text = String(decoding: UnsafeRawBufferPointer(start: data, count: size), as: UTF8.self)
    log.write(prefix, text, label: box.logLabel)
    return 0
}

private let writeCallback: ct_data_cb = { ptr, size, nmemb, userdata in
    guard let ptr, let userdata else { return 0 }
    let box = Unmanaged<CurlRequestBox>.fromOpaque(userdata).takeUnretainedValue()
    let count = size * nmemb
    if let out = box.output {
        do {
            try out.write(contentsOf: UnsafeRawBufferPointer(start: ptr, count: count))
        } catch {
            box.writeError = error
            return 0
        }
    } else {
        ptr.withMemoryRebound(to: UInt8.self, capacity: count) { box.data.append($0, count: count) }
    }
    return count
}

private let readCallback: ct_data_cb = { buffer, size, nitems, userdata in
    guard let buffer, let userdata else { return 0 }
    let box = Unmanaged<CurlRequestBox>.fromOpaque(userdata).takeUnretainedValue()
    guard let input = box.input,
          let chunk = try? input.read(upToCount: size * nitems), !chunk.isEmpty
    else { return 0 }
    chunk.copyBytes(to: UnsafeMutableRawBufferPointer(start: buffer, count: chunk.count))
    return chunk.count
}

private let headerCallback: ct_data_cb = { ptr, size, nmemb, userdata in
    guard let ptr, let userdata else { return 0 }
    let box = Unmanaged<CurlRequestBox>.fromOpaque(userdata).takeUnretainedValue()
    let count = size * nmemb
    let line = String(decoding: UnsafeRawBufferPointer(start: ptr, count: count), as: UTF8.self)
    box.replies.append(line.trimmingCharacters(in: .whitespacesAndNewlines))
    if box.replies.count > 50 { box.replies.removeFirst(box.replies.count - 50) }
    return count
}

private let progressCallback: ct_progress_cb = { clientp, _, dlnow, _, ulnow in
    guard let clientp else { return 0 }
    let box = Unmanaged<CurlRequestBox>.fromOpaque(clientp).takeUnretainedValue()
    guard let progress = box.progress else { return 0 }
    return progress(Int64(dlnow), Int64(ulnow)) ? 0 : 1
}

/// One libcurl easy handle. libcurl keeps the control connection alive between
/// requests on the same handle, which is what makes browsing fast.
/// Not thread safe: callers serialise access (see FTPConnection).
final class CurlHandle {
    private static let globalInit: Void = { curl_global_init(Int(CURL_GLOBAL_DEFAULT)) }()

    private let handle: UnsafeMutableRawPointer
    private let errorBuffer = UnsafeMutablePointer<CChar>.allocate(capacity: Int(CURL_ERROR_SIZE) + 1)

    init() {
        _ = CurlHandle.globalInit
        handle = curl_easy_init()
    }

    deinit {
        curl_easy_cleanup(handle)
        errorBuffer.deallocate()
    }

    func set(_ option: CURLoption, _ value: Int) { ct_set_long(handle, option, value) }
    func set(_ option: CURLoption, _ value: Bool) { ct_set_long(handle, option, value ? 1 : 0) }
    func set(_ option: CURLoption, int64 value: Int64) { ct_set_off(handle, option, curl_off_t(value)) }
    func set(_ option: CURLoption, _ value: String?) {
        // libcurl copies string options, so a temporary C string is fine.
        if let value { value.withCString { _ = ct_set_string(handle, option, $0) } }
        else { ct_set_string(handle, option, nil) }
    }

    /// Resets options (the live connection is kept), lets `configure` set
    /// request options, then performs the request.
    func perform(box: CurlRequestBox, configure: (CurlHandle) -> Void, quote: [String] = []) throws {
        curl_easy_reset(handle)
        errorBuffer[0] = 0
        ct_set_errorbuffer(handle, errorBuffer)
        set(CURLOPT_NOSIGNAL, true)
        set(CURLOPT_CONNECTTIMEOUT, 15)
        set(CURLOPT_BUFFERSIZE, 512 * 1024)
        set(CURLOPT_UPLOAD_BUFFERSIZE, 512 * 1024)
        set(CURLOPT_TCP_KEEPALIVE, true)
        set(CURLOPT_TCP_NODELAY, true)

        let opaque = Unmanaged.passUnretained(box).toOpaque()
        ct_set_write(handle, writeCallback, opaque)
        ct_set_read(handle, readCallback, opaque)
        ct_set_header(handle, headerCallback, opaque)
        if box.progress != nil { ct_set_progress(handle, progressCallback, opaque) }
        if box.log != nil { ct_set_debug(handle, debugCallback, opaque) }

        configure(self)

        var slist: UnsafeMutablePointer<curl_slist>?
        for command in quote { slist = curl_slist_append(slist, command) }
        if slist != nil { ct_set_slist(handle, CURLOPT_QUOTE, slist) }
        defer { if slist != nil { curl_slist_free_all(slist) } }

        let code = curl_easy_perform(handle)
        guard code != CURLE_OK else { return }
        if code == CURLE_ABORTED_BY_CALLBACK { throw CurlError.cancelled }
        if let writeError = box.writeError { throw CurlError.io(writeError.localizedDescription) }

        var message = String(cString: errorBuffer)
        if message.isEmpty { message = String(cString: curl_easy_strerror(code)) }
        switch code {
        case CURLE_LOGIN_DENIED: message = "The server rejected the user name or password."
        case CURLE_COULDNT_RESOLVE_HOST: message = "Couldn’t find the server. Check the address and your internet connection."
        case CURLE_COULDNT_CONNECT: message = "Couldn’t connect to the server. \(message)"
        case CURLE_OPERATION_TIMEDOUT: message = "The server took too long to respond. \(message)"
        case CURLE_FTP_ACCEPT_FAILED, CURLE_FTP_WEIRD_PASV_REPLY, CURLE_FTP_WEIRD_227_FORMAT, CURLE_FTP_CANT_GET_HOST:
            message = "The data connection failed (passive mode). \(message)"
        default: break
        }
        let reply = box.replies.last(where: { $0.first.map { "45".contains($0) } ?? false })
        throw CurlError.failed(code: Int(code.rawValue), message: message, serverReply: reply)
    }

    var responseCode: Int { ct_response_code(handle) }
}
