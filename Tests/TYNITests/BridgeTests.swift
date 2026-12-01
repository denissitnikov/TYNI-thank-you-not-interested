import XCTest
@testable import TYNI

final class BridgeTests: XCTestCase {
    func testEncodeDecodeNotInterestedCommand() throws {
        let cmd = BridgeCommand(action: .notInterested, timestamp: 1234.5)
        let data = try cmd.encodedJSON()
        let decoded = try BridgeCommand.decode(from: data)
        XCTAssertEqual(decoded, cmd)
    }

    func testEncodeDecodeDontRecommendCommand() throws {
        let cmd = BridgeCommand(action: .dontRecommendChannel, timestamp: 999.0)
        let data = try cmd.encodedJSON()
        let decoded = try BridgeCommand.decode(from: data)
        XCTAssertEqual(decoded.action, .dontRecommendChannel)
    }

    func testDecodeBridgeResponse() throws {
        let json = Data(#"{"status":"ok","action":"not_interested"}"#.utf8)
        let response = try BridgeResponse.decode(from: json)
        XCTAssertEqual(response.status, "ok")
        XCTAssertEqual(response.action, .notInterested)
        XCTAssertNil(response.detail)
    }

    func testEncodeDecodeUndoCommand() throws {
        let cmd = BridgeCommand(action: .undo, timestamp: 456.0)
        let data = try cmd.encodedJSON()
        let decoded = try BridgeCommand.decode(from: data)
        XCTAssertEqual(decoded.action, .undo)
    }
}
