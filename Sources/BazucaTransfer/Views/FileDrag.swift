import AppKit
import OSLog
import SwiftUI
import UniformTypeIdentifiers

// Dragging files out of a pane starts an AppKit drag rather than a SwiftUI one. SwiftUI hands the file over as soon
// as the drag leaves the window (so a server's file was downloaded before it was even dropped), and never learns
// where Finder puts it. An AppKit file promise is asked for the file only on the drop, with the place Finder wants
// it, so it can also ask before replacing something there. Each dragged item is one pasteboard item:
//   from a server: a file promise (downloaded when dropped), plus the app's own payload, last;
//   on this Mac: the file's URL (Finder copies or moves it and asks about clashes itself), plus the payload.
// The payload is how a drop inside the app (another pane, a folder) knows what it got; it must stay last, or Finder
// takes it for the file's content.

private let log = Logger(subsystem: "com.bazucasoft.transfer", category: "drag")

extension View {
    /// Starts dragging `items()` (the selection, or this row's item) when the mouse moves with the button down.
    func fileDragSource(pane: PaneModel, app: AppModel, items: @escaping () -> [FileItem]) -> some View {
        modifier(FileDragSourceModifier(pane: pane, app: app, items: items))
    }
}

private struct FileDragSourceModifier: ViewModifier {
    let pane: PaneModel
    let app: AppModel
    let items: () -> [FileItem]
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 4).updating($dragging) { _, state, _ in
                guard !state else { return }
                state = true
                FileDrag.begin(items(), from: pane, app: app)
            }
        )
    }
}

@MainActor
enum FileDrag {
    /// Kept until their files are delivered: a file promise holds its delegate only weakly, and Finder asks for the
    /// files after the drag has ended.
    fileprivate static var sessions: [FileDragSession] = []

    static func begin(_ items: [FileItem], from pane: PaneModel, app: AppModel) {
        guard !items.isEmpty, let event = NSApp.currentEvent,
              event.type == .leftMouseDragged || event.type == .leftMouseDown,
              let view = event.window?.contentView else { return }
        let session = FileDragSession(items: items, serverID: pane.remote?.config.id, app: app)
        let at = view.convert(event.locationInWindow, from: nil)
        let local = pane.remote == nil
        let dragged = items.enumerated().map { i, item in
            let d = NSDraggingItem(pasteboardWriter: session.writer(for: item))
            // A small fanned stack of icons under the pointer.
            let offset = CGFloat(min(i, 4)) * 4
            d.setDraggingFrame(NSRect(x: at.x - 16 + offset, y: at.y - 16 - offset, width: 32, height: 32),
                               contents: Icons.icon(for: item, local: local))
            return d
        }
        sessions.append(session)
        view.beginDraggingSession(with: dragged, event: event, source: session)
    }

    fileprivate static func finished(_ session: FileDragSession) {
        sessions.removeAll { $0 === session }
    }

    /// Quitting: files still owed to Finder are given up, or macOS waits for them and the app never quits.
    static func cancelPending() {
        for session in sessions { session.cancelPending() }
    }
}

/// One drag: the source of the drag and the delegate of its file promises.
@MainActor
final class FileDragSession: NSObject {
    let items: [FileItem]
    let serverID: UUID?  // nil: on this Mac
    let app: AppModel
    private var delivered = 0
    /// Completion handlers of the files Finder is still waiting for.
    private var owed: [UUID: (Error?) -> Void] = [:]
    /// Asked once per drag, for the folder Finder drops into: which items go, and which replace one there.
    private var decision: Task<(go: Set<String>, replacing: Set<String>)?, Never>?

    init(items: [FileItem], serverID: UUID?, app: AppModel) {
        self.items = items
        self.serverID = serverID
        self.app = app
    }

    func writer(for item: FileItem) -> NSPasteboardWriting {
        let payload = (try? JSONEncoder().encode(DragPayload(serverID: serverID, items: [DragItem(item)]))) ?? Data()
        guard serverID != nil else {
            let p = NSPasteboardItem()
            p.setString(URL(fileURLWithPath: item.path).absoluteString, forType: .fileURL)
            p.setData(payload, forType: NSPasteboard.PasteboardType(UTType.cyberLocalItems.identifier))
            return p
        }
        let type = item.isDirectory ? UTType.folder : UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
        let promise = RemoteItemPromise(fileType: type.identifier, delegate: self)
        promise.userInfo = item
        promise.payload = payload
        return promise
    }

    /// Finder wants `item` at `url` (in the folder it was dropped in; with a clashing name, the system may already
    /// have made it "name 2"). Asks about clashes first, then downloads it there.
    func write(_ item: FileItem, to url: URL) async throws {
        guard let serverID else { throw CocoaError(.featureUnsupported) }
        let dir = url.deletingLastPathComponent()
        let wanted = dir.appendingPathComponent(item.name)
        guard let decision = await decide(in: dir), decision.go.contains(item.name) else {
            throw CocoaError(.userCancelled)  // skipped or stopped: nothing is created
        }
        let replacing = decision.replacing.contains(item.name)
        let renamed = url.standardizedFileURL != wanted.standardizedFileURL
        if replacing && !renamed { try? FileManager.default.trashItem(at: wanted, resultingItemURL: nil) }
        let local = try await app.downloadForDrop(item, serverID: serverID)
        try FileManager.default.moveItem(at: local, to: url)
        try? FileManager.default.removeItem(at: local.deletingLastPathComponent())
        if replacing && renamed {
            // Next to the old one as "name 2": once Finder is done with it, the old one goes to the Trash and this
            // one takes its name.
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                guard (try? FileManager.default.trashItem(at: wanted, resultingItemURL: nil)) != nil else { return }
                try? FileManager.default.moveItem(at: url, to: wanted)
            }
        }
    }

    private func decide(in dir: URL) async -> (go: Set<String>, replacing: Set<String>)? {
        if decision == nil {
            let items = items, app = app
            decision = Task {
                let existing = AppModel.names(in: dir.path)
                if items.contains(where: { existing.contains($0.name) }) {
                    // The question is in this app's window, not Finder's.
                    NSApp.activate()
                }
                return await app.askReplacing(items, name: \.name, isFolder: \.isDirectory, existing: existing,
                                              in: dir.path, how: .trash)
                    .map { (Set($0.go.map(\.name)), Set($0.replacing.map(\.name))) }
            }
        }
        return await decision?.value
    }

    /// Answers Finder once for a file (delivered, failed or given up).
    private func settle(_ id: UUID, _ error: Error?) {
        guard let completion = owed.removeValue(forKey: id) else { return }
        completion(error)
        delivered += 1
        if delivered == items.count { FileDrag.finished(self) }
    }

    fileprivate func cancelPending() {
        for id in owed.keys { settle(id, CocoaError(.userCancelled)) }
    }
}

extension FileDragSession: NSDraggingSource {
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy, .generic] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        log.info("drag of \(self.items.count) ended, operation \(operation.rawValue)")
        // Nothing promised (files on this Mac) or the drag was cancelled: done. Otherwise Finder asks for the files
        // after this; if nobody does (dropped in the app itself), let go after a while.
        if serverID == nil || operation.isEmpty { return FileDrag.finished(self) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 600) { [self] in FileDrag.finished(self) }
    }
}

extension FileDragSession: NSFilePromiseProviderDelegate {
    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String) -> String {
        (provider.userInfo as? FileItem)?.name ?? "file"
    }

    /// Called on the main queue (see operationQueue).
    nonisolated func filePromiseProvider(_ provider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping (Error?) -> Void) {
        let item = provider.userInfo as? FileItem
        nonisolated(unsafe) let completion = completionHandler
        MainActor.assumeIsolated {
            log.info("promise for \(item?.name ?? "?", privacy: .public) asked at \(url.path, privacy: .public)")
            guard let item else { return completion(CocoaError(.fileNoSuchFile)) }
            let id = UUID()
            owed[id] = completion
            Task {
                do {
                    try await write(item, to: url)
                    log.info("delivered \(item.name, privacy: .public)")
                    settle(id, nil)
                } catch {
                    log.info("not delivered \(item.name, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    settle(id, error)
                }
            }
        }
    }

    nonisolated func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue { .main }
}

/// A server's file or folder as a file promise, which also carries the app's payload (after the promise's own types).
final class RemoteItemPromise: NSFilePromiseProvider {
    static let payloadType = NSPasteboard.PasteboardType(UTType.cyberRemoteItems.identifier)
    var payload = Data()

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        super.writableTypes(for: pasteboard) + [Self.payloadType]
    }

    override func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard) -> NSPasteboard.WritingOptions {
        type == Self.payloadType ? [] : super.writingOptions(forType: type, pasteboard: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type == Self.payloadType ? payload : super.pasteboardPropertyList(forType: type)
    }
}
