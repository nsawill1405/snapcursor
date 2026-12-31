import XCTest
@testable import SnapCore

final class ControlProtocolTests: XCTestCase {

    func testRequestDecodesStatusWithoutValue() throws {
        let data = Data(#"{"command":"status"}"#.utf8)
        let request = try JSONDecoder().decode(ControlRequest.self, from: data)
        XCTAssertEqual(request, ControlRequest(command: .status))
    }

    func testRequestDecodesSetCommandsWithValue() throws {
        let enabled = try JSONDecoder().decode(
            ControlRequest.self,
            from: Data(#"{"command":"set_enabled","value":false}"#.utf8)
        )
        XCTAssertEqual(enabled, ControlRequest(command: .setEnabled, value: false))

        let visuals = try JSONDecoder().decode(
            ControlRequest.self,
            from: Data(#"{"command":"set_visuals","value":true}"#.utf8)
        )
        XCTAssertEqual(visuals, ControlRequest(command: .setVisuals, value: true))
    }

    func testResponseRoundTripUsesSnakeCaseStatusKeys() throws {
        let status = SnapStatus(
            engineReady: true,
            enabled: true,
            freeAim: false,
            visuals: false,
            tapStatus: "active",
            strength: "balanced",
            targetCount: 78,
            scanApp: "T3 Code (Beta)",
            scanTruncated: false
        )
        let response = ControlResponse(ok: true, status: status)
        let data = try JSONEncoder().encode(response)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let statusObject = try XCTUnwrap(object["status"] as? [String: Any])
        XCTAssertNotNil(statusObject["engine_ready"])
        XCTAssertNotNil(statusObject["free_aim"])
        XCTAssertNotNil(statusObject["target_count"])
        XCTAssertNotNil(statusObject["scan_app"])
        XCTAssertEqual(try JSONDecoder().decode(ControlResponse.self, from: data), response)
    }

    func testErrorResponseRoundTrip() throws {
        let response = ControlResponse(ok: false, status: nil, error: "engine is not running")
        let data = try JSONEncoder().encode(response)
        let decoded = try JSONDecoder().decode(ControlResponse.self, from: data)
        XCTAssertEqual(decoded, response)
        XCTAssertFalse(decoded.ok)
        XCTAssertEqual(decoded.error, "engine is not running")
    }
}
