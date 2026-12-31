import Foundation

/// Local IPC protocol between the running SnapCursor app and its MCP server.
/// The app listens on a user-only Unix domain socket under Application Support.
public enum SnapControlEndpoint {
    public static var socketPath: String {
        let support = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/SnapCursor", isDirectory: true)
        return support.appendingPathComponent("control.sock").path
    }

    public static let maxMessageBytes = 16_384
}

public enum ControlCommand: String, Codable, Sendable {
    case status = "status"
    case setEnabled = "set_enabled"
    case setVisuals = "set_visuals"
}

public struct ControlRequest: Codable, Sendable, Equatable {
    public let command: ControlCommand
    public let value: Bool?

    public init(command: ControlCommand, value: Bool? = nil) {
        self.command = command
        self.value = value
    }
}

public struct SnapStatus: Codable, Sendable, Equatable {
    public let engineReady: Bool
    public let enabled: Bool
    public let freeAim: Bool
    public let visuals: Bool
    public let tapStatus: String
    public let strength: String
    public let targetCount: Int
    public let scanApp: String?
    public let scanTruncated: Bool

    public init(
        engineReady: Bool,
        enabled: Bool,
        freeAim: Bool,
        visuals: Bool,
        tapStatus: String,
        strength: String,
        targetCount: Int,
        scanApp: String?,
        scanTruncated: Bool
    ) {
        self.engineReady = engineReady
        self.enabled = enabled
        self.freeAim = freeAim
        self.visuals = visuals
        self.tapStatus = tapStatus
        self.strength = strength
        self.targetCount = targetCount
        self.scanApp = scanApp
        self.scanTruncated = scanTruncated
    }

    enum CodingKeys: String, CodingKey {
        case engineReady = "engine_ready"
        case enabled
        case freeAim = "free_aim"
        case visuals
        case tapStatus = "tap_status"
        case strength
        case targetCount = "target_count"
        case scanApp = "scan_app"
        case scanTruncated = "scan_truncated"
    }
}

public struct ControlResponse: Codable, Sendable, Equatable {
    public let ok: Bool
    public let status: SnapStatus?
    public let error: String?

    public init(ok: Bool, status: SnapStatus? = nil, error: String? = nil) {
        self.ok = ok
        self.status = status
        self.error = error
    }

    enum CodingKeys: String, CodingKey {
        case ok
        case status
        case error
    }
}
