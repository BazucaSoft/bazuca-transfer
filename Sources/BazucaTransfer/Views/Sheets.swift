import SwiftUI

struct ServerEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var server: ServerConfig
    @State private var password = ""
    /// Icon file when the sheet opened; swapped icons are only deleted on Save.
    @State private var originalIcon: String?

    private var isNew: Bool { !app.store.servers.contains { $0.id == server.id } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                AvatarPicker(server: $server)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isNew ? "New Server" : server.displayName).font(.system(size: 16, weight: .bold))
                    Text(server.host.isEmpty ? "Choose a protocol and enter the details." : server.host)
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 5) {
                    ForEach(0..<ServerPalette.gradients.count, id: \.self) { index in
                        Circle()
                            .fill(ServerPalette.gradient(index))
                            .frame(width: 15, height: 15)
                            .overlay {
                                if index == server.colorIndex % ServerPalette.gradients.count {
                                    Circle().strokeBorder(.white, lineWidth: 2).padding(-1)
                                }
                            }
                            .onTapGesture { server.colorIndex = index }
                    }
                }
            }
            .padding(20)

            // Protocol tiles
            HStack(spacing: 10) {
                ForEach(ServerProtocol.allCases) { proto in
                    ProtocolTile(proto: proto, isSelected: server.proto == proto) {
                        if server.port == server.proto.defaultPort { server.port = proto.defaultPort }
                        server.proto = proto
                    }
                }
            }
            .padding(.horizontal, 20)

            Form {
                TextField("Name", text: $server.nickname, prompt: Text("My Website"))
                HStack {
                    TextField("Address", text: $server.host, prompt: Text("ftp.example.com"))
                    TextField("Port", value: $server.port, format: .number.grouping(.never))
                        .frame(width: 64)
                        .labelsHidden()
                }
                TextField("User Name", text: $server.username)
                SecureField(server.proto == .sftp ? "Password / Passphrase" : "Password", text: $password,
                            prompt: Text(isNew ? (server.proto == .sftp ? "Optional with SSH keys" : "") : "Unchanged"))
                if server.proto == .sftp {
                    LabeledContent("Key") { KeyFileField(path: $server.privateKeyPath) }
                }
                TextField("Remote Path", text: $server.initialPath,
                          prompt: Text(server.proto == .sftp ? "Home folder" : "/"))
                if server.proto == .ftpes || server.proto == .ftps {
                    Toggle("Verify certificate", isOn: $server.verifyCertificate)
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)

            HStack {
                if !isNew {
                    Button("Delete", role: .destructive) {
                        app.store.remove(server)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") {
                    if server.iconFile != originalIcon { ServerIcons.remove(server.iconFile) }
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button("Save & Connect") { save(connect: true) }
                    .buttonStyle(.glass)
                    .disabled(!valid)
                Button("Save") { save(connect: false) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!valid)
            }
            .padding(20)
        }
        .frame(width: 520)
        .onAppear { originalIcon = server.iconFile }
    }

    private var valid: Bool { !server.host.trimmingCharacters(in: .whitespaces).isEmpty }

    private func save(connect: Bool) {
        server.host = server.host.trimmingCharacters(in: .whitespaces)
        server.initialPath = ServerConfig.normalizedStartPath(server.initialPath, proto: server.proto)
        if server.nickname.isEmpty { server.nickname = server.host }
        if server.username.isEmpty { server.username = "anonymous" }
        if originalIcon != server.iconFile { ServerIcons.remove(originalIcon) }
        app.store.upsert(server)
        if !password.isEmpty { Keychain.save(password, for: server) }
        dismiss()
        if connect {
            let target = app.right.isServers ? app.right : app.activePane
            app.connect(server, in: target)
        }
    }
}

private struct ProtocolTile: View {
    let proto: ServerProtocol
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ProtocolIcon(proto: proto, size: 32)
                Text(proto.label)
                    .font(.system(size: 10.5, weight: .medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 82)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? Theme.accent.opacity(0.22) : hovering ? Color.primary.opacity(0.06) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent : .clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The server's icon in the editor: click to choose an image, or drop one on it.
private struct AvatarPicker: View {
    @Binding var server: ServerConfig
    @State private var targeted = false
    @State private var hovering = false

    var body: some View {
        Menu {
            Button("Choose Image…") { choose() }
            if server.iconFile != nil {
                Button("Use Initials") { server.iconFile = nil }
            }
        } label: {
            ServerAvatar(server: server, size: 52)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(4)
                        .glassEffect(.regular, in: Circle())
                        .opacity(hovering || server.iconFile == nil ? 1 : 0)
                        .offset(x: 5, y: 5)
                }
                .overlay {
                    if targeted {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.accent, lineWidth: 3)
                    }
                }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .help("Click to choose an image, or drop one here")
        .onDrop(of: [.image, .fileURL], isTargeted: $targeted) { providers in
            guard let provider = providers.first else { return false }
            if provider.canLoadObject(ofClass: NSImage.self) {
                _ = provider.loadObject(ofClass: NSImage.self) { image, _ in
                    guard let image = image as? NSImage else { return }
                    Task { @MainActor in use(image) }
                }
                return true
            }
            return false
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.message = "Choose an image for “\(server.displayName)”"
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url, let image = NSImage(contentsOf: url) else { return }
        use(image)
    }

    private func use(_ image: NSImage) {
        guard let file = ServerIcons.store(image) else { return }
        server.iconFile = file
    }
}

struct PasswordSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let request: PasswordRequest
    @State private var password = ""
    @State private var username = ""

    var body: some View {
        VStack(spacing: 16) {
            ServerAvatar(server: request.server, size: 54)
            VStack(spacing: 4) {
                Text("Log in to \(request.server.displayName)").font(.headline)
                Text(request.server.host).font(.callout).foregroundStyle(.secondary)
            }
            if let hint = request.hint {
                Label(hint, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 8) {
                TextField("User Name", text: $username)
                SecureField("Password", text: $password)
                    .onSubmit(connect)
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 280)
            Text("The password is saved in your Keychain.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect", action: connect)
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onAppear { username = request.server.username }
    }

    private func connect() {
        guard !password.isEmpty else { return }
        var server = request.server
        let user = username.trimmingCharacters(in: .whitespaces)
        if !user.isEmpty && user != server.username {
            server.username = user
            app.store.upsert(server)
        }
        dismiss()
        app.connect(server, in: app.pane(request.side), password: password)
    }
}

struct NameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let action: String
    @State var name: String
    let onCommit: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline)
            TextField("Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .frame(width: 320)
                .onSubmit(commit)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action, action: commit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        dismiss()
        onCommit(trimmed)
    }
}
