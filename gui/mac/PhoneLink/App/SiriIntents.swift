import AppIntents
import AppKit
import Foundation
import PhoneLinkEngine
import PhoneLinkKit

/// Siri and Shortcuts support: the Phone Link actions Apple's assistants can run. Each intent goes
/// through the app's own engine (same Microsoft account and selected phone), starting it when needed.

@MainActor
enum SiriSupport {
    /// The running app's engine controller (Siri launches the app before running an in-app intent).
    static func controller() throws -> EngineController {
        guard let delegate = NSApplication.shared.delegate as? AppDelegate else {
            throw SiriError(message: "Phone Link is not running.")
        }
        return delegate.controller
    }

    /// Starts the engine and returns it, or a clear error when sign-in or phone selection is needed.
    static func startedEngine() async throws -> any EngineProtocol {
        let controller = try controller()
        let status = try await controller.engine.start()
        if status.needsPhoneSelection {
            throw SiriError(message: "Open Phone Link and select your phone first.")
        }
        return controller.engine
    }
}

struct SiriError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// MARK: - Shortcuts catalog (makes the intents visible to Siri & Shortcuts)

struct PhoneLinkShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        return [
            AppShortcut(
                intent: GetPhoneLinkStatusIntent(),
                phrases: [
                    "Check \(.applicationName) status",
                    "Is my phone connected to \(.applicationName)?",
                    "\(.applicationName) phone status",
                ]
            ),
            AppShortcut(
                intent: SendPhoneMessageIntent(),
                phrases: [
                    "Send a message with \(.applicationName)",
                    "Send \(.applicationName) a message",
                    "Message someone using \(.applicationName)",
                ]
            ),
            AppShortcut(
                intent: RingPhoneIntent(),
                phrases: [
                    "Ring my phone with \(.applicationName)",
                    "Find my phone with \(.applicationName)",
                    "\(.applicationName) ring my phone",
                ]
            ),
            AppShortcut(
                intent: ToggleDoNotDisturbIntent(),
                phrases: [
                    "Toggle Do Not Disturb with \(.applicationName)",
                    "\(.applicationName) switch Do Not Disturb",
                ]
            ),
            AppShortcut(
                intent: ListNotificationsIntent(),
                phrases: [
                    "What are my notifications in \(.applicationName)?",
                    "Show \(.applicationName) notifications",
                    "\(.applicationName) list my phone notifications",
                ]
            ),
        ]
    }
}

// MARK: - Status

struct GetPhoneLinkStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Phone Link status"
    static let description = IntentDescription("Whether your phone is connected to Phone Link, and its battery.")

    static var parameterSummary: some ParameterSummary {
        Summary("Check the phone connection")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = try await SiriSupport.startedEngine()
        let phone = try engine.phone().info()
        var lines = [phone.name]
        if phone.connected {
            lines.append("Connected")
        } else {
            lines.append("Not connected")
        }
        if let os = phone.osVersion {
            lines.append("OS \(os)")
        }
        return .result(dialog: "\(lines.joined(separator: ", ")).")
    }
}

// MARK: - Send a message

struct SendPhoneMessageIntent: AppIntent {
    static let title: LocalizedStringResource = "Send a message with Phone Link"
    static let description = IntentDescription("Sends an SMS or RCS message from your phone.")

    @Parameter(title: "Message")
    var text: String

    @Parameter(title: "Recipient", description: "A phone number or e-mail address.")
    var recipient: String

    static var parameterSummary: some ParameterSummary {
        Summary("Send \(\.$text) to \(\.$recipient)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = try await SiriSupport.startedEngine()
        let status = try await engine.messaging().send(
            target: .newConversation(recipients: [recipient]),
            text: text,
            attachments: []
        )
        return .result(dialog: "Message sent.")
    }
}

// MARK: - Ring the phone

struct RingPhoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Ring my phone"
    static let description = IntentDescription("Rings your phone for 20 seconds.")

    static var parameterSummary: some ParameterSummary {
        Summary("Ring the phone")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = try await SiriSupport.startedEngine()
        _ = try engine.deviceStatus().ringMyPhone()
        return .result(dialog: "Ringing your phone.")
    }
}

// MARK: - Do Not Disturb

struct ToggleDoNotDisturbIntent: AppIntent {
    static let title: LocalizedStringResource = "Toggle Do Not Disturb"
    static let description = IntentDescription("Turns your phone's Do Not Disturb on or off.")

    static var parameterSummary: some ParameterSummary {
        Summary("Toggle Do Not Disturb")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = try await SiriSupport.startedEngine()
        let outcome = try engine.deviceStatus().toggleDoNotDisturb()
        switch outcome {
        case .sent:
            return .result(dialog: "Do Not Disturb toggled.")
        case .prompt(let prompt):
            return .result(dialog: "Your phone needs an answer: \(prompt).")
        case .notAvailable:
            throw SiriError(message: "Do Not Disturb is not available on this phone.")
        }
    }
}

// MARK: - Notifications

struct ListNotificationsIntent: AppIntent {
    static let title: LocalizedStringResource = "Phone notifications"
    static let description = IntentDescription("Lists the phone's current notifications.")

    static var parameterSummary: some ParameterSummary {
        Summary("List phone notifications")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let engine = try await SiriSupport.startedEngine()
        let notifications = try engine.notifications().list()
        guard !notifications.isEmpty else {
            return .result(dialog: "No notifications.")
        }
        let previews = notifications.prefix(5).compactMap { n -> String? in
            let app = n.appName ?? n.packageName
            let title = n.title ?? ""
            let body = n.body.isEmpty ? "" : ": \(n.body)"
            return title.isEmpty ? "\(app)\(body)" : "\(app) — \(title)\(body)"
        }
        let text = previews.joined(separator: ". ")
        let more = notifications.count > previews.count ? " And \(notifications.count - previews.count) more." : ""
        return .result(dialog: "\(text).\(more)")
    }
}
