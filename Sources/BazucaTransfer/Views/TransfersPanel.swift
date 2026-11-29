import SwiftUI

/// The Activity popover shown from the toolbar's transfers button.
struct ActivityPopover: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let transfers = app.transfers
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.arrow.down").foregroundStyle(.blue)
                Text("Activity").font(.system(size: 13, weight: .semibold))
                Spacer()
                Menu {
                    Button("Clear Finished") { transfers.clearFinished() }
                    Button("Show Connection Logs") { NSWorkspace.shared.open(ConnectionLog.directory) }
                } label: {
                    Image(systemName: "gearshape")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.visible)
                .fixedSize()
                Button("Clear") { transfers.clearFinished() }
                    .controlSize(.small)
                    .disabled(transfers.tasks.allSatisfy(\.isActive))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)

            Divider()

            if transfers.tasks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 28)).foregroundStyle(.tertiary)
                    Text("No Activity").font(.headline).foregroundStyle(.secondary)
                    Text("Drag files from Finder onto a server to upload them.")
                        .font(.caption).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 36)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(transfers.tasks) { task in
                            ActivityRow(task: task)
                            Divider().padding(.leading, 54)
                        }
                    }
                }
                .frame(maxHeight: 380)
            }
        }
        .frame(width: 420)
    }
}

private struct ActivityRow: View {
    @Environment(AppModel.self) private var app
    let task: TransferTask

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                FileIcon(item: FileItem(name: task.name, path: "/" + task.name, isDirectory: task.fileCount > 1),
                         local: false, size: 30)
                Image(systemName: badge)
                    .font(.system(size: 8, weight: .black))
                    .foregroundStyle(.white)
                    .frame(width: 15, height: 15)
                    .background(Circle().fill(tint))
                    .offset(x: 4, y: 3)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 4) {
                Text(headline).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                if task.state == .running || task.state == .queued {
                    ProgressView(value: task.fraction).progressViewStyle(.linear).tint(tint)
                }
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(isFailure ? Color.red : Color.secondary)
                    .lineLimit(2)
                    .monospacedDigit()
            }

            Button {
                if task.isActive { task.cancel() } else { app.transfers.remove(task) }
            } label: {
                Image(systemName: task.isActive ? "xmark.circle.fill" : "minus.circle")
                    .font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(task.isActive ? "Stop" : "Remove")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var isFailure: Bool { if case .failed = task.state { true } else { false } }

    private var tint: Color {
        switch task.state {
        case .done: .green
        case .failed: .red
        case .cancelled: .gray
        default: task.direction == .upload ? .blue : .purple
        }
    }

    private var badge: String {
        switch task.state {
        case .done: "checkmark"
        case .failed: "exclamationmark"
        case .cancelled: "xmark"
        default: task.direction == .upload ? "arrow.up" : "arrow.down"
        }
    }

    private var headline: String {
        let target = "“\(Path.name(task.destination))”"
        let verb: String
        switch (task.state, task.direction) {
        case (.done, .upload): verb = "Uploaded"
        case (.done, .download): verb = "Downloaded"
        case (_, .upload): verb = "Uploading"
        case (_, .download): verb = "Downloading"
        }
        if task.fileCount > 1 {
            let shown = task.state == .done ? task.fileCount : min(task.filesDone + 1, task.fileCount)
            return "\(verb) \(shown) of \(task.fileCount) to \(target)"
        }
        return "\(verb) \(task.name)"
    }

    private var detail: String {
        switch task.state {
        case .queued: return "Waiting…"
        case .running:
            var text = "\(Format.size(task.doneBytes)) of \(Format.size(task.totalBytes))"
            let speed = task.bytesPerSecond
            if speed > 0 {
                let remaining = Double(task.totalBytes - task.doneBytes) / speed
                text += " — \(Format.duration(remaining)) — \(Format.size(Int64(speed)))/s"
            }
            if task.fileCount > 1 { text += "\n\(task.currentFile)" }
            return text
        case .done:
            let seconds = (task.finishedAt ?? Date()).timeIntervalSince(task.startedAt ?? Date())
            return "\(Format.size(task.totalBytes)) in \(Format.duration(seconds)) — \(task.serverName)"
        case .cancelled: return "Stopped"
        case let .failed(message): return message
        }
    }
}

/// Toolbar button: blue arrows, or a progress ring while transfers run.
struct ActivityToolbarButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        let transfers = app.transfers
        Button {
            app.showActivity.toggle()
        } label: {
            if transfers.activeCount > 0 {
                Label {
                    Text("Activity")
                } icon: {
                    ZStack {
                        Circle().stroke(Color.blue.opacity(0.25), lineWidth: 2.2)
                        Circle()
                            .trim(from: 0, to: max(0.03, transfers.overallFraction))
                            .stroke(Color.blue, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: 0.2), value: transfers.overallFraction)
                    }
                    .frame(width: 15, height: 15)
                }
            } else {
                Label("Activity", systemImage: "arrow.up.arrow.down")
                    .foregroundStyle(.blue)
            }
        }
        .help("Activity")
        .popover(isPresented: $app.showActivity, arrowEdge: .bottom) {
            ActivityPopover().environment(app)
        }
    }
}

/// Floating glass cards at the bottom of the window: running transfers,
/// deletes and moves, and a short confirmation when they finish.
struct ActivityHUD: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let transfers = app.transfers
        VStack(spacing: 8) {
            ForEach(app.operations) { operation in
                OperationCard(operation: operation)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let task = transfers.current {
                TransferCard(task: task, others: transfers.activeCount - 1, overall: transfers.overallFraction)
                    .onTapGesture { app.showActivity = true }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if let toast = app.toast {
                ToastCard(toast: toast)
                    .id(toast.id)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0.2), value: app.operations.map(\.id))
        .animation(.spring(duration: 0.35, bounce: 0.2), value: transfers.current?.id)
        .animation(.spring(duration: 0.35, bounce: 0.2), value: app.toast)
        .onChange(of: transfers.activeCount, initial: true) { _, count in
            NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
        }
    }
}

/// Circular progress with the direction arrow inside.
private struct ProgressRing: View {
    let fraction: Double
    let tint: Color
    let symbol: String

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.22), lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.02, fraction))
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.25), value: fraction)
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
        }
        .frame(width: 30, height: 30)
    }
}

private struct TransferCard: View {
    let task: TransferTask
    let others: Int
    let overall: Double

    var body: some View {
        let upload = task.direction == .upload
        let tint: Color = upload ? .blue : .purple
        HStack(spacing: 12) {
            ProgressRing(fraction: overall, tint: tint, symbol: upload ? "arrow.up" : "arrow.down")
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    Text("\(Int((overall * 100).rounded()))%")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(tint)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .monospacedDigit()
            }
            if others > 0 {
                Text("+\(others)")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.primary.opacity(0.1), in: Capsule())
                    .help("\(others) more in the queue")
            }
            Button { task.cancel() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(Color.primary.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Stop")
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .padding(.vertical, 9)
        .frame(width: 420)
        .glassEffect(.regular, in: Capsule())
        .help("Click to show all activity")
    }

    private var title: String {
        let name = task.fileCount > 1 && !task.currentFile.isEmpty ? task.currentFile : task.name
        let verb = task.direction == .upload ? "Uploading" : "Downloading"
        if task.fileCount > 1 {
            return "\(verb) \(min(task.filesDone + 1, task.fileCount)) of \(task.fileCount) · \(name)"
        }
        return "\(verb) \(name)"
    }

    private var detail: String {
        var parts = ["\(Format.size(task.doneBytes)) of \(Format.size(task.totalBytes))"]
        let speed = task.bytesPerSecond
        if speed > 0 {
            parts.append("\(Format.size(Int64(speed)))/s")
            let remaining = Double(task.totalBytes - task.doneBytes) / speed
            if remaining >= 1 { parts.append("\(Format.duration(remaining)) left") }
        }
        parts.append(task.direction == .upload ? "to \(task.serverName)" : "from \(task.serverName)")
        return parts.joined(separator: " · ")
    }
}

private struct OperationCard: View {
    let operation: FileOperation

    var body: some View {
        let destructive = operation.symbol == "trash"
        let tint: Color = destructive ? .red : Theme.accent
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(tint.opacity(0.15))
                Image(systemName: operation.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 5) {
                Text(operation.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.numericText())
                if operation.names.count > 1 {
                    ProgressView(value: operation.fraction).progressViewStyle(.linear).tint(tint)
                }
            }
            Spacer(minLength: 4)
            if operation.names.count <= 1 { ProgressView().controlSize(.small) }
        }
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .padding(.vertical, 9)
        .frame(width: 420)
        .glassEffect(.regular, in: Capsule())
    }
}

private struct ToastCard: View {
    let toast: Toast

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: toast.symbol)
                .font(.system(size: 16, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .green)
            Text(toast.text)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.leading, 12)
        .padding(.trailing, 16)
        .padding(.vertical, 9)
        .frame(maxWidth: 420)
        .fixedSize(horizontal: true, vertical: false)
        .glassEffect(.regular, in: Capsule())
    }
}
