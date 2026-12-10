import AppKit
import BazucaDesign
import SwiftUI

/// About Bazuca Transfer: the icon, the name in the display face, the version in pixel type.
struct AboutView: View {
    @Environment(\.bz) private var bz

    static let width: CGFloat = 380
    private static let repository = URL(string: "https://github.com/BazucaSoft/bazuca-transfer")!

    /// Licence files Makefile puts in Contents/Resources (absent from swift run builds).
    private static let licenses: [(title: String, file: String)] = [
        ("Bazuca Transfer (MIT)", "LICENSE"),
        ("libssh2 (BSD)", "libssh2-LICENSE"),
        ("OpenSSL (Apache 2.0)", "OpenSSL-LICENSE"),
        ("Bricolage Grotesque (OFL)", "BricolageGrotesque-OFL.txt"),
        ("Silkscreen (OFL)", "Silkscreen-OFL.txt"),
    ]

    private var version: String {
        let info = Bundle.main.infoDictionary
        guard let short = info?["CFBundleShortVersionString"] as? String else { return "development build" }
        let build = info?["CFBundleVersion"] as? String
        return build.map { "version \(short) (\($0))" } ?? "version \(short)"
    }

    var body: some View {
        VStack(spacing: BZ.Space.s3) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: BZ.Space.s16 + BZ.Space.s8, height: BZ.Space.s16 + BZ.Space.s8)
                .padding(.bottom, BZ.Space.s1)

            Text("Bazuca Transfer")
                .font(BZ.Font.display)
                .foregroundStyle(bz.text)

            Text(version)
                .font(BZ.Font.pixel)
                .textCase(.uppercase)
                .foregroundStyle(bz.accentText)
                .padding(.horizontal, BZ.Space.s2)
                .frame(height: BZ.Space.s5)
                .background(bz.accentSoft, in: RoundedRectangle(cornerRadius: BZ.Radius.sm, style: .continuous))

            Text("A native two-pane FTP, FTPS and SFTP client for macOS.")
                .font(BZ.Font.body)
                .foregroundStyle(bz.text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, BZ.Space.s1)

            HStack(spacing: BZ.Space.s2) {
                Button {
                    NSWorkspace.shared.open(Self.repository)
                } label: {
                    Label("GitHub", systemImage: "arrow.up.right.square")
                }
                .buttonStyle(BZButtonStyle(.secondary))
                .help(Self.repository.absoluteString)

                Menu {
                    ForEach(Self.licenses, id: \.file) { license in
                        let url = Bundle.main.resourceURL?.appendingPathComponent(license.file)
                        Button(license.title) { if let url { NSWorkspace.shared.open(url) } }
                            .disabled(url.map { !FileManager.default.fileExists(atPath: $0.path) } ?? true)
                    }
                } label: {
                    Label("Licenses", systemImage: "doc.text")
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(BZButtonStyle(.secondary))
                .fixedSize()
            }
            .padding(.top, BZ.Space.s2)

            Text("© 2026 Francisco Pedroso · Bazuca Soft")
                .font(BZ.Font.caption)
                .foregroundStyle(bz.text3)
                .padding(.top, BZ.Space.s3)
        }
        .padding(.horizontal, BZ.Space.s8)
        .padding(.top, BZ.Space.s10)
        .padding(.bottom, BZ.Space.s6)
        .frame(width: Self.width)
        .background(bz.bgWindow.ignoresSafeArea())
    }
}
