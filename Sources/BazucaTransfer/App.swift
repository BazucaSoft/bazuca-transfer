import AppKit
import BazucaDesign
import BazucaUpdate
import SwiftUI

@main
struct BazucaTransferApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup(id: "browser") {
            WindowRoot()
        }
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 1280, height: 780)
        .commands { AppCommands() }

        Settings {
            SettingsView()
                .bazucaTheme()
        }

        Window("About Bazuca Transfer", id: "about") {
            AboutView()
                .bazucaTheme()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .restorationBehavior(.disabled)
        .commandsRemoved()
    }
}

extension Updater {
    static let shared = Updater(repository: "BazucaSoft/bazuca-transfer", assetName: "Bazuca-Transfer.zip")
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // swift run: no app bundle, so take the fonts from the source tree.
        BZ.registerFonts(in: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().appendingPathComponent("../../Design/Polvora/Fonts").standardized)
        #else
        if let resources = Bundle.main.resourceURL { BZ.registerFonts(in: resources.appendingPathComponent("Fonts")) }
        #endif
        // Needed when launched as a bare executable (swift run).
        NSApp.setActivationPolicy(.regular)
        AppSettings.shared.applyAppearance()
        Updater.shared.checkInBackground()
        NSApp.activate(ignoringOtherApps: true)
        NSWindow.allowsAutomaticWindowTabbing = true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated { FileDrag.cancelPending() }
        return .terminateNow
    }
}

extension FocusedValues {
    @Entry var appModel: AppModel?
}

/// One browser window (or tab): two panes plus the optional inspector.
struct WindowRoot: View {
    @State private var app = AppModel()

    var body: some View {
        ContentView()
            .environment(app)
            .focusedSceneValue(\.appModel, app)
            .bazucaTheme()
            // Below Pólvora's 720 × 480 on purpose: small enough to tile to a quarter of a laptop screen.
            .frame(minWidth: 600, minHeight: 400)
    }
}

struct ContentView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.bz) private var bz

    var body: some View {
        @Bindable var app = app
        panes
            .overlay(alignment: .bottomTrailing) {
                ActivityHUD()
                    .padding(.bottom, BZ.Size.statusbarHeight + BZ.Space.s3)
                    .padding(.trailing, BZ.Space.s4)
            }
            .overlay { DialogOverlay() }
            .background(bz.bgWindow.ignoresSafeArea())
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .navigationTitle(app.windowTitle)
            .inspector(isPresented: $app.showInspector) {
                InspectorView()
                    .inspectorColumnWidth(min: 250, ideal: 280, max: 380)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Picker("Layout", selection: $app.layout) {
                        ForEach(PaneLayout.allCases, id: \.self) { layout in
                            Label(layout.title, systemImage: layout.symbol).tag(layout)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelStyle(.iconOnly)
                    .help("Show one pane or both")
                }
                ToolbarSpacer(.fixed)
                ToolbarItemGroup(placement: .primaryAction) {
                    if app.canSendBetweenPanes {
                        let downloading = app.activePane.remote != nil
                        Button {
                            app.sendToOtherPane(app.activePane.selectedItems, from: app.activePane)
                        } label: {
                            Label(downloading ? "Download" : "Upload",
                                  systemImage: downloading ? "arrow.down.circle" : "arrow.up.circle")
                        }
                        .help(downloading ? "Download Selection" : "Upload Selection")
                        .disabled(app.activePane.selectedItems.isEmpty)
                    }
                    ActivityToolbarButton()
                    Button {
                        app.showInspector.toggle()
                    } label: {
                        Label("Inspector", systemImage: "info.circle")
                    }
                    .help("Show Inspector")
                }
            }
            .searchable(text: Binding(get: { app.activePane.filter }, set: { app.activePane.filter = $0 }),
                        placement: .toolbar,
                        prompt: app.activePane.remote != nil ? "Remote" : "Local")
        .sheet(item: $app.editingServer) { server in ServerEditor(server: server) }
        .sheet(item: $app.passwordRequest) { request in PasswordSheet(request: request) }
        .sheet(item: $app.goToFolder) { request in
            NameSheet(title: "Go to Folder", action: "Go", name: app.pane(request.side).path) { path in
                app.pane(request.side).navigate(to: path)
            }
        }
        .onChange(of: scenePhase) { app.rememberLocalPath() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
            app.rememberLocalPath()
        }
        #if DEBUG
        .task { await DebugHooks.run(app) }
        #endif
    }
}

extension ContentView {
    @ViewBuilder fileprivate var panes: some View {
        switch app.layout {
        case .left: PaneView(pane: app.left)
        case .right: PaneView(pane: app.right)
        case .both:
            HSplitView {
                PaneView(pane: app.left).frame(minWidth: 280)
                PaneView(pane: app.right).frame(minWidth: 280)
            }
        }
    }
}

struct AppCommands: Commands {
    @FocusedValue(\.appModel) private var app
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Bazuca Transfer") { openWindow(id: "about") }
            Button("Check for Updates…") { Task { await Updater.shared.check(userInitiated: true) } }
        }
        CommandGroup(after: .newItem) {
            Button("New Server…") {
                app?.editingServer = ServerConfig(nickname: "", host: "", username: "",
                                                  colorIndex: ServerStore.shared.servers.count)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
            Button("New Folder") { if let app { app.createFolder(in: app.activePane) } }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Open") { if let app, let item = app.activePane.selectedItems.first { app.open(item, in: app.activePane) } }
                .keyboardShortcut("o")
            Button("Rename") { if let app { app.beginRename(in: app.activePane) } }
            Divider()
            Button("Import Cyberduck Bookmarks") {
                let added = ServerStore.shared.importFromCyberduck()
                app?.showMessage("Import from Cyberduck",
                                 added == 0 ? "No new bookmarks found." : "Imported \(added) server\(added == 1 ? "" : "s").")
            }
        }
        CommandMenu("Go") {
            Button("Back") { app?.activePane.goBack() }.keyboardShortcut("[")
            Button("Forward") { app?.activePane.goForward() }.keyboardShortcut("]")
            Button("Enclosing Folder") { app?.activePane.goUp() }.keyboardShortcut(.upArrow)
            Button("Home") {
                if let app, app.activePane.source is LocalSource { app.activePane.navigate(to: app.local.homePath) }
            }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            Button("Go to Folder…") { if let app { app.goToFolder = PaneRequest(side: app.activeSide) } }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            Button("Refresh") { app?.activePane.reload() }.keyboardShortcut("r")
            Divider()
            Button("Switch Pane") { if let app { app.activeSide = app.activeSide == .left ? .right : .left } }
                .keyboardShortcut(.tab, modifiers: [.control])
            Button("Disconnect") { if let app { app.disconnect(app.activePane) } }
                .keyboardShortcut("e")
        }
        CommandGroup(after: .toolbar) {
            Button("Left Pane Only") { app?.layout = .left }.keyboardShortcut("1", modifiers: [.command, .option])
            Button("Both Panes") { app?.layout = .both }.keyboardShortcut("2", modifiers: [.command, .option])
            Button("Right Pane Only") { app?.layout = .right }.keyboardShortcut("3", modifiers: [.command, .option])
            Divider()
            Button("as List") { app?.activePane.viewMode = .list }.keyboardShortcut("1")
            Button("as Columns") { app?.activePane.viewMode = .columns }.keyboardShortcut("2")
            Button("as Icons") { app?.activePane.viewMode = .icons }.keyboardShortcut("3")
            Divider()
            Button("Show/Hide Hidden Files") { app?.activePane.showHidden.toggle() }
                .keyboardShortcut(".", modifiers: [.command, .shift])
            Button("Show/Hide Inspector") { app?.showInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Button("Show Activity") { app?.showActivity = true }
                .keyboardShortcut("a", modifiers: [.command, .option])
            Divider()
        }
    }
}
