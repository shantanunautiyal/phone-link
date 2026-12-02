import DroppyKit

extension PhoneLinkDroplet: MCPToolProviding {
    /// The tools AI apps see as `droplet_phonelink_<name>`.
    public var mcpTools: [DropletMCPTool] {
        [
            DropletMCPTool(
                name: "status",
                title: "Phone Link status",
                summary: "Reports whether the Phone Link macOS app is running and its bundle identifier. Returns JSON.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "launch",
                title: "Launch Phone Link",
                summary: "Opens the Phone Link macOS app. Returns whether it launched.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
        ]
    }

    public func performMCPTool(named name: String, argumentsJSON: String) async throws -> String {
        switch name {
        case "status":
            let status = phoneLinkStatus()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return String(decoding: try encoder.encode(status), as: UTF8.self)
        case "launch":
            switch openPhoneLink() {
            case .launched:
                return #"{"launched":true}"#
            case .notInstalled:
                throw PhoneLinkMCPServer.notInstalled
            case .failed:
                throw PhoneLinkMCPServer.launchFailed
            }
        default:
            throw PhoneLinkMCPServer.unknownTool(name)
        }
    }
}

private enum PhoneLinkMCPServer: Error, CustomStringConvertible {
    case unknownTool(String)
    case notInstalled
    case launchFailed

    var description: String {
        switch self {
        case .unknownTool(let name):
            return "Unknown Phone Link tool: \(name)"
        case .notInstalled:
            return "Phone Link is not installed on this Mac."
        case .launchFailed:
            return "Phone Link could not be opened."
        }
    }
}
