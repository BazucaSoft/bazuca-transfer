import AppKit
import Foundation
import Observation

enum PaneSide: String { case left, right }

enum ViewMode: String, CaseIterable {
    case list, columns, icons

    var title: String {
        switch self {
        case .list: "List"
        case .columns: "Columns"
        case .icons: "Icons"
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .columns: "rectangle.split.3x1"
        case .icons: "square.grid.2x2"
        }
    }
}

/// What a pane shows when it isn't browsing files.
enum BrowserTab { case servers, quickConnect }

/// A row in the list view: an item plus its outline depth. Sorting is
/// expressed on rows so the Table's sort descriptors apply everywhere.
struct FileRow: Identifiable, Hashable {
    let item: FileItem
    var depth = 0
    var id: String { item.path }
    var name: String { item.name }
    var sizeSort: Int64 { item.sizeSort }
    var modifiedSort: Date { item.modifiedSort }
    var kindDescription: String { item.kindDescription }
}

@MainActor
@Observable
final class Column: Identifiable {
    let id = UUID()
    /// Changes only when this folder (or one above it) is renamed.
    var path: String
    var items: [FileItem] = []
    var selection: Set<String>
    /// Last plainly clicked row, for shift-click ranges.
    var anchor: String?
    var isLoading = false
    var error: String?
    var width: CGFloat

    init(path: String, selection: Set<String> = [], width: CGFloat) {
        self.path = path
        self.selection = selection
        self.width = width
    }
}

/// A connection being opened in a pane, shown as an overlay until it succeeds,
/// fails or is cancelled.
@MainActor
@Observable
final class ConnectAttempt {
    enum Phase { case credentials, connecting }

    let id = UUID()
    let server: ServerConfig
    let started = Date()
    var phase: Phase = .credentials

    init(server: ServerConfig) { self.server = server }
}

@MainActor
@Observable
final class PaneModel {
    let side: PaneSide

    /// nil shows the servers grid.
    private(set) var source: (any FileSource)?
    var viewMode: ViewMode {
        didSet {
            UserDefaults.standard.set(viewMode.rawValue, forKey: "viewMode.\(side.rawValue)")
            if viewMode != oldValue { navigate(to: path, record: false) }
        }
    }
    private(set) var path = "/"
    private(set) var items: [FileItem] = []
    var selection: Set<String> = []
    private(set) var columns: [Column] = []
    private(set) var activeColumnID: UUID?
    private(set) var previewItem: FileItem?
    private(set) var isLoading = false
    var error: String?
    var showHidden: Bool {
        get { AppSettings.shared.showHidden }
        set { AppSettings.shared.showHidden = newValue }
    }
    var filter = ""
    var sortOrder: [KeyPathComparator<FileRow>] = [KeyPathComparator(\FileRow.name, comparator: .localizedStandard)]
    var browserTab: BrowserTab = .servers
    /// Filter text of the Servers grid/list.
    var serverQuery = ""
    /// Folders expanded inline in the list view, and their loaded contents.
    private(set) var expanded: Set<String> = []
    private(set) var children: [String: [FileItem]] = [:]
    private(set) var back: [String] = []
    private(set) var forward: [String] = []
    var connecting: ConnectAttempt?
    var connectingServerID: UUID? { connecting?.server.id }
    /// Item whose name is being edited inline (Return, like Finder).
    var renamingPath: String?
    /// Items with an operation in flight (e.g. being deleted); drawn dimmed.
    var busyPaths: Set<String> = []
    /// Width for new Miller columns; Option-dragging a column sets it.
    var columnWidth: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: "columnWidth")
        return saved > 0 ? saved : 230
    }() {
        didSet { UserDefaults.standard.set(columnWidth, forKey: "columnWidth") }
    }

    @ObservationIgnored private var loadToken = UUID()

    init(side: PaneSide) {
        self.side = side
        let fallback = ViewMode(rawValue: UserDefaults.standard.string(forKey: "defaultViewMode") ?? "") ?? .list
        viewMode = ViewMode(rawValue: UserDefaults.standard.string(forKey: "viewMode.\(side.rawValue)") ?? "") ?? fallback
    }

    var remote: RemoteSession? { source as? RemoteSession }
    var isServers: Bool { source == nil }

    func setSource(_ source: (any FileSource)?, path: String? = nil) {
        self.source = source
        back = []; forward = []
        items = []; columns = []; selection = []; previewItem = nil; error = nil
        expanded = []; children = [:]; renamingPath = nil; busyPaths = []
        if let source { navigate(to: path ?? source.homePath, record: false) }
    }

    // MARK: Derived

    func visible(_ list: [FileItem]) -> [FileItem] {
        var rows = list.map { FileRow(item: $0) }
        if !showHidden { rows.removeAll(where: \.item.isHidden) }
        if !filter.isEmpty { rows = rows.filter { $0.name.localizedCaseInsensitiveContains(filter) } }
        rows.sort(using: sortOrder)
        let result = rows.map(\.item)
        // Folders first, like Transmit.
        return result.filter(\.isDirectory) + result.filter { !$0.isDirectory }
    }

    var visibleItems: [FileItem] { visible(items) }

    /// Flattened outline for the list view.
    var outlineRows: [FileRow] {
        var rows: [FileRow] = []
        func add(_ list: [FileItem], depth: Int) {
            for item in visible(list) {
                rows.append(FileRow(item: item, depth: depth))
                if item.isDirectory, expanded.contains(item.path), let kids = children[item.path] {
                    add(kids, depth: depth + 1)
                }
            }
        }
        add(items, depth: 0)
        return rows
    }

    func toggleExpanded(_ item: FileItem) {
        guard item.isDirectory else { return }
        if expanded.contains(item.path) {
            expanded = expanded.filter { $0 != item.path && !$0.hasPrefix(item.path + "/") }
        } else {
            expanded.insert(item.path)
            loadChildren(item.path, force: false)
        }
    }

    private func loadChildren(_ dir: String, force: Bool) {
        guard let source else { return }
        if let cached = source.cached(dir) { children[dir] = cached }
        Task {
            if let fresh = try? await source.list(dir, force: force) { children[dir] = fresh }
        }
    }

    /// Every item the list/icon views currently know about.
    private var listPool: [FileItem] { items + children.values.flatMap { $0 } }

    /// Items the user is acting on in the current view mode.
    var selectedItems: [FileItem] {
        switch viewMode {
        case .list, .icons:
            return listPool.filter { selection.contains($0.path) }
        case .columns:
            guard let column = columns.first(where: { $0.id == activeColumnID }) ?? columns.last(where: { !$0.selection.isEmpty })
            else { return [] }
            return column.items.filter { column.selection.contains($0.path) }
        }
    }

    /// What the pane currently knows to be inside `dir`.
    func listing(of dir: String) -> [FileItem] {
        if viewMode == .columns { return columns.last(where: { $0.path == dir })?.items ?? [] }
        return dir == path ? items : children[dir] ?? []
    }

    func items(for ids: Set<String>) -> [FileItem] {
        let pool = viewMode == .columns ? columns.flatMap(\.items) : listPool
        var seen = Set<String>()
        return pool.filter { ids.contains($0.path) && seen.insert($0.path).inserted }
    }

    var statusText: String {
        let count = viewMode == .columns ? (columns.last.map { visible($0.items).count } ?? 0) : visibleItems.count
        let selected = selectedItems.count
        var text = count == 1 ? "1 item" : "\(count) items"
        if selected > 0 {
            let bytes = selectedItems.filter { !$0.isDirectory }.reduce(Int64(0)) { $0 + $1.size }
            text += ", \(selected) selected"
            if bytes > 0 { text += " (\(Format.size(bytes)))" }
        }
        return text
    }

    // MARK: Navigation

    func navigate(to newPath: String, record: Bool = true) {
        guard source != nil else { return }
        let target = Path.normalize(newPath)
        if record && target != path { back.append(path); forward = [] }
        path = target
        selection = []
        previewItem = nil
        renamingPath = nil
        error = nil
        expanded = []
        children = [:]
        switch viewMode {
        case .list, .icons: loadList(force: false)
        case .columns: rebuildColumns()
        }
    }

    func goBack() {
        guard let previous = back.popLast() else { return }
        forward.append(path)
        navigate(to: previous, record: false)
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(path)
        navigate(to: next, record: false)
    }

    func goUp() {
        guard path != "/" else { return }
        let parent = Path.parent(path)
        let child = path
        navigate(to: parent)
        if viewMode != .columns { selection = [child] }
    }

    func open(_ item: FileItem) -> Bool {
        guard item.isDirectory else { return false }
        navigate(to: item.path)
        return true
    }

    func reload() {
        guard let source else { return }
        switch viewMode {
        case .list, .icons:
            source.invalidate(path)
            loadList(force: true)
            for dir in expanded { source.invalidate(dir); loadChildren(dir, force: true) }
        case .columns:
            for column in columns { source.invalidate(column.path); load(column, force: true) }
        }
    }

    /// Refreshes any visible listing of `dir` (after uploads, deletes, …).
    func refresh(_ dir: String) {
        guard let source else { return }
        source.invalidate(dir)
        if viewMode != .columns, dir == path { loadList(force: true) }
        if viewMode == .list, expanded.contains(dir) { loadChildren(dir, force: true) }
        for column in columns where column.path == dir { load(column, force: true) }
    }

    private func loadList(force: Bool) {
        guard let source else { return }
        let token = UUID()
        loadToken = token
        let target = path
        // A refresh (force) keeps showing the current items until the new listing arrives.
        if let cached = source.cached(target) { items = cached } else { if !force { items = [] }; isLoading = true }
        Task {
            do {
                let fresh = try await source.list(target, force: force)
                guard loadToken == token else { return }
                items = fresh
                selection = selection.intersection(fresh.map(\.path))
            } catch {
                guard loadToken == token else { return }
                self.error = error.localizedDescription
            }
            if loadToken == token { isLoading = false }
        }
    }

    // MARK: Columns

    private func columnRoot(for target: String) -> String {
        if let source, !source.isRemote, target.hasPrefix(source.homePath) { return source.homePath }
        return "/"
    }

    private func rebuildColumns() {
        let root = columnRoot(for: path)
        let chain = Path.chain(path).filter { $0.count >= root.count }
        columns = chain.enumerated().map { index, dir in
            let next = index + 1 < chain.count ? chain[index + 1] : nil
            return Column(path: dir, selection: next.map { [$0] } ?? [], width: columnWidth)
        }
        activeColumnID = columns.last?.id
        for column in columns { load(column, force: false) }
    }

    private func load(_ column: Column, force: Bool) {
        guard let source else { return }
        if let cached = source.cached(column.path) { column.items = cached } else { column.isLoading = true }
        Task {
            do {
                let fresh = try await source.list(column.path, force: force)
                column.items = fresh
                column.error = nil
                dropMissingSelection(in: column)
            } catch {
                column.error = error.localizedDescription
            }
            column.isLoading = false
        }
    }

    func columnSelectionChanged(_ column: Column) {
        guard let index = columns.firstIndex(where: { $0.id == column.id }) else { return }
        activeColumnID = column.id
        if index + 1 < columns.count { columns.removeSubrange((index + 1)...) }
        previewItem = nil
        path = column.path

        let selected = column.items.filter { column.selection.contains($0.path) }
        guard selected.count == 1, let item = selected.first else { return }
        if item.isDirectory {
            let next = Column(path: item.path, width: columnWidth)
            columns.append(next)
            path = item.path
            load(next, force: false)
        } else {
            previewItem = item
        }
    }

    /// After a delete (here or elsewhere): forget selected items that are gone,
    /// so a deleted folder's column doesn't stay open.
    private func dropMissingSelection(in column: Column) {
        let existing = Set(column.items.map(\.path))
        guard !column.selection.isSubset(of: existing) else { return }
        column.selection.formIntersection(existing)
        if let anchor = column.anchor, !existing.contains(anchor) { column.anchor = nil }
        if columns.contains(where: { $0.id == column.id }) { columnSelectionChanged(column) }
    }

    /// Shows a rename right away, before the server confirms it, so nothing
    /// blinks: the item, its open column, the selection and the path all move
    /// to the new name. Renaming back (new → old) undoes it.
    func renamed(_ old: String, to new: String) {
        func move(_ p: String) -> String { Path.replacingPrefix(old, with: new, in: p) ?? p }
        func move(_ list: [FileItem]) -> [FileItem] { list.map { $0.renamed(old, to: new) } }

        items = move(items)
        children = Dictionary(children.map { (move($0.key), move($0.value)) }, uniquingKeysWith: { a, _ in a })
        expanded = Set(expanded.map(move))
        selection = Set(selection.map(move))
        busyPaths = Set(busyPaths.map(move))
        if let renaming = renamingPath { renamingPath = move(renaming) }
        for column in columns {
            column.path = move(column.path)
            column.items = move(column.items)
            column.selection = Set(column.selection.map(move))
            column.anchor = column.anchor.map(move)
        }
        if let item = previewItem { previewItem = item.renamed(old, to: new) }
        path = move(path)
        back = back.map(move)
        forward = forward.map(move)
    }

    func activate(_ column: Column) {
        activeColumnID = column.id
    }

    /// Keyboard: move focus into the selected folder's column.
    func moveRight(from column: Column) -> Column? {
        guard let index = columns.firstIndex(where: { $0.id == column.id }), index + 1 < columns.count else { return nil }
        let next = columns[index + 1]
        if next.selection.isEmpty, let first = visible(next.items).first {
            next.selection = [first.path]
            columnSelectionChanged(next)
        }
        activeColumnID = next.id
        return next
    }

    /// Mouse click on a row in a column (Finder semantics for ⌘ and ⇧).
    func click(_ item: FileItem, in column: Column, command: Bool, shift: Bool) {
        if command {
            if column.selection.contains(item.path) { column.selection.remove(item.path) }
            else { column.selection.insert(item.path) }
            column.anchor = item.path
        } else if shift, let anchor = column.anchor {
            let rows = visible(column.items).map(\.path)
            if let a = rows.firstIndex(of: anchor), let b = rows.firstIndex(of: item.path) {
                column.selection = Set(rows[min(a, b)...max(a, b)])
            }
        } else {
            column.selection = [item.path]
            column.anchor = item.path
        }
        columnSelectionChanged(column)
    }

    /// Arrow up/down inside a column. Returns the newly selected path.
    func step(_ delta: Int, in column: Column) -> String? {
        let rows = visible(column.items)
        guard !rows.isEmpty else { return nil }
        let current = rows.lastIndex(where: { column.selection.contains($0.path) })
        let index = current.map { max(0, min(rows.count - 1, $0 + delta)) } ?? (delta > 0 ? 0 : rows.count - 1)
        column.selection = [rows[index].path]
        column.anchor = rows[index].path
        columnSelectionChanged(column)
        return rows[index].path
    }

    func clearSelection(in column: Column) {
        guard !column.selection.isEmpty else { activeColumnID = column.id; return }
        column.selection = []
        columnSelectionChanged(column)
    }

    func moveLeft(from column: Column) -> Column? {
        guard let index = columns.firstIndex(where: { $0.id == column.id }), index > 0 else { return nil }
        let previous = columns[index - 1]
        columnSelectionChanged(previous)
        return previous
    }
}
