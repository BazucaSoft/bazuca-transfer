import BazucaDesign
import BazucaUpdate
import SwiftUI

/// The Activity popover shown from the toolbar's transfers button.
struct ActivityPopover: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz

    var body: some View {
        let transfers = app.transfers
        VStack(spacing: 0) {
            HStack(spacing: BZ.Space.s2) {
                Image(systemName: "arrow.up.arrow.down").foregroundStyle(bz.text2)
                Text("Activity").font(BZ.Font.title3).foregroundStyle(bz.text)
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
                    .buttonStyle(BZButtonStyle(.secondary))
                    .controlSize(.small)
                    .disabled(transfers.tasks.allSatisfy(\.isActive))
            }
            .padding(.horizontal, BZ.Space.s4)
            .padding(.vertical, BZ.Space.s3)

            Rectangle().fill(bz.separator).frame(height: 1)

            if transfers.tasks.isEmpty {
                VStack(spacing: BZ.Space.s2) {
                    Image(systemName: "tray").font(.system(size: BZ.Space.s8)).foregroundStyle(bz.text3)
                    Text("No activity").font(BZ.Font.headline).foregroundStyle(bz.text2)
                    Text("Drag files from Finder onto a server to upload them.")
                        .font(BZ.Font.caption).foregroundStyle(bz.text3)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, BZ.Space.s10)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(transfers.tasks) { task in
                            ActivityRow(task: task)
                            Rectangle().fill(bz.separator).frame(height: 1).padding(.leading, BZ.Space.s12 + BZ.Space.s1 + BZ.Space.s05)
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
    @Environment(\.bz) private var bz
    let task: TransferTask

    var body: some View {
        HStack(alignment: .top, spacing: BZ.Space.s3) {
            ZStack(alignment: .bottomTrailing) {
                FileIcon(item: FileItem(name: task.name, path: "/" + task.name, isDirectory: task.fileCount > 1),
                         local: false, size: BZ.Size.avatar + BZ.Space.s05)
                Image(systemName: badge)
                    .font(BZ.Font.caption.weight(.black))
                    .foregroundStyle(tint)
                    .frame(width: BZ.Size.iconMd, height: BZ.Size.iconMd)
                    .background(Circle().fill(soft))
                    .background(Circle().fill(bz.surface1))
                    .offset(x: BZ.Space.s1, y: BZ.Space.s1)
            }
            .frame(width: BZ.Size.avatar + BZ.Space.s05, height: BZ.Size.avatar + BZ.Space.s05)

            VStack(alignment: .leading, spacing: BZ.Space.s1) {
                Text(headline).font(BZ.Font.headline).foregroundStyle(bz.text).lineLimit(1)
                if task.state == .running || task.state == .queued {
                    BZProgressBar(value: task.fraction)
                }
                Text(detail)
                    .font(BZ.Font.caption)
                    .foregroundStyle(isFailure ? bz.danger : bz.text2)
                    .lineLimit(2)
                    .monospacedDigit()
            }

            Button {
                if task.isActive { task.cancel() } else { app.transfers.remove(task) }
            } label: {
                Image(systemName: task.isActive ? "xmark.circle.fill" : "minus.circle")
                    .font(.system(size: BZ.Size.iconMd))
                    .frame(width: BZ.Size.hitMin, height: BZ.Size.hitMin)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(bz.text3)
            .help(task.isActive ? "Stop" : "Remove")
        }
        .padding(.horizontal, BZ.Space.s4)
        .padding(.vertical, BZ.Space.s3)
    }

    private var isFailure: Bool { if case .failed = task.state { true } else { false } }

    /// Amber while running, green when done (the badge symbol says which way it went).
    private var tint: Color {
        switch task.state {
        case .done: bz.success
        case .failed: bz.danger
        case .cancelled: bz.text3
        default: bz.accentText
        }
    }

    private var soft: Color {
        switch task.state {
        case .done: bz.successSoft
        case .failed: bz.dangerSoft
        case .cancelled: bz.fillPressed
        default: bz.accentSoft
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
    @Environment(\.bz) private var bz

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
                        Circle().stroke(bz.fillTrack, lineWidth: 2.2)
                        Circle()
                            .trim(from: 0, to: max(0.03, transfers.overallFraction))
                            .stroke(bz.accent, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .animation(.linear(duration: BZ.Motion.base), value: transfers.overallFraction)
                    }
                    .frame(width: BZ.Size.iconMd, height: BZ.Size.iconMd)
                }
            } else {
                Label("Activity", systemImage: "arrow.up.arrow.down")
            }
        }
        .help("Activity")
        .popover(isPresented: $app.showActivity, arrowEdge: .bottom) {
            ActivityPopover().environment(app).bazucaTheme()
        }
    }
}

/// Floating glass cards at the bottom of the window: running transfers,
/// deletes and moves, and a short confirmation when they finish.
struct ActivityHUD: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let transfers = app.transfers
        VStack(alignment: .trailing, spacing: BZ.Space.s2) {
            UpdateCard(updater: Updater.shared, appName: "Bazuca Transfer") { release in
                Task { await app.installUpdate(release) }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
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
        .animation(BZ.Motion.spring, value: app.operations.map(\.id))
        .animation(BZ.Motion.spring, value: transfers.current?.id)
        .animation(BZ.Motion.spring, value: app.toast)
        .animation(BZ.Motion.spring, value: Updater.shared.dismissed)
        .onChange(of: transfers.activeCount, initial: true) { _, count in
            NSApp.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
        }
    }
}

/// Circular progress with the direction arrow inside.
private struct ProgressRing: View {
    let fraction: Double
    let tint: Color
    let track: Color
    let ink: Color
    let symbol: String

    var body: some View {
        ZStack {
            Circle().stroke(track, lineWidth: 3)
            Circle()
                .trim(from: 0, to: max(0.02, fraction))
                .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: BZ.Motion.base), value: fraction)
            Image(systemName: symbol)
                .font(BZ.Font.caption.weight(.bold))
                .foregroundStyle(ink)
        }
        .frame(width: BZ.Size.avatar + BZ.Space.s05, height: BZ.Size.avatar + BZ.Space.s05)
    }
}

private struct TransferCard: View {
    let task: TransferTask
    let others: Int
    let overall: Double
    @Environment(\.bz) private var bz

    var body: some View {
        let upload = task.direction == .upload
        HStack(spacing: BZ.Space.s3) {
            ProgressRing(fraction: overall, tint: bz.accent, track: bz.fillTrack, ink: bz.accentText,
                         symbol: upload ? "arrow.up" : "arrow.down")
            VStack(alignment: .leading, spacing: BZ.Space.s05) {
                HStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
                    Text(title)
                        .font(BZ.Font.headline)
                        .foregroundStyle(bz.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: BZ.Space.s1)
                    Text("\(Int((overall * 100).rounded()))%")
                        .font(BZ.Font.callout.weight(.semibold))
                        .foregroundStyle(bz.accentText)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                Text(detail)
                    .font(BZ.Font.caption)
                    .foregroundStyle(bz.text2)
                    .lineLimit(1)
                    .monospacedDigit()
            }
            if others > 0 {
                BZBadge("+\(others)")
                    .help("\(others) more in the queue")
            }
            Button { task.cancel() } label: {
                Image(systemName: "xmark")
                    .font(BZ.Font.caption.weight(.bold))
                    .frame(width: BZ.Size.hitMin, height: BZ.Size.hitMin)
                    .background(bz.fillPressed, in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(bz.text2)
            .help("Stop")
        }
        .padding(.leading, BZ.Space.s3)
        .padding(.trailing, BZ.Space.s3)
        .padding(.vertical, BZ.Space.s3)
        .frame(width: 420)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: BZ.Radius.xl, style: .continuous))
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
    @Environment(\.bz) private var bz

    var body: some View {
        let destructive = operation.symbol == "trash"
        HStack(spacing: BZ.Space.s3) {
            BZIconTile(symbol: operation.symbol,
                       tint: destructive ? bz.danger : bz.accentText, soft: destructive ? bz.dangerSoft : bz.accentSoft)
            VStack(alignment: .leading, spacing: BZ.Space.s1 + BZ.Space.s05) {
                Text(operation.title)
                    .font(BZ.Font.headline)
                    .foregroundStyle(bz.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .contentTransition(.numericText())
                if operation.names.count > 1 {
                    BZProgressBar(value: operation.fraction)
                }
            }
            Spacer(minLength: BZ.Space.s1)
            if operation.names.count <= 1 { ProgressView().controlSize(.small) }
        }
        .padding(.horizontal, BZ.Space.s3 + BZ.Space.s05)
        .padding(.vertical, BZ.Space.s3)
        .frame(width: 420)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: BZ.Radius.xl, style: .continuous))
    }
}

private struct ToastCard: View {
    let toast: Toast
    @Environment(\.bz) private var bz

    var body: some View {
        BZToast(symbol: toast.symbol, text: toast.text, tint: bz.success, soft: bz.successSoft)
    }
}
