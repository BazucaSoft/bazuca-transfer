import Foundation
import Observation
import Security

enum Keychain {
    private static let service = "Bazuca Transfer"
    private static let oldService = "CyberTransmit"  // the app's name before 2026-11-29

    /// Our own saved password (moved over from the old name the first time), falling back to the one Cyberduck stored.
    /// When Cyberduck saved it under a different user name for the same host,
    /// that user name is returned too.
    static func credentials(for server: ServerConfig) -> (username: String, password: String)? {
        if let own = genericPassword(account: server.id.uuidString) { return (server.username, own) }
        if let old = genericPassword(account: server.id.uuidString, service: oldService) {
            save(old, for: server)
            deleteGenericPassword(account: server.id.uuidString, service: oldService)
            return (server.username, old)
        }
        if let duck = internetPassword(host: server.host, account: server.username) {
            save(duck, for: server)
            return (server.username, duck)
        }
        if let (account, duck) = internetPasswordAnyAccount(host: server.host) {
            save(duck, for: server)
            return (account, duck)
        }
        return nil
    }

    static func save(_ password: String, for server: ServerConfig) {
        let data = Data(password.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: server.id.uuidString,
        ]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "Bazuca Transfer — \(server.displayName)"
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    static func delete(for server: ServerConfig) {
        deleteGenericPassword(account: server.id.uuidString, service: service)
    }

    private static func deleteGenericPassword(account: String, service: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    private static func genericPassword(account: String, service: String = service) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return copyString(query)
    }

    private static func internetPassword(host: String, account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrServer as String: host,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        return copyString(query)
    }

    private static func internetPasswordAnyAccount(host: String) -> (String, String)? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrServer as String: host,
            kSecReturnData as String: true,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let dict = result as? [String: Any],
              let account = dict[kSecAttrAccount as String] as? String,
              let data = dict[kSecValueData as String] as? Data,
              let password = String(data: data, encoding: .utf8) else { return nil }
        return (account, password)
    }

    private static func copyString(_ query: [String: Any]) -> String? {
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

@MainActor
@Observable
final class ServerStore {
    static let shared = ServerStore()

    private(set) var servers: [ServerConfig] = []

    private let fileURL: URL = {
        #if DEBUG
        // Demo servers for screenshots, instead of the user's own (and no Cyberduck import).
        if let demo = ProcessInfo.processInfo.environment["BT_DEMO_SERVERS"] { return URL(fileURLWithPath: demo) }
        #endif
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bazuca Transfer", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("servers.json")
    }()

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([ServerConfig].self, from: data) {
            servers = decoded
        } else {
            importFromCyberduck()
        }
    }

    func upsert(_ server: ServerConfig) {
        if let i = servers.firstIndex(where: { $0.id == server.id }) { servers[i] = server }
        else { servers.append(server) }
        persist()
    }

    func remove(_ server: ServerConfig) {
        servers.removeAll { $0.id == server.id }
        Keychain.delete(for: server)
        ServerIcons.remove(server.iconFile)
        persist()
    }

    func markUsed(_ id: UUID) {
        guard let i = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[i].lastUsed = Date()
        persist()
    }

    private func persist() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(servers) { try? data.write(to: fileURL, options: .atomic) }
    }

    // MARK: Cyberduck import

    static let cyberduckBookmarks = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/G69SCX94XU.duck/Library/Application Support/duck/Bookmarks")

    /// Imports Cyberduck bookmarks not already present. Returns how many were added.
    @discardableResult
    func importFromCyberduck() -> Int {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: Self.cyberduckBookmarks, includingPropertiesForKeys: nil)
        else { return 0 }
        var added = 0
        for file in files where file.pathExtension == "duck" {
            guard let data = try? Data(contentsOf: file),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let host = plist["Hostname"] as? String
            else { continue }
            let user = plist["Username"] as? String ?? "anonymous"
            if servers.contains(where: { $0.host == host && $0.username == user }) { continue }

            let proto: ServerProtocol = switch (plist["Protocol"] as? String ?? "ftp").lowercased() {
            case "ftps": .ftpes
            case "sftp": .sftp
            default: .ftp
            }
            let uuid = (plist["UUID"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
            servers.append(ServerConfig(
                id: uuid,
                nickname: plist["Nickname"] as? String ?? host,
                proto: proto,
                host: host,
                port: Int(plist["Port"] as? String ?? "") ?? proto.defaultPort,
                username: user,
                initialPath: Path.normalize(plist["Path"] as? String ?? "/"),
                colorIndex: servers.count,
                importedFrom: "Cyberduck"
            ))
            added += 1
        }
        servers.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        persist()
        return added
    }
}
