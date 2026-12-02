import AppKit
import Foundation

/// The Phone Link app as macOS sees it: by bundle identifier, so a renamed copy still matches.
enum PhoneLinkApp {
    static let bundleIdentifier = "dev.nlog.PhoneLink"

    static var url: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }

    static var isRunning: Bool {
        NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier == bundleIdentifier
        }
    }

    /// The app's marketing version (`CFBundleShortVersionString`), read from its Info.plist.
    static var version: String? {
        guard let appURL = url,
              let info = NSDictionary(contentsOf: appURL.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
        else { return nil }
        return info["CFBundleShortVersionString"] as? String
    }

    /// The app's path on disk, for agents that want to inspect or launch it themselves.
    static var path: String? {
        url?.path
    }
}
