import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Icons

@MainActor
enum Icons {
    private static var cache: [String: NSImage] = [:]

    static func icon(for item: FileItem, local: Bool) -> NSImage {
        let ext = (item.name as NSString).pathExtension.lowercased()
        let key: String
        // A path that isn't on disk yet (a rename still in progress) would get a blank icon, and keep it.
        if local && (item.isDirectory || ext == "app") && FileManager.default.fileExists(atPath: item.path) {
            key = "path:" + item.path
        } else {
            key = item.isDirectory ? "dir" : "ext:" + ext
        }
        if let hit = cache[key] { return hit }
        let image: NSImage
        if key.hasPrefix("path:") {
            image = NSWorkspace.shared.icon(forFile: item.path)
        } else if item.isDirectory {
            image = NSWorkspace.shared.icon(for: .folder)
        } else {
            image = NSWorkspace.shared.icon(for: UTType(filenameExtension: ext) ?? .data)
        }
        cache[key] = image
        return image
    }
}

struct FileIcon: View {
    let item: FileItem
    let local: Bool
    var size: CGFloat = 16

    var body: some View {
        Image(nsImage: Icons.icon(for: item, local: local))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

// MARK: - Server avatars

enum ServerPalette {
    static let gradients: [[Color]] = [
        [Color(red: 0.25, green: 0.52, blue: 1.0), Color(red: 0.45, green: 0.30, blue: 0.95)],
        [Color(red: 1.0, green: 0.45, blue: 0.40), Color(red: 1.0, green: 0.65, blue: 0.25)],
        [Color(red: 0.15, green: 0.75, blue: 0.65), Color(red: 0.30, green: 0.80, blue: 0.40)],
        [Color(red: 0.80, green: 0.35, blue: 0.90), Color(red: 1.0, green: 0.40, blue: 0.65)],
        [Color(red: 1.0, green: 0.70, blue: 0.20), Color(red: 1.0, green: 0.50, blue: 0.20)],
        [Color(red: 0.20, green: 0.70, blue: 0.95), Color(red: 0.25, green: 0.85, blue: 0.85)],
        [Color(red: 0.45, green: 0.50, blue: 0.60), Color(red: 0.25, green: 0.30, blue: 0.40)],
    ]

    static func gradient(_ index: Int) -> LinearGradient {
        let colors = gradients[abs(index) % gradients.count]
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

struct ServerAvatar: View {
    let server: ServerConfig
    var size: CGFloat = 52

    private var initials: String {
        let words = server.displayName.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "-" })
        let letters = words.prefix(2).compactMap(\.first).map(String.init)
        return letters.joined().uppercased()
    }

    var body: some View {
        if let image = ServerIcons.image(named: server.iconFile) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .strokeBorder(.white.opacity(0.15), lineWidth: 1)
                }
                .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
        } else {
            initialsTile
        }
    }

    private var initialsTile: some View {
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(ServerPalette.gradient(server.colorIndex))
            .overlay {
                Text(initials.isEmpty ? "?" : initials)
                    .font(.system(size: size * 0.38, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.15), radius: 1, y: 1)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .strokeBorder(.white.opacity(0.25), lineWidth: 1)
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.12), radius: 3, y: 2)
    }
}

// MARK: - Drag & drop

extension UTType {
    static let cyberRemoteItems = UTType(exportedAs: "com.bazucasoft.transfer.remote-items")
    static let cyberLocalItems = UTType(exportedAs: "com.bazucasoft.transfer.local-items")
}

struct DragPayload: Codable {
    var serverID: UUID?
    var items: [DragItem]
}

struct DragItem: Codable {
    let name: String
    let path: String
    let isDirectory: Bool
    let size: Int64

    init(_ item: FileItem) {
        name = item.name; path = item.path; isDirectory = item.isDirectory; size = item.size
    }

    var fileItem: FileItem { FileItem(name: name, path: path, isDirectory: isDirectory, size: size) }
}

enum DropContent {
    case finderFiles([URL])
    case local([FileItem])
    case remote(serverID: UUID, items: [FileItem])
}

enum DragDrop {
    static let acceptedTypes: [UTType] = [.cyberRemoteItems, .cyberLocalItems, .fileURL]

    @MainActor
    static func provider(for item: FileItem, in pane: PaneModel, app: AppModel) -> NSItemProvider {
        // Dragging a selected row drags the whole selection.
        let ids = pane.viewMode == .list ? pane.selection : Set(pane.selectedItems.map(\.path))
        let group = ids.contains(item.path) ? pane.items(for: ids) : [item]

        if let session = pane.remote {
            let provider = NSItemProvider()
            let payload = DragPayload(serverID: session.config.id, items: group.map(DragItem.init))
            register(payload, as: .cyberRemoteItems, on: provider)
            if !item.isDirectory {
                // Lets Finder/Desktop receive the file: it is downloaded on drop.
                provider.suggestedName = item.name
                let type = UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data
                provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { completion in
                    Task { @MainActor in
                        let dir = FileManager.default.temporaryDirectory
                            .appendingPathComponent("Bazuca Transfer-\(UUID().uuidString)", isDirectory: true)
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        app.download([item], from: session, to: dir) {
                            completion(dir.appendingPathComponent(item.name), false, nil)
                        }
                    }
                    return nil
                }
            }
            return provider
        }

        let provider = NSItemProvider(object: URL(fileURLWithPath: item.path) as NSURL)
        register(DragPayload(serverID: nil, items: group.map(DragItem.init)), as: .cyberLocalItems, on: provider)
        return provider
    }

    private static func register(_ payload: DragPayload, as type: UTType, on provider: NSItemProvider) {
        let data = (try? JSONEncoder().encode(payload)) ?? Data()
        provider.registerDataRepresentation(forTypeIdentifier: type.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
    }

    static func load(_ providers: [NSItemProvider]) async -> DropContent? {
        for type in [UTType.cyberRemoteItems, .cyberLocalItems] {
            if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(type.identifier) }),
               let data = await loadData(provider, type: type),
               let payload = try? JSONDecoder().decode(DragPayload.self, from: data) {
                let items = payload.items.map(\.fileItem)
                if let id = payload.serverID { return .remote(serverID: id, items: items) }
                return .local(items)
            }
        }
        var urls: [URL] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            if let url = await loadURL(provider) { urls.append(url) }
        }
        return urls.isEmpty ? nil : .finderFiles(urls)
    }

    private static func loadData(_ provider: NSItemProvider, type: UTType) async -> Data? {
        await withCheckedContinuation { continuation in
            provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func loadURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: NSURL.self) { object, _ in
                continuation.resume(returning: (object as? NSURL) as URL?)
            }
        }
    }

    /// Applies a drop onto `dir` of `pane`. Returns false if not applicable.
    @MainActor
    static func perform(_ content: DropContent, onto pane: PaneModel, directory dir: String, app: AppModel) {
        switch content {
        case let .finderFiles(urls):
            if pane.remote != nil {
                app.upload(urls, to: pane, directory: dir)
            } else if pane.source is LocalSource {
                app.copyLocal(urls, into: dir, in: pane)
            }
        case let .local(items):
            if pane.remote != nil {
                app.upload(items.map { URL(fileURLWithPath: $0.path) }, to: pane, directory: dir)
            } else if pane.source is LocalSource {
                app.move(items, into: dir, in: pane)
            }
        case let .remote(serverID, items):
            if let session = pane.remote, session.config.id == serverID {
                app.move(items, into: dir, in: pane)
            } else if pane.source is LocalSource,
                      let session = [app.left, app.right].compactMap(\.remote).first(where: { $0.config.id == serverID }) {
                app.download(items, from: session, to: URL(fileURLWithPath: dir, isDirectory: true))
            }
        }
    }
}

/// Drop target modifier with a Transmit-like highlight.
struct FileDropTarget: ViewModifier {
    let pane: PaneModel
    let directory: String
    let app: AppModel
    var showsBanner = false
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onDrop(of: DragDrop.acceptedTypes, isTargeted: $targeted) { providers in
                guard pane.source != nil else { return false }
                Task { @MainActor in
                    if let dropped = await DragDrop.load(providers) {
                        DragDrop.perform(dropped, onto: pane, directory: directory, app: app)
                    }
                }
                return true
            }
            .overlay {
                if targeted && pane.source != nil {
                    RoundedRectangle(cornerRadius: showsBanner ? 10 : 5, style: .continuous)
                        .fill(Theme.accent.opacity(0.08))
                        .strokeBorder(Theme.accent, lineWidth: showsBanner ? 2.5 : 1.5)
                        .padding(showsBanner ? 6 : 0)
                        .overlay(alignment: .bottom) {
                            if showsBanner {
                                Label(pane.remote != nil ? "Upload to “\(Path.name(directory))”" : "Drop into “\(Path.name(directory))”",
                                      systemImage: pane.remote != nil ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                                    .font(.callout.weight(.semibold))
                                    .padding(.horizontal, 16).padding(.vertical, 9)
                                    .glassEffect(.regular, in: Capsule())
                                    .padding(16)
                            }
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.12), value: targeted)
    }
}

extension View {
    func fileDropTarget(pane: PaneModel, directory: String, app: AppModel, banner: Bool = false) -> some View {
        modifier(FileDropTarget(pane: pane, directory: directory, app: app, showsBanner: banner))
    }
}

// MARK: - Protocol icon

/// A glossy rounded tile with a white glyph, one colour per protocol family.
struct ProtocolIcon: View {
    let proto: ServerProtocol
    var size: CGFloat = 44

    var body: some View {
        let colors = proto.tint.map { Color(red: $0.0, green: $0.1, blue: $0.2) }
        RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.25), .clear], startPoint: .top, endPoint: .center))
            }
            .overlay {
                Image(systemName: proto.symbol)
                    .font(.system(size: size * 0.44, weight: .bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.2), radius: 1, y: 1)
            }
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .strokeBorder(.white.opacity(0.2), lineWidth: 1)
            }
            .frame(width: size, height: size)
            .shadow(color: colors.last!.opacity(0.35), radius: size * 0.12, y: size * 0.05)
    }
}
