import BazucaDesign
import BazucaUpdate
import SwiftUI

struct SettingsView: View {
    /// Reopens on the tab used last.
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings()
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag("general")
            AppearanceSettings()
                .tabItem { Label("Appearance", systemImage: "paintpalette") }
                .tag("appearance")
            TransferSettings()
                .tabItem { Label("Transfers", systemImage: "arrow.up.arrow.down") }
                .tag("transfers")
            AdvancedSettings()
                .tabItem { Label("Advanced", systemImage: "wrench.and.screwdriver") }
                .tag("advanced")
        }
        .frame(width: sheetWidth)
    }
}

private struct GeneralSettings: View {
    @AppStorage("leftPaneStart") private var leftStart = "last"
    @AppStorage("rightPaneStart") private var rightStart = "servers"
    @AppStorage("defaultViewMode") private var defaultView = ViewMode.list.rawValue
    @Bindable private var settings = AppSettings.shared
    @State private var importMessage: String?
    /// Same key as Updater.checksAutomatically.
    @AppStorage("updatesCheckAutomatically") private var checkUpdates = true
    @Environment(\.bz) private var bz

    var body: some View {
        Form {
            Picker("Windows open with:", selection: $leftStart) {
                Text("Last Folder").tag("last")
                Text("Home").tag("home")
                Text("Desktop").tag("desktop")
                Text("Downloads").tag("downloads")
            }
            Picker("and:", selection: $rightStart) {
                Text("Servers").tag("servers")
                Text("Quick Connect").tag("quickConnect")
                Text("This Mac").tag("local")
            }
            Picker("Default view:", selection: $defaultView) {
                ForEach(ViewMode.allCases, id: \.self) { Text($0.title).tag($0.rawValue) }
            }
            Toggle("Show hidden files", isOn: $settings.showHidden)
            LabeledContent("Updates:") {
                VStack(alignment: .leading, spacing: BZ.Space.s1) {
                    Toggle("Check for updates automatically", isOn: $checkUpdates)
                    HStack(spacing: BZ.Space.s2) {
                        Button("Check Now") { Task { await Updater.shared.check(userInitiated: true) } }
                        Text(Updater.shared.currentVersionText)
                            .font(BZ.Font.caption)
                            .foregroundStyle(bz.text2)
                    }
                }
            }
            LabeledContent("Cyberduck:") {
                VStack(alignment: .leading, spacing: BZ.Space.s1) {
                    Button("Import Bookmarks") {
                        let added = ServerStore.shared.importFromCyberduck()
                        importMessage = added == 0 ? "No new bookmarks found." : "Imported \(added) server\(added == 1 ? "" : "s")."
                    }
                    if let importMessage {
                        Text(importMessage).font(BZ.Font.caption).foregroundStyle(bz.text2)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AppearanceSettings: View {
    @Bindable private var settings = AppSettings.shared
    @Environment(\.bz) private var bz

    var body: some View {
        VStack(alignment: .leading, spacing: BZ.Space.s3) {
            Text("Appearance").font(BZ.Font.title3).foregroundStyle(bz.text)
            HStack(spacing: BZ.Space.s4) {
                ForEach(Appearance.allCases) { appearance in
                    Button { settings.appearance = appearance } label: {
                        AppearanceCard(appearance: appearance, isSelected: settings.appearance == appearance)
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("Automatic follows the light or dark setting of macOS.")
                .font(BZ.Font.caption)
                .foregroundStyle(bz.text2)
        }
        .padding(BZ.Space.s6)
    }
}

/// A tiny window drawn with the Pólvora palette it stands for.
private struct AppearanceCard: View {
    let appearance: Appearance
    let isSelected: Bool
    @Environment(\.bz) private var bz

    var body: some View {
        VStack(spacing: BZ.Space.s2) {
            Group {
                switch appearance {
                case .light: preview(.light)
                case .dark: preview(.dark)
                case .automatic:
                    // Half light, half dark.
                    preview(.light).overlay {
                        preview(.dark).mask {
                            GeometryReader { geo in
                                SwiftUI.Path { p in
                                    p.move(to: CGPoint(x: geo.size.width, y: 0))
                                    p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height))
                                    p.addLine(to: CGPoint(x: 0, y: geo.size.height))
                                    p.closeSubpath()
                                }
                            }
                        }
                    }
                }
            }
            .frame(height: 80)
            .clipShape(RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous)
                    .strokeBorder(isSelected ? bz.accent : bz.borderStrong, lineWidth: isSelected ? 2 : 1)
            }
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous)
                        .stroke(bz.focusRing, lineWidth: 3).padding(-1.5)
                }
            }
            Text(appearance.title)
                .font(isSelected ? BZ.Font.callout.weight(.semibold) : BZ.Font.callout)
                .foregroundStyle(isSelected ? bz.text : bz.text2)
        }
        .contentShape(Rectangle())
    }

    private func preview(_ palette: BZPalette) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: BZ.Space.s05 + 1) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(palette.fillTrack).frame(width: 5, height: 5) }
                Spacer()
            }
            .padding(.horizontal, BZ.Space.s2)
            .frame(height: BZ.Space.s5)
            .background(palette.bgWindow)
            VStack(alignment: .leading, spacing: BZ.Space.s1) {
                Capsule().fill(palette.text3).frame(width: 60, height: 5)
                RoundedRectangle(cornerRadius: BZ.Radius.xs / 2).fill(palette.selection).frame(height: 9)
                Capsule().fill(palette.text3).frame(width: 48, height: 5)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: BZ.Radius.xs / 2).fill(palette.accent).frame(width: 30, height: 9)
            }
            .padding(BZ.Space.s2)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(palette.bgContent)
        }
    }
}

private struct TransferSettings: View {
    @AppStorage("transferConnections") private var connections = 3
    @Environment(\.bz) private var bz

    var body: some View {
        Form {
            Picker("Simultaneous transfers per server:", selection: $connections) {
                ForEach(1...6, id: \.self) { Text("\($0)").tag($0) }
            }
            Text("More connections make many small files faster. Some hosts limit how many connections you can open.")
                .font(BZ.Font.caption)
                .foregroundStyle(bz.text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct AdvancedSettings: View {
    @Environment(\.bz) private var bz

    var body: some View {
        Form {
            LabeledContent("Connection logs:") {
                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(at: ConnectionLog.directory, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ConnectionLog.directory)
                }
            }
            Text("Logs record the conversation with each server. Passwords are never written.")
                .font(BZ.Font.caption)
                .foregroundStyle(bz.text2)
            LabeledContent("Download cache:") {
                Button("Empty") {
                    let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("Bazuca Transfer")
                    try? FileManager.default.removeItem(at: cache)
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}
