import AppKit
import BazucaDesign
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
    /// Pólvora labels, in the order of the gradients servers were given before (colorIndex keeps its colour).
    static let labels: [BZ.Label] = [.blue, .coral, .teal, .violet, .amber, .green, .graphite, .pink]

    static func color(_ index: Int) -> Color { labels[abs(index) % labels.count].color }
}

/// Square tiles (avatars, protocol icons) round like `.bz-avatar`: 8 when small, 12 when large.
func tileRadius(_ size: CGFloat) -> CGFloat {
    size < BZ.Size.controlSm ? BZ.Radius.sm : size < BZ.Size.avatarLarge - BZ.Space.s2 ? BZ.Radius.md : BZ.Radius.lg
}

struct ServerAvatar: View {
    let server: ServerConfig
    var size: CGFloat = BZ.Size.avatarLarge
    @Environment(\.bz) private var bz

    private var initials: String {
        let words = server.displayName.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "-" })
        let letters = words.prefix(2).compactMap(\.first).map(String.init)
        return letters.joined().uppercased()
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: tileRadius(size), style: .continuous)
        Group {
            if let image = ServerIcons.image(named: server.iconFile) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                // .bz-avatar: label colour with dark initials (onAccent reads on every label).
                shape.fill(ServerPalette.color(server.colorIndex))
                    .overlay {
                        Text(initials.isEmpty ? "?" : initials)
                            .font(.system(size: size * 0.38, weight: .bold))
                            .foregroundStyle(bz.onAccent)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(bz.border, lineWidth: 1) }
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

    /// A drag of several items comes as one provider per item: their payloads are put together.
    static func load(_ providers: [NSItemProvider]) async -> DropContent? {
        for type in [UTType.cyberRemoteItems, .cyberLocalItems] {
            var serverID: UUID?
            var items: [FileItem] = []
            var seen = Set<String>()
            for provider in providers where provider.hasItemConformingToTypeIdentifier(type.identifier) {
                guard let data = await loadData(provider, type: type),
                      let payload = try? JSONDecoder().decode(DragPayload.self, from: data) else { continue }
                serverID = payload.serverID
                for item in payload.items.map(\.fileItem) where seen.insert(item.path).inserted { items.append(item) }
            }
            guard !items.isEmpty else { continue }
            if let serverID { return .remote(serverID: serverID, items: items) }
            return .local(items)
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
                app.downloadAsking(items, from: session, to: URL(fileURLWithPath: dir, isDirectory: true))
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
    @Environment(\.bz) private var bz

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
                    RoundedRectangle(cornerRadius: showsBanner ? BZ.Radius.lg : BZ.Radius.sm, style: .continuous)
                        .fill(bz.accentSoft)
                        .strokeBorder(bz.accent, lineWidth: 2)
                        .padding(showsBanner ? BZ.Space.s2 : 0)
                        .overlay(alignment: .bottom) {
                            if showsBanner {
                                Label(pane.remote != nil ? "Upload to “\(Path.name(directory))”" : "Drop into “\(Path.name(directory))”",
                                      systemImage: pane.remote != nil ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                                    .font(BZ.Font.headline)
                                    .foregroundStyle(bz.text)
                                    .padding(.horizontal, BZ.Space.s4).padding(.vertical, BZ.Space.s2)
                                    .glassEffect(.regular, in: Capsule())
                                    .padding(BZ.Space.s4)
                            }
                        }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: BZ.Motion.fast), value: targeted)
    }
}

extension View {
    func fileDropTarget(pane: PaneModel, directory: String, app: AppModel, banner: Bool = false) -> some View {
        modifier(FileDropTarget(pane: pane, directory: directory, app: app, showsBanner: banner))
    }
}

// MARK: - Protocol icon

/// A tile in the protocol's label colour: graphite for plain FTP, blue for TLS, green for SSH.
struct ProtocolIcon: View {
    let proto: ServerProtocol
    var size: CGFloat = BZ.Size.avatarLarge
    @Environment(\.bz) private var bz

    var body: some View {
        RoundedRectangle(cornerRadius: tileRadius(size), style: .continuous)
            .fill(proto.colorLabel.color)
            .overlay {
                Image(systemName: proto.symbol)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(bz.onAccent)
            }
            .frame(width: size, height: size)
    }
}

extension ServerProtocol {
    var colorLabel: BZ.Label {
        switch self {
        case .ftp: .graphite
        case .ftpes, .ftps: .blue
        case .sftp: .green
        }
    }
}
