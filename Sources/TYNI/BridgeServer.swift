import Foundation
import Network

/// Local WebSocket server on 127.0.0.1 that relays hotkey commands to connected browser tabs.
@MainActor
final class BridgeServer {
    static let defaultPort: UInt16 = 48912

    private let port: UInt16
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private let queue = DispatchQueue(label: "com.local.tyni.bridge")

    var onConnectionCountChanged: ((Int) -> Void)?
    var onZapSucceeded: ((BridgeAction) -> Void)?
    var onZapFailed: ((BridgeAction, String?) -> Void)?
    var onError: ((String) -> Void)?

    init(port: UInt16 = BridgeServer.defaultPort) {
        self.port = port
    }

    func start() {
        guard listener == nil else { return }

        let wsOptions = NWProtocolWebSocket.Options()
        wsOptions.autoReplyPing = true

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: port)!
        )
        parameters.defaultProtocolStack.applicationProtocols.insert(wsOptions, at: 0)

        do {
            let listener = try NWListener(using: parameters)
            listener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if case .failed(let error) = state {
                        self.onError?("Bridge listener failed: \(error.localizedDescription)")
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor [weak self] in
                    self?.accept(connection)
                }
            }
            listener.start(queue: queue)
            self.listener = listener
        } catch {
            onError?("Failed to start bridge server: \(error.localizedDescription)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections.values {
            connection.cancel()
        }
        connections.removeAll()
        onConnectionCountChanged?(0)
    }

    func send(action: BridgeAction) {
        let command = BridgeCommand(action: action)
        guard let payload = try? command.encodedJSON() else { return }

        let metadata = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "tyni-cmd", metadata: [metadata])

        for connection in connections.values {
            connection.send(content: payload, contentContext: context, isComplete: true, completion: .contentProcessed { _ in })
        }
    }

    private func accept(_ connection: NWConnection) {
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        onConnectionCountChanged?(connections.count)

        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch state {
                case .failed, .cancelled:
                    self.connections.removeValue(forKey: id)
                    self.onConnectionCountChanged?(self.connections.count)
                default:
                    break
                }
            }
        }

        connection.start(queue: queue)
        receiveNext(on: connection)
    }

    private func receiveNext(on connection: NWConnection) {
        connection.receiveMessage { [weak self] data, _, _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let data, let response = try? BridgeResponse.decode(from: data) {
                    if response.status == "ok", let action = response.action, action != .ping {
                        self.onZapSucceeded?(action)
                    } else if response.status != "ok", let action = response.action, action != .ping {
                        self.onZapFailed?(action, response.detail)
                    }
                }
                if error == nil {
                    self.receiveNext(on: connection)
                }
            }
        }
    }
}
