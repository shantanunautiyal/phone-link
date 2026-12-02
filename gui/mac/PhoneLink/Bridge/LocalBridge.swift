import Foundation
import Network
import PhoneLinkEngine
import PhoneLinkKit

/// A tiny loopback JSON bridge the Droppy companion droplet (droplets/phonelink) uses to ask the
/// Phone Link engine for phone data and to run controls. It listens on 127.0.0.1, writes the
/// connection info (port + random token) to `/tmp/phonelink_bridge.json`, and answers one JSON
/// object per line.
///
/// Security: loopback only, random token per launch, and every request after the first must be
/// authenticated. This is a local companion channel, not a network service.
final class LocalBridge: @unchecked Sendable {
    private let controller: EngineController
    private var listener: NWListener?
    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
    private let queue = DispatchQueue(label: "dev.nlog.PhoneLink.bridge")

    /// Per-connection mutable state (buffer + auth flag), shared between @Sendable callbacks.
    private final class ConnectionState: @unchecked Sendable {
        var buffer = Data()
        var authenticated = false
    }

    init(controller: EngineController) {
        self.controller = controller
    }

    func start() {
        do {
            let listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { [weak self] connection in
                // Loopback only.
                if case .hostPort(let host, _) = connection.endpoint {
                    switch host {
                    case .ipv4(let address):
                        if address.isLoopback { self?.accept(connection) } else { connection.cancel() }
                    case .ipv6(let address):
                        if address.isLoopback { self?.accept(connection) } else { connection.cancel() }
                    default:
                        connection.cancel()
                    }
                } else {
                    connection.cancel()
                }
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .ready = state {
                    if let port = listener.port?.rawValue, port != 0 {
                        self?.publish(port: port)
                    }
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            NSLog("Phone Link bridge: listener failed: \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func publish(port: UInt16) {
        let info: [String: Any] = ["version": 1, "port": Int(port), "token": token]
        guard let data = try? JSONSerialization.data(withJSONObject: info) else { return }
        let url = URL(fileURLWithPath: "/tmp/phonelink_bridge.json")
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        let state = ConnectionState()
        connection.start(queue: queue)
        receive(connection, state: state)
    }

    private func receive(_ connection: NWConnection, state: ConnectionState) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            if let data, !data.isEmpty {
                state.buffer.append(data)
            }
            self.drain(connection, state: state)
            if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, state: state)
            }
        }
    }

    private func drain(_ connection: NWConnection, state: ConnectionState) {
        while let newline = state.buffer.firstIndex(of: 0x0A) {
            let line = state.buffer[..<newline]
            state.buffer.removeSubrange(...newline)
            guard !line.isEmpty else { continue }
            handle(line: line, connection: connection, state: state)
        }
    }

    private func handle(line: Data, connection: NWConnection, state: ConnectionState) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let method = object["method"] as? String
        else {
            send(["id": NSNull(), "ok": false, "error": "bad request"], to: connection)
            return
        }
        let id: Any = {
            if let number = object["id"] as? NSNumber { return number.intValue }
            if let string = object["id"] as? String { return string }
            return NSNull()
        }()

        if method == "auth" {
            let params = object["params"] as? [String: Any]
            state.authenticated = (params?["token"] as? String) == token
            send(["id": id, "ok": state.authenticated, "error": NSNull()], to: connection)
            if !state.authenticated { connection.cancel() }
            return
        }

        guard state.authenticated else {
            send(["id": id, "ok": false, "error": "unauthorized"], to: connection)
            connection.cancel()
            return
        }

        let paramsData = (try? JSONSerialization.data(withJSONObject: object["params"] ?? [:])) ?? Data()
        let requestID = id
        Task { @MainActor in
            let params = (try? JSONSerialization.jsonObject(with: paramsData)) as? [String: Any] ?? [:]
            let result: Any
            do {
                switch method {
                case "ping":
                    result = ["pong": true]

                case "status":
                    result = statusJSON()

                case "device_info":
                    let info = try controller.engine.phone().info()
                    var device: [String: Any] = [
                        "id": info.id,
                        "name": info.name,
                        "connected": info.connected,
                        "allFeaturesDisabled": info.allFeaturesDisabled,
                    ]
                    if let manufacturer = info.manufacturer { device["manufacturer"] = manufacturer } else { device["manufacturer"] = NSNull() }
                    if let model = info.model { device["model"] = model } else { device["model"] = NSNull() }
                    if let osVersion = info.osVersion { device["osVersion"] = osVersion } else { device["osVersion"] = NSNull() }
                    result = device

                case "device_status":
                    result = deviceStatusJSON()

                case "notifications_list":
                    let items = try controller.engine.notifications().list().map { notificationJSON($0) }
                    result = items

                case "notifications_reply":
                    let key = params["key"] as? String ?? ""
                    let actionIndex = (params["actionIndex"] as? NSNumber)?.int32Value ?? 0
                    let text = params["text"] as? String ?? ""
                    try controller.engine.notifications().reply(key: key, actionIndex: actionIndex, text: text)
                    result = ["replied": true]

                case "notifications_dismiss":
                    let key = params["key"] as? String ?? ""
                    _ = try await controller.engine.notifications().dismiss(key: key)
                    result = ["dismissed": true]

                case "notifications_action":
                    let key = params["key"] as? String ?? ""
                    let actionIndex = (params["actionIndex"] as? NSNumber)?.int32Value ?? 0
                    try controller.engine.notifications().pressAction(key: key, actionIndex: actionIndex)
                    result = ["actionSent": true]

                case "notifications_clear":
                    _ = try await controller.engine.notifications().clearAll()
                    result = ["cleared": true]

                case "control_dnd_toggle":
                    result = outcomeJSON(try controller.engine.deviceStatus().toggleDoNotDisturb())

                case "control_ringer_cycle":
                    result = outcomeJSON(try controller.engine.deviceStatus().cycleRingerMode())

                case "control_ring_my_phone":
                    result = outcomeJSON(try controller.engine.deviceStatus().ringMyPhone())

                case "control_stop_ringing":
                    result = outcomeJSON(try controller.engine.deviceStatus().stopRinging())

                case "mirror_status":
                    let sessions = try controller.engine.screenMirroring().sessions().map { session -> [String: Any] in
                        ["id": session.id, "packageName": session.packageName, "phoneScreen": session.phoneScreen, "state": "\(session.state)"]
                    }
                    result = sessions

                case "mirror_close":
                    let sessionId = params["sessionId"] as? String ?? ""
                    try controller.engine.screenMirroring().closeSession(sessionId: sessionId)
                    result = ["closed": true]

                case "call_control_status":
                    let state = try controller.engine.calling().controlState()
                    result = [
                        "status": "\(state.status)",
                        "offered": state.offered,
                        "pcConsent": state.pcConsent,
                        "enabled": state.enabled,
                        "canTakeAudio": state.canTakeAudio,
                    ]

                case "calls_active":
                    let calls = try controller.engine.calling().activeCalls().map { call -> [String: Any] in
                        var json: [String: Any] = [
                            "id": call.id,
                            "number": call.number,
                            "incoming": call.incoming,
                            "status": "\(call.status)",
                            "waiting": call.waiting,
                            "onComputer": call.onComputer,
                            "muted": call.muted,
                            "canMute": call.canMute,
                        ]
                        if let name = call.name { json["name"] = name } else { json["name"] = NSNull() }
                        if let talkingSinceMs = call.talkingSinceMs { json["talkingSinceMs"] = talkingSinceMs } else { json["talkingSinceMs"] = NSNull() }
                        return json
                    }
                    result = calls

                case "refresh":
                    try controller.engine.refresh()
                    result = ["refreshed": true]

                default:
                    throw BridgeError.unknownMethod(method)
                }
                send(["id": requestID, "ok": true, "result": encode(result)], to: connection)
            } catch {
                send(["id": requestID, "ok": false, "error": error.localizedDescription], to: connection)
            }
        }
    }

    private func send(_ object: [String: Any], to connection: NWConnection) {
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let line = String(data: data, encoding: .utf8)?.appending("\n").data(using: .utf8)
        else { return }
        connection.send(content: line, completion: .contentProcessed { _ in })
    }

    // MARK: - JSON builders

    @MainActor private func statusJSON() -> [String: Any] {
        var json: [String: Any] = ["running": true, "connected": controller.connected]
        if let phone = controller.phone {
            json["phone"] = phone.name
        } else {
            json["phone"] = NSNull()
        }
        return json
    }

    @MainActor private func deviceStatusJSON() -> [String: Any] {
        guard let status = try? controller.engine.deviceStatus().status() else {
            return ["live": false]
        }
        var json: [String: Any] = ["live": status.live, "metered": status.metered]
        if let mobileData = status.mobileData {
            json["mobileData"] = mobileData
        }
        switch status.battery {
        case .unknown:
            json["battery"] = ["state": "unknown"]
        case let .level(percent, charging, powerSave):
            json["battery"] = ["state": "level", "percent": percent, "charging": charging, "powerSave": powerSave]
        }
        switch status.bluetooth {
        case .on: json["bluetooth"] = "on"
        case .off: json["bluetooth"] = "off"
        case .unknown: json["bluetooth"] = "unknown"
        }
        switch status.wifi {
        case .unknown: json["wifi"] = ["state": "unknown"]
        case .notConnected: json["wifi"] = ["state": "notConnected"]
        case let .bars(level): json["wifi"] = ["state": "bars", "level": level]
        }
        switch status.cellular {
        case .unknown: json["cellular"] = ["state": "unknown"]
        case .airplaneMode: json["cellular"] = ["state": "airplaneMode"]
        case .noSim: json["cellular"] = ["state": "noSim"]
        case let .bars(level, max, operatorName, _):
            var cellular: [String: Any] = ["state": "bars", "level": level, "max": max]
            if let operatorName { cellular["operator"] = operatorName } else { cellular["operator"] = NSNull() }
            json["cellular"] = cellular
        }
        if let dnd = status.doNotDisturb {
            json["doNotDisturb"] = ["shown": "\(dnd.shown)", "enabled": dnd.enabled]
        }
        if let ringer = status.ringer {
            json["ringer"] = ["shown": "\(ringer.shown)", "enabled": ringer.enabled]
        }
        if let ring = status.ringMyPhone {
            json["ringMyPhone"] = ["shown": "\(ring.shown)", "enabled": ring.enabled, "canStop": ring.canStop]
        }
        return json
    }

    private func notificationJSON(_ n: PhoneNotification) -> [String: Any] {
        var json: [String: Any] = [
            "key": n.key,
            "packageName": n.packageName,
            "body": n.body,
            "timeMs": n.timeMs,
            "pinned": n.pinned,
        ]
        json["title"] = n.title.map { $0 as Any } ?? NSNull()
        if let appName = n.appName { json["appName"] = appName }
        if let subtitle = n.subtitle { json["subtitle"] = subtitle }
        if let reply = n.reply {
            json["reply"] = ["name": reply.name, "index": reply.index]
        }
        json["actions"] = n.actions.map { ["name": $0.name, "index": $0.index] }
        return json
    }

    private func outcomeJSON(_ outcome: StatusControlOutcome) -> [String: Any] {
        switch outcome {
        case .sent:
            return ["outcome": "sent"]
        case let .prompt(prompt):
            return ["outcome": "prompt", "prompt": "\(prompt)"]
        case .notAvailable:
            return ["outcome": "notAvailable"]
        }
    }

    private func encode(_ value: Any) -> Any {
        if let data = try? JSONSerialization.data(withJSONObject: value), let object = try? JSONSerialization.jsonObject(with: data) {
            return object
        }
        return String(describing: value)
    }
}

private enum BridgeError: LocalizedError {
    case unknownMethod(String)
    var errorDescription: String? {
        switch self {
        case let .unknownMethod(method): return "Unknown method: \(method)"
        }
    }
}
