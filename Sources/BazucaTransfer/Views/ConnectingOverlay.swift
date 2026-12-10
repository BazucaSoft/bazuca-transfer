import BazucaDesign
import SwiftUI

/// Covers a pane while it connects: which server, how long it has been
/// trying, and a way to give up.
struct ConnectingOverlay: View {
    let attempt: ConnectAttempt
    let cancel: () -> Void
    @Environment(\.bz) private var bz

    var body: some View {
        let server = attempt.server
        ZStack {
            Rectangle()
                .fill(bz.glassBg)
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: BZ.Space.s4) {
                ZStack {
                    PulseRing(delay: 0)
                    PulseRing(delay: 0.7)
                    ServerAvatar(server: server, size: BZ.Space.s16)
                }
                .frame(width: 110, height: 96)

                VStack(spacing: BZ.Space.s1) {
                    Text("Connecting to \(server.displayName)")
                        .font(BZ.Font.title3)
                        .foregroundStyle(bz.text)
                        .multilineTextAlignment(.center)
                    Text("\(server.proto.shortLabel) · \(server.host)\(server.port == server.proto.defaultPort ? "" : ":\(server.port)")")
                        .font(BZ.Font.mono)
                        .foregroundStyle(bz.text2)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                TimelineView(.periodic(from: attempt.started, by: 1)) { context in
                    let elapsed = Int(context.date.timeIntervalSince(attempt.started))
                    HStack(spacing: BZ.Space.s2) {
                        ProgressView().controlSize(.small)
                        Text(status(elapsed: elapsed))
                            .font(BZ.Font.caption)
                            .foregroundStyle(elapsed >= 10 ? bz.warning : bz.text2)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }

                Button("Cancel", action: cancel)
                    .buttonStyle(BZButtonStyle(.secondary))
            }
            .padding(.horizontal, BZ.Space.s8)
            .padding(.vertical, BZ.Space.s6)
            .frame(maxWidth: BZ.Size.toastWidth)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: BZ.Radius.xxl, style: .continuous))
            .padding(BZ.Space.s5)
        }
    }

    private func status(elapsed: Int) -> String {
        switch attempt.phase {
        case .credentials:
            return "Reading the password from the Keychain…"
        case .connecting where elapsed < 3:
            return "Contacting the server…"
        case .connecting where elapsed < 10:
            return "Waiting for the server · \(elapsed) s"
        case .connecting:
            return "The server is slow to respond · \(elapsed) s"
        }
    }
}

/// A ring that grows out from the server icon and fades, over and over.
private struct PulseRing: View {
    let delay: Double
    @State private var expanded = false
    @Environment(\.bz) private var bz

    var body: some View {
        RoundedRectangle(cornerRadius: tileRadius(BZ.Space.s16), style: .continuous)
            .strokeBorder(bz.accent, lineWidth: 2)
            .frame(width: BZ.Space.s16, height: BZ.Space.s16)
            .scaleEffect(expanded ? 1.55 : 1)
            .opacity(expanded ? 0 : 0.7)
            .onAppear {
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false).delay(delay)) {
                    expanded = true
                }
            }
    }
}
