import BazucaDesign
import SwiftUI

/// List view with inline folder expansion (disclosure triangles).
struct FileListView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz
    @Bindable var pane: PaneModel

    var body: some View {
        let isLocal = !(pane.source?.isRemote ?? false)
        let rows = pane.outlineRows
        Table(of: FileRow.self, selection: $pane.selection, sortOrder: $pane.sortOrder) {
            TableColumn("Name", value: \.name) { row in
                NameCell(row: row, isLocal: isLocal, isExpanded: pane.expanded.contains(row.id),
                         isBusy: pane.busyPaths.contains(row.id),
                         rename: pane.renamingPath == row.id ? rename(row.item) : nil) {
                    pane.toggleExpanded(row.item)
                }
                .fileRowDropTarget(item: row.item, pane: pane, app: app)
                .fileDragSource(pane: pane, app: app) {
                    pane.selection.contains(row.id) ? pane.selectedItems : [row.item]
                }
            }
            .width(min: 140, ideal: 240)

            TableColumn("Size", value: \.sizeSort) { row in
                Text(row.item.isDirectory ? "•" : Format.size(row.item.size))
                    .foregroundStyle(row.item.isDirectory ? bz.text3 : bz.text2)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 50, ideal: 64, max: 100)

            TableColumn("Date", value: \.modifiedSort) { row in
                Text(Format.date(row.item.modified))
                    .foregroundStyle(bz.text2)
                    .monospacedDigit()
            }
            .width(min: 124, ideal: 132, max: 170)
        } rows: {
            ForEach(rows) { row in
                TableRow(row)
            }
        }
        .tableStyle(.inset(alternatesRowBackgrounds: false))
        .scrollContentBackground(.hidden)
        .font(BZ.Font.body)
        .environment(\.defaultMinListRowHeight, BZ.Size.rowRegular)
        .contextMenu(forSelectionType: String.self) { ids in
            FileContextMenu(items: pane.items(for: ids), pane: pane)
        } primaryAction: { ids in
            if let item = pane.items(for: ids).first { app.open(item, in: pane) }
        }
        .onKeyPress(.return) {
            // While a name is being edited, keys belong to the text field.
            guard pane.renamingPath == nil else { return .ignored }
            // Finder: Return renames, ⌘↓ / ⌘O / double-click open.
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
        .onKeyPress(.rightArrow) {
            // While a name is being edited, keys belong to the text field.
            guard pane.renamingPath == nil else { return .ignored }
            for item in pane.selectedItems where item.isDirectory && !pane.expanded.contains(item.path) {
                pane.toggleExpanded(item)
            }
            return .handled
        }
        .onKeyPress(.leftArrow) {
            // While a name is being edited, keys belong to the text field.
            guard pane.renamingPath == nil else { return .ignored }
            for item in pane.selectedItems where pane.expanded.contains(item.path) {
                pane.toggleExpanded(item)
            }
            return .handled
        }
        .onKeyPress(.delete, phases: .down) { press in
            // While a name is being edited, keys belong to the text field.
            guard pane.renamingPath == nil else { return .ignored }
            guard press.modifiers.contains(.command) else { return .ignored }
            app.delete(pane.selectedItems, in: pane)
            return .handled
        }
        .overlay {
            if pane.isLoading && pane.items.isEmpty {
                ProgressView().controlSize(.small)
            } else if !pane.isLoading && rows.isEmpty && pane.error == nil {
                Text(pane.filter.isEmpty ? "Empty Folder" : "No Matches")
                    .font(BZ.Font.body)
                    .foregroundStyle(bz.text3)
            }
        }
    }
}

private struct NameCell: View {
    let row: FileRow
    let isLocal: Bool
    let isExpanded: Bool
    var isBusy = false
    var rename: RenameActions?
    let toggle: () -> Void
    @Environment(\.bz) private var bz

    var body: some View {
        HStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
            Color.clear.frame(width: CGFloat(row.depth) * BZ.Space.s4, height: 1)
            if row.item.isDirectory {
                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(BZ.Font.caption.weight(.bold))
                        .foregroundStyle(bz.text2)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeOut(duration: BZ.Motion.fast), value: isExpanded)
                        .frame(width: BZ.Space.s3, height: BZ.Size.iconMd)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: BZ.Space.s3, height: 1)
            }
            FileIcon(item: row.item, local: isLocal, size: BZ.Size.iconMd)
            if let rename {
                InlineRenameField(name: row.name, isDirectory: row.item.isDirectory,
                                  onCommit: rename.commit, onCancel: rename.cancel)
                    .frame(height: BZ.Size.iconMd + BZ.Space.s05)
            } else {
                Text(row.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(row.item.isHidden ? bz.text2 : bz.text)
            }
            if isBusy {
                Spacer(minLength: BZ.Space.s1)
                ProgressView().controlSize(.mini)
            }
        }
        .opacity(isBusy ? 0.45 : 1)
        .animation(.easeOut(duration: BZ.Motion.fast), value: isBusy)
    }
}

extension FileListView {
    fileprivate func rename(_ item: FileItem) -> RenameActions {
        RenameActions(
            commit: { name in
                pane.renamingPath = nil
                app.rename(item, to: name, in: pane)
            },
            cancel: { pane.renamingPath = nil })
    }
}

/// Lets folders inside a list, column or grid accept drops directly.
private struct FileRowDropTarget: ViewModifier {
    let item: FileItem
    let pane: PaneModel
    let app: AppModel
    @State private var targeted = false
    @Environment(\.bz) private var bz

    func body(content: Content) -> some View {
        if item.isDirectory {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onDrop(of: DragDrop.acceptedTypes, isTargeted: $targeted) { providers in
                    Task { @MainActor in
                        if let dropped = await DragDrop.load(providers) {
                            DragDrop.perform(dropped, onto: pane, directory: item.path, app: app)
                        }
                    }
                    return true
                }
                .background {
                    if targeted {
                        RoundedRectangle(cornerRadius: BZ.Radius.sm, style: .continuous)
                            .fill(bz.selection)
                            .padding(.horizontal, -BZ.Space.s1)
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    func fileRowDropTarget(item: FileItem, pane: PaneModel, app: AppModel) -> some View {
        modifier(FileRowDropTarget(item: item, pane: pane, app: app))
    }
}
