import Foundation
import Network

/// One connection to one listener, found through `Browser` or given as host and port.
public final class Client<Message: Codable & Sendable>: @unchecked Sendable {
    private let channel: Channel<Message>

    /// Messages from the listener. Finishes when the connection ends.
    public var messages: AsyncThrowingStream<Message, Error> { channel.incoming }

    public init(endpoint: NWEndpoint, entry: PSKEntry, keepalive: Keepalive = .standard) {
        channel = Channel(
            connection: NWConnection(
                to: endpoint, using: TLSParameters.make(entries: [entry], keepalive: keepalive))
        )
    }

    /// A direct address, for example over Tailscale or a VPN, with no Bonjour.
    public convenience init(host: String, port: UInt16, entry: PSKEntry, keepalive: Keepalive = .standard) {
        self.init(
            endpoint: .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!),
            entry: entry,
            keepalive: keepalive
        )
    }

    /// Completes after the TLS handshake. Throws if the key or identity does not match.
    public func connect() async throws {
        try await channel.start()
    }

    public func send(_ message: Message) async throws {
        try await channel.send(message)
    }

    public func close() {
        channel.close()
    }
}
