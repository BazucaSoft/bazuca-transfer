import BazucaDesign
import QuickLookThumbnailing
import SwiftUI

/// Icon view: large icons, with Quick Look thumbnails for local files.
struct IconGridView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz
    let pane: PaneModel
    @State private var anchor: String?
    @FocusState private var focused: Bool

    var body: some View {
        let isLocal = !(pane.source?.isRemote ?? false)
        let items = pane.visibleItems
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: BZ.Space.s2)], spacing: BZ.Space.s3) {
                ForEach(items) { item in
                    IconTile(item: item, isLocal: isLocal, isSelected: pane.selection.contains(item.path),
                             isBusy: pane.busyPaths.contains(item.path),
                             rename: pane.renamingPath == item.path ? rename(item) : nil)
                        .onTapGesture { click(item, in: items) }
                        .fileDragSource(pane: pane, app: app) { pane.selection.contains(item.path) ? pane.selectedItems : [item] }
                        .fileRowDropTarget(item: item, pane: pane, app: app)
                        .contextMenu {
                            let targets = pane.selection.contains(item.path) ? pane.selectedItems : [item]
                            FileContextMenu(items: targets, pane: pane)
                        }
                }
            }
            .padding(BZ.Space.s4)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            pane.selection = []
            focused = true
        }
        .contextMenu { FileContextMenu(items: [], pane: pane) }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.return) {
            // While a name is being edited, keys belong to the text field.
            guard pane.renamingPath == nil else { return .ignored }
            guard pane.selectedItems.count == 1 else { return .ignored }
            app.beginRename(in: pane)
            return .handled
        }
        .onKeyPress(.downArrow, phases: .down) { press in
            // While a name is being edited, keys belong to the text field.
            guard pane.renamingPath == nil else { return .ignored }
            guard press.modifiers.contains(.command), let item = pane.selectedItems.first else { return .ignored }
            app.open(item, in: pane)
            return .handled
        }
        .onKeyPress(.delete, phases: .down) { press in
            // While a name is being edited, keys belong to the text field.
            guard pane.renamingPath == nil else { return .ignored }
            guard press.modifiers.contains(.command) else { return .ignored }
            app.delete(pane.selectedItems, in: pane)
            return .handled
        }
        .onChange(of: pane.renamingPath) { _, new in if new == nil { focused = true } }
        .overlay {
            if pane.isLoading && pane.items.isEmpty {
                ProgressView().controlSize(.small)
            } else if !pane.isLoading && items.isEmpty && pane.error == nil {
                Text(pane.filter.isEmpty ? "Empty Folder" : "No Matches").font(BZ.Font.body).foregroundStyle(bz.text3)
            }
        }
    }

    private func rename(_ item: FileItem) -> RenameActions {
        RenameActions(
            commit: { name in
                pane.renamingPath = nil
                app.rename(item, to: name, in: pane)
            },
            cancel: { pane.renamingPath = nil })
    }

    private func click(_ item: FileItem, in items: [FileItem]) {
        app.activeSide = pane.side
        focused = true
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags ?? []
        if (event?.clickCount ?? 1) >= 2 {
            app.open(item, in: pane)
        } else if flags.contains(.command) {
            if pane.selection.contains(item.path) { pane.selection.remove(item.path) } else { pane.selection.insert(item.path) }
            anchor = item.path
        } else if flags.contains(.shift), let anchor,
                  let a = items.firstIndex(where: { $0.path == anchor }),
                  let b = items.firstIndex(where: { $0.path == item.path }) {
            pane.selection = Set(items[min(a, b)...max(a, b)].map(\.path))
        } else {
            pane.selection = [item.path]
            anchor = item.path
        }
    }
}

private struct IconTile: View {
    let item: FileItem
    let isLocal: Bool
    let isSelected: Bool
    var isBusy = false
    var rename: RenameActions?
    @State private var thumbnail: NSImage?
    @Environment(\.bz) private var bz

    var body: some View {
        VStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: BZ.Radius.xs, style: .continuous))
                        .bzShadow(bz.shadow1)
                } else {
                    FileIcon(item: item, local: isLocal, size: BZ.Space.s16)
                }
            }
            .frame(width: 76, height: 68)
            .padding(BZ.Space.s1)
            .background(isSelected ? bz.selectionInactive : .clear,
                        in: RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous))

            if let rename {
                InlineRenameField(name: item.name, isDirectory: item.isDirectory, fontSize: BZ.FontSize.callout,
                                  alignment: .center, onCommit: rename.commit, onCancel: rename.cancel)
                    .frame(width: 120, height: BZ.Size.iconMd + BZ.Space.s05)
            } else {
                // Finder-style: the selected name sits on solid amber (text on amber is always onAccent).
                Text(item.name)
                    .font(BZ.Font.callout)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, BZ.Space.s1 + BZ.Space.s05).padding(.vertical, BZ.Space.s05 / 2)
                    .foregroundStyle(isSelected ? bz.onAccent : bz.text)
                    .background(isSelected ? bz.accent : .clear,
                                in: RoundedRectangle(cornerRadius: BZ.Radius.xs, style: .continuous))
            }
        }
        .overlay(alignment: .top) {
            if isBusy { ProgressView().controlSize(.small).padding(.top, BZ.Space.s8) }
        }
        .opacity(isBusy ? 0.5 : 1)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .task(id: item.path) {
            guard isLocal, !item.isDirectory else { return }
            let request = QLThumbnailGenerator.Request(
                fileAt: URL(fileURLWithPath: item.path),
                size: CGSize(width: 128, height: 128),
                scale: NSScreen.main?.backingScaleFactor ?? 2,
                representationTypes: .thumbnail
            )
            thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}
