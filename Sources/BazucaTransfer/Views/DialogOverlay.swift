import AppKit
import BazucaDesign
import SwiftUI

/// Questions and messages (delete?, trust this server?, errors) as an alert
/// card in the middle of the window, instead of a separate alert window.
struct DialogOverlay: View {
    @Environment(AppModel.self) private var app
    @Environment(\.bz) private var bz

    var body: some View {
        ZStack {
            if let dialog = app.dialogs.first {
                Rectangle()
                    .fill(bz.scrim)
                    .contentShape(Rectangle())
                    .onTapGesture {}
                    .transition(.opacity)
                DialogCard(dialog: dialog) { app.answer(dialog, $0) }
                    .id(dialog.id)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .animation(BZ.Motion.spring, value: app.dialogs.first?.id)
    }
}

/// `.bz-alert`: solid surface, title as a question, buttons stacked with the default one on top.
private struct DialogCard: View {
    let dialog: AppDialog
    let respond: (DialogAnswer) -> Void
    @State private var checked = false
    @FocusState private var focused: Bool
    /// What had the keyboard before (a column or list), given back afterwards.
    @State private var previous: NSResponder?
    @Environment(\.bz) private var bz

    /// Width of `.bz-alert`, a little wider for key fingerprints and file names.
    static let width: CGFloat = 300

    var body: some View {
        let (tint, soft): (Color, Color) =
            dialog.destructive ? (bz.danger, bz.dangerSoft) : dialog.cancelTitle == nil ? (bz.warning, bz.warningSoft) : (bz.info, bz.infoSoft)
        let box = RoundedRectangle(cornerRadius: BZ.Radius.md, style: .continuous)
        VStack(spacing: BZ.Space.s3) {
            Image(systemName: dialog.symbol)
                .font(.system(size: BZ.Size.iconLg, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: BZ.Size.avatarLarge, height: BZ.Size.avatarLarge)
                .background(soft, in: Circle())

            VStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
                Text(dialog.title)
                    .font(BZ.Font.title2)
                    .foregroundStyle(bz.text)
                    .multilineTextAlignment(.center)
                if !dialog.message.isEmpty {
                    Text(dialog.message)
                        .font(BZ.Font.callout)
                        .foregroundStyle(bz.text2)
                        .multilineTextAlignment(.center)
                        .textSelection(.enabled)
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            if let detail = dialog.detail {
                Text(detail)
                    .font(BZ.Font.caption.monospaced().weight(.regular))
                    .foregroundStyle(bz.text)
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .padding(.horizontal, BZ.Space.s3).padding(.vertical, BZ.Space.s2)
                    .frame(maxWidth: .infinity)
                    .background(bz.fillPressed, in: box)
            }

            if !dialog.names.isEmpty {
                // At most 8, so the card stays on screen.
                let shown = dialog.names.prefix(8)
                VStack(alignment: .leading, spacing: BZ.Space.s1) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { _, name in
                        Label(name, systemImage: "doc")
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if dialog.names.count > shown.count {
                        Text("and \(dialog.names.count - shown.count) more").foregroundStyle(bz.text2)
                    }
                }
                .font(BZ.Font.callout)
                .foregroundStyle(bz.text)
                .labelStyle(NameLabelStyle())
                .padding(.horizontal, BZ.Space.s3).padding(.vertical, BZ.Space.s2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(bz.fillPressed, in: box)
            }

            if let title = dialog.checkboxTitle {
                Toggle(title, isOn: $checked)
                    .toggleStyle(BZCheckboxStyle())
            }

            VStack(spacing: BZ.Space.s2) {
                Button { answer(.confirm) } label: { Text(dialog.confirmTitle) }
                    .buttonStyle(BZButtonStyle(dialog.destructive ? .dangerSolid : .primary, fullWidth: true))
                    .keyboardShortcut(.defaultAction)
                if let alternate = dialog.alternateTitle {
                    Button { answer(.alternate) } label: { Text(alternate) }
                        .buttonStyle(BZButtonStyle(.secondary, fullWidth: true))
                }
                if let cancel = dialog.cancelTitle {
                    Button { answer(.cancel) } label: { Text(cancel) }
                        .buttonStyle(BZButtonStyle(.secondary, fullWidth: true))
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.top, BZ.Space.s1 + BZ.Space.s05)
        }
        .padding(.horizontal, BZ.Space.s5)
        .padding(.top, BZ.Space.s6)
        .padding(.bottom, BZ.Space.s4)
        .frame(width: Self.width)
        .background(bz.surface1, in: RoundedRectangle(cornerRadius: BZ.Radius.xxl, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: BZ.Radius.xxl, style: .continuous).strokeBorder(bz.border, lineWidth: 1)
        }
        .bzShadow(bz.shadow3)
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
        .padding(BZ.Space.s5)
    }

    private func answer(_ choice: DialogAnswer.Choice) { respond(DialogAnswer(choice: choice, checked: checked)) }
}

/// A small icon before each name, aligned to the text's first line.
private struct NameLabelStyle: LabelStyle {
    @Environment(\.bz) private var bz

    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: BZ.Space.s1 + BZ.Space.s05) {
            configuration.icon.foregroundStyle(bz.text3).font(BZ.Font.caption)
            configuration.title
        }
    }
}
