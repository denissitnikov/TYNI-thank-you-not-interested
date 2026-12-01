import Foundation

/// Supported actions sent from the native macOS app to the browser bridge.
public enum BridgeAction: String, Codable, Sendable, Equatable {
    case notInterested = "not_interested"
    case dontRecommendChannel = "dont_recommend_channel"
    case undo = "undo"
    case enterZapMode = "enter_zap_mode"
    case exitZapMode = "exit_zap_mode"
    case ping = "ping"
}

/// Command payload sent over the local WebSocket bridge.
public struct BridgeCommand: Codable, Sendable, Equatable {
    public let action: BridgeAction
    public let timestamp: TimeInterval

    public init(action: BridgeAction, timestamp: TimeInterval = Date().timeIntervalSince1970) {
        self.action = action
        self.timestamp = timestamp
    }

    public func encodedJSON() throws -> Data {
        try JSONEncoder().encode(self)
    }

    public static func decode(from data: Data) throws -> BridgeCommand {
        try JSONDecoder().decode(BridgeCommand.self, from: data)
    }
}

/// Response payload sent from the browser bridge back to the native app.
public struct BridgeResponse: Codable, Sendable, Equatable {
    public let status: String
    public let action: BridgeAction?
    public let detail: String?

    public init(status: String, action: BridgeAction? = nil, detail: String? = nil) {
        self.status = status
        self.action = action
        self.detail = detail
    }

    public static func decode(from data: Data) throws -> BridgeResponse {
        try JSONDecoder().decode(BridgeResponse.self, from: data)
    }
}
