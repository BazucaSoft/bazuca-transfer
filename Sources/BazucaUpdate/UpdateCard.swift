// UpdateCard.swift · Bazuca Soft
// The updater's toast: new version, download progress, up to date, or what went wrong.
import BazucaDesign
import SwiftUI

public struct UpdateCard: View {
    let updater: Updater
    let appName: String
    /// The app's Update action: it may ask about running work before calling `updater.install`.
    let update: (Updater.Release) -> Void
    @Environment(\.bz) private var bz

    public init(updater: Updater, appName: String, update: @escaping (Updater.Release) -> Void) {
        self.updater = updater
        self.appName = appName
        self.update = update
    }

    public var body: some View {
        if !updater.dismissed, let content {
            content
                .padding(.horizontal, BZ.Space.s3 + BZ.Space.s05)
                .padding(.vertical, BZ.Space.s3)
                .frame(width: BZ.Size.toastWidth)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: BZ.Radius.xl, style: .continuous))
                .task(id: updater.state) {
                    // Like a toast: "up to date" goes away by itself, errors stay.
                    guard updater.state == .upToDate else { return }
                    try? await Task.sleep(for: .seconds(5))
                    if updater.state == .upToDate { updater.dismissed = true }
                }
        }
    }

    private var content: AnyView? {
        switch updater.state {
        case .idle:
            return nil
        case .checking:
            return AnyView(row(symbol: "arrow.triangle.2.circlepath", tint: bz.info, soft: bz.infoSoft,
                               title: "Checking for updates…", spinner: true))
        case .upToDate:
            return AnyView(row(symbol: "checkmark", tint: bz.success, soft: bz.successSoft,
                               title: "\(appName) is up to date", detail: updater.currentVersionText, closable: true))
        case let .available(release):
            return AnyView(VStack(alignment: .leading, spacing: BZ.Space.s3) {
                row(symbol: "arrow.down", tint: bz.accentText, soft: bz.accentSoft,
                    title: "\(appName) \(release.version) is available", detail: "You have: \(updater.currentVersionText).")
                HStack(spacing: BZ.Space.s2) {
                    Button("What’s New") { NSWorkspace.shared.open(release.notesURL) }
                        .buttonStyle(BZButtonStyle(.ghost))
                    Spacer()
                    Button("Later") { updater.dismissed = true }
                        .buttonStyle(BZButtonStyle(.secondary))
                    Button("Update") { update(release) }
                        .buttonStyle(BZButtonStyle(.primary))
                }
                .controlSize(.small)
            })
        case let .downloading(release, fraction):
            return AnyView(VStack(alignment: .leading, spacing: BZ.Space.s2) {
                row(symbol: "arrow.down", tint: bz.accentText, soft: bz.accentSoft,
                    title: "Downloading \(appName) \(release.version)…", detail: "\(Int((fraction * 100).rounded()))%")
                BZProgressBar(value: fraction)
            })
        case let .installing(release):
            return AnyView(row(symbol: "shippingbox", tint: bz.accentText, soft: bz.accentSoft,
                               title: "Installing \(appName) \(release.version)…", detail: "It will reopen by itself.", spinner: true))
        case let .failed(message):
            return AnyView(row(symbol: "exclamationmark.triangle", tint: bz.danger, soft: bz.dangerSoft,
                               title: "Update failed", detail: message, closable: true))
        }
    }

    private func row(symbol: String, tint: Color, soft: Color, title: String, detail: String? = nil,
                     spinner: Bool = false, closable: Bool = false) -> some View {
        HStack(alignment: .top, spacing: BZ.Space.s3) {
            BZIconTile(symbol: symbol, tint: tint, soft: soft)
            VStack(alignment: .leading, spacing: BZ.Space.s05) {
                Text(title).font(BZ.Font.headline).foregroundStyle(bz.text)
                if let detail {
                    Text(detail)
                        .font(BZ.Font.caption)
                        .foregroundStyle(bz.text2)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            .frame(minHeight: BZ.Size.avatar)
            Spacer(minLength: 0)
            if spinner { ProgressView().controlSize(.small) }
            if closable {
                Button { updater.dismissed = true } label: {
                    Image(systemName: "xmark")
                        .font(BZ.Font.caption.weight(.bold))
                        .frame(width: BZ.Size.hitMin, height: BZ.Size.hitMin)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(bz.text3)
                .help("Close")
            }
        }
    }
}
