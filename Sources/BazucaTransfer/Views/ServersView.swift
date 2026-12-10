import BazucaDesign
import SwiftUI

struct ServersView: View {
    @Environment(AppModel.self) private var app
    let pane: PaneModel
    @State private var selected: UUID?
    @Bindable private var settings = AppSettings.shared
    @Environment(\.bz) private var bz

    private var servers: [ServerConfig] {
        let all = app.store.servers
        let query = pane.serverQuery
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.displayName.localizedCaseInsensitiveContains(query) || $0.host.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if app.store.servers.isEmpty {
                emptyState
            } else {
                switch settings.serversLayout {
                case .grid: grid
                case .list: list
                }
            }
        }
        .background(bz.bgContent)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: BZ.Space.s3)], spacing: BZ.Space.s3) {
                ForEach(servers) { server in
                    ServerCard(server: server,
                               isSelected: selected == server.id,
                               isConnecting: pane.connectingServerID == server.id)
                        .onTapGesture { tap(server) }
                        .contextMenu { menu(for: server) }
                }
            }
            .padding(.horizontal, BZ.Space.s5)
            .padding(.vertical, BZ.Space.s4)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: BZ.Space.s05) {
                ForEach(servers) { server in
                    ServerRow(server: server,
                              isSelected: selected == server.id,
                              isConnecting: pane.connectingServerID == server.id)
                        .onTapGesture { tap(server) }
                        .contextMenu { menu(for: server) }
                }
            }
            .padding(.horizontal, BZ.Space.s3)
            .padding(.vertical, BZ.Space.s2)
        }
    }

    private func tap(_ server: ServerConfig) {
        selected = server.id
        if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { app.connect(server, in: pane) }
    }

    @ViewBuilder private func menu(for server: ServerConfig) -> some View {
        Button("Connect") { app.connect(server, in: pane) }
        Button("Connect in Other Pane") { app.connect(server, in: app.other(pane)) }
        Divider()
        Button("Edit…") { app.editingServer = server }
        Button("Duplicate") {
            var copy = server
            copy.id = UUID()
            copy.nickname += " Copy"
            app.store.upsert(copy)
        }
        Divider()
        Button("Delete", role: .destructive) { app.store.remove(server) }
    }

    private var emptyState: some View {
        BZEmptyState(symbol: "globe", title: "No servers yet",
                     message: "Add a server, or import your Cyberduck bookmarks.") {
            Button("Import from Cyberduck") { app.store.importFromCyberduck() }
                .buttonStyle(BZButtonStyle(.secondary))
            Button("New Server…") {
                app.editingServer = ServerConfig(nickname: "", host: "", username: "", colorIndex: 0)
            }
            .buttonStyle(BZButtonStyle(.primary))
        }
    }
}

/// `.bz-card` with the server's avatar, name, host and protocol.
private struct ServerCard: View {
    let server: ServerConfig
    let isSelected: Bool
    let isConnecting: Bool
    @State private var hovering = false
    @Environment(\.bz) private var bz

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BZ.Radius.lg, style: .continuous)
        VStack(spacing: BZ.Space.s2) {
            ZStack {
                ServerAvatar(server: server, size: BZ.Size.avatarLarge)
                if isConnecting {
                    RoundedRectangle(cornerRadius: tileRadius(BZ.Size.avatarLarge), style: .continuous)
                        .fill(bz.scrim)
                        .frame(width: BZ.Size.avatarLarge, height: BZ.Size.avatarLarge)
                    ProgressView().controlSize(.small)
                }
            }
            VStack(spacing: BZ.Space.s05) {
                Text(server.displayName)
                    .font(BZ.Font.headline)
                    .foregroundStyle(bz.text)
                    .lineLimit(1)
                Text(server.host)
                    .font(BZ.Font.caption.monospaced().weight(.regular))
                    .foregroundStyle(bz.text3)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            BZBadge(server.proto.shortLabel, .mono)
        }
        .padding(.horizontal, BZ.Space.s3)
        .padding(.vertical, BZ.Space.s4)
        .frame(maxWidth: .infinity)
        .background(isSelected ? bz.selection : hovering ? bz.surface2 : bz.surface1, in: shape)
        .overlay { shape.strokeBorder(isSelected ? bz.accent : bz.border, lineWidth: 1) }
        .animation(.easeOut(duration: BZ.Motion.fast), value: hovering)
        .onHover { hovering = $0 }
        .contentShape(shape)
        .help("Double-click to connect")
    }
}

private struct ServerRow: View {
    let server: ServerConfig
    let isSelected: Bool
    let isConnecting: Bool
    @Environment(\.bz) private var bz

    var body: some View {
        BZListRow(title: server.displayName, detail: "\(server.username)@\(server.host)", isSelected: isSelected) {
            ZStack {
                ServerAvatar(server: server, size: BZ.Size.avatar)
                if isConnecting { ProgressView().controlSize(.small) }
            }
        } trailing: {
            if let used = server.lastUsed {
                Text(used.formatted(.relative(presentation: .named)))
                    .font(BZ.Font.caption)
                    .foregroundStyle(bz.text3)
            }
            BZBadge(server.proto.shortLabel, .mono)
                .frame(width: BZ.Space.s12 + BZ.Space.s1, alignment: .trailing)
        }
        .help("Double-click to connect")
    }
}

/// The Servers pane's second header row (where file panes have the path bar):
/// count, filter and grid/list. Quick Connect shows a short hint instead.
struct ServersBar: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz
    @Bindable var pane: PaneModel
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: BZ.Space.s2) {
            if pane.browserTab == .servers {
                BZSectionTitle("\(app.store.servers.count) Servers")
                Spacer()
                BZSearchField(text: $pane.serverQuery, prompt: "Filter").frame(width: 160)
                BZSegmented(selection: $settings.serversLayout, segments: [
                    .init(.grid, symbol: "square.grid.2x2", help: "Icons"),
                    .init(.list, symbol: "list.bullet", help: "List"),
                ])
            } else {
                Spacer()
                Text("Connect once, or add the server to your list")
                    .font(BZ.Font.callout)
                    .foregroundStyle(bz.text2)
                Spacer()
            }
        }
        .padding(.leading, BZ.Space.s4)
        .padding(.trailing, BZ.Space.s3)
        .padding(.bottom, BZ.Space.s1 + BZ.Space.s05)
        .frame(height: BZ.Size.tabbarHeight)
    }
}

// MARK: - Quick Connect

struct QuickConnectView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz
    let pane: PaneModel
    @State private var server = ServerConfig(nickname: "", host: "", username: "", initialPath: "")
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: BZ.Space.s3) {
                    ProtocolIcon(proto: server.proto, size: BZ.Space.s16)
                    Text("Connect via \(server.proto.shortLabel)")
                        .font(BZ.Font.title1)
                        .foregroundStyle(bz.text)
                }
                .padding(.top, BZ.Space.s10)
                .padding(.bottom, BZ.Space.s6)

                BZFormGroup {
                    BZFormRow("Protocol") {
                        Picker("", selection: $server.proto) {
                            ForEach(ServerProtocol.allCases) { proto in
                                Text(proto.label).tag(proto)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                    }
                    BZFormRow("Address") {
                        TextField("", text: $server.host, prompt: Text("ftp.example.com")).bzField(mono: true)
                        Text("Port").font(BZ.Font.callout).foregroundStyle(bz.text2)
                        TextField("", value: $server.port, format: .number.grouping(.never))
                            .bzField(mono: true)
                            .frame(width: BZ.Space.s16)
                    }
                    BZFormRow("User Name") {
                        TextField("", text: $server.username).bzField()
                    }
                    BZFormRow("Password") {
                        SecureField("", text: $password,
                                    prompt: Text(server.proto == .sftp ? "Optional with SSH keys" : ""))
                            .bzField()
                    }
                    if server.proto == .sftp {
                        BZFormRow("Key") {
                            KeyFileField(path: $server.privateKeyPath)
                        }
                    }
                    BZFormRow("Remote Path") {
                        TextField("", text: $server.initialPath,
                                  prompt: Text(server.proto == .sftp ? "Home folder" : "/"))
                            .bzField(mono: true)
                    }
                }

                HStack(spacing: BZ.Space.s2) {
                    Spacer()
                    Button("Add to Servers") { connect(save: true) }
                        .buttonStyle(BZButtonStyle(.secondary))
                        .disabled(!valid)
                    Button("Connect") { connect(save: false) }
                        .buttonStyle(BZButtonStyle(.primary))
                        .keyboardShortcut(.defaultAction)
                        .disabled(!valid)
                }
                .controlSize(.large)
                .padding(.top, BZ.Space.s6)
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, BZ.Space.s8)
            .padding(.bottom, BZ.Space.s8)
            .frame(maxWidth: .infinity)
        }
        .onChange(of: server.proto) { old, new in
            if server.port == old.defaultPort { server.port = new.defaultPort }
        }
    }

    private var valid: Bool { !server.host.trimmingCharacters(in: .whitespaces).isEmpty }

    private func connect(save: Bool) {
        var config = server
        config.id = UUID()
        config.host = config.host.trimmingCharacters(in: .whitespaces)
        config.initialPath = ServerConfig.normalizedStartPath(config.initialPath, proto: config.proto)
        if config.nickname.isEmpty { config.nickname = config.host }
        if config.username.isEmpty { config.username = "anonymous" }
        config.colorIndex = app.store.servers.count
        app.quickConnect(config, password: password, save: save, in: pane)
    }
}

/// Shows a chosen private key file, with Choose… / clear.
struct KeyFileField: View {
    @Binding var path: String?
    @Environment(\.bz) private var bz

    var body: some View {
        HStack(spacing: BZ.Space.s2) {
            Image(systemName: "key.fill").foregroundStyle(path == nil ? bz.text3 : bz.success)
            Text(path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "ssh-agent and ~/.ssh keys")
                .font(path == nil ? BZ.Font.body : BZ.Font.mono)
                .foregroundStyle(path == nil ? bz.text3 : bz.text)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if path != nil {
                Button { path = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(bz.text3)
                    .help("Use ssh-agent and ~/.ssh keys")
            }
            Button("Choose…") { if let chosen = Self.choose() { path = chosen } }
                .buttonStyle(BZButtonStyle(.secondary))
                .controlSize(.small)
        }
    }

    static func choose() -> String? {
        let panel = NSOpenPanel()
        panel.message = "Choose a private key"
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return (url.path as NSString).abbreviatingWithTildeInPath
    }
}
