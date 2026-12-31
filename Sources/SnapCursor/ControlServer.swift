import Darwin
import Foundation
import SnapCore

enum ControlServerError: LocalizedError {
    case socketCreate(Int32)
    case socketBind(String, Int32)
    case socketListen(Int32)

    var errorDescription: String? {
        switch self {
        case .socketCreate(let code):
            return "Could not create control socket: \(String(cString: strerror(code)))"
        case .socketBind(let path, let code):
            return "Could not bind control socket at \(path): \(String(cString: strerror(code)))"
        case .socketListen(let code):
            return "Could not listen on control socket: \(String(cString: strerror(code)))"
        }
    }
}

/// Unix-domain-socket listener inside the SnapCursor app. Each client sends one
/// JSON line and gets one JSON line back. The handler always runs on the main
/// thread, where the engine and menu bar state live.
final class ControlServer {
    typealias Handler = (ControlRequest) -> ControlResponse

    private let queue = DispatchQueue(label: "dev.william.snapcursor.control")
    private let path: String
    private let handler: Handler
    private var listenFD: Int32 = -1
    private var source: DispatchSourceRead?

    init(path: String = SnapControlEndpoint.socketPath, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    deinit {
        stop()
    }

    func start() throws {
        guard listenFD < 0 else { return }
        let directory = (path as NSString).deletingLastPathComponent
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            atPath: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory)
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw ControlServerError.socketCreate(errno) }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(path.utf8CString)
        guard pathBytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            close(fd)
            throw ControlServerError.socketBind(path, ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            pathBytes.withUnsafeBytes { bytes in
                raw.copyMemory(from: bytes)
            }
        }
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw ControlServerError.socketBind(path, code)
        }
        chmod(path, 0o600)

        guard listen(fd, 8) == 0 else {
            let code = errno
            close(fd)
            unlink(path)
            throw ControlServerError.socketListen(code)
        }

        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        readSource.setEventHandler { [weak self] in
            self?.acceptConnections()
        }
        readSource.setCancelHandler {
            close(fd)
        }
        source = readSource
        listenFD = fd
        readSource.resume()
    }

    func stop() {
        if let source {
            source.cancel()
            self.source = nil
        }
        listenFD = -1
        unlink(path)
    }

    private func acceptConnections() {
        while listenFD >= 0 {
            let client = accept(listenFD, nil, nil)
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            handleClient(client)
            close(client)
        }
    }

    private func handleClient(_ fd: Int32) {
        // Accepted sockets inherit O_NONBLOCK from the listening socket on
        // macOS; clear it so recv waits for the request instead of racing it.
        let flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
        }
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.count < SnapControlEndpoint.maxMessageBytes {
            let count = recv(fd, &buffer, buffer.count, 0)
            if count > 0 {
                data.append(buffer, count: count)
                if data.contains(0x0A) { break }
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                break
            }
        }

        let lineData = data.prefix { $0 != 0x0A }
        let response: ControlResponse
        if let request = try? JSONDecoder().decode(ControlRequest.self, from: Data(lineData)) {
            response = DispatchQueue.main.sync {
                handler(request)
            }
        } else {
            response = ControlResponse(ok: false, error: "invalid control request")
        }

        guard var encoded = try? JSONEncoder().encode(response) else { return }
        encoded.append(0x0A)
        encoded.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let written = send(fd, base + sent, raw.count - sent, 0)
                if written > 0 {
                    sent += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }
}
