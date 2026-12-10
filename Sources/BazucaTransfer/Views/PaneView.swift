import BazucaDesign
import SwiftUI

struct PaneView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz
    @Bindable var pane: PaneModel

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                PaneTopBar(pane: pane)
                // Second row in both cases so the panes' headers line up.
                if pane.isServers { ServersBar(pane: pane) } else { PathBar(pane: pane) }
            }
            .background(bz.bgWindow)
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
        .background(bz.bgContent)
        .overlay {
            if let attempt = pane.connecting {
                ConnectingOverlay(attempt: attempt) { app.cancelConnect(pane) }
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .animation(BZ.Motion.standard, value: pane.connecting?.id)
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
                BZEmptyState(symbol: "exclamationmark.triangle", title: "Couldn’t open folder", message: error) {
                    Button("Try Again") { pane.reload() }
                        .buttonStyle(BZButtonStyle(.primary))
                }
                .background(bz.bgContent)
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
    @Environment(\.bz) private var bz
    let pane: PaneModel

    var body: some View {
        let active = transfers
        ZStack(alignment: .leading) {
            Rectangle().fill(isActive ? bz.accent : bz.separator)
                .frame(height: isActive ? 2 : 1)
            if !active.isEmpty {
                let total = active.reduce(Int64(0)) { $0 + $1.totalBytes }
                let done = active.reduce(Int64(0)) { $0 + $1.doneBytes }
                ThinProgressLine(fraction: total > 0 ? Double(done) / Double(total) : nil)
            }
        }
        .frame(height: 2, alignment: .top)
        .animation(BZ.Motion.standard, value: active.isEmpty)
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
    @Environment(\.bz) private var bz

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(bz.fillTrack)
                if let fraction {
                    Capsule().fill(bz.accent)
                        .frame(width: max(BZ.Space.s1, geo.size.width * fraction))
                        .animation(.linear(duration: BZ.Motion.base), value: fraction)
                } else {
                    Capsule().fill(bz.accent)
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
    @Environment(\.bz) private var bz
    @Bindable var pane: PaneModel

    /// A 30 px control with 6 px above and below.
    static let height = BZ.Size.controlMd + BZ.Space.s3

    var body: some View {
        HStack(spacing: BZ.Space.s2) {
            LocationSwitcher(pane: pane)
            Spacer(minLength: 0)
            center
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, BZ.Space.s3)
        .frame(height: Self.height)
    }

    @ViewBuilder private var center: some View {
        if pane.isServers {
            BZSegmented(selection: $pane.browserTab, segments: [
                .init(.servers, title: "Servers", symbol: "globe"),
                .init(.quickConnect, title: "Quick Connect", symbol: "bolt.fill"),
            ])
        } else if let session = pane.remote {
            HStack(spacing: BZ.Space.s2) {
                ServerAvatar(server: session.config, size: BZ.Space.s5)
                Text(session.title)
                    .font(BZ.Font.headline)
                    .foregroundStyle(bz.text)
                    .lineLimit(1)
                Image(systemName: session.config.proto == .ftp ? "lock.open.fill" : "lock.fill")
                    .font(BZ.Font.caption)
                    .foregroundStyle(session.config.proto == .ftp ? bz.text3 : bz.success)
                    .help(session.config.proto == .ftp ? "Not encrypted (FTP)" : "Encrypted (\(session.config.proto.shortLabel))")
            }
            .padding(.leading, BZ.Space.s1 + BZ.Space.s05)
            .padding(.trailing, BZ.Space.s4)
            .frame(height: BZ.Size.controlMd)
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
    static let size = BZ.Size.controlMd
    let symbol: String
    let help: String
    var enabled = true
    let action: () -> Void
    @Environment(\.bz) private var bz

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: BZ.Size.iconSm))
                .frame(width: Self.size, height: Self.size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? bz.text : bz.textDisabled)
        .glassEffect(.regular.interactive(enabled), in: Circle())
        .disabled(!enabled)
        .help(help)
    }
}

/// Home · Downloads · Desktop · Documents shortcuts for the local pane.
private struct FavoritesBar: View {
    let pane: PaneModel
    @Environment(\.bz) private var bz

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
        HStack(spacing: BZ.Space.s05) {
            ForEach(favorites, id: \.2) { title, symbol, path in
                let isOn = pane.path == path
                Button { pane.navigate(to: path) } label: {
                    Group {
                        if showTitles { Label(title, systemImage: symbol) } else { Image(systemName: symbol) }
                    }
                    .font(isOn ? BZ.Font.callout.weight(.semibold) : BZ.Font.callout)
                    .lineLimit(1)
                    .padding(.horizontal, showTitles ? BZ.Space.s3 : BZ.Space.s2)
                    .frame(height: BZ.Size.controlSm + BZ.Space.s05)
                    .background(isOn ? bz.fillPressed : .clear, in: Capsule())
                    .foregroundStyle(isOn ? bz.text : bz.text2)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help(title)
            }
        }
        .padding(BZ.Space.s05)
        .glassEffect(.regular, in: Capsule())
        .fixedSize()
    }
}

/// Leading icon that switches what the pane shows (this Mac, servers, a server).
struct LocationSwitcher: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz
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
                .font(.system(size: BZ.Size.iconSm))
                .foregroundStyle(bz.text)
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
    @Environment(\.bz) private var bz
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
        HStack(spacing: BZ.Space.s2) {
            BackForwardPill(pane: pane)
            Button { pane.navigate(to: "/") } label: {
                Image(systemName: pane.remote != nil ? "server.rack" : "internaldrive.fill")
                    .font(BZ.Font.callout)
                    .foregroundStyle(bz.text2)
                    .frame(width: BZ.Size.hitMin, height: BZ.Size.hitMin)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Go to root")

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: BZ.Space.s05) {
                        let crumbs = crumbs
                        ForEach(Array(crumbs.enumerated()), id: \.element) { index, dir in
                            if index > 0 {
                                Image(systemName: "chevron.right")
                                    .font(BZ.Font.caption.weight(.semibold))
                                    .foregroundStyle(bz.text3)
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
            Spacer(minLength: BZ.Space.s1)
            ViewOptionsMenu(pane: pane)
        }
        .padding(.leading, BZ.Space.s3)
        .padding(.trailing, BZ.Space.s3)
        .padding(.bottom, BZ.Space.s1 + BZ.Space.s05)
        .frame(height: BZ.Size.tabbarHeight)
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
            HStack(spacing: BZ.Space.s1) {
                Text(title).font(BZ.Font.callout.weight(.semibold)).foregroundStyle(bz.text)
                Image(systemName: "chevron.down").font(BZ.Font.caption.weight(.semibold)).foregroundStyle(bz.text3)
            }
            .padding(.horizontal, BZ.Space.s1 + BZ.Space.s05)
            .frame(height: BZ.Size.controlSm)
            .contentShape(Rectangle())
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
    @Environment(\.bz) private var bz

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(BZ.Font.callout)
                .foregroundStyle(hovering ? bz.text : bz.text2)
                .lineLimit(1)
                .padding(.horizontal, BZ.Space.s1 + BZ.Space.s05)
                .frame(height: BZ.Size.controlSm)
                .background(hovering ? bz.fillHover : .clear, in: RoundedRectangle(cornerRadius: BZ.Radius.sm, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// The grid icon at the end of the path bar: view mode and options.
struct ViewOptionsMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz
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
                .font(.system(size: BZ.Size.iconSm))
                .foregroundStyle(bz.text)
                .frame(width: BZ.Size.controlMd + BZ.Space.s1, height: BZ.Size.controlSm + BZ.Space.s05)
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
    @Environment(\.bz) private var bz

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", help: "Back", enabled: !pane.back.isEmpty) { pane.goBack() }
            Rectangle().fill(bz.borderStrong).frame(width: 1, height: BZ.Space.s3)
            arrow("chevron.right", help: "Forward", enabled: !pane.forward.isEmpty) { pane.goForward() }
        }
        .glassEffect(.regular.interactive(), in: Capsule())
    }

    private func arrow(_ symbol: String, help: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(BZ.Font.callout.weight(.semibold))
                .frame(width: BZ.Size.controlMd, height: BZ.Size.controlSm + BZ.Space.s05)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? bz.text : bz.textDisabled)
        .disabled(!enabled)
        .help(help)
    }
}

struct PaneStatusBar: View {
    let pane: PaneModel
    @Environment(\.bz) private var bz

    var body: some View {
        HStack(spacing: BZ.Space.s2) {
            if pane.isLoading || pane.columns.contains(where: \.isLoading) {
                ProgressView().controlSize(.mini)
            }
            Text(pane.statusText).monospacedDigit()
            Spacer()
            if let session = pane.remote {
                Label(session.config.proto.shortLabel, systemImage: session.config.proto == .ftp ? "lock.open" : "lock.fill")
            }
        }
        .font(BZ.Font.caption)
        .foregroundStyle(bz.text2)
        .padding(.horizontal, BZ.Space.s3 + BZ.Space.s05)
        .frame(height: BZ.Size.statusbarHeight)
        .overlay(alignment: .top) { Rectangle().fill(bz.separator).frame(height: 1) }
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
