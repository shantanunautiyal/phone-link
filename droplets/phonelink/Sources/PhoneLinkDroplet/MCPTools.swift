import DroppyKit
import Foundation

extension PhoneLinkDroplet: MCPToolProviding {
    /// The tools AI apps see as `droplet_phonelink_<name>`.
    public var mcpTools: [DropletMCPTool] {
        [
            DropletMCPTool(
                name: "status",
                title: "Phone Link status",
                summary: "Reports whether the Phone Link macOS app is running, the phone it is connected to, and the connection state. Returns JSON.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "app_info",
                title: "Phone Link app info",
                summary: "Reports whether Phone Link is installed, its marketing version, its path on disk, and whether it is running. Returns JSON.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "launch",
                title: "Launch Phone Link",
                summary: "Opens the Phone Link macOS app. Returns whether it launched.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "device_info",
                title: "Phone device info",
                summary: "Returns the linked phone's id, name, manufacturer, model, OS version, and connection state. Requires Phone Link to be running with the phone linked.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "device_status",
                title: "Phone device status",
                summary: "Returns live phone status: battery level and charging, Wi-Fi and cellular state, Bluetooth, Do Not Disturb, ringer, and ring-my-phone availability. Requires Phone Link running.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "notifications_list",
                title: "List phone notifications",
                summary: "Returns the phone's current notifications (app, title, body, actions). Requires Phone Link running.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "notifications_reply",
                title: "Reply to a notification",
                summary: "Replies to a phone notification. Takes {\"key\": \"<notification key>\", \"actionIndex\": <int>, \"text\": \"...\"}.",
                inputSchemaJSON: #"{"type":"object","properties":{"key":{"type":"string","description":"The notification key from notifications_list"},"actionIndex":{"type":"integer","description":"The reply action index"},"text":{"type":"string","description":"The reply text"}},"required":["key","actionIndex","text"]}"#
            ),
            DropletMCPTool(
                name: "notifications_dismiss",
                title: "Dismiss a notification",
                summary: "Dismisses a phone notification. Takes {\"key\": \"<notification key>\"}.",
                inputSchemaJSON: #"{"type":"object","properties":{"key":{"type":"string","description":"The notification key"}},"required":["key"]}"#
            ),
            DropletMCPTool(
                name: "notifications_action",
                title: "Press a notification action",
                summary: "Presses an action button on a phone notification. Takes {\"key\": \"<notification key>\", \"actionIndex\": <int>}.",
                inputSchemaJSON: #"{"type":"object","properties":{"key":{"type":"string","description":"The notification key"},"actionIndex":{"type":"integer","description":"The action index"}},"required":["key","actionIndex"]}"#
            ),
            DropletMCPTool(
                name: "notifications_clear",
                title: "Clear all notifications",
                summary: "Clears all of the phone's notifications.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "control_dnd_toggle",
                title: "Toggle Do Not Disturb",
                summary: "Toggles the phone's Do Not Disturb. Returns the outcome.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "control_ringer_cycle",
                title: "Cycle ringer mode",
                summary: "Cycles the phone's ringer mode (sound/vibrate/silent). Returns the outcome.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "control_ring_my_phone",
                title: "Ring my phone",
                summary: "Rings the phone so it can be found. Returns the outcome.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "control_stop_ringing",
                title: "Stop ringing",
                summary: "Stops the phone ringing if Phone Link is ringing it.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "mirror_status",
                title: "Screen mirroring sessions",
                summary: "Returns the phone's screen mirroring sessions.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
            DropletMCPTool(
                name: "mirror_close",
                title: "Close a mirroring session",
                summary: "Closes a screen mirroring session. Takes {\"sessionId\": \"<id>\"}.",
                inputSchemaJSON: #"{"type":"object","properties":{"sessionId":{"type":"string","description":"The session id from mirror_status"}},"required":["sessionId"]}"#
            ),
            DropletMCPTool(
                name: "refresh",
                title: "Refresh the phone session",
                summary: "Asks Phone Link to reconnect/refresh the phone session.",
                inputSchemaJSON: #"{"type":"object","properties":{},"required":[]}"#
            ),
        ]
    }

    public func performMCPTool(named name: String, argumentsJSON: String) async throws -> String {
        func jsonText(_ value: Any) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
            return String(decoding: data, as: UTF8.self)
        }

        switch name {
        case "status":
            let status = phoneLinkStatus()
            let e = JSONEncoder()
            e.outputFormatting = [.sortedKeys]
            return String(decoding: try e.encode(status), as: UTF8.self)

        case "app_info":
            let info = PhoneLinkAppInfo(
                installed: PhoneLinkApp.url != nil,
                running: PhoneLinkApp.isRunning,
                version: PhoneLinkApp.version,
                path: PhoneLinkApp.path,
                bundleIdentifier: PhoneLinkApp.bundleIdentifier
            )
            let e = JSONEncoder()
            e.outputFormatting = [.sortedKeys]
            return String(decoding: try e.encode(info), as: UTF8.self)

        case "launch":
            switch openPhoneLink() {
            case .launched:
                return #"{"launched":true}"#
            case .notInstalled:
                throw PhoneLinkMCPServer.notInstalled
            case .failed:
                throw PhoneLinkMCPServer.launchFailed
            }

        case "device_info", "device_status", "notifications_list", "notifications_clear",
             "control_dnd_toggle", "control_ringer_cycle", "control_ring_my_phone",
             "control_stop_ringing", "mirror_status", "refresh":
            let result = try await PhoneLinkBridge.request(name)
            return try jsonText(result)

        case "notifications_reply":
            let args = try decodeArguments(argumentsJSON)
            guard let key = args["key"] as? String,
                  let actionIndex = int32(args["actionIndex"]),
                  let text = args["text"] as? String
            else { throw PhoneLinkMCPServer.invalidArguments }
            let result = try await PhoneLinkBridge.request(name, params: ["key": key, "actionIndex": actionIndex, "text": text])
            return try jsonText(result)

        case "notifications_dismiss", "notifications_action":
            let args = try decodeArguments(argumentsJSON)
            guard let key = args["key"] as? String else { throw PhoneLinkMCPServer.invalidArguments }
            var params: [String: Any] = ["key": key]
            if let actionIndex = int32(args["actionIndex"]) {
                params["actionIndex"] = actionIndex
            }
            let result = try await PhoneLinkBridge.request(name, params: params)
            return try jsonText(result)

        case "mirror_close":
            let args = try decodeArguments(argumentsJSON)
            guard let sessionId = args["sessionId"] as? String else { throw PhoneLinkMCPServer.invalidArguments }
            let result = try await PhoneLinkBridge.request(name, params: ["sessionId": sessionId])
            return try jsonText(result)

        default:
            throw PhoneLinkMCPServer.unknownTool(name)
        }
    }

    private func decodeArguments(_ json: String) throws -> [String: Any] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw PhoneLinkMCPServer.invalidArguments }
        return object
    }

    private func int32(_ value: Any?) -> Int32? {
        (value as? NSNumber)?.int32Value
    }
}

private enum PhoneLinkMCPServer: Error, CustomStringConvertible {
    case unknownTool(String)
    case notInstalled
    case launchFailed
    case invalidArguments

    var description: String {
        switch self {
        case .unknownTool(let name):
            return "Unknown Phone Link tool: \(name)"
        case .notInstalled:
            return "Phone Link is not installed on this Mac."
        case .launchFailed:
            return "Phone Link could not be opened."
        case .invalidArguments:
            return "Invalid arguments for this Phone Link tool."
        }
    }
}
