import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class AppModel {
    let store = ServerStore.shared
    let transfers = TransferManager.shared
    let local = LocalSource()
    let left = PaneModel(side: .left)
    let right = PaneModel(side: .right)

    var activeSide: PaneSide = .left
    /// Which panes are visible; one pane can take the whole window.
    var layout: PaneLayout = PaneLayout(rawValue: UserDefaults.standard.string(forKey: "paneLayout") ?? "") ?? .both {
        didSet {
            UserDefaults.standard.set(layout.rawValue, forKey: "paneLayout")
            if layout == .left { activeSide = .left }
            if layout == .right { activeSide = .right }
        }
    }
    var showActivity = false
    var showInspector = UserDefaults.standard.bool(forKey: "showInspector") {
        didSet { UserDefaults.standard.set(showInspector, forKey: "showInspector") }
    }
    /// Questions and messages shown in the middle of the window, one at a time.
    private(set) var dialogs: [AppDialog] = []
    var passwordRequest: PasswordRequest?
    var editingServer: ServerConfig?
    var goToFolder: PaneRequest?
    /// Deletes, moves, … that are still running (shown in the activity HUD).
    private(set) var operations: [FileOperation] = []
    /// Brief confirmation shown in the HUD when something finishes.
    private(set) var toast: Toast?
    /// Transfers that finished since the queue was last idle.
    @ObservationIgnored private var finishedBatch: [TransferTask] = []

    init() {
        let defaults = UserDefaults.standard
        let home = FileManager.default.homeDirectoryForCurrentUser
        let start: String? = switch defaults.string(forKey: "leftPaneStart") ?? "last" {
        case "home": home.path
        case "desktop": home.appendingPathComponent("Desktop").path
        case "downloads": home.appendingPathComponent("Downloads").path
        default: defaults.string(forKey: "lastLocalPath").flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil }
        }
        left.setSource(local, path: start)
        switch defaults.string(forKey: "rightPaneStart") ?? "servers" {
        case "local": right.setSource(local)
        case "quickConnect": right.setSource(nil); right.browserTab = .quickConnect
        default: right.setSource(nil)
        }
        transfers.addListener(self) { [weak self] task in self?.transferFinished(task) }
    }

    /// Shown in the window title / tab, like Transmit.
    var windowTitle: String {
        let pane = activePane
        if let attempt = pane.connecting { return "Connecting to \(attempt.server.displayName)…" }
        if let session = pane.remote { return session.title }
        if pane.isServers { return pane.browserTab == .servers ? "Servers" : "Quick Connect" }
        return pane.path == "/" ? local.title : Path.name(pane.path)
    }

    func pane(_ side: PaneSide) -> PaneModel { side == .left ? left : right }
    var activePane: PaneModel { pane(activeSide) }
    func other(_ pane: PaneModel) -> PaneModel { pane.side == .left ? right : left }

    // MARK: Connections

    func connect(_ server: ServerConfig, in pane: PaneModel, password: String? = nil) {
        activeSide = pane.side
        let attempt = ConnectAttempt(server: server)
        pane.connecting = attempt
        // False once the attempt was cancelled or replaced by another one.
        func isCurrent() -> Bool { pane.connecting === attempt }
        Task {
            var server = server
            var pw = password
            if pw == nil {
                let found = await Task.detached { Keychain.credentials(for: server) }.value
                if let found, found.username != server.username {
                    server.username = found.username
                    store.upsert(server)
                }
                pw = found?.password
            }
            guard isCurrent() else { return }
            // SFTP can log in with SSH keys, so a missing password isn't fatal.
            if pw == nil && server.proto == .sftp { pw = "" }
            guard let pw else {
                pane.connecting = nil
                passwordRequest = PasswordRequest(server: server, side: pane.side)
                return
            }
            attempt.phase = .connecting
            let session = RemoteSession(config: server, password: pw)
            do {
                try await session.connect()
                guard isCurrent() else { return }
                if let password, !password.isEmpty { Keychain.save(password, for: server) }
                store.markUsed(server.id)
                pane.connecting = nil
                pane.setSource(session)
            } catch let SSHError.unknownHost(info) {
                guard isCurrent() else { return }
                pane.connecting = nil
                if await confirmHostKey(info, server: server) {
                    KnownHosts.trust(info)
                    connect(server, in: pane, password: pw)
                }
            } catch where Connections.isAuthenticationFailure(error) {
                guard isCurrent() else { return }
                pane.connecting = nil
                let hint = pw.isEmpty ? nil : "The server rejected the login. Check the user name and password."
                passwordRequest = PasswordRequest(server: server, side: pane.side, hint: hint)
            } catch {
                guard isCurrent() else { return }
                pane.connecting = nil
                let log = ConnectionLog.directory.appendingPathComponent("\(server.host).log").path
                showMessage("Couldn’t connect to \(server.displayName)",
                            error.localizedDescription + "\n\nLog: " + (log as NSString).abbreviatingWithTildeInPath)
            }
        }
    }

    /// Stops waiting for a connection; a late result is ignored.
    func cancelConnect(_ pane: PaneModel) {
        pane.connecting = nil
    }

    /// First connection to an SSH server: show its fingerprint, like `ssh` does.
    private func confirmHostKey(_ info: HostKeyInfo, server: ServerConfig) async -> Bool {
        await ask(AppDialog(symbol: "key.fill", title: "Trust “\(server.host)”?",
                            message: "This is the first time you connect to this server. Make sure its key fingerprint matches the one your host gave you:",
                            detail: info.fingerprint, confirmTitle: "Trust and Connect"))
    }

    /// Quick Connect: connect without saving, or save to Servers first.
    func quickConnect(_ server: ServerConfig, password: String, save: Bool, in pane: PaneModel) {
        if save {
            store.upsert(server)
            if !password.isEmpty { Keychain.save(password, for: server) }
        }
        connect(server, in: pane, password: password.isEmpty ? nil : password)
    }

    func disconnect(_ pane: PaneModel) {
        if let session = pane.remote { transfers.forget(serverID: session.config.id) }
        pane.setSource(nil)
    }

    func showLocal(in pane: PaneModel) {
        pane.setSource(local)
    }

    // MARK: Transfers

    func upload(_ urls: [URL], to pane: PaneModel, directory: String? = nil) {
        guard let session = pane.remote else { return }
        let dir = directory ?? pane.path
        for url in urls {
            let task = TransferTask(name: url.lastPathComponent, direction: .upload,
                                    server: session.config, destination: dir,
                                    job: TransferJobs.upload(url, toDirectory: dir))
            transfers.enqueue(task, session: session)
        }
    }

    func download(_ items: [FileItem], from session: RemoteSession, to localDir: URL,
                  onSuccess: (@MainActor () -> Void)? = nil) {
        for item in items {
            let task = TransferTask(name: item.name, direction: .download,
                                    server: session.config, destination: localDir.path,
                                    job: TransferJobs.download(item, toDirectory: localDir))
            task.onSuccess = onSuccess
            transfers.enqueue(task, session: session)
        }
    }

    /// "Send to other pane" from a context menu.
    func sendToOtherPane(_ items: [FileItem], from pane: PaneModel) {
        let target = other(pane)
        if let session = pane.remote, target.source is LocalSource {
            download(items, from: session, to: URL(fileURLWithPath: target.path, isDirectory: true))
        } else if pane.source is LocalSource, target.remote != nil {
            upload(items.map { URL(fileURLWithPath: $0.path) }, to: target)
        }
    }

    var canSendBetweenPanes: Bool {
        (left.remote != nil && right.source is LocalSource) || (right.remote != nil && left.source is LocalSource)
    }

    func openRemote(_ item: FileItem, session: RemoteSession) {
        let dir = Self.cacheDirectory(for: session, path: Path.parent(item.path))
        download([item], from: session, to: dir) {
            NSWorkspace.shared.open(dir.appendingPathComponent(item.name))
        }
    }

    static func cacheDirectory(for session: RemoteSession, path: String) -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Bazuca Transfer/\(session.config.host)", isDirectory: true)
        let dir = base.appendingPathComponent(String(path.drop(while: { $0 == "/" })), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func transferFinished(_ task: TransferTask) {
        for pane in [left, right] {
            switch task.direction {
            case .upload where pane.remote?.config.id == task.serverID:
                pane.refresh(task.destination)
            case .download where pane.source is LocalSource:
                pane.refresh(task.destination)
            default: break
            }
        }
        if case let .failed(message) = task.state {
            showMessage("Transfer failed: \(task.name)", message)
        }
        if task.state == .done { finishedBatch.append(task) }
        guard transfers.activeCount == 0, !finishedBatch.isEmpty else { return }
        let batch = finishedBatch
        finishedBatch = []
        let uploads = batch.allSatisfy { $0.direction == .upload }
        let downloads = batch.allSatisfy { $0.direction == .download }
        let verb = uploads ? "Uploaded" : downloads ? "Downloaded" : "Transferred"
        let what = batch.count == 1 ? "“\(batch[0].name)”" : "\(batch.count) items"
        showToast(Toast(symbol: uploads ? "arrow.up.circle.fill" : "arrow.down.circle.fill", text: "\(verb) \(what)"))
    }

    func showToast(_ toast: Toast) {
        self.toast = toast
        Task {
            try? await Task.sleep(for: .seconds(2.6))
            if self.toast?.id == toast.id { self.toast = nil }
        }
    }

    // MARK: File operations

    func open(_ item: FileItem, in pane: PaneModel) {
        if pane.open(item) { return }
        if let session = pane.remote { openRemote(item, session: session) }
        else { NSWorkspace.shared.open(URL(fileURLWithPath: item.path)) }
    }

    func delete(_ items: [FileItem], in pane: PaneModel) {
        guard let source = pane.source, !items.isEmpty else { return }
        let names = items.count == 1 ? "“\(items[0].name)”" : "\(items.count) items"
        // ⌘⌫ again while the question is showing doesn't ask twice.
        guard !dialogs.contains(where: { $0.cancelTitle != nil }) else { return }
        Task {
            let confirmed = await ask(AppDialog(
                symbol: "trash", title: source.isRemote ? "Delete \(names) from the server?" : "Move \(names) to the Trash?",
                message: source.isRemote ? "You can’t undo this action." : "",
                confirmTitle: source.isRemote ? "Delete" : "Move to Trash", destructive: true))
            if confirmed { performDelete(items, names: names, in: pane, source: source) }
        }
    }

    private func performDelete(_ items: [FileItem], names: String, in pane: PaneModel, source: any FileSource) {
        let operation = FileOperation(
            verb: source.isRemote ? "Deleting" : "Moving to Trash", symbol: "trash", names: items.map(\.name),
            doneText: source.isRemote ? "Deleted \(names)" : "Moved \(names) to the Trash")
        run(in: pane, refreshing: Set(items.map { Path.parent($0.path) }), busy: Set(items.map(\.path)),
            operation: operation) {
            // One at a time so the HUD can count them down.
            for item in items {
                try await source.delete([item])
                operation.completed += 1
            }
        }
    }

    /// Return on a single selected item starts editing its name in place.
    func beginRename(in pane: PaneModel) {
        let items = pane.selectedItems
        guard items.count == 1, pane.source != nil else { return }
        pane.renamingPath = items[0].path
    }

    func rename(_ item: FileItem, to newName: String, in pane: PaneModel) {
        guard let source = pane.source, !newName.isEmpty, newName != item.name else { return }
        guard !newName.contains("/") else {
            showMessage("Can’t rename “\(item.name)”", "Names can’t contain “/”.")
            return
        }
        let newPath = Path.join(Path.parent(item.path), newName)
        let operation = FileOperation(verb: "Renaming", symbol: "pencil", names: [item.name],
                                      doneText: "Renamed to “\(newName)”", announces: false)
        // Show the new name right away; put the old one back if the server refuses.
        let panes = [left, right].filter { $0.source === source }
        for p in panes { p.renamed(item.path, to: newPath) }
        run(in: pane, refreshing: [Path.parent(item.path)], busy: [newPath], operation: operation) {
            do { try await source.rename(item, to: newName) } catch {
                for p in panes { p.renamed(newPath, to: item.path) }
                throw error
            }
        }
    }

    /// Creates “untitled folder” right away and lets the user name it in place, like Finder.
    func createFolder(in pane: PaneModel) {
        guard let source = pane.source else { return }
        let dir = pane.path
        let taken = Set(pane.listing(of: dir).map(\.name))
        var name = "untitled folder"
        var number = 2
        while taken.contains(name) { name = "untitled folder \(number)"; number += 1 }
        let path = Path.join(dir, name)
        let operation = FileOperation(verb: "Creating", symbol: "folder.badge.plus", names: [name],
                                      doneText: "Created “\(name)”", announces: false)
        run(in: pane, refreshing: [dir], operation: operation) {
            try await source.makeDirectory(path)
        } onSuccess: {
            if pane.viewMode != .columns { pane.selection = [path] }
            pane.renamingPath = path
        }
    }

    func move(_ items: [FileItem], into dir: String, in pane: PaneModel) {
        guard let source = pane.source else { return }
        let moving = items.filter { Path.parent($0.path) != dir && $0.path != dir }
        guard !moving.isEmpty else { return }
        let names = moving.count == 1 ? "“\(moving[0].name)”" : "\(moving.count) items"
        let operation = FileOperation(verb: "Moving", symbol: "folder", names: moving.map(\.name),
                                      doneText: "Moved \(names) to “\(Path.name(dir))”")
        run(in: pane, refreshing: Set(moving.map { Path.parent($0.path) } + [dir]), busy: Set(moving.map(\.path)),
            operation: operation) {
            try await source.move(moving, into: dir)
        }
    }

    func chmod(_ items: [FileItem], mode: Int, in pane: PaneModel) {
        guard let source = pane.source, !items.isEmpty else { return }
        let operation = FileOperation(verb: "Changing permissions of", symbol: "lock", names: items.map(\.name),
                                      doneText: "Permissions changed", announces: false)
        run(in: pane, refreshing: Set(items.map { Path.parent($0.path) }), operation: operation) {
            try await source.chmod(items, mode: mode)
        }
    }

    func copyLocal(_ urls: [URL], into dir: String, in pane: PaneModel) {
        let copying = urls.filter { Path.parent($0.path) != dir }
        guard !copying.isEmpty else { return }
        let names = copying.count == 1 ? "“\(copying[0].lastPathComponent)”" : "\(copying.count) items"
        let operation = FileOperation(verb: "Copying", symbol: "doc.on.doc", names: copying.map(\.lastPathComponent),
                                      doneText: "Copied \(names) to “\(Path.name(dir))”")
        run(in: pane, refreshing: [dir], operation: operation) {
            try await Task.detached {
                for url in copying {
                    try FileManager.default.copyItem(at: url, to: URL(fileURLWithPath: Path.join(dir, url.lastPathComponent)))
                }
            }.value
        }
    }

    private func run(in pane: PaneModel, refreshing dirs: Set<String>, busy: Set<String> = [],
                     operation: FileOperation? = nil, _ work: @escaping () async throws -> Void,
                     onSuccess: (@MainActor () -> Void)? = nil) {
        let source = pane.source
        let panes = [left, right].filter { $0 === pane || ($0.source != nil && $0.source === source) }
        for p in panes { p.busyPaths.formUnion(busy) }
        if let operation { track(operation) }
        Task {
            var succeeded = true
            do { try await work() } catch {
                succeeded = false
                showMessage("Something went wrong", error.localizedDescription)
            }
            for p in panes { p.busyPaths.subtract(busy) }
            if succeeded { onSuccess?() }
            if let operation {
                operation.finished = true
                operations.removeAll { $0 === operation }
                if succeeded && operation.announces {
                    showToast(Toast(symbol: "checkmark.circle.fill", text: operation.doneText))
                }
            }
            for p in panes { for dir in dirs { p.refresh(dir) } }
        }
    }

    // MARK: Dialogs

    /// Shows a question in the window and waits for the answer (true = confirm).
    func ask(_ dialog: AppDialog) async -> Bool {
        await withCheckedContinuation { continuation in
            var dialog = dialog
            dialog.respond = { continuation.resume(returning: $0) }
            dialogs.append(dialog)
        }
    }

    /// A message with just an OK button. The same message isn't queued twice.
    func showMessage(_ title: String, _ message: String) {
        guard !dialogs.contains(where: { $0.title == title && $0.message == message }) else { return }
        dialogs.append(AppDialog(symbol: "exclamationmark.triangle.fill", title: title, message: message,
                                 confirmTitle: "OK", cancelTitle: nil))
    }

    func answer(_ dialog: AppDialog, confirmed: Bool) {
        guard dialogs.contains(where: { $0.id == dialog.id }) else { return }
        dialogs.removeAll { $0.id == dialog.id }
        dialog.respond?(confirmed)
    }

    #if DEBUG
    func debugShow(_ operation: FileOperation) { operations.append(operation) }
    #endif

    /// Shows an operation in the HUD unless it finishes almost immediately.
    private func track(_ operation: FileOperation) {
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            if !operation.finished { operations.append(operation) }
        }
    }

    func rememberLocalPath() {
        for pane in [left, right] where pane.source is LocalSource {
            UserDefaults.standard.set(pane.path, forKey: "lastLocalPath")
        }
    }
}

enum PaneLayout: String, CaseIterable {
    case left, both, right

    var title: String {
        switch self {
        case .left: "Left Pane Only"
        case .both: "Both Panes"
        case .right: "Right Pane Only"
        }
    }

    var symbol: String {
        switch self {
        case .left: "rectangle.lefthalf.filled"
        case .both: "rectangle.split.2x1"
        case .right: "rectangle.righthalf.filled"
        }
    }
}

/// A question or message drawn inside the window (instead of a separate alert window).
struct AppDialog: Identifiable {
    let id = UUID()
    var symbol: String
    var title: String
    var message = ""
    /// Shown in a monospaced box, e.g. a key fingerprint.
    var detail: String?
    var confirmTitle = "OK"
    /// nil: a message with only the confirm button.
    var cancelTitle: String? = "Cancel"
    var destructive = false
    var respond: ((Bool) -> Void)?
}

struct PasswordRequest: Identifiable {
    let id = UUID()
    let server: ServerConfig
    let side: PaneSide
    var hint: String?
}

/// A file operation that isn't a transfer (delete, move, …).
@MainActor
@Observable
final class FileOperation: Identifiable {
    let id = UUID()
    let verb: String
    let symbol: String
    let names: [String]
    let doneText: String
    /// Whether a confirmation is shown when it succeeds.
    let announces: Bool
    var completed = 0
    var finished = false

    init(verb: String, symbol: String, names: [String], doneText: String, announces: Bool = true) {
        self.verb = verb
        self.symbol = symbol
        self.names = names
        self.doneText = doneText
        self.announces = announces
    }

    var title: String {
        if names.count == 1 { return "\(verb) “\(names[0])”…" }
        return "\(verb) \(min(completed + 1, names.count)) of \(names.count) items…"
    }

    var fraction: Double { names.count > 1 ? Double(completed) / Double(names.count) : 0 }
}

struct Toast: Identifiable, Equatable {
    let id = UUID()
    let symbol: String
    let text: String
}

struct PaneRequest: Identifiable {
    let id = UUID()
    let side: PaneSide
}
