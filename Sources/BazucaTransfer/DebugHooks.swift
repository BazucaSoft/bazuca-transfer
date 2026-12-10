#if DEBUG
import AppKit
import BazucaUpdate

/// Development helpers driven by environment variables (debug builds only):
///   BT_DEBUG_SERVER=host:port:user:password  connect the right pane (not saved)
///   BT_DEBUG_PATH=/some/dir                   navigate the right pane there
///   BT_DEBUG_SELECT=name                      select an item in the last column / list
///   BT_DEBUG_VIEW=list|columns                view mode for both panes
///   BT_DEBUG_EXPAND=name / BT_DEBUG_INSPECTOR=1 / BT_DEBUG_QUICK=1 / BT_DEBUG_ACTIVE=left|right
///   BT_DEBUG_RIGHT_LOCAL=1                    show this Mac in the right pane
///   BT_DEBUG_CONNECTING=1 / BT_DEBUG_RENAME=1 / BT_DEBUG_HUD=1   show those states
///   BT_DEBUG_CLICK=x,y                        click there (points from the window's top left) first
///   BT_DEBUG_KEYS=RET,name,ESC                type into the key window (after the other hooks);
///                                             NEWFOLDER / DELETE act on the active pane
///   BT_DEBUG_SETTINGS=1 / BT_DEBUG_ABOUT=1     open that window (the snapshot shows it)
///   BT_DEBUG_APPEARANCE=auto|light|dark       switch the appearance once the windows are up
///   BT_DEBUG_UPDATE=1|check                   check for updates and install, or only show the card
///                                             (with BZ_UPDATE_FEED=file://…json)
///   BT_DEMO_HOME=/dir / BT_DEMO_USER=name / BT_DEMO_SERVERS=/servers.json   demo data for screenshots
///   BT_SNAPSHOT=/path.png                     write a PNG of the window, then quit
@MainActor
enum DebugHooks {
    static func run(_ app: AppModel) async {
        let env = ProcessInfo.processInfo.environment
        if let mode = env["BT_DEBUG_UPDATE"] {
            await Updater.shared.check(userInitiated: true)
            if mode != "check", case let .available(release) = Updater.shared.state {
                await app.installUpdate(release)
                return
            }
        }
        if let view = env["BT_DEBUG_VIEW"].flatMap(ViewMode.init(rawValue:)) {
            app.left.viewMode = view; app.right.viewMode = view
        }
        if let layout = env["BT_DEBUG_LAYOUT"].flatMap(PaneLayout.init(rawValue:)) { app.layout = layout }
        if let servers = env["BT_DEBUG_SERVERS"].flatMap(AppSettings.ServersLayout.init(rawValue:)) {
            AppSettings.shared.serversLayout = servers
        }
        if let spec = env["BT_DEBUG_SERVER"] {
            // [sftp:]host:port:user:password
            var p = spec.split(separator: ":").map(String.init)
            let sftp = p.first == "sftp"
            if sftp { p.removeFirst() }
            var server = ServerConfig(nickname: "Test Server", proto: sftp ? .sftp : .ftp, host: p[0],
                                      port: Int(p[1]) ?? 21, username: p[2], colorIndex: 3)
            if sftp { server.initialPath = "" }
            let session = RemoteSession(config: server, password: p[3])
            do {
                try await session.connect()
            } catch let SSHError.unknownHost(info) {
                KnownHosts.trust(info)
                try? await session.connect()
            } catch {}
            app.right.setSource(session, path: env["BT_DEBUG_PATH"])
            if env["BT_DEBUG_QUICK"] != nil { app.right.setSource(nil); app.right.browserTab = .quickConnect }
        }
        if env["BT_DEBUG_RIGHT_LOCAL"] != nil { app.right.setSource(app.local, path: env["BT_DEBUG_PATH"]) }
        app.showInspector = env["BT_DEBUG_INSPECTOR"] != nil
        if let size = env["BT_DEBUG_SIZE"]?.split(separator: ",").compactMap({ Double($0) }), size.count == 2 {
            NSApp.windows.first(where: { $0.isVisible })?.setContentSize(NSSize(width: size[0], height: size[1]))
        }
        if let side = env["BT_DEBUG_ACTIVE"] { app.activeSide = side == "left" ? .left : .right }
        try? await Task.sleep(for: .seconds(1.5))
        if let name = env["BT_DEBUG_EXPAND"], let item = app.right.items.first(where: { $0.name == name }) {
            app.right.toggleExpanded(item)
            try? await Task.sleep(for: .seconds(0.8))
        }
        // BT_DEBUG_SELECT=a/b/c clicks a, then b in the next column, then c.
        for name in (env["BT_DEBUG_SELECT"] ?? "").split(separator: "/").map(String.init) {
            let pane = app.right
            if pane.viewMode == .columns, let column = pane.columns.last,
               let item = column.items.first(where: { $0.name == name }) {
                pane.click(item, in: column, command: false, shift: false)
            } else if let item = pane.items.first(where: { $0.name == name }) {
                pane.selection = [item.path]
            }
            try? await Task.sleep(for: .seconds(0.8))
        }
        if env["BT_DEBUG_FOCUS_TABLE"] != nil, let window = NSApp.windows.first(where: { $0.isVisible }),
           let table = Self.tables(in: window.contentView).max(by: { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }) {
            window.makeFirstResponder(table)
        }
        if env["BT_DEBUG_RENAME"] != nil, let item = app.right.selectedItems.first {
            app.right.renamingPath = item.path
        }
        if env["BT_DEBUG_CONNECTING"] != nil, let server = app.store.servers.first {
            let attempt = ConnectAttempt(server: server)
            attempt.phase = .connecting
            app.left.connecting = attempt
        }
        if env["BT_DEBUG_HUD"] != nil {
            let operation = FileOperation(verb: "Deleting", symbol: "trash", names: ["a", "b", "c", "d"], doneText: "")
            operation.completed = 1
            app.debugShow(operation)
            app.showToast(Toast(symbol: "checkmark.circle.fill", text: "Uploaded 3 items"))
        }
        if let spec = env["BT_DEBUG_CLICK"], let window = NSApp.windows.first(where: { $0.isVisible }) {
            let xy = spec.split(separator: ",").compactMap { Double($0) }
            let point = NSPoint(x: xy[0], y: window.frame.height - xy[1])
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                if let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: 1, pressure: 1) {
                    window.sendEvent(event)
                }
            }
            try? await Task.sleep(for: .seconds(0.5))
        }
        for token in (env["BT_DEBUG_KEYS"] ?? "").split(separator: ",").map(String.init) {
            try? await Task.sleep(for: .seconds(0.6))
            switch token {
            case "NEWFOLDER": app.createFolder(in: app.activePane)
            case "DELETE": app.delete(app.activePane.selectedItems, in: app.activePane)
            default: type(token)
            }
        }
        let main = NSApp.windows.first(where: { $0.isVisible })
        if env["BT_DEBUG_SETTINGS"] != nil {
            if let menu = NSApp.mainMenu?.items.first?.submenu,
               let index = menu.items.firstIndex(where: { $0.keyEquivalent == "," }) {
                menu.performActionForItem(at: index)
            }
        }
        if env["BT_DEBUG_ABOUT"] != nil { NSApp.mainMenu?.items.first?.submenu?.performActionForItem(at: 0) }
        try? await Task.sleep(for: .seconds(1.2))
        if let appearance = env["BT_DEBUG_APPEARANCE"].flatMap(Appearance.init(rawValue:)) {
            AppSettings.shared.appearance = appearance
            try? await Task.sleep(for: .seconds(0.5))
        }
        let other = env["BT_DEBUG_SETTINGS"] != nil || env["BT_DEBUG_ABOUT"] != nil
        let target = other ? NSApp.windows.first(where: { $0.isVisible && $0 !== main }) : main
        guard let out = env["BT_SNAPSHOT"], let view = target?.contentView?.superview else { return }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
        NSApp.terminate(nil)
    }

    /// Sends real key events through the key window's responder chain.
    private static func type(_ token: String) {
        guard let window = NSApp.keyWindow ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
        let keys: [(String, UInt16, NSEvent.ModifierFlags)] = switch token {
        case "RET": [("\r", 36, [])]
        case "ESC": [("\u{1b}", 53, [])]
        case "CMD-DOWN": [(String(UnicodeScalar(NSDownArrowFunctionKey)!), 125, [.command, .function, .numericPad])]
        default: token.map { (String($0), 0, []) }
        }
        for (chars, code, flags) in keys {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: 0,
                                                windowNumber: window.windowNumber, context: nil, characters: chars,
                                                charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code) {
                    window.sendEvent(event)
                }
            }
        }
    }

    private static func tables(in view: NSView?) -> [NSTableView] {
        guard let view else { return [] }
        return (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap { tables(in: $0) }
    }
}
#endif
