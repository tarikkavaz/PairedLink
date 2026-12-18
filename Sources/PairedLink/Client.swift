import Foundation
import Network

/// One connection to one listener, found through `Browser` or given as host and port.
public final class Client<Message: Codable & Sendable>: @unchecked Sendable {
    private let endpoint: NWEndpoint
    private let parameters: NWParameters
    private let lock = NSLock()
    private var channel: Channel<Message>
    private var probe: NWConnection?
    private var closed = false

    /// Messages from the listener. Finishes when the connection ends. Read it after
    /// `connect()`: a Bonjour endpoint gets a new channel while connecting.
    public var messages: AsyncThrowingStream<Message, Error> { lock.withLock { channel.incoming } }

    public init(endpoint: NWEndpoint, entry: PSKEntry, keepalive: Keepalive = .standard) {
        self.endpoint = endpoint
        parameters = TLSParameters.make(entries: [entry], keepalive: keepalive)
        channel = Channel(connection: NWConnection(to: endpoint, using: parameters))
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
    ///
    /// A Bonjour service can resolve to many addresses, some on interfaces that never
    /// answer (VPN tunnels, for example). When TLS on the first address fails, Network
    /// keeps trying the others, so a wrong key would show up only as a timeout. A
    /// service is therefore resolved first with a plain TCP connection, and TLS then
    /// runs against the one address that answered, where a wrong key fails at once.
    public func connect() async throws {
        if case .service = endpoint {
            let address = try await resolve()
            try lock.withLock {
                if closed { throw CancellationError() }
                channel = Channel(connection: NWConnection(to: address, using: parameters))
            }
        }
        try await lock.withLock { channel }.start()
    }

    public func send(_ message: Message) async throws {
        try await lock.withLock { channel }.send(message)
    }

    public func close() {
        let (channel, probe) = lock.withLock {
            closed = true
            return (self.channel, self.probe)
        }
        probe?.cancel()
        channel.close()
    }

    /// The address of the service, from a plain TCP connection that is closed again.
    /// Errors are the ones the TLS connection would have reported (no route, local
    /// network access denied), so `ConnectionFailure.classify` still applies.
    private func resolve() async throws -> NWEndpoint {
        let probe = NWConnection(to: endpoint, using: .tcp)
        try lock.withLock {
            if closed { throw CancellationError() }
            self.probe = probe
        }
        defer {
            probe.cancel()
            lock.withLock { self.probe = nil }
        }
        let service = endpoint
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<NWEndpoint, Error>) in
            let once = Once(cont)
            probe.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    // Without a remote address, let Network resolve the service as before.
                    once.resume(with: .success(probe.currentPath?.remoteEndpoint ?? service))
                case .waiting(let error), .failed(let error):
                    once.resume(with: .failure(error))
                case .cancelled:
                    once.resume(with: .failure(CancellationError()))
                default:
                    break
                }
            }
            probe.start(queue: DispatchQueue(label: "PairedLink.Client.resolve"))
        }
    }
}
