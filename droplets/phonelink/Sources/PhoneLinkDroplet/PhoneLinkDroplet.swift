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

/// The droplet: a shelf widget that shows whether Phone Link is running (and launches it), and a
/// set of MCP tools AI apps can call through Droppy's MCP server.
@MainActor
public final class PhoneLinkDroplet: NSObject, ObservableObject, Droplet {
    public nonisolated static let id: DropletID = "phonelink"

    private var host: DropletHost?
    private var appObservers: [NSObjectProtocol] = []
    @Published private var phoneLinkRunning = false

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
            self?.phoneLinkRunning = PhoneLinkApp.isRunning
        })
        appObservers.append(center.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.phoneLinkRunning = PhoneLinkApp.isRunning
        })
    }

    public func deactivate() {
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
}

public struct PhoneLinkStatus: Codable, Sendable {
    public let running: Bool
    public let bundleIdentifier: String?
}

public enum PhoneLinkLaunchResult: Sendable {
    case launched
    case notInstalled
    case failed
}
