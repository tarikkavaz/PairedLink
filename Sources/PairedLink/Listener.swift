import Foundation
import Network
import os

/// Accepts clients that hold one of its keys and hands out each authenticated
/// channel. What happens on a channel is the app's business.
public final class Listener<Message: Codable & Sendable>: @unchecked Sendable {
    /// How the listener shows up in Bonjour.
    public struct Advertisement: Equatable, Sendable {
        public var name: String
        public var type: String
        public var txt: [String: String]

        public init(name: String, type: String, txt: [String: String] = [:]) {
            self.name = name
            self.type = type
            self.txt = txt
        }
    }

    /// One channel per client, after its TLS handshake succeeded. Clients with a
    /// wrong key or an unknown identity never show up. Finishes on `stop()`.
    public let channels: AsyncStream<Channel<Message>>

    private let continuation: AsyncStream<Channel<Message>>.Continuation
    private let requestedPort: UInt16?
    private let advertisement: Advertisement?
    private let keepalive: Keepalive
    private let maxLineLength: Int
    private let queue = DispatchQueue(label: "pairedlink.listener")
    private let lock = NSLock()
    private var keys: [PSKEntry]
    private var listener: NWListener?
    private var boundPort: UInt16?
    private static var logger: Logger { Logger(subsystem: "PairedLink", category: "listener") }

    /// - Parameters:
    ///   - keys: the paired clients. With one shared key, pass one entry.
    ///   - port: a fixed port, or nil for one the system picks.
    ///   - advertisement: Bonjour name, type and TXT record, or nil to stay unlisted.
    public init(
        keys: [PSKEntry],
        port: UInt16? = nil,
        advertisement: Advertisement? = nil,
        keepalive: Keepalive = .standard,
        maxLineLength: Int = LineFramer.defaultMaxLineLength
    ) {
        self.keys = keys
        requestedPort = port
        self.advertisement = advertisement
        self.keepalive = keepalive
        self.maxLineLength = maxLineLength
        (channels, continuation) = AsyncStream.makeStream()
    }

    /// Starts listening and returns the TCP port. On a fixed port that is still
    /// held by a listener that just closed, it retries for up to 2 s.
    @discardableResult
    public func start() async throws -> UInt16 {
        let port = lock.withLock { boundPort ?? requestedPort }
        var attempt = 0
        while true {
            let keys = lock.withLock { self.keys }
            let listener = try makeListener(keys: keys, port: port)
            do {
                let bound = try await run(listener)
                lock.withLock {
                    self.listener = listener
                    boundPort = bound
                }
                return bound
            } catch NWError.posix(.EADDRINUSE) where port != nil && attempt < 20 {
                listener.cancel()
                attempt += 1
                try await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Swaps the accepted keys, for example to revoke one device. The listener
    /// restarts on the same port. Channels that are already open stay open:
    /// close the revoked client's channel yourself.
    public func replaceKeys(_ keys: [PSKEntry]) async throws {
        let old = lock.withLock {
            self.keys = keys
            let old = listener
            listener = nil
            return old
        }
        guard let old else { return }  // not running: the new keys apply on start()
        old.newConnectionHandler = nil
        // Wait until the old listener lets go of the port before binding it again.
        try? await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = Once(cont)
            old.stateUpdateHandler = { state in
                if case .cancelled = state { once.resume(with: .success(())) }
            }
            old.cancel()
        }
        try await start()
    }

    /// Stops accepting clients and finishes `channels`. Open channels stay open.
    public func stop() {
        let old = lock.withLock {
            let old = listener
            listener = nil
            return old
        }
        old?.cancel()
        continuation.finish()
    }

    private func makeListener(keys: [PSKEntry], port: UInt16?) throws -> NWListener {
        let parameters = TLSParameters.make(entries: keys, keepalive: keepalive)
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        if let port, let nwPort = NWEndpoint.Port(rawValue: port) {
            listener = try NWListener(using: parameters, on: nwPort)
        } else {
            listener = try NWListener(using: parameters)
        }
        if let advertisement {
            listener.service = NWListener.Service(
                name: advertisement.name, type: advertisement.type, domain: nil,
                txtRecord: NWTXTRecord(advertisement.txt))
        }
        let continuation = continuation
        let maxLineLength = maxLineLength
        listener.newConnectionHandler = { connection in
            Task {
                let channel = Channel<Message>(connection: connection, maxLineLength: maxLineLength)
                do {
                    try await channel.start()
                    continuation.yield(channel)
                } catch {
                    // Wrong key, unknown identity or a dropped connection.
                    Self.logger.info("Handshake failed: \(String(describing: error), privacy: .public)")
                }
            }
        }
        return listener
    }

    private func run(_ listener: NWListener) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { cont in
            let once = Once(cont)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.resume(with: .success(listener.port?.rawValue ?? 0))
                case .failed(let error):
                    once.resume(with: .failure(error))
                case .cancelled:
                    once.resume(with: .failure(CancellationError()))
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }
}
