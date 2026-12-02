import AppKit
import Combine
import DroppyKit
import SwiftUI

/// The droplet's principal: the type Droppy's loader instantiates through `NSPrincipalClass`.
@objc(PhoneLinkPrincipal)
public final class PhoneLinkPrincipal: NSObject, DropletPrincipal {
    public override init() {
        super.init()
    }

    @MainActor public func makeDroplet() -> AnyObject {
        PhoneLinkDroplet()
    }
}

/// The droplet: a shelf widget that shows whether Phone Link is running (and launches it), phone
/// notifications surfaced in Droppy's banner stack, and a set of MCP tools AI apps can call
/// through Droppy's MCP server (phone status, notifications, controls, screen mirroring).
@MainActor
public final class PhoneLinkDroplet: NSObject, ObservableObject, Droplet {
    public nonisolated static let id: DropletID = "phonelink"

    private var host: DropletHost?
    private var appObservers: [NSObjectProtocol] = []
    private var notificationEventCancellable: AnyCancellable?
    private var pollTask: Task<Void, Never>?
    private var lastSeen: [String: Int] = [:]
    @Published private(set) var phoneLinkRunning = false
    @Published private(set) var liveActivityPublisher: PhoneCallLiveActivity?
    var liveActivity: PhoneCallLiveActivity? { liveActivityPublisher }

    public func activate(host: DropletHost) throws {
        self.host = host
        phoneLinkRunning = PhoneLinkApp.isRunning

        // Keep the shelf view honest: re-check when the app comes or goes.
        let center = NSWorkspace.shared.notificationCenter
        appObservers.append(center.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.phoneLinkRunning = PhoneLinkApp.isRunning
            }
        })
        appObservers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.phoneLinkRunning = PhoneLinkApp.isRunning
            }
        })

        startNotificationPolling()
    }

    public func deactivate() {
        pollTask?.cancel()
        pollTask = nil
        notificationEventCancellable?.cancel()
        notificationEventCancellable = nil
        let center = NSWorkspace.shared.notificationCenter
        for observer in appObservers {
            center.removeObserver(observer)
        }
        appObservers = []
        host = nil
    }

    func openPhoneLink() -> PhoneLinkLaunchResult {
        guard let url = PhoneLinkApp.url else { return .notInstalled }
        let ok = NSWorkspace.shared.open(url)
        return ok ? .launched : .failed
    }

    func phoneLinkStatus() -> PhoneLinkStatus {
        PhoneLinkStatus(running: PhoneLinkApp.isRunning, bundleIdentifier: PhoneLinkApp.bundleIdentifier)
    }

    // MARK: - Phone notifications in Droppy's banner stack

    private func startNotificationPolling() {
        guard let host, host.grantedCapabilities.contains(DropletPermission("notch-banner")) else { return }
        notificationEventCancellable = host.notifications.events.sink { [weak self] event in
            Task { @MainActor in self?.handleNotificationEvent(event) }
        }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.pollNotifications()
                try? await Task.sleep(nanoseconds: 4_000_000_000)
            }
        }
    }

    private func pollNotifications() async {
        guard let host, phoneLinkRunning,
              host.grantedCapabilities.contains(DropletPermission("notch-banner"))
        else { return }
        await pollLiveActivity()
        guard let list = try? await PhoneLinkBridge.request("notifications_list") as? [[String: Any]] else {
            return
        }
        var seen: [String: Int] = [:]
        for item in list {
            guard let key = item["key"] as? String else { continue }
            let hash = hashOf(item)
            seen[key] = hash
            if lastSeen[key] != hash {
                postBanner(for: item, key: key, host: host)
            }
        }
        for key in lastSeen.keys where seen[key] == nil {
            host.notifications.withdraw(id: key)
        }
        lastSeen = seen
    }

    private func postBanner(for item: [String: Any], key: String, host: DropletHost) {        let appName = item["appName"] as? String ?? item["packageName"] as? String ?? "Phone"
        let title = item["title"] as? String ?? appName
        let body: String? = {
            if let subtitle = item["subtitle"] as? String, !subtitle.isEmpty {
                return subtitle
            }
            let body = item["body"] as? String ?? ""
            return body.isEmpty ? nil : body
        }()
        var actions: [DropletNotificationAction] = []
        if let reply = item["reply"] as? [String: Any], let index = reply["index"] as? Int32 {
            actions.append(DropletNotificationAction(id: "reply-\(index)", title: "Reply"))
        }
        if let actionItems = item["actions"] as? [[String: Any]] {
            for action in actionItems.prefix(2) {
                if let name = action["name"] as? String, let index = action["index"] as? Int32 {
                    actions.append(DropletNotificationAction(id: "action-\(index)", title: name))
                }
            }
        }
        let notification = DropletNotification(
            id: key,
            threadID: item["packageName"] as? String,
            title: title,
            body: body,
            systemImage: "bell",
            actions: actions
        )
        host.notifications.post(notification)
    }

    private func handleNotificationEvent(_ event: DropletNotificationEvent) {
        switch event {
        case let .action(id, actionID):
            let index: Int32
            if actionID.hasPrefix("reply-") {
                index = Int32(actionID.dropFirst("reply-".count)) ?? 0
                Task {
                    _ = try? await PhoneLinkBridge.request("notifications_action", params: ["key": id, "actionIndex": index])
                }
            } else if actionID.hasPrefix("action-") {
                index = Int32(actionID.dropFirst("action-".count)) ?? 0
                Task {
                    _ = try? await PhoneLinkBridge.request("notifications_action", params: ["key": id, "actionIndex": index])
                }
            }
        default:
            break
        }
    }

    private func hashOf(_ item: [String: Any]) -> Int {
        var hasher = Hasher()
        hasher.combine(item["title"] as? String ?? "")
        hasher.combine(item["body"] as? String ?? "")
        hasher.combine(item["subtitle"] as? String ?? "")
        hasher.combine(item["appName"] as? String ?? item["packageName"] as? String ?? "")
        return hasher.finalize()
    }

    private func pollLiveActivity() async {
        guard phoneLinkRunning else {
            liveActivityPublisher = nil
            return
        }
        var activity = PhoneCallLiveActivity()
        if let calls = try? await PhoneLinkBridge.request("calls_active") as? [[String: Any]], !calls.isEmpty {
            activity.callActive = true
            let first = calls[0]
            activity.callerName = first["name"] as? String ?? (first["number"] as? String)
        }
        if let control = try? await PhoneLinkBridge.request("call_control_status") as? [String: Any],
           let status = control["status"] as? String {
            activity.controlText = Self.controlText(status)
        }
        liveActivityPublisher = activity
    }

    private static func controlText(_ status: String) -> String? {
        switch status {
        case "ready": return nil
        case "bluetoothOff": return "Bluetooth is off"
        case "notPaired": return "Phone isn't paired"
        case "notConnected": return "Not connected"
        case "connecting": return "Connecting…"
        case "starting": return "Starting…"
        case "connectionFailed": return "Connection failed"
        case "off": return "Call control is off"
        default: return status
        }
    }
}

public struct PhoneLinkStatus: Codable, Sendable {
    public let running: Bool
    public let bundleIdentifier: String?
}

public struct PhoneLinkAppInfo: Codable, Sendable {
    public let installed: Bool
    public let running: Bool
    public let version: String?
    public let path: String?
    public let bundleIdentifier: String?
}

public enum PhoneLinkLaunchResult: Sendable {
    case launched
    case notInstalled
    case failed
}
