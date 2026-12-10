import BazucaDesign
import SwiftUI

/// Sheet width from Pólvora's 480–560 range.
let sheetWidth: CGFloat = 520

struct ServerEditor: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.bz) private var bz
    @State var server: ServerConfig
    @State private var password = ""
    /// Icon file when the sheet opened; swapped icons are only deleted on Save.
    @State private var originalIcon: String?

    private var isNew: Bool { !app.store.servers.contains { $0.id == server.id } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: BZ.Space.s3) {
                AvatarPicker(server: $server)
                VStack(alignment: .leading, spacing: BZ.Space.s05) {
                    Text(isNew ? "New Server" : server.displayName)
                        .font(BZ.Font.title2)
                        .foregroundStyle(bz.text)
                    Text(server.host.isEmpty ? "Choose a protocol and enter the details." : server.host)
                        .font(server.host.isEmpty ? BZ.Font.callout : BZ.Font.mono)
                        .foregroundStyle(bz.text2)
                }
                Spacer()
                HStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
                    ForEach(0..<ServerPalette.labels.count, id: \.self) { index in
                        let isOn = index == server.colorIndex % ServerPalette.labels.count
                        Button { server.colorIndex = index } label: {
                            Circle()
                                .fill(ServerPalette.color(index))
                                .frame(width: BZ.Size.iconSm, height: BZ.Size.iconSm)
                                .overlay { Circle().strokeBorder(bz.border, lineWidth: 1) }
                                .padding(BZ.Space.s05)
                                .overlay { if isOn { Circle().strokeBorder(bz.text, lineWidth: 1.5) } }
                                .frame(width: BZ.Size.hitMin - BZ.Space.s05, height: BZ.Size.hitMin)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .help(ServerPalette.labels[index].rawValue.capitalized)
                    }
                }
            }
            .padding(.horizontal, BZ.Space.s5)
            .padding(.top, BZ.Space.s5)
            .padding(.bottom, BZ.Space.s4)

            VStack(spacing: BZ.Space.s4) {
                HStack(spacing: BZ.Space.s2) {
                    ForEach(ServerProtocol.allCases) { proto in
                        ProtocolTile(proto: proto, isSelected: server.proto == proto) {
                            if server.port == server.proto.defaultPort { server.port = proto.defaultPort }
                            server.proto = proto
                        }
                    }
                }

                BZFormGroup {
                    BZFormRow("Name") {
                        TextField("", text: $server.nickname, prompt: Text("My Website")).bzField()
                    }
                    BZFormRow("Address") {
                        TextField("", text: $server.host, prompt: Text("ftp.example.com")).bzField(mono: true)
                        TextField("", value: $server.port, format: .number.grouping(.never))
                            .bzField(mono: true)
                            .frame(width: BZ.Space.s16)
                            .help("Port")
                    }
                    BZFormRow("User Name") {
                        TextField("", text: $server.username).bzField()
                    }
                    BZFormRow("Password") {
                        SecureField("", text: $password,
                                    prompt: Text(isNew ? (server.proto == .sftp ? "Optional with SSH keys" : "") : "Unchanged"))
                            .bzField()
                            .help(server.proto == .sftp ? "Password, or the passphrase of the private key" : "")
                    }
                    if server.proto == .sftp {
                        BZFormRow("Key") { KeyFileField(path: $server.privateKeyPath) }
                    }
                    BZFormRow("Remote Path") {
                        TextField("", text: $server.initialPath,
                                  prompt: Text(server.proto == .sftp ? "Home folder" : "/"))
                            .bzField(mono: true)
                    }
                    if server.proto == .ftpes || server.proto == .ftps {
                        BZFormRow("Certificate") {
                            Toggle("Verify", isOn: $server.verifyCertificate)
                                .toggleStyle(.switch)
                                .controlSize(.small)
                            Spacer()
                        }
                    }
                }
            }
            .padding(.horizontal, BZ.Space.s5)
            .padding(.bottom, BZ.Space.s5)

            SheetFooter {
                if !isNew {
                    Button("Delete", role: .destructive) {
                        app.store.remove(server)
                        dismiss()
                    }
                    .buttonStyle(BZButtonStyle(.danger))
                }
                Spacer()
                Button("Cancel") {
                    if server.iconFile != originalIcon { ServerIcons.remove(server.iconFile) }
                    dismiss()
                }
                .buttonStyle(BZButtonStyle(.secondary))
                .keyboardShortcut(.cancelAction)
                Button("Save & Connect") { save(connect: true) }
                    .buttonStyle(BZButtonStyle(.secondary))
                    .disabled(!valid)
                Button("Save") { save(connect: false) }
                    .buttonStyle(BZButtonStyle(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!valid)
            }
        }
        .frame(width: sheetWidth)
        .background(bz.surface1)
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

/// `.bz-sheet-footer`: buttons on the window background, under a hairline.
struct SheetFooter<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.bz) private var bz

    var body: some View {
        HStack(spacing: BZ.Space.s2) { content }
            .padding(.horizontal, BZ.Space.s5)
            .padding(.vertical, BZ.Space.s3 + BZ.Space.s05)
            .frame(maxWidth: .infinity)
            .background(bz.bgWindow)
            .overlay(alignment: .top) { Rectangle().fill(bz.separator).frame(height: 1) }
    }
}

private struct ProtocolTile: View {
    let proto: ServerProtocol
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.bz) private var bz

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous)
        Button(action: action) {
            VStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
                ProtocolIcon(proto: proto, size: BZ.Space.s8)
                Text(proto.label)
                    .font(BZ.Font.caption)
                    .foregroundStyle(isSelected ? bz.text : bz.text2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, minHeight: 82)
            .padding(.vertical, BZ.Space.s1)
            .background(isSelected ? bz.selection : hovering ? bz.fillPressed : bz.fillHover, in: shape)
            .overlay { shape.strokeBorder(isSelected ? bz.accent : .clear, lineWidth: 1.5) }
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
    @Environment(\.bz) private var bz

    var body: some View {
        Menu {
            Button("Choose Image…") { choose() }
            if server.iconFile != nil {
                Button("Use Initials") { server.iconFile = nil }
            }
        } label: {
            ServerAvatar(server: server, size: BZ.Size.avatarLarge)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "photo.badge.plus")
                        .font(BZ.Font.caption)
                        .foregroundStyle(bz.text)
                        .padding(BZ.Space.s1)
                        .glassEffect(.regular, in: Circle())
                        .opacity(hovering || server.iconFile == nil ? 1 : 0)
                        .offset(x: BZ.Space.s1, y: BZ.Space.s1)
                }
                .overlay {
                    if targeted {
                        RoundedRectangle(cornerRadius: tileRadius(BZ.Size.avatarLarge), style: .continuous)
                            .strokeBorder(bz.accent, lineWidth: 3)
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
    @Environment(\.bz) private var bz
    let request: PasswordRequest
    @State private var password = ""
    @State private var username = ""

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: BZ.Space.s4) {
                ServerAvatar(server: request.server, size: BZ.Size.avatarLarge)
                VStack(spacing: BZ.Space.s1) {
                    Text("Log in to \(request.server.displayName)").font(BZ.Font.title2).foregroundStyle(bz.text)
                    Text(request.server.host).font(BZ.Font.mono).foregroundStyle(bz.text2)
                }
                if let hint = request.hint {
                    Label(hint, systemImage: "exclamationmark.triangle.fill")
                        .font(BZ.Font.callout)
                        .foregroundStyle(bz.warning)
                        .multilineTextAlignment(.center)
                }
                VStack(alignment: .leading, spacing: BZ.Space.s2) {
                    TextField("", text: $username, prompt: Text("User Name")).bzField()
                    SecureField("", text: $password, prompt: Text("Password"))
                        .bzField()
                        .onSubmit(connect)
                    Text("The password is saved in your Keychain.")
                        .font(BZ.Font.caption)
                        .foregroundStyle(bz.text3)
                }
                .frame(width: 300)
            }
            .padding(BZ.Space.s6)
            SheetFooter {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(BZButtonStyle(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button("Connect", action: connect)
                    .buttonStyle(BZButtonStyle(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty)
            }
        }
        .frame(width: 480)
        .background(bz.surface1)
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
    @Environment(\.bz) private var bz
    let title: String
    let action: String
    @State var name: String
    let onCommit: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: BZ.Space.s3) {
                Text(title).font(BZ.Font.title2).foregroundStyle(bz.text)
                TextField("", text: $name, prompt: Text("Name"))
                    .bzField(mono: true)
                    .onSubmit(commit)
            }
            .padding(BZ.Space.s5)
            SheetFooter {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(BZButtonStyle(.secondary))
                    .keyboardShortcut(.cancelAction)
                Button(action, action: commit)
                    .buttonStyle(BZButtonStyle(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .frame(width: 480)
        .background(bz.surface1)
    }

    private func commit() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        dismiss()
        onCommit(trimmed)
    }
}
