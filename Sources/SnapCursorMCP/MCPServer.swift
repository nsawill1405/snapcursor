import Foundation
import SnapCore

/// Minimal MCP stdio server. Reads newline-delimited JSON-RPC from stdin and
/// writes responses to stdout. All SnapCursor actions go through ControlClient.
struct MCPServer {
    private let client: ControlClient
    private let supportedProtocolVersions = ["2025-06-18", "2025-03-26", "2024-11-05"]

    init(client: ControlClient) {
        self.client = client
    }

    func run() {
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let value = try? JSONSerialization.jsonObject(with: data),
                  let object = value as? [String: Any] else {
                send(errorResponse(id: NSNull(), code: -32700, message: "Parse error"))
                continue
            }
            if let response = handle(object) {
                send(response)
            }
        }
    }

    private func send(_ object: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(object),
              var data = try? JSONSerialization.data(withJSONObject: object, options: []) else {
            return
        }
        data.append(0x0A)
        FileHandle.standardOutput.write(data)
    }

    private func handle(_ object: [String: Any]) -> [String: Any]? {
        let hasID = object.keys.contains("id")
        let id: Any = object["id"] ?? NSNull()
        guard let method = object["method"] as? String else {
            guard hasID else { return nil }
            return errorResponse(id: id, code: -32600, message: "Invalid Request")
        }
        if method.hasPrefix("notifications/") || !hasID {
            return nil
        }
        let params = (object["params"] as? [String: Any]) ?? [:]

        switch method {
        case "initialize":
            let requested = params["protocolVersion"] as? String
            let version: String
            if let requested, supportedProtocolVersions.contains(requested) {
                version = requested
            } else {
                version = supportedProtocolVersions[0]
            }
            return successResponse(id: id, result: [
                "protocolVersion": version,
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "snapcursor", "version": "0.1.0"],
                "instructions": "Controls the local SnapCursor app. Use get_status to inspect guidance and visuals, set_enabled to pause or resume guidance, and set_visuals to show or hide the aiming overlay.",
            ])

        case "ping":
            return successResponse(id: id, result: [:])

        case "tools/list":
            return successResponse(id: id, result: ["tools": Self.tools])

        case "tools/call":
            return successResponse(id: id, result: callTool(params))

        default:
            return errorResponse(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    private func callTool(_ params: [String: Any]) -> [String: Any] {
        guard let name = params["name"] as? String else {
            return toolError("Missing tool name")
        }
        let arguments = (params["arguments"] as? [String: Any]) ?? [:]
        let request: ControlRequest

        switch name {
        case "get_status":
            request = ControlRequest(command: .status)
        case "set_enabled":
            guard let enabled = arguments["enabled"] as? Bool else {
                return toolError("enabled must be a boolean")
            }
            request = ControlRequest(command: .setEnabled, value: enabled)
        case "set_visuals":
            guard let visible = arguments["visible"] as? Bool else {
                return toolError("visible must be a boolean")
            }
            request = ControlRequest(command: .setVisuals, value: visible)
        default:
            return toolError("Unknown tool: \(name)")
        }

        do {
            let response = try client.send(request)
            guard response.ok else {
                return toolError(response.error ?? "SnapCursor rejected the request")
            }
            guard let status = response.status else {
                return toolError("SnapCursor returned no status")
            }
            return toolResult(status, updated: request.command != .status)
        } catch {
            return toolError(error.localizedDescription)
        }
    }

    private func toolResult(_ status: SnapStatus, updated: Bool) -> [String: Any] {
        var result: [String: Any] = [
            "content": [["type": "text", "text": Self.summary(status, updated: updated)]],
            "isError": false,
        ]
        if let data = try? JSONEncoder().encode(status),
           let object = try? JSONSerialization.jsonObject(with: data),
           let dictionary = object as? [String: Any] {
            result["structuredContent"] = dictionary
        }
        return result
    }

    private func toolError(_ message: String) -> [String: Any] {
        [
            "content": [["type": "text", "text": message]],
            "isError": true,
        ]
    }

    private static func summary(_ status: SnapStatus, updated: Bool) -> String {
        if !status.engineReady {
            return "SnapCursor is running but its engine is not ready. Grant Accessibility permission first."
        }
        var parts = [
            "guidance \(status.enabled ? "on" : "off")",
            "visuals \(status.visuals ? "on" : "off")",
            "free aim \(status.freeAim ? "on" : "off")",
            "tap \(status.tapStatus)",
            "strength \(status.strength)",
            "\(status.targetCount) targets",
        ]
        if let app = status.scanApp {
            parts.append("in \(app)")
        }
        if status.scanTruncated {
            parts.append("(scan truncated)")
        }
        let prefix = updated ? "Updated. " : ""
        return prefix + "SnapCursor: " + parts.joined(separator: ", ") + "."
    }

    private func successResponse(id: Any, result: [String: Any]) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "result": result,
        ]
    }

    private func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": ["code": code, "message": message],
        ]
    }

    private static let tools: [[String: Any]] = [
        [
            "name": "get_status",
            "description": "Get SnapCursor's current state: whether guidance is enabled, whether visuals are on, free aim, event tap status, strength, and the last scan summary.",
            "inputSchema": [
                "type": "object",
                "properties": [:],
                "additionalProperties": false,
            ],
        ],
        [
            "name": "set_enabled",
            "description": "Turn SnapCursor guidance and cursor control on or off. Off releases the mouse back to macOS; on resumes aim assist.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "enabled": [
                        "type": "boolean",
                        "description": "true to turn SnapCursor on, false to turn it off.",
                    ],
                ],
                "required": ["enabled"],
                "additionalProperties": false,
            ],
        ],
        [
            "name": "set_visuals",
            "description": "Show or hide SnapCursor's on-screen aiming overlay (target hints). Showing visuals resumes guidance if free aim was active.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "visible": [
                        "type": "boolean",
                        "description": "true to show the aiming overlay, false to hide it.",
                    ],
                ],
                "required": ["visible"],
                "additionalProperties": false,
            ],
        ],
    ]
}
