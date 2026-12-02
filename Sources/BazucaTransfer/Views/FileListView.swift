import SwiftUI

/// List view with inline folder expansion (disclosure triangles).
struct FileListView: View {
    @Environment(AppModel.self) private var app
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
                    .foregroundStyle(row.item.isDirectory ? .tertiary : .secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 50, ideal: 64, max: 100)

            TableColumn("Date", value: \.modifiedSort) { row in
                Text(Format.date(row.item.modified))
                    .foregroundStyle(.secondary)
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
        .environment(\.defaultMinListRowHeight, 24)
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
                    .foregroundStyle(.tertiary)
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

    var body: some View {
        HStack(spacing: 5) {
            Color.clear.frame(width: CGFloat(row.depth) * 16, height: 1)
            if row.item.isDirectory {
                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .animation(.easeOut(duration: 0.12), value: isExpanded)
                        .frame(width: 12, height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 12, height: 1)
            }
            FileIcon(item: row.item, local: isLocal, size: 17)
            if let rename {
                InlineRenameField(name: row.name, isDirectory: row.item.isDirectory,
                                  onCommit: rename.commit, onCancel: rename.cancel)
                    .frame(height: 18)
            } else {
                Text(row.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(row.item.isHidden ? .secondary : .primary)
            }
            if isBusy {
                Spacer(minLength: 4)
                ProgressView().controlSize(.mini)
            }
        }
        .opacity(isBusy ? 0.45 : 1)
        .animation(.easeOut(duration: 0.15), value: isBusy)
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
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Theme.accent.opacity(0.25))
                            .padding(.horizontal, -4)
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
