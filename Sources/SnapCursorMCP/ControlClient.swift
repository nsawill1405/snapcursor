import Darwin
import Foundation
import SnapCore

enum ControlClientError: LocalizedError {
    case socketCreate(Int32)
    case connect(String, String)
    case write(String)
    case read(String)
    case closed
    case tooLarge
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .socketCreate(let code):
            return "Could not create control socket: \(String(cString: strerror(code)))"
        case .connect(let path, let message):
            return "SnapCursor is not running or its control socket is unavailable at \(path) (\(message)). Launch SnapCursor.app first."
        case .write(let message):
            return "Could not send the control request: \(message)"
        case .read(let message):
            return "Could not read the control response: \(message)"
        case .closed:
            return "SnapCursor closed the control connection before responding."
        case .tooLarge:
            return "SnapCursor's control response was too large."
        case .invalidResponse:
            return "SnapCursor returned an invalid control response."
        }
    }
}

/// One-request-per-connection client for the app's local control socket.
struct ControlClient {
    let path: String

    init(path: String = SnapControlEndpoint.socketPath) {
        self.path = path
    }

    func send(_ request: ControlRequest) throws -> ControlResponse {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlClientError.socketCreate(errno) }
        defer { close(fd) }

        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw ControlClientError.connect(path, "socket path is too long")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            pathBytes.withUnsafeBytes { bytes in
                raw.copyMemory(from: bytes)
            }
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                connect(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else {
            let message = String(cString: strerror(errno))
            throw ControlClientError.connect(path, message)
        }

        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)
        try payload.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let written = Darwin.send(fd, base + sent, raw.count - sent, 0)
                if written > 0 {
                    sent += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    let message = written < 0 ? String(cString: strerror(errno)) : "connection closed"
                    throw ControlClientError.write(message)
                }
            }
        }

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < SnapControlEndpoint.maxMessageBytes {
            let count = recv(fd, &buffer, buffer.count, 0)
            if count > 0 {
                data.append(buffer, count: count)
                if data.contains(0x0A) { break }
            } else if count == 0 {
                if data.isEmpty { throw ControlClientError.closed }
                break
            } else if errno == EINTR {
                continue
            } else {
                throw ControlClientError.read(String(cString: strerror(errno)))
            }
        }
        guard data.count < SnapControlEndpoint.maxMessageBytes else {
            throw ControlClientError.tooLarge
        }
        let line = data.prefix { $0 != 0x0A }
        guard let response = try? JSONDecoder().decode(ControlResponse.self, from: Data(line)) else {
            throw ControlClientError.invalidResponse
        }
        return response
    }
}
