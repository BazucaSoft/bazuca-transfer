import SwiftUI

/// Covers a pane while it connects: which server, how long it has been
/// trying, and a way to give up.
struct ConnectingOverlay: View {
    let attempt: ConnectAttempt
    let cancel: () -> Void

    var body: some View {
        let server = attempt.server
        ZStack {
            Rectangle()
                .fill(Theme.background.opacity(0.7))
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: 16) {
                ZStack {
                    PulseRing(delay: 0)
                    PulseRing(delay: 0.7)
                    ServerAvatar(server: server, size: 64)
                }
                .frame(width: 110, height: 96)

                VStack(spacing: 4) {
                    Text("Connecting to \(server.displayName)")
                        .font(.system(size: 15, weight: .semibold))
                        .multilineTextAlignment(.center)
                    Text("\(server.proto.shortLabel) · \(server.host)\(server.port == server.proto.defaultPort ? "" : ":\(server.port)")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                TimelineView(.periodic(from: attempt.started, by: 1)) { context in
                    let elapsed = Int(context.date.timeIntervalSince(attempt.started))
                    HStack(spacing: 7) {
                        ProgressView().controlSize(.small)
                        Text(status(elapsed: elapsed))
                            .font(.system(size: 11.5))
                            .foregroundStyle(elapsed >= 10 ? Color.orange : Color.secondary)
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                }

                Button("Cancel", action: cancel)
                    .buttonStyle(.glass)
                    .controlSize(.large)
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 26)
            .frame(maxWidth: 340)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .padding(20)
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

    var body: some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(Theme.accent, lineWidth: 2)
            .frame(width: 64, height: 64)
            .scaleEffect(expanded ? 1.55 : 1)
            .opacity(expanded ? 0 : 0.7)
            .onAppear {
                withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false).delay(delay)) {
                    expanded = true
                }
            }
    }
}
