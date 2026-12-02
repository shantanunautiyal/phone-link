import Foundation

/// Client for the loopback JSON bridge the Phone Link app exposes when it runs
/// (`/tmp/phonelink_bridge.json` → `127.0.0.1:<port>`, token-authenticated).
///
/// Uses plain POSIX sockets on a detached thread (no @Sendable callback captures).
enum PhoneLinkBridge {
    struct Info {
        let port: Int
        let token: String
    }

    static func loadInfo() -> Info? {
        let url = URL(fileURLWithPath: "/tmp/phonelink_bridge.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let port = object["port"] as? Int,
              let token = object["token"] as? String
        else { return nil }
        return Info(port: port, token: token)
    }

    static func request(_ method: String, params: [String: Any] = [:]) async throws -> Any {
        guard let info = loadInfo() else {
            throw BridgeError.notRunning
        }
        let paramsData = (try? JSONSerialization.data(withJSONObject: params)) ?? Data()
        return try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                do {
                    let decoded = (try? JSONSerialization.jsonObject(with: paramsData)) as? [String: Any] ?? [:]
                    let result = try Self.syncRequest(info: info, method: method, params: decoded)
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private static func syncRequest(info: Info, method: String, params: [String: Any]) throws -> Any {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw BridgeError.socketFailed }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(info.port).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else { throw BridgeError.socketFailed }

        let id = Int(Date().timeIntervalSince1970 * 1000) % 1_000_000
        let auth: [String: Any] = ["id": id, "method": "auth", "params": ["token": info.token]]
        let request: [String: Any] = ["id": id, "method": method, "params": params]
        guard let authLine = try? JSONSerialization.data(withJSONObject: auth),
              let requestLine = try? JSONSerialization.data(withJSONObject: request)
        else { throw BridgeError.badRequest }

        var out = Data()
        out.append(authLine)
        out.append(0x0A)
        out.append(requestLine)
        out.append(0x0A)

        var sent = 0
        while sent < out.count {
            let n = out.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int in
                write(fd, raw.baseAddress!.advanced(by: sent), out.count - sent)
            }
            guard n > 0 else { throw BridgeError.socketFailed }
            sent += n
        }

        // Read until the response line for our id arrives (blocking reads with an 8s socket timeout).
        var tv = timeval(tv_sec: 8, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var buffer = Data()
        while true {
            var byte = [UInt8](repeating: 0, count: 4096)
            let n = read(fd, &byte, byte.count)
            if n > 0 {
                buffer.append(contentsOf: byte[0..<n])
                while let newline = buffer.firstIndex(of: 0x0A) {
                    let line = buffer[..<newline]
                    buffer.removeSubrange(...newline)
                    if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                       let replyID = object["id"] as? Int, replyID == id {
                        if let ok = object["ok"] as? Bool, ok {
                            return object["result"] ?? NSNull()
                        }
                        throw BridgeError.remote(object["error"] as? String ?? "bridge error")
                    }
                }
            } else if n == 0 {
                throw BridgeError.closed
            } else if errno == EAGAIN {
                throw BridgeError.timedOut
            } else {
                throw BridgeError.socketFailed
            }
        }
    }
}

enum BridgeError: LocalizedError {
    case notRunning
    case badRequest
    case socketFailed
    case closed
    case timedOut
    case remote(String)

    var errorDescription: String? {
        switch self {
        case .notRunning:
            return "Phone Link isn't running (its local bridge isn't available)."
        case .badRequest:
            return "The Phone Link bridge request couldn't be built."
        case .socketFailed:
            return "The Phone Link bridge connection failed."
        case .closed:
            return "The Phone Link bridge closed the connection."
        case .timedOut:
            return "The Phone Link bridge didn't answer in time."
        case let .remote(message):
            return message
        }
    }
}
