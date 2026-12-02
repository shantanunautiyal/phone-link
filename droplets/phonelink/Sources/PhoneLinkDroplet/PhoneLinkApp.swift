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
}
