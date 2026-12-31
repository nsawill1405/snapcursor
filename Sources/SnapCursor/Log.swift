import Foundation

enum Log {
    private static let lock = NSLock()
    private static let fileURL: URL = {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("SnapCursor.log")
    }()

    static func reset() {
        lock.lock()
        defer { lock.unlock() }
        let header = "----- SnapCursor \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev") started \(timestamp()) -----\n"
        try? header.data(using: .utf8)?.write(to: fileURL, options: .atomic)
    }

    static func info(_ message: String) {
        write("INFO", message)
    }

    static func warn(_ message: String) {
        write("WARN", message)
    }

    static var filePath: String { fileURL.path }

    private static func write(_ level: String, _ message: String) {
        let line = "\(timestamp()) [\(level)] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        lock.lock()
        defer { lock.unlock() }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: fileURL, options: .atomic)
        }
        if isatty(STDERR_FILENO) != 0 {
            FileHandle.standardError.write(data)
        }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter.string(from: Date())
    }
}
