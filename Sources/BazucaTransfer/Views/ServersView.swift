import SwiftUI

struct ServersView: View {
    @Environment(AppModel.self) private var app
    let pane: PaneModel
    @State private var selected: UUID?
    @Bindable private var settings = AppSettings.shared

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
        .background(Theme.background)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 12)], spacing: 12) {
                ForEach(servers) { server in
                    ServerCard(server: server,
                               isSelected: selected == server.id,
                               isConnecting: pane.connectingServerID == server.id)
                        .onTapGesture { tap(server) }
                        .contextMenu { menu(for: server) }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(servers) { server in
                    ServerRow(server: server,
                              isSelected: selected == server.id,
                              isConnecting: pane.connectingServerID == server.id)
                        .onTapGesture { tap(server) }
                        .contextMenu { menu(for: server) }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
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
        ContentUnavailableView {
            Label("No Servers", systemImage: "globe")
        } description: {
            Text("Add a server, or import your Cyberduck bookmarks.")
        } actions: {
            Button("Import from Cyberduck") { app.store.importFromCyberduck() }
            Button("New Server…") {
                app.editingServer = ServerConfig(nickname: "", host: "", username: "", colorIndex: 0)
            }
        }
    }
}

private struct ServerCard: View {
    let server: ServerConfig
    let isSelected: Bool
    let isConnecting: Bool
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 9) {
            ZStack {
                ServerAvatar(server: server, size: 54)
                if isConnecting {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(.black.opacity(0.4))
                        .frame(width: 54, height: 54)
                    ProgressView().controlSize(.small).tint(.white)
                }
            }
            VStack(spacing: 2) {
                Text(server.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Text(server.host)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(server.proto.shortLabel)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(.secondary)
                .background(Color.primary.opacity(0.07), in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .background {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isSelected ? Theme.accent.opacity(0.18) : Color.primary.opacity(hovering ? 0.08 : 0.04))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isSelected ? Theme.accent.opacity(0.8) : Color.primary.opacity(0.06), lineWidth: isSelected ? 1.5 : 1)
        }
        .scaleEffect(hovering && !isSelected ? 1.015 : 1)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .help("Double-click to connect")
    }
}

private struct ServerRow: View {
    let server: ServerConfig
    let isSelected: Bool
    let isConnecting: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                ServerAvatar(server: server, size: 30)
                if isConnecting { ProgressView().controlSize(.small) }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(server.displayName).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text("\(server.username)@\(server.host)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if let used = server.lastUsed {
                Text(used.formatted(.relative(presentation: .named)))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
            Text(server.proto.shortLabel)
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(Color.primary.opacity(0.07), in: Capsule())
                .frame(width: 52, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? Theme.accent.opacity(0.2) : hovering ? Color.primary.opacity(0.05) : .clear)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("Double-click to connect")
    }
}

/// The Servers pane's second header row (where file panes have the path bar):
/// count, filter and grid/list. Quick Connect shows a short hint instead.
struct ServersBar: View {
    @Environment(AppModel.self) private var app
    @Bindable var pane: PaneModel
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 10) {
            if pane.browserTab == .servers {
                Text("\(app.store.servers.count) Servers")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                FilterField(text: $pane.serverQuery, prompt: "Filter").frame(width: 160)
                Picker("", selection: $settings.serversLayout) {
                    Image(systemName: "square.grid.2x2").tag(AppSettings.ServersLayout.grid).help("Icons")
                    Image(systemName: "list.bullet").tag(AppSettings.ServersLayout.list).help("List")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            } else {
                Spacer()
                Text("Connect once, or add the server to your list")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                Spacer()
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.bottom, 6)
        .frame(height: 34)
    }
}

// MARK: - Quick Connect

struct QuickConnectView: View {
    @Environment(AppModel.self) private var app
    let pane: PaneModel
    @State private var server = ServerConfig(nickname: "", host: "", username: "", initialPath: "")
    @State private var password = ""

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    ProtocolIcon(proto: server.proto, size: 64)
                    Text("Connect via \(server.proto.shortLabel)")
                        .font(.system(size: 20, weight: .medium))
                }
                .padding(.top, 36)
                .padding(.bottom, 26)

                VStack(spacing: 0) {
                    FormLine("Protocol") {
                        Picker("", selection: $server.proto) {
                            ForEach(ServerProtocol.allCases) { proto in
                                Text(proto.label).tag(proto)
                            }
                        }
                        .labelsHidden()
                        .fixedSize()
                        Spacer()
                    }
                    FormLine("Address") {
                        TextField("", text: $server.host, prompt: Text("ftp.example.com"))
                        Text("Port").foregroundStyle(.secondary)
                        TextField("", value: $server.port, format: .number.grouping(.never))
                            .frame(width: 48)
                    }
                    FormLine("User Name") {
                        TextField("", text: $server.username)
                    }
                    FormLine("Password") {
                        SecureField("", text: $password,
                                    prompt: Text(server.proto == .sftp ? "Optional with SSH keys" : ""))
                    }
                    if server.proto == .sftp {
                        FormLine("Key") {
                            KeyFileField(path: $server.privateKeyPath)
                        }
                    }
                    FormLine("Remote Path", dimmed: true) {
                        TextField("", text: $server.initialPath,
                                  prompt: Text(server.proto == .sftp ? "Home folder" : "/"))
                    }
                }
                .textFieldStyle(.plain)
                .font(.system(size: 13))

                HStack(spacing: 10) {
                    Spacer()
                    Button("Add to Servers") { connect(save: true) }
                        .buttonStyle(.glass)
                        .disabled(!valid)
                    Button("Connect") { connect(save: false) }
                        .buttonStyle(.glassProminent)
                        .tint(.green)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!valid)
                }
                .controlSize(.large)
                .padding(.top, 26)
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 28)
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

/// One underlined row of the Quick Connect form: right-aligned label, content.
private struct FormLine<Content: View>: View {
    let label: String
    var dimmed = false
    @ViewBuilder let content: Content

    init(_ label: String, dimmed: Bool = false, @ViewBuilder content: () -> Content) {
        self.label = label
        self.dimmed = dimmed
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(label)
                    .foregroundStyle(dimmed ? .tertiary : .secondary)
                    .frame(width: 96, alignment: .trailing)
                content
            }
            .frame(height: 36)
            Rectangle().fill(Color.primary.opacity(0.1)).frame(height: 1)
                .padding(.leading, 0)
        }
    }
}

struct FilterField: View {
    @Binding var text: String
    var prompt = "Filter"

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// Shows a chosen private key file, with Choose… / clear.
struct KeyFileField: View {
    @Binding var path: String?

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "key.fill").foregroundStyle(path == nil ? Color.secondary : Color.green)
            Text(path.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "ssh-agent and ~/.ssh keys")
                .foregroundStyle(path == nil ? .tertiary : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer()
            if path != nil {
                Button { path = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            Button("Choose…") { if let chosen = Self.choose() { path = chosen } }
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
