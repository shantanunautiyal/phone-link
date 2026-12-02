import DroppyKit
import SwiftUI

extension PhoneLinkDroplet: ShelfWidgetProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: "status",
                title: "Phone Link",
                systemImage: "iphone",
                layoutTraits: ShelfWidgetLayoutTraits(
                    preferredSoloWidth: 360,
                    preferredPairedWidth: 190,
                    contentHeight: .fixed(110)
                )
            )
        ]
    }

    public func makeWidgetView(_ id: ShelfWidgetID, context: ShelfWidgetContext) -> AnyView {
        AnyView(PhoneLinkWidget(droplet: self, context: context))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? {
        nil
    }
}

struct PhoneLinkWidget: View {
    @ObservedObject var droplet: PhoneLinkDroplet
    let context: ShelfWidgetContext

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle()
                    .fill(droplet.phoneLinkRunning ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                Text(droplet.phoneLinkRunning ? "Phone Link is running" : "Phone Link is not running")
                    .font(.callout.weight(.medium))
                Spacer()
            }

            Button {
                _ = droplet.openPhoneLink()
            } label: {
                Label(droplet.phoneLinkRunning ? "Open Phone Link" : "Launch Phone Link", systemImage: "iphone")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)

            Text("AI apps can ask about the phone through Droppy's MCP tools.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
    }
}
