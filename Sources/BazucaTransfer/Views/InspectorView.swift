import BazucaDesign
import SwiftUI

/// Right-hand inspector for the active pane's selection: info and permissions.
struct InspectorView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz

    var body: some View {
        let pane = app.activePane
        let items = pane.isServers ? [] : pane.selectedItems
        VStack(spacing: 0) {
            if items.isEmpty {
                VStack(spacing: BZ.Space.s2) {
                    Image(systemName: "doc").font(.system(size: BZ.Space.s8)).foregroundStyle(bz.text3)
                    Text("No selection").font(BZ.Font.title3).foregroundStyle(bz.text)
                    Text("Select a file or folder to see its details.")
                        .font(BZ.Font.callout)
                        .foregroundStyle(bz.text2)
                        .multilineTextAlignment(.center)
                }
                .padding(BZ.Space.s6)
                .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: BZ.Space.s4) {
                        Summary(items: items, isLocal: pane.source is LocalSource)
                        Rectangle().fill(bz.separator).frame(height: 1)
                        PermissionsEditor(items: items, pane: pane)
                            .id(items.map(\.path).joined())
                    }
                    .padding(BZ.Space.s4)
                }
            }
        }
    }
}

private struct Summary: View {
    let items: [FileItem]
    let isLocal: Bool
    @Environment(\.bz) private var bz

    var body: some View {
        let first = items[0]
        VStack(spacing: BZ.Space.s3) {
            if items.count == 1 {
                FileIcon(item: first, local: isLocal, size: BZ.Space.s16 + BZ.Space.s2)
                Text(first.name)
                    .font(BZ.Font.headline)
                    .foregroundStyle(bz.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
            } else {
                Image(systemName: "doc.on.doc.fill").font(.system(size: BZ.Space.s10)).foregroundStyle(bz.text2)
                Text("\(items.count) Items").font(BZ.Font.headline).foregroundStyle(bz.text)
            }
            Grid(alignment: .leading, horizontalSpacing: BZ.Space.s2, verticalSpacing: BZ.Space.s1 + BZ.Space.s05) {
                if items.count == 1 {
                    row("Kind", first.kindDescription)
                    if !first.isDirectory { row("Size", "\(Format.size(first.size)) (\(first.size.formatted()) bytes)") }
                    row("Modified", Format.date(first.modified))
                    row("Where", Path.parent(first.path), mono: true)
                } else {
                    let bytes = items.filter { !$0.isDirectory }.reduce(Int64(0)) { $0 + $1.size }
                    row("Size", Format.size(bytes))
                    row("Where", Path.parent(first.path), mono: true)
                }
            }
            .font(BZ.Font.callout)
        }
    }

    @ViewBuilder private func row(_ label: String, _ value: String, mono: Bool = false) -> some View {
        GridRow {
            Text(label).foregroundStyle(bz.text2).gridColumnAlignment(.trailing)
            Text(value)
                .font(mono ? BZ.Font.mono : BZ.Font.callout)
                .foregroundStyle(bz.text)
                .monospacedDigit()
                .lineLimit(3)
                .truncationMode(.middle)
                .textSelection(.enabled)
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
    @Environment(\.bz) private var bz

    private let classes = ["User", "Group", "World"]
    private let rights = ["Read", "Write", "Execute"]

    var body: some View {
        VStack(alignment: .leading, spacing: BZ.Space.s3) {
            BZSectionTitle("Permissions")
            if let mode {
                Grid(horizontalSpacing: BZ.Space.s3, verticalSpacing: BZ.Space.s1) {
                    GridRow {
                        Text("")
                        ForEach(rights, id: \.self) { Text($0).font(BZ.Font.caption).foregroundStyle(bz.text2) }
                    }
                    ForEach(0..<3, id: \.self) { who in
                        GridRow {
                            Text(classes[who]).font(BZ.Font.callout).foregroundStyle(bz.text2)
                                .gridColumnAlignment(.trailing)
                            ForEach(0..<3, id: \.self) { what in
                                let bit = 1 << (8 - (who * 3 + what))
                                Toggle(isOn: Binding(get: { mode & bit != 0 }, set: { _ in set(mode ^ bit) })) { EmptyView() }
                                    .toggleStyle(BZCheckboxStyle())
                                    .help("\(rights[what]) for \(classes[who].lowercased())")
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
                HStack(spacing: BZ.Space.s2) {
                    Text("Octal").font(BZ.Font.callout).foregroundStyle(bz.text2)
                    TextField("", text: $octalText)
                        .bzField(mono: true)
                        .frame(width: BZ.Space.s16)
                        .onSubmit {
                            if let value = Int(octalText, radix: 8), value <= 0o777 { set(value) }
                        }
                    Spacer()
                    Button("Apply") { app.chmod(items, mode: mode, in: pane); original = mode }
                        .buttonStyle(BZButtonStyle(.primary))
                        .disabled(mode == original && items.count == 1)
                }
            } else {
                Text(pane.remote != nil ? "This server doesn’t report permissions." : "Loading…")
                    .font(BZ.Font.caption).foregroundStyle(bz.text3)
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
