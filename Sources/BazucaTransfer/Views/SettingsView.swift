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
        .frame(width: 520)
    }
}

private struct GeneralSettings: View {
    @AppStorage("leftPaneStart") private var leftStart = "last"
    @AppStorage("rightPaneStart") private var rightStart = "servers"
    @AppStorage("defaultViewMode") private var defaultView = ViewMode.list.rawValue
    @Bindable private var settings = AppSettings.shared
    @State private var importMessage: String?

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
            LabeledContent("Cyberduck:") {
                VStack(alignment: .leading, spacing: 4) {
                    Button("Import Bookmarks") {
                        let added = ServerStore.shared.importFromCyberduck()
                        importMessage = added == 0 ? "No new bookmarks found." : "Imported \(added) server\(added == 1 ? "" : "s")."
                    }
                    if let importMessage {
                        Text(importMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(20)
    }
}

private struct AppearanceSettings: View {
    @Bindable private var settings = AppSettings.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                section("Follow the system", [AppTheme.automatic])
                section("Light", AppTheme.light)
                section("Dark", AppTheme.dark)
                section("Light · Bold", AppTheme.lightBold)
                section("Dark · Bold", AppTheme.darkBold)
            }
            .padding(20)
        }
        .frame(height: 520)
    }

    private func section(_ title: String, _ themes: [AppTheme]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12) {
                ForEach(themes) { theme in
                    ThemeCard(theme: theme, isSelected: settings.themeID == theme.id)
                        .onTapGesture { settings.themeID = theme.id }
                }
            }
        }
    }
}

/// A tiny window drawn in the theme's colours.
private struct ThemeCard: View {
    let theme: AppTheme
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 6) {
            VStack(spacing: 0) {
                HStack(spacing: 3) {
                    ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0).frame(width: 5, height: 5) }
                    Spacer()
                }
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(theme.chromeStyle)
                VStack(alignment: .leading, spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.25)).frame(width: 60, height: 5)
                    RoundedRectangle(cornerRadius: 3).fill(theme.accent).frame(height: 9)
                    RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(0.25)).frame(width: 48, height: 5)
                }
                .padding(7)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(theme.background)
            }
            .frame(height: 70)
            .environment(\.colorScheme, theme.colorScheme ?? .light)
            .overlay { if theme.base == nil { autoOverlay } }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isSelected ? Theme.accent : Color.primary.opacity(0.15), lineWidth: isSelected ? 2.5 : 1)
            }
            Text(theme.name).font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
        }
        .contentShape(Rectangle())
    }

    /// Automatic shows half light, half dark.
    private var autoOverlay: some View {
        GeometryReader { geo in
            SwiftUI.Path { p in
                p.move(to: CGPoint(x: geo.size.width, y: 0))
                p.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height))
                p.addLine(to: CGPoint(x: 0, y: geo.size.height))
                p.closeSubpath()
            }
            .fill(Color(white: 0.13))
        }
    }
}

private struct TransferSettings: View {
    @AppStorage("transferConnections") private var connections = 3

    var body: some View {
        Form {
            Picker("Simultaneous transfers per server:", selection: $connections) {
                ForEach(1...6, id: \.self) { Text("\($0)").tag($0) }
            }
            Text("More connections make many small files faster. Some hosts limit how many connections you can open.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
    }
}

private struct AdvancedSettings: View {
    var body: some View {
        Form {
            LabeledContent("Connection logs:") {
                Button("Show in Finder") {
                    try? FileManager.default.createDirectory(at: ConnectionLog.directory, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ConnectionLog.directory)
                }
            }
            Text("Logs record the conversation with each server. Passwords are never written.")
                .font(.caption)
                .foregroundStyle(.secondary)
            LabeledContent("Download cache:") {
                Button("Empty") {
                    let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("Bazuca Transfer")
                    try? FileManager.default.removeItem(at: cache)
                }
            }
        }
        .padding(20)
    }
}
