import XCTest
@testable import BazucaTransfer

/// Runs against local test servers when the environment provides them:
///   CT_SFTP_PORT  asyncssh, user test / password secret
///   CT_SSHD_PORT + CT_SSHD_KEY  OpenSSH sshd, current user + private key
final class SFTPIntegrationTests: XCTestCase {
    private func connect(_ config: ServerConfig, password: String) throws -> SFTPConnection {
        let conn = SFTPConnection(config: config, password: password, label: "test")
        do {
            _ = try conn.homeDirectory()
        } catch let SSHError.unknownHost(info) {
            XCTAssertTrue(info.fingerprint.hasPrefix("SHA256:"))
            KnownHosts.trust(info)
            _ = try conn.homeDirectory()
        }
        return conn
    }

    func testPasswordRoundTrip() throws {
        guard let port = ProcessInfo.processInfo.environment["CT_SFTP_PORT"].flatMap(Int.init) else {
            throw XCTSkip("CT_SFTP_PORT not set")
        }
        var config = ServerConfig(nickname: "sftp", proto: .sftp, host: "127.0.0.1", port: port, username: "test")
        config.initialPath = ""

        // Wrong password is reported as an authentication failure.
        XCTAssertThrowsError(try connect(config, password: "wrong")) {
            XCTAssertTrue(Connections.isAuthenticationFailure($0), "\($0)")
        }

        let conn = try connect(config, password: "secret")
        let root = try conn.list("/")
        XCTAssertTrue(root.contains { $0.name == "pasta com espaços" && $0.isDirectory })
        XCTAssertEqual(root.first { $0.name == "grande.bin" }?.size, 5_000_000)
        XCTAssertNotNil(root.first { $0.name == "grande.bin" }?.permissions)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        var last: Int64 = 0
        let t = Date()
        try conn.download("/grande.bin", to: tmp.appendingPathComponent("grande.bin")) { last = $0; return true }
        print("sftp download 5MB in \(Date().timeIntervalSince(t))s")
        XCTAssertEqual(last, 5_000_000)

        let t2 = Date()
        try conn.upload(tmp.appendingPathComponent("grande.bin"), to: "/novo/nested dir/up ç.bin") { _ in true }
        print("sftp upload 5MB in \(Date().timeIntervalSince(t2))s")
        XCTAssertEqual(try conn.list("/novo/nested dir").first?.size, 5_000_000)
        try conn.rename("/novo/nested dir/up ç.bin", to: "/novo/renamed.bin")
        try conn.chmod("/novo/renamed.bin", mode: 0o600)
        XCTAssertEqual(try conn.list("/novo").first { $0.name == "renamed.bin" }?.permissions, 0o600)
        try conn.makeDirectory("/novo/vazia")
        try conn.delete(FileItem(name: "novo", path: "/novo", isDirectory: true))
        XCTAssertFalse(try conn.list("/").contains { $0.name == "novo" })

        XCTAssertThrowsError(try conn.download("/grande.bin", to: tmp.appendingPathComponent("x")) { _ in false })

        // Folder transfer jobs work over SFTP too.
        let folder = FileItem(name: "pasta com espaços", path: "/pasta com espaços", isDirectory: true)
        try TransferJobs.download(folder, toDirectory: tmp)(conn, TransferReporter())
        XCTAssertEqual(try String(contentsOf: tmp.appendingPathComponent("pasta com espaços/ficheiro ç.txt"), encoding: .utf8), "olá sftp\n")
        try TransferJobs.upload(tmp.appendingPathComponent("pasta com espaços"), toDirectory: "/up")(conn, TransferReporter())
        XCTAssertEqual(Set(try conn.list("/up/pasta com espaços").map(\.name)), ["ficheiro ç.txt", "sub"])
        try conn.delete(FileItem(name: "up", path: "/up", isDirectory: true))
    }

    func testKeyAuthAgainstOpenSSH() throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["CT_SSHD_PORT"].flatMap(Int.init), let key = env["CT_SSHD_KEY"] else {
            throw XCTSkip("CT_SSHD_PORT not set")
        }
        var config = ServerConfig(nickname: "sshd", proto: .sftp, host: "127.0.0.1", port: port, username: NSUserName())
        config.initialPath = ""
        config.privateKeyPath = key
        let conn = try connect(config, password: "")
        let home = try conn.homeDirectory()
        XCTAssertEqual(home, FileManager.default.homeDirectoryForCurrentUser.path)
        XCTAssertFalse(try conn.list(home).isEmpty)
    }
}
