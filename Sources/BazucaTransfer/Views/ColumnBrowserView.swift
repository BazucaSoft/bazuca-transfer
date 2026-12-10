import BazucaDesign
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
        withAnimation(BZ.Motion.standard) {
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
    @Environment(\.bz) private var bz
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
                .padding(.leading, BZ.Space.s2)
                .padding(.trailing, ColumnDivider.width + BZ.Space.s1)
                .padding(.vertical, BZ.Space.s2)
            }
            // The scroller runs inside the divider strip, above the resize grip.
            .contentMargins(.bottom, ColumnDivider.gripHeight + BZ.Space.s1, for: .scrollIndicators)
            .contentMargins(.top, BZ.Space.s1, for: .scrollIndicators)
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
                Text(error).font(BZ.Font.caption).foregroundStyle(bz.text2).multilineTextAlignment(.center).padding(BZ.Space.s4)
            } else if !column.isLoading && items.isEmpty {
                Text("Empty").font(BZ.Font.body).foregroundStyle(bz.text3)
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
    @Environment(\.bz) private var bz

    var body: some View {
        HStack(spacing: BZ.Space.s2) {
            FileIcon(item: item, local: isLocal, size: BZ.Size.iconMd)
            if let rename {
                InlineRenameField(name: item.name, isDirectory: item.isDirectory,
                                  onCommit: rename.commit, onCancel: rename.cancel)
                    .frame(height: BZ.Size.iconMd + BZ.Space.s05)
            } else {
                Text(item.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(item.isHidden ? bz.text2 : bz.text)
            }
            Spacer(minLength: BZ.Space.s1)
            if isBusy {
                ProgressView().controlSize(.mini)
            } else if item.isDirectory {
                Image(systemName: "chevron.right")
                    .font(BZ.Font.caption.weight(.bold))
                    .foregroundStyle(isOpen || isSelected ? bz.text2 : bz.text3)
            }
        }
        .font(BZ.Font.body)
        .padding(.horizontal, BZ.Space.s2)
        .frame(height: BZ.Size.rowRegular)
        .background {
            // Amber while the column has the keyboard, grey otherwise (.bz-table selection).
            RoundedRectangle(cornerRadius: BZ.Radius.sm, style: .continuous)
                .fill(isSelected
                      ? (isFocused ? bz.selection : bz.selectionInactive)
                      : hovering ? bz.fillHover : .clear)
        }
        .opacity(isBusy ? 0.45 : 1)
        .animation(.easeOut(duration: BZ.Motion.fast), value: isBusy)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// Finder-style column separator: a soft strip that hosts the column's
/// scroller, with a grip at the bottom to drag the column wider or narrower.
private struct ColumnDivider: View {
    static let width = BZ.Space.s3 + 1
    static let gripHeight = BZ.Size.controlSm
    static let inset: CGFloat = 1
    @Environment(\.bz) private var bz

    var body: some View {
        RoundedRectangle(cornerRadius: Self.width / 2, style: .continuous)
            .fill(bz.fillHover)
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
    @Environment(\.bz) private var bz

    var body: some View {
        // Static, like Finder's: two hairlines that only change the pointer.
        HStack(spacing: BZ.Space.s05) {
            Rectangle().frame(width: 1, height: 7)
            Rectangle().frame(width: 1, height: 7)
        }
        .foregroundStyle(bz.text3)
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
        let font = NSFont.systemFont(ofSize: BZ.FontSize.body)
        let longest = pane.visible(column.items)
            .map { ($0.name as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        // List and row padding, icon, spacings, chevron, strip.
        let rowPadding = 2 * BZ.Space.s2
        let parts = BZ.Space.s2 + rowPadding + BZ.Size.iconMd + 2 * BZ.Space.s2 + BZ.Space.s1 + BZ.Space.s3
        return (longest + parts + ColumnDivider.width + BZ.Space.s1 + BZ.Space.s2).rounded(.up).clamped(to: Self.widthRange)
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
    @Environment(\.bz) private var bz
    let item: FileItem
    let pane: PaneModel
    @State private var thumbnail: NSImage?

    var body: some View {
        let isLocal = !(pane.source?.isRemote ?? false)
        VStack(spacing: BZ.Space.s3) {
            Spacer(minLength: BZ.Space.s5)
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: BZ.Radius.sm, style: .continuous))
                        .bzShadow(bz.shadow2)
                } else {
                    FileIcon(item: item, local: isLocal, size: 128)
                }
            }
            .frame(maxWidth: 180, maxHeight: 180)

            VStack(spacing: BZ.Space.s1) {
                Text(item.name)
                    .font(BZ.Font.title3)
                    .foregroundStyle(bz.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                Text("\(item.kindDescription) · \(Format.size(item.size))")
                    .font(BZ.Font.callout)
                    .foregroundStyle(bz.text2)
                    .monospacedDigit()
            }

            Grid(alignment: .leading, horizontalSpacing: BZ.Space.s2, verticalSpacing: BZ.Space.s1 + BZ.Space.s05) {
                GridRow {
                    Text("Modified").foregroundStyle(bz.text2).gridColumnAlignment(.trailing)
                    Text(Format.date(item.modified)).foregroundStyle(bz.text).monospacedDigit()
                }
                GridRow {
                    Text("Where").foregroundStyle(bz.text2)
                    Text(Path.parent(item.path)).font(BZ.Font.mono).foregroundStyle(bz.text)
                        .lineLimit(2).truncationMode(.middle)
                }
            }
            .font(BZ.Font.callout)

            HStack(spacing: BZ.Space.s2) {
                Button("Open") { app.open(item, in: pane) }
                    .buttonStyle(BZButtonStyle(.secondary))
                if app.canSendBetweenPanes {
                    Button(pane.remote != nil ? "Download" : "Upload") {
                        app.sendToOtherPane([item], from: pane)
                    }
                    .buttonStyle(BZButtonStyle(.primary))
                }
            }
            Spacer(minLength: BZ.Space.s5)
        }
        .padding(.horizontal, BZ.Space.s4)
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
