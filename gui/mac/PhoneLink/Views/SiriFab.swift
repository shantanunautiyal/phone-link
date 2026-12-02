import AppKit
import SwiftUI

/// A floating Siri/Shortcuts button pinned to the bottom-trailing corner of the main window. It
/// lists the Phone Link actions Siri & Shortcuts can run and opens the Shortcuts app.
struct SiriFab: View {
    @State private var showPopover = false

    static let intents: [(name: String, hint: String)] = [
        ("Phone Link status", "“Is my phone connected?”"),
        ("Send a message", "“Send a message to [contact] with Phone Link”"),
        ("Ring my phone", "“Ring my phone”"),
        ("Toggle Do Not Disturb", "“Turn Do Not Disturb on”"),
        ("Phone notifications", "“What are my phone notifications?”"),
    ]

    var body: some View {
        Button {
            showPopover.toggle()
        } label: {
            Image(systemName: "sparkles")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 38, height: 38)
                .background(
                    Circle()
                        .fill(Color.accentColor.gradient)
                        .shadow(color: Color.black.opacity(0.25), radius: 6, x: 0, y: 3)
                )
        }
        .buttonStyle(.plain)
        .help("Siri & Shortcuts")
        .popover(isPresented: $showPopover, arrowEdge: .trailing) {
            SiriFabPopover()
        }
        .padding(.trailing, 18)
        .padding(.bottom, 16)
    }
}

private struct SiriFabPopover: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.accentColor)
                Text("Siri & Shortcuts")
                    .font(.headline)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 8)

            Text("Phone Link adds these actions to Siri and the Shortcuts app. Try: “Hey Siri, is my phone connected?”")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.bottom, 8)

            Divider()

            ForEach(SiriFab.intents, id: \.name) { intent in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "arrow.turn.up.right")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(intent.name)
                            .font(.callout.weight(.medium))
                        Text(intent.hint)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
            }

            Divider()

            Button {
                if let url = URL(string: "shortcuts://") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label("Open Shortcuts", systemImage: "square.grid.2x2")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
        .frame(width: 280)
    }
}
