import SwiftUI

/// Right-hand inspector for the active pane's selection: info and permissions.
struct InspectorView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let pane = app.activePane
        let items = pane.isServers ? [] : pane.selectedItems
        VStack(spacing: 0) {
            if items.isEmpty {
                ContentUnavailableView("No Selection", systemImage: "doc",
                                       description: Text("Select a file or folder to see its details."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 16) {
                        Summary(items: items, isLocal: pane.source is LocalSource)
                        Divider()
                        PermissionsEditor(items: items, pane: pane)
                            .id(items.map(\.path).joined())
                    }
                    .padding(14)
                }
            }
        }
    }
}

private struct Summary: View {
    let items: [FileItem]
    let isLocal: Bool

    var body: some View {
        let first = items[0]
        VStack(spacing: 10) {
            if items.count == 1 {
                FileIcon(item: first, local: isLocal, size: 72)
                Text(first.name)
                    .font(.system(size: 13, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            } else {
                Image(systemName: "doc.on.doc.fill").font(.system(size: 40)).foregroundStyle(.secondary)
                Text("\(items.count) Items").font(.system(size: 13, weight: .semibold))
            }
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 5) {
                if items.count == 1 {
                    row("Kind", first.kindDescription)
                    if !first.isDirectory { row("Size", "\(Format.size(first.size)) (\(first.size.formatted()) bytes)") }
                    row("Modified", Format.date(first.modified))
                    row("Where", Path.parent(first.path))
                } else {
                    let bytes = items.filter { !$0.isDirectory }.reduce(Int64(0)) { $0 + $1.size }
                    row("Size", Format.size(bytes))
                    row("Where", Path.parent(first.path))
                }
            }
            .font(.system(size: 11.5))
        }
    }

    @ViewBuilder private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).lineLimit(3).truncationMode(.middle).textSelection(.enabled)
        }
    }
}

/// Read / Write / Execute grid, octal field and Apply — sends CHMOD for remote files.
private struct PermissionsEditor: View {
    @Environment(AppModel.self) private var app
    let items: [FileItem]
    let pane: PaneModel
    @State private var mode: Int?
    @State private var original: Int?
    @State private var octalText = ""

    private let classes = ["User", "Group", "World"]
    private let rights = ["Read", "Write", "Execute"]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Permissions").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            if let mode {
                Grid(horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text("")
                        ForEach(rights, id: \.self) { Text($0).font(.system(size: 10.5)).foregroundStyle(.secondary) }
                    }
                    ForEach(0..<3, id: \.self) { who in
                        GridRow {
                            Text(classes[who]).font(.system(size: 11.5)).foregroundStyle(.secondary)
                                .gridColumnAlignment(.trailing)
                            ForEach(0..<3, id: \.self) { what in
                                let bit = 1 << (8 - (who * 3 + what))
                                PermissionDot(isOn: mode & bit != 0, kind: what) {
                                    set(mode ^ bit)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                HStack {
                    Text("Octal").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    TextField("", text: $octalText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 56)
                        .font(.system(size: 12, design: .monospaced))
                        .onSubmit {
                            if let value = Int(octalText, radix: 8), value <= 0o777 { set(value) }
                        }
                    Spacer()
                    Button("Apply") { app.chmod(items, mode: mode, in: pane); original = mode }
                        .disabled(mode == original && items.count == 1)
                }
            } else {
                Text(pane.remote != nil ? "This server doesn’t report permissions." : "Loading…")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .task {
            guard let source = pane.source, let first = items.first else { return }
            let value = await source.permissions(of: first)
            mode = value
            original = value
            octalText = value.map(Permissions.octal) ?? ""
        }
    }

    private func set(_ value: Int) {
        mode = value
        octalText = Permissions.octal(value)
    }
}

private struct PermissionDot: View {
    let isOn: Bool
    let kind: Int
    let toggle: () -> Void

    private var color: Color { [Color.green, .orange, .red][kind] }

    var body: some View {
        Button(action: toggle) {
            ZStack {
                Circle().fill(isOn ? color : Color.primary.opacity(0.1))
                if isOn {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .black)).foregroundStyle(.white)
                }
            }
            .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
    }
}
