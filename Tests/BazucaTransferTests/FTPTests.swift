import XCTest
@testable import BazucaTransfer

final class ListingParserTests: XCTestCase {
    func testMLSD() {
        let data = Data("""
        type=cdir;modify=20240101000000; .
        type=dir;modify=20240102030405; folder with spaces ç
        type=file;size=1234;modify=20240102030405.123; file ç.txt
        """.utf8)
        let items = ListingParser.parseMLSD(data, in: "/www")
        XCTAssertEqual(items.map(\.name), ["folder with spaces ç", "file ç.txt"])
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[1].size, 1234)
        XCTAssertEqual(items[1].path, "/www/file ç.txt")
        XCTAssertNotNil(items[1].modified)
    }

    func testUnixLIST() {
        let data = Data("""
        total 8
        drwxr-xr-x    2 user     group        4096 Jan  5 12:30 public html
        -rw-r--r--    1 user     group      123456 Mar 14  2021 foto final.jpg
        lrwxrwxrwx    1 user     group           7 Feb  1 10:00 www -> public_html
        """.utf8)
        let items = ListingParser.parseLIST(data, in: "/")
        XCTAssertEqual(items.map(\.name), ["public html", "foto final.jpg", "www"])
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[1].size, 123456)
        XCTAssertTrue(items[2].isSymlink)
    }

    func testWindowsLIST() {
        let data = Data("""
        01-15-24  03:45PM       <DIR>          My Folder
        01-15-24  03:45PM                 2048 file name.txt
        """.utf8)
        let items = ListingParser.parseLIST(data, in: "/")
        XCTAssertEqual(items.map(\.name), ["My Folder", "file name.txt"])
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[1].size, 2048)
    }
}

/// Runs against a real server when CT_FTP_PORT is set (local pyftpdlib, user test/secret).
final class FTPIntegrationTests: XCTestCase {
    func testRoundTrip() throws {
        guard let port = ProcessInfo.processInfo.environment["CT_FTP_PORT"].flatMap(Int.init) else {
            throw XCTSkip("CT_FTP_PORT not set")
        }
        let config = ServerConfig(nickname: "test", host: "127.0.0.1", port: port, username: "test")
        let conn = FTPConnection(config: config, password: "secret", label: "test")

        let root = try conn.list("/")
        XCTAssertTrue(root.contains { $0.name == "folder with spaces ç" && $0.isDirectory })

        let sub = try conn.list("/folder with spaces ç")
        XCTAssertTrue(sub.contains { $0.name == "file ç.txt" })

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        // Download with progress.
        var lastProgress: Int64 = 0
        let start = Date()
        try conn.download("/large.bin", to: tmp.appendingPathComponent("large.bin")) { lastProgress = $0; return true }
        print("download 5MB in \(Date().timeIntervalSince(start))s")
        XCTAssertEqual(lastProgress, 5_000_000)

        // Upload into a new nested folder (created on the fly), rename, delete.
        try conn.upload(tmp.appendingPathComponent("large.bin"), to: "/new/nested dir/up ç.bin") { _ in true }
        XCTAssertEqual(try conn.list("/new/nested dir").first?.size, 5_000_000)
        try conn.rename("/new/nested dir/up ç.bin", to: "/new/renamed.bin")
        XCTAssertTrue(try conn.list("/new").contains { $0.name == "renamed.bin" })
        try conn.makeDirectory("/new/vazia")
        try conn.delete(FileItem(name: "new", path: "/new", isDirectory: true))
        XCTAssertFalse(try conn.list("/").contains { $0.name == "new" })

        // Cancellation via progress callback.
        XCTAssertThrowsError(try conn.download("/large.bin", to: tmp.appendingPathComponent("x")) { _ in false }) {
            XCTAssertTrue(($0 as? CurlError)?.isCancelled ?? false)
        }

        // Connection is reused: many listings should be quick.
        let t = Date()
        for _ in 0..<20 { _ = try conn.list("/folder with spaces ç") }
        print("20 listings in \(Date().timeIntervalSince(t))s")
    }

    func testFolderTransferJobs() throws {
        guard let port = ProcessInfo.processInfo.environment["CT_FTP_PORT"].flatMap(Int.init) else {
            throw XCTSkip("CT_FTP_PORT not set")
        }
        let config = ServerConfig(nickname: "test", host: "127.0.0.1", port: port, username: "test")
        let conn = FTPConnection(config: config, password: "secret", label: "jobs")
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let folder = FileItem(name: "folder with spaces ç", path: "/folder with spaces ç", isDirectory: true)
        try TransferJobs.download(folder, toDirectory: tmp)(conn, TransferReporter())
        let local = tmp.appendingPathComponent("folder with spaces ç")
        XCTAssertEqual(try String(contentsOf: local.appendingPathComponent("file ç.txt"), encoding: .utf8), "olá mundo\n")
        XCTAssertTrue(FileManager.default.fileExists(atPath: local.appendingPathComponent("sub").path))

        try TransferJobs.upload(local, toDirectory: "/upload-test")(conn, TransferReporter())
        let uploaded = try conn.list("/upload-test/folder with spaces ç")
        XCTAssertEqual(Set(uploaded.map(\.name)), ["file ç.txt", "sub"])
        try conn.delete(FileItem(name: "upload-test", path: "/upload-test", isDirectory: true))
    }
}
