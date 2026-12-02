import Combine
import DroppyKit
import SwiftUI

/// The live activity model the compact row and expanded card render.
struct PhoneCallLiveActivity: Equatable, Sendable {
    var callActive = false
    var callerName: String?
    var controlText: String?
}

/// Live activity: the phone's call control state, and the active call (if any), as a compact row
/// beside the notch and an expanded card.
extension PhoneLinkDroplet: LiveActivityProviding {
    public var liveActivityState: AnyPublisher<LiveActivityState?, Never> {
        $liveActivityPublisher
            .map { activity -> LiveActivityState? in
                guard let activity else { return nil }
                let active = activity.callActive || activity.controlText != nil
                guard active else { return nil }
                let title = activity.callActive ? (activity.callerName ?? "Call") : "Phone Link"
                let detail = activity.controlText ?? ""
                return LiveActivityState(
                    priority: .status,
                    kind: .call,
                    accessibilityTitle: title,
                    accessibilityValue: { detail }
                )
            }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    public func liveActivitySeatDidChange(_ seat: DropletLiveActivitySeat) {
        // No work to stop/start: the poller is cheap and the seat is not a signal to change it.
    }

    public func makeCompactLeading() -> AnyView {
        AnyView(PhoneCallCompactLeading(droplet: self))
    }

    public func makeCompactTrailing() -> AnyView {
        AnyView(PhoneCallCompactTrailing(droplet: self))
    }

    public func makeCompactLeading(context: CompactLiveActivityContext) -> AnyView {
        AnyView(PhoneCallCompactLeading(droplet: self))
    }

    public func makeCompactTrailing(context: CompactLiveActivityContext) -> AnyView {
        AnyView(PhoneCallCompactTrailing(droplet: self))
    }

    public func makeExpanded(context: LiveActivityContext) -> AnyView {
        AnyView(PhoneCallExpanded(droplet: self))
    }
}

struct PhoneCallCompactLeading: View {
    @ObservedObject var droplet: PhoneLinkDroplet

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "phone.fill")
                .font(.system(size: 12, weight: .semibold))
            Circle()
                .fill(droplet.liveActivity?.callActive == true ? Color.green : Color.secondary)
                .frame(width: 6, height: 6)
        }
    }
}

struct PhoneCallCompactTrailing: View {
    @ObservedObject var droplet: PhoneLinkDroplet

    var body: some View {
        if let activity = droplet.liveActivity {
            Text(activity.callActive ? (activity.callerName ?? "Call") : (activity.controlText ?? "Phone Link"))
                .font(.callout.weight(.medium))
                .lineLimit(1)
        }
    }
}

struct PhoneCallExpanded: View {
    @ObservedObject var droplet: PhoneLinkDroplet

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "phone.fill")
                Text("Phone Link calls")
                    .font(.headline)
            }
            if let activity = droplet.liveActivity {
                Text(activity.callActive ? "On a call" : "No active call")
                    .font(.subheadline)
                if let caller = activity.callerName {
                    Text(caller)
                        .font(.body.weight(.medium))
                }
                if let detail = activity.controlText {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(12)
    }
}
