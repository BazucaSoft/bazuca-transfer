import QuickLookThumbnailing
import SwiftUI

/// Miller columns: each selected folder opens a new column to the right.
struct ColumnBrowserView: View {
    @Environment(AppModel.self) private var app
    let pane: PaneModel
    @FocusState private var focused: UUID?

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(pane.columns) { column in
                        ColumnList(pane: pane, column: column, focused: $focused)
                            .frame(width: column.width)
                            .id(column.id)
                    }
                    if let item = pane.previewItem {
                        PreviewColumn(item: item, pane: pane)
                            .frame(width: 260)
                            .id("preview")
                    }
                }
                .frame(maxHeight: .infinity)
            }
            .scrollIndicators(.automatic)
            .onChange(of: pane.columns.count) { scrollToEnd(proxy) }
            .onChange(of: pane.previewItem) { scrollToEnd(proxy) }
            .onAppear { scrollToEnd(proxy) }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.18)) {
            if pane.previewItem != nil { proxy.scrollTo("preview", anchor: .trailing) }
            else if let last = pane.columns.last { proxy.scrollTo(last.id, anchor: .trailing) }
        }
    }
}

/// One Miller column. Selection, clicks and keys are handled here explicitly
/// (rather than by List) so several columns, drag & drop and context menus
/// all behave predictably.
private struct ColumnList: View {
    @Environment(AppModel.self) private var app
    let pane: PaneModel
    let column: Column
    var focused: FocusState<UUID?>.Binding

    private var isFocused: Bool { focused.wrappedValue == column.id }

    var body: some View {
        let isLocal = !(pane.source?.isRemote ?? false)
        let items = pane.visible(column.items)
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 1) {
                    ForEach(items) { item in
                        ColumnRow(item: item,
                                  isLocal: isLocal,
                                  isSelected: column.selection.contains(item.path),
                                  isFocused: isFocused,
                                  isOpen: isOpen(item),
                                  isBusy: pane.busyPaths.contains(item.path),
                                  rename: pane.renamingPath == item.path ? rename(item) : nil)
                            .id(item.path)
                            .onTapGesture { click(item) }
                            .fileDragSource(pane: pane, app: app) { targets(for: item) }
                            .fileRowDropTarget(item: item, pane: pane, app: app)
                            .contextMenu {
                                FileContextMenu(items: targets(for: item), pane: pane)
                            }
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, ColumnDivider.width + 4)
                .padding(.vertical, 6)
            }
            // The scroller runs inside the divider strip, above the resize grip.
            .contentMargins(.bottom, ColumnDivider.gripHeight + 4, for: .scrollIndicators)
            .contentMargins(.top, 4, for: .scrollIndicators)
            .background(alignment: .trailing) { ColumnDivider() }
            .overlay(alignment: .bottomTrailing) { ColumnResizeGrip(column: column, pane: pane) }
            .contentShape(Rectangle())
            .onTapGesture {
                // Click on empty space: deselect, keep this column active.
                focused.wrappedValue = column.id
                pane.clearSelection(in: column)
            }
            .contextMenu { FileContextMenu(items: [], pane: pane) }
            .focusable()
            .focusEffectDisabled()
            .focused(focused, equals: column.id)
            .onKeyPress(.downArrow, phases: .down) { press in
                // While a name is being edited, keys belong to the text field.
                guard pane.renamingPath == nil else { return .ignored }
                if press.modifiers.contains(.command) { openSelection() } else { step(1, proxy) }
                return .handled
            }
            .onKeyPress(.upArrow) {
                // While a name is being edited, keys belong to the text field.
                guard pane.renamingPath == nil else { return .ignored }
                step(-1, proxy)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                // While a name is being edited, keys belong to the text field.
                guard pane.renamingPath == nil else { return .ignored }
                if let next = pane.moveRight(from: column) { focused.wrappedValue = next.id }
                return .handled
            }
            .onKeyPress(.leftArrow) {
                // While a name is being edited, keys belong to the text field.
                guard pane.renamingPath == nil else { return .ignored }
                if let previous = pane.moveLeft(from: column) { focused.wrappedValue = previous.id }
                return .handled
            }
            .onKeyPress(.return) {
                // While a name is being edited, keys belong to the text field.
                guard pane.renamingPath == nil else { return .ignored }
                // Finder: Return renames, ⌘↓ / ⌘O / double-click open.
                guard selected.count == 1 else { return .ignored }
                pane.activate(column)
                pane.renamingPath = selected[0].path
                return .handled
            }
            .onKeyPress(.delete, phases: .down) { press in
                // While a name is being edited, keys belong to the text field.
                guard pane.renamingPath == nil else { return .ignored }
                guard press.modifiers.contains(.command) else { return .ignored }
                app.delete(selected, in: pane)
                return .handled
            }
        }
        .overlay {
            if column.isLoading && column.items.isEmpty {
                ProgressView().controlSize(.small)
            } else if let error = column.error {
                Text(error).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding()
            } else if !column.isLoading && items.isEmpty {
                Text("Empty").font(.callout).foregroundStyle(.tertiary)
            }
        }
        .fileDropTarget(pane: pane, directory: column.path, app: app)
        .onChange(of: pane.renamingPath) { old, new in
            // Back to keyboard navigation in this column after an inline rename.
            // (The item may already carry its new name, so match by folder.)
            if new == nil, let old, Path.parent(old) == column.path {
                focused.wrappedValue = column.id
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

    private func openSelection() {
        if let item = selected.first { app.open(item, in: pane) }
    }

    private var selected: [FileItem] {
        pane.visible(column.items).filter { column.selection.contains($0.path) }
    }

    /// Right-clicking a selected row acts on the whole selection.
    private func targets(for item: FileItem) -> [FileItem] {
        column.selection.contains(item.path) ? selected : [item]
    }

    private func click(_ item: FileItem) {
        app.activeSide = pane.side
        focused.wrappedValue = column.id
        let event = NSApp.currentEvent
        let flags = event?.modifierFlags ?? []
        if (event?.clickCount ?? 1) >= 2 && !flags.contains(.command) && !flags.contains(.shift) {
            // Folders are already open in the next column; double-click opens files.
            if !item.isDirectory { app.open(item, in: pane) }
            return
        }
        pane.click(item, in: column, command: flags.contains(.command), shift: flags.contains(.shift))
    }

    private func step(_ delta: Int, _ proxy: ScrollViewProxy) {
        app.activeSide = pane.side
        if let path = pane.step(delta, in: column) { proxy.scrollTo(path) }
    }

    private func isOpen(_ item: FileItem) -> Bool {
        item.isDirectory && pane.columns.contains { $0.path == item.path }
    }
}

private struct ColumnRow: View {
    let item: FileItem
    let isLocal: Bool
    let isSelected: Bool
    let isFocused: Bool
    let isOpen: Bool
    var isBusy = false
    var rename: RenameActions?
    @State private var hovering = false

    var body: some View {
        let highlighted = isSelected && isFocused && rename == nil
        HStack(spacing: 7) {
            FileIcon(item: item, local: isLocal, size: 17)
            if let rename {
                InlineRenameField(name: item.name, isDirectory: item.isDirectory,
                                  onCommit: rename.commit, onCancel: rename.cancel)
                    .frame(height: 18)
            } else {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(highlighted ? AnyShapeStyle(.white) : item.isHidden ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            }
            Spacer(minLength: 4)
            if isBusy {
                ProgressView().controlSize(.mini)
            } else if item.isDirectory {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(highlighted ? AnyShapeStyle(.white.opacity(0.9)) : isOpen ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 7)
        .frame(height: 24)
        .background {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected
                      ? (isFocused ? Theme.accent : Color.primary.opacity(0.12))
                      : hovering ? Color.primary.opacity(0.05) : .clear)
        }
        .opacity(isBusy ? 0.45 : 1)
        .animation(.easeOut(duration: 0.15), value: isBusy)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// Finder-style column separator: a soft strip that hosts the column's
/// scroller, with a grip at the bottom to drag the column wider or narrower.
private struct ColumnDivider: View {
    static let width: CGFloat = 13
    static let gripHeight: CGFloat = 22
    static let inset: CGFloat = 1

    var body: some View {
        RoundedRectangle(cornerRadius: Self.width / 2, style: .continuous)
            .fill(Color.primary.opacity(0.06))
            .frame(width: Self.width)
            .padding(.vertical, 3)
            .padding(.trailing, Self.inset)
    }
}

/// The ‖ at the bottom of a column's divider.
private struct ColumnResizeGrip: View {
    static let widthRange: ClosedRange<CGFloat> = 120...900

    let column: Column
    let pane: PaneModel
    @State private var startWidth: CGFloat?

    var body: some View {
        // Static, like Finder's: two hairlines that only change the pointer.
        HStack(spacing: 2) {
            Rectangle().frame(width: 1, height: 7)
            Rectangle().frame(width: 1, height: 7)
        }
        .foregroundStyle(.tertiary)
        .frame(width: ColumnDivider.width, height: ColumnDivider.gripHeight)
        .padding(.bottom, 3)
        .padding(.trailing, ColumnDivider.inset)
        .contentShape(Rectangle())
        .pointerStyle(.columnResize)
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = startWidth ?? column.width
                    startWidth = start
                    let width = (start + value.translation.width).clamped(to: Self.widthRange)
                    if NSEvent.modifierFlags.contains(.option) {
                        for other in pane.columns { other.width = width }
                    } else {
                        column.width = width
                    }
                }
                .onEnded { _ in
                    startWidth = nil
                    // Option-drag also sets the width of columns opened later.
                    if NSEvent.modifierFlags.contains(.option) { pane.columnWidth = column.width }
                }
        )
        .onTapGesture(count: 2) {
            if NSEvent.modifierFlags.contains(.option) {
                for other in pane.columns { other.width = fittingWidth(other) }
            } else {
                column.width = fittingWidth(column)
            }
        }
        .help("Drag to resize · Option-drag to resize all columns · Double-click to fit")
    }

    /// Wide enough for the longest visible name.
    private func fittingWidth(_ column: Column) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12.5)
        let longest = pane.visible(column.items)
            .map { ($0.name as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        // Row padding, icon, spacing, chevron, strip.
        return (longest + 6 + 7 + 17 + 7 + 4 + 10 + 7 + ColumnDivider.width + 4 + 6).rounded(.up).clamped(to: Self.widthRange)
    }
}

/// What a row does when its inline name editor finishes.
struct RenameActions {
    let commit: (String) -> Void
    let cancel: () -> Void
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}

private struct PreviewColumn: View {
    @Environment(AppModel.self) private var app
    let item: FileItem
    let pane: PaneModel
    @State private var thumbnail: NSImage?

    var body: some View {
        let isLocal = !(pane.source?.isRemote ?? false)
        VStack(spacing: 14) {
            Spacer(minLength: 20)
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                } else {
                    FileIcon(item: item, local: isLocal, size: 128)
                }
            }
            .frame(maxWidth: 180, maxHeight: 180)

            VStack(spacing: 4) {
                Text(item.name)
                    .font(.system(size: 14, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                Text("\(item.kindDescription) · \(Format.size(item.size))")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("Modified").foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                    Text(Format.date(item.modified))
                }
                GridRow {
                    Text("Where").foregroundStyle(.secondary)
                    Text(Path.parent(item.path)).lineLimit(2).truncationMode(.middle)
                }
            }
            .font(.system(size: 11.5))

            HStack(spacing: 8) {
                Button("Open") { app.open(item, in: pane) }
                if app.canSendBetweenPanes {
                    Button(pane.remote != nil ? "Download" : "Upload") {
                        app.sendToOtherPane([item], from: pane)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.regular)
            Spacer(minLength: 20)
        }
        .padding(.horizontal, 16)
        .frame(maxHeight: .infinity)
        .task(id: item.path) { await loadThumbnail(local: isLocal) }
    }

    private func loadThumbnail(local: Bool) async {
        thumbnail = nil
        guard local else { return }
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: item.path),
            size: CGSize(width: 360, height: 360),
            scale: NSScreen.main?.backingScaleFactor ?? 2,
            representationTypes: .thumbnail
        )
        if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
            thumbnail = rep.nsImage
        }
    }
}
