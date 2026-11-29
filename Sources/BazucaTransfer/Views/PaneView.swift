import SwiftUI

struct PaneView: View {
    @Environment(AppModel.self) private var app
    @Bindable var pane: PaneModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                PaneTopBar(pane: pane)
                // Second row in both cases so the panes' headers line up.
                if pane.isServers { ServersBar(pane: pane) } else { PathBar(pane: pane) }
            }
            .background(Theme.chrome)
            if pane.isServers {
                PaneEdge(pane: pane)
                Group {
                    switch pane.browserTab {
                    case .servers: ServersView(pane: pane)
                    case .quickConnect: QuickConnectView(pane: pane)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                PaneEdge(pane: pane)
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                PaneStatusBar(pane: pane)
            }
        }
        .background(Theme.background)
        .overlay {
            if let attempt = pane.connecting {
                ConnectingOverlay(attempt: attempt) { app.cancelConnect(pane) }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(.easeOut(duration: 0.2), value: pane.connecting?.id)
        .simultaneousGesture(TapGesture().onEnded { app.activeSide = pane.side })
        .onChange(of: pane.selection) { app.activeSide = pane.side }
    }

    @ViewBuilder private var content: some View {
        ZStack {
            switch pane.viewMode {
            case .list: FileListView(pane: pane)
            case .columns: ColumnBrowserView(pane: pane)
            case .icons: IconGridView(pane: pane)
            }
            if let error = pane.error {
                ContentUnavailableView {
                    Label("Couldn’t Open Folder", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error)
                } actions: {
                    Button("Try Again") { pane.reload() }
                        .buttonStyle(.glass)
                }
                .background(Theme.background)
            }
        }
        .fileDropTarget(pane: pane, directory: pane.path, app: app, banner: true)
    }
}

/// The line between a pane's header and its contents. It turns into the
/// accent colour on the active pane and into a progress bar while files
/// move to or from it.
private struct PaneEdge: View {
    @Environment(AppModel.self) private var app
    let pane: PaneModel

    var body: some View {
        let active = transfers
        ZStack(alignment: .leading) {
            Rectangle().fill(isActive ? Theme.accent.opacity(0.8) : Theme.hairline)
                .frame(height: isActive ? 2 : 1)
            if !active.isEmpty {
                let total = active.reduce(Int64(0)) { $0 + $1.totalBytes }
                let done = active.reduce(Int64(0)) { $0 + $1.doneBytes }
                ThinProgressLine(fraction: total > 0 ? Double(done) / Double(total) : nil)
            }
        }
        .frame(height: 2, alignment: .top)
        .animation(.easeOut(duration: 0.2), value: active.isEmpty)
    }

    /// Which pane menu commands act on; only meaningful with two panes.
    private var isActive: Bool { app.activeSide == pane.side && app.layout == .both }

    private var transfers: [TransferTask] {
        app.transfers.tasks.filter { task in
            guard task.isActive else { return false }
            if let session = pane.remote { return session.config.id == task.serverID }
            return pane.source is LocalSource
        }
    }
}

/// A 2-point progress bar; nil animates as indeterminate.
struct ThinProgressLine: View {
    let fraction: Double?
    @State private var sweep = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Theme.accent.opacity(0.2))
                if let fraction {
                    Capsule().fill(Theme.accent)
                        .frame(width: max(4, geo.size.width * fraction))
                        .animation(.linear(duration: 0.25), value: fraction)
                } else {
                    Capsule().fill(Theme.accent)
                        .frame(width: geo.size.width * 0.25)
                        .offset(x: sweep ? geo.size.width : -geo.size.width * 0.25)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: false)) { sweep = true }
                        }
                }
            }
            .clipped()
        }
        .frame(height: 2)
    }
}

// MARK: - Top bar (favourites / Servers · Quick Connect / connected server)

struct PaneTopBar: View {
    @Environment(AppModel.self) private var app
    @Bindable var pane: PaneModel

    var body: some View {
        HStack(spacing: 8) {
            LocationSwitcher(pane: pane)
            Spacer(minLength: 0)
            center
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
    }

    @ViewBuilder private var center: some View {
        if pane.isServers {
            Picker("", selection: $pane.browserTab) {
                Label("Servers", systemImage: "globe").tag(BrowserTab.servers)
                Label("Quick Connect", systemImage: "bolt.fill").tag(BrowserTab.quickConnect)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        } else if let session = pane.remote {
            HStack(spacing: 10) {
                ServerAvatar(server: session.config, size: 20)
                Text(session.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                Image(systemName: session.config.proto == .ftp ? "lock.open.fill" : "lock.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(session.config.proto == .ftp ? Color.secondary : Color.green)
                    .help(session.config.proto == .ftp ? "Not encrypted (FTP)" : "Encrypted (\(session.config.proto.shortLabel))")
            }
            .padding(.leading, 12)
            .padding(.trailing, 18)
            .frame(height: 34)
            .glassEffect(.regular, in: Capsule())
        } else {
            FavoritesBar(pane: pane)
        }
    }

    /// Always takes the same room so the centre stays centred.
    @ViewBuilder private var trailing: some View {
        if pane.isServers {
            GlassIconButton(symbol: "plus", help: "New Server") {
                app.editingServer = ServerConfig(nickname: "", host: "", username: "",
                                                 colorIndex: app.store.servers.count)
            }
        } else if pane.remote != nil {
            GlassIconButton(symbol: "eject.fill", help: "Disconnect") { app.disconnect(pane) }
        } else {
            Color.clear.frame(width: GlassIconButton.size, height: GlassIconButton.size)
        }
    }
}

/// A small round Liquid Glass button for pane headers.
struct GlassIconButton: View {
    static let size: CGFloat = 28
    let symbol: String
    let help: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .primary : .tertiary)
        .glassEffect(.regular.interactive(enabled), in: Circle())
        .disabled(!enabled)
        .help(help)
    }
}

/// Home · Downloads · Desktop · Documents shortcuts for the local pane.
private struct FavoritesBar: View {
    let pane: PaneModel

    private var favorites: [(String, String, String)] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [
            (NSUserName(), "house", home.path),
            ("Downloads", "arrow.down.circle", home.appendingPathComponent("Downloads").path),
            ("Desktop", "menubar.dock.rectangle", home.appendingPathComponent("Desktop").path),
            ("Documents", "doc", home.appendingPathComponent("Documents").path),
        ]
    }

    var body: some View {
        // Drops the titles when the pane gets narrow.
        ViewThatFits(in: .horizontal) {
            bar(showTitles: true)
            bar(showTitles: false)
        }
    }

    private func bar(showTitles: Bool) -> some View {
        HStack(spacing: 2) {
            ForEach(favorites, id: \.2) { title, symbol, path in
                let isOn = pane.path == path
                Button { pane.navigate(to: path) } label: {
                    Group {
                        if showTitles { Label(title, systemImage: symbol) } else { Image(systemName: symbol) }
                    }
                    .font(.system(size: 12, weight: isOn ? .semibold : .regular))
                    .lineLimit(1)
                    .padding(.horizontal, showTitles ? 10 : 8)
                    .frame(height: 24)
                    .background(isOn ? Color.primary.opacity(0.12) : .clear, in: Capsule())
                    .foregroundStyle(isOn ? .primary : .secondary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(title)
            }
        }
        .padding(2)
        .glassEffect(.regular, in: Capsule())
        .fixedSize()
    }
}

/// Leading icon that switches what the pane shows (this Mac, servers, a server).
struct LocationSwitcher: View {
    @Environment(AppModel.self) private var app
    let pane: PaneModel

    var body: some View {
        Menu {
            Button("This Mac", systemImage: "laptopcomputer") { app.showLocal(in: pane) }
            Button("Servers", systemImage: "globe") { showBrowser(.servers) }
            Button("Quick Connect", systemImage: "bolt.fill") { showBrowser(.quickConnect) }
            if !app.store.servers.isEmpty {
                Divider()
                ForEach(app.store.servers) { server in
                    Button(server.displayName) { app.connect(server, in: pane) }
                }
            }
        } label: {
            Image(systemName: pane.source is LocalSource ? "laptopcomputer" : "globe")
                .font(.system(size: 12.5, weight: .medium))
                .frame(width: GlassIconButton.size, height: GlassIconButton.size)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .glassEffect(.regular.interactive(), in: Circle())
        .help("Switch location")
    }

    private func showBrowser(_ tab: BrowserTab) {
        if pane.remote != nil { app.disconnect(pane) } else if !pane.isServers { pane.setSource(nil) }
        pane.browserTab = tab
    }
}

// MARK: - Path bar

struct PathBar: View {
    @Environment(AppModel.self) private var app
    @Bindable var pane: PaneModel

    /// Inside the home folder the crumbs start at home, like Transmit.
    private var crumbs: [String] {
        let chain = Path.chain(pane.path)
        if pane.source is LocalSource, let home = pane.source?.homePath, pane.path.hasPrefix(home) {
            return chain.filter { $0.count >= home.count }
        }
        return chain
    }

    var body: some View {
        HStack(spacing: 8) {
            BackForwardPill(pane: pane)
            Button { pane.navigate(to: "/") } label: {
                Image(systemName: pane.remote != nil ? "server.rack" : "internaldrive.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Go to root")

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 3) {
                        let crumbs = crumbs
                        ForEach(Array(crumbs.enumerated()), id: \.element) { index, dir in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            if index == crumbs.count - 1 {
                                currentFolderMenu(title: title(for: dir)).id(dir)
                            } else {
                                PathSegment(title: title(for: dir)) { pane.navigate(to: dir) }
                                    .fileDropTarget(pane: pane, directory: dir, app: app)
                                    .id(dir)
                            }
                        }
                    }
                }
                .onChange(of: pane.path) { proxy.scrollTo(pane.path, anchor: .trailing) }
            }
            Spacer(minLength: 4)
            ViewOptionsMenu(pane: pane)
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.bottom, 6)
        .frame(height: 34)
    }

    private func title(for dir: String) -> String {
        if dir == "/" { return pane.remote?.config.host ?? "/" }
        if pane.source is LocalSource, dir == pane.source?.homePath { return NSUserName() }
        return Path.name(dir)
    }

    private func currentFolderMenu(title: String) -> some View {
        Menu {
            ForEach(Path.chain(pane.path).dropLast().reversed(), id: \.self) { dir in
                Button(self.title(for: dir)) { pane.navigate(to: dir) }
            }
            Divider()
            Button("Go to Folder…") { app.goToFolder = PaneRequest(side: pane.side) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(pane.path, forType: .string)
            }
        } label: {
            HStack(spacing: 3) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(Theme.accent)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

private struct PathSegment: View {
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5))
                .lineLimit(1)
                .padding(.horizontal, 4).padding(.vertical, 2)
                .background(hovering ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The grid icon at the end of the path bar: view mode and options.
struct ViewOptionsMenu: View {
    @Environment(AppModel.self) private var app
    @Bindable var pane: PaneModel

    var body: some View {
        Menu {
            Picker("View", selection: $pane.viewMode) {
                ForEach(ViewMode.allCases, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                }
            }
            .pickerStyle(.inline)
            Divider()
            Toggle("Show Hidden Files", isOn: $pane.showHidden)
            Divider()
            Button("New Folder", systemImage: "folder.badge.plus") { app.createFolder(in: pane) }
            Button("Refresh", systemImage: "arrow.clockwise") { pane.reload() }
            if pane.source is LocalSource {
                Button("Show in Finder", systemImage: "folder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: pane.path)
                }
            }
            if let session = pane.remote {
                Button("Copy URL", systemImage: "link") {
                    let scheme = session.config.proto == .ftps ? "ftps" : "ftp"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString("\(scheme)://\(session.config.host)\(pane.path)", forType: .string)
                }
            }
        } label: {
            Image(systemName: pane.viewMode.symbol)
                .font(.system(size: 11.5, weight: .medium))
                .frame(width: 34, height: 24)
                .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .glassEffect(.regular.interactive(), in: Capsule())
        .help("View options")
    }
}

/// Back and forward in one glass capsule, like Finder.
private struct BackForwardPill: View {
    let pane: PaneModel

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", help: "Back", enabled: !pane.back.isEmpty) { pane.goBack() }
            Rectangle().fill(Color.primary.opacity(0.15)).frame(width: 1, height: 12)
            arrow("chevron.right", help: "Forward", enabled: !pane.forward.isEmpty) { pane.goForward() }
        }
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private func arrow(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 28, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? .primary : .quaternary)
        .disabled(!enabled)
        .help(help)
    }
}

struct PaneStatusBar: View {
    let pane: PaneModel

    var body: some View {
        HStack(spacing: 6) {
            if pane.isLoading || pane.columns.contains(where: \.isLoading) {
                ProgressView().controlSize(.mini)
            }
            Text(pane.statusText)
            Spacer()
            if let session = pane.remote {
                Label(session.config.proto.shortLabel, systemImage: session.config.proto == .ftp ? "lock.open" : "lock.fill")
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 24)
        .overlay(alignment: .top) { Rectangle().fill(Theme.hairline).frame(height: 1) }
    }
}

// MARK: - Shared context menu

struct FileContextMenu: View {
    @Environment(AppModel.self) private var app
    let items: [FileItem]
    let pane: PaneModel

    var body: some View {
        if let first = items.first {
            Button(first.isDirectory ? "Open" : "Open with Default App") { app.open(first, in: pane) }
            if app.canSendBetweenPanes {
                Button(pane.remote != nil ? "Download" : "Upload",
                       systemImage: pane.remote != nil ? "arrow.down.circle" : "arrow.up.circle") {
                    app.sendToOtherPane(items, from: pane)
                }
            }
            Divider()
            Button("Get Info") {
                app.activeSide = pane.side
                app.showInspector = true
            }
            if items.count == 1 {
                Button("Rename") {
                    app.activeSide = pane.side
                    pane.renamingPath = first.path
                }
            }
            if pane.source is LocalSource {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(items.map { URL(fileURLWithPath: $0.path) })
                }
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(items.map(\.path).joined(separator: "\n"), forType: .string)
            }
            Divider()
            Button(pane.remote != nil ? "Delete" : "Move to Trash", role: .destructive) {
                app.delete(items, in: pane)
            }
        } else {
            Button("New Folder") { app.createFolder(in: pane) }
            Button("Refresh") { pane.reload() }
        }
    }
}
