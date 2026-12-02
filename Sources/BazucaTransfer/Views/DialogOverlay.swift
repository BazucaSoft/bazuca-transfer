import AppKit
import SwiftUI

/// Questions and messages (delete?, trust this server?, errors) as a glass
/// card in the middle of the window, instead of a separate alert window.
struct DialogOverlay: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ZStack {
            if let dialog = app.dialogs.first {
                Rectangle()
                    .fill(.black.opacity(0.25))
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .transition(.opacity)
                DialogCard(dialog: dialog) { app.answer(dialog, $0) }
                    .id(dialog.id)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.2), value: app.dialogs.first?.id)
    }
}

private struct DialogCard: View {
    let dialog: AppDialog
    let respond: (DialogAnswer) -> Void
    @State private var checked = false
    @FocusState private var focused: Bool
    /// What had the keyboard before (a column or list), given back afterwards.
    @State private var previous: NSResponder?

    var body: some View {
        let tint: Color = dialog.destructive ? .red : dialog.cancelTitle == nil ? .orange : Theme.accent
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(tint.opacity(0.15))
                Image(systemName: dialog.symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 52, height: 52)

            VStack(spacing: 6) {
                Text(dialog.title)
                    .font(.system(size: 15, weight: .semibold))
                    .multilineTextAlignment(.center)
                if !dialog.message.isEmpty {
                    Text(dialog.message)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if let detail = dialog.detail {
                Text(detail)
                    .font(.system(size: 11, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !dialog.names.isEmpty {
                // At most 8, so the card stays on screen.
                let shown = dialog.names.prefix(8)
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, name in
                        Label(name, systemImage: "doc")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if dialog.names.count > shown.count {
                        Text("and \(dialog.names.count - shown.count) more").foregroundStyle(.secondary)
                    }
                }
                .font(.system(size: 11.5))
                .labelStyle(NameLabelStyle())
                .padding(.horizontal, 12).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if let title = dialog.checkboxTitle {
                Toggle(title, isOn: $checked)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
            }

            HStack(spacing: 10) {
                if let cancel = dialog.cancelTitle {
                    Button { answer(.cancel) } label: { Text(cancel).frame(maxWidth: .infinity) }
                        .buttonStyle(.glass)
                        .keyboardShortcut(.cancelAction)
                }
                if let alternate = dialog.alternateTitle {
                    Button { answer(.alternate) } label: { Text(alternate).frame(maxWidth: .infinity) }
                        .buttonStyle(.glass)
                }
                Button { answer(.confirm) } label: { Text(dialog.confirmTitle).frame(maxWidth: .infinity) }
                    .buttonStyle(.glassProminent)
                    .tint(dialog.destructive ? .red : Theme.accent)
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .padding(.top, 4)
        }
        .padding(.horizontal, 26)
        .padding(.top, 24)
        .padding(.bottom, 20)
        .frame(width: 340)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        // Take the keyboard from the file list while the card is up: Return
        // answers it, Escape cancels, and ⌘⌫ / arrows don't reach the files.
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear {
            previous = NSApp.keyWindow?.firstResponder
            focused = true
        }
        .onDisappear {
            if let previous, let window = (previous as? NSView)?.window { window.makeFirstResponder(previous) }
        }
        .onKeyPress(.return) { answer(.confirm); return .handled }
        .onKeyPress(.escape) { answer(dialog.cancelTitle == nil ? .confirm : .cancel); return .handled }
        .padding(20)
    }

    private func answer(_ choice: DialogAnswer.Choice) { respond(DialogAnswer(choice: choice, checked: checked)) }
}

/// A small icon before each name, aligned to the text's first line.
private struct NameLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.foregroundStyle(.secondary).font(.system(size: 10))
            configuration.title
        }
    }
}
