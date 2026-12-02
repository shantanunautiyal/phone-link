import DroppyKit
import SwiftUI

extension PhoneLinkDroplet: SettingsPaneProviding {
    public func makeSettingsPane(context: SettingsPaneContext) -> AnyView {
        AnyView(PhoneLinkSettingsPane(droplet: self))
    }

    public var settingsSearchEntries: [SettingsSearchEntry] {
        [
            SettingsSearchEntry(title: "Phone Link", keywords: ["phone", "android", "launch", "status", "mcp"]),
            SettingsSearchEntry(title: "AI app tools", keywords: ["mcp", "agents", "claude", "cursor", "codex"]),
        ]
    }
}

struct PhoneLinkSettingsPane: View {
    @ObservedObject var droplet: PhoneLinkDroplet

    var body: some View {
        DropletSettingsPane {
            DropletSettingsSection {
                settingsSectionHeader("App")
            } content: {
                DropletSettingsCard {
                    DropletControlRow(title: "Status") {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(droplet.phoneLinkRunning ? Color.green : Color.secondary)
                                .frame(width: 8, height: 8)
                            Text(droplet.phoneLinkRunning ? "Running" : "Not running")
                                .foregroundStyle(.secondary)
                        }
                    }
                    DropletControlRow(title: "Bundle identifier") {
                        Text(PhoneLinkApp.bundleIdentifier)
                            .foregroundStyle(.secondary)
                    }
                    DropletControlRow(title: "Launch") {
                        Button(droplet.phoneLinkRunning ? "Open" : "Launch") {
                            _ = droplet.openPhoneLink()
                        }
                        .controlSize(.small)
                    }
                }
            }

            DropletSettingsSection {
                settingsSectionHeader("AI apps")
            } content: {
                DropletSettingsCard {
                    DropletControlRow(title: "MCP tools") {
                        Text("status · app_info · launch")
                            .foregroundStyle(.secondary)
                    }
                    DropletControlRow(title: "About") {
                        Text("This droplet only tells you about the Phone Link app itself. For phone data — notifications, messages, calls, photos, device status — use the engine's own MCP server (phonelink-mcp).")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
