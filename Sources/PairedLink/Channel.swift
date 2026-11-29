import Foundation
import Network
import os

/// Resumes a continuation at most once.
final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(with result: Result<T, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }
}

/// One TLS-PSK connection carrying newline-delimited JSON messages.
/// Used by both sides. All NWConnection callbacks run on one private queue.
public final class Channel<Message: Codable & Sendable>: @unchecked Sendable {
    /// Messages from the peer. Finishes when the connection ends, and throws
    /// on a connection error or an over-long line.
    public let incoming: AsyncThrowingStream<Message, Error>

    private let connection: NWConnection
    private let codec: LineCodec<Message>
    private let queue = DispatchQueue(label: "pairedlink.channel")
    private let continuation: AsyncThrowingStream<Message, Error>.Continuation
    private var framer: LineFramer  // touched only on `queue`
    private static var logger: Logger { Logger(subsystem: "PairedLink", category: "channel") }

    public init(
        connection: NWConnection,
        codec: LineCodec<Message> = LineCodec(),
        maxLineLength: Int = LineFramer.defaultMaxLineLength
    ) {
        self.connection = connection
        self.codec = codec
        framer = LineFramer(maxLineLength: maxLineLength)
        (incoming, continuation) = AsyncThrowingStream.makeStream()
    }

    /// The peer's address, once known.
    public var remoteEndpoint: NWEndpoint? { connection.currentPath?.remoteEndpoint ?? connection.endpoint }

    /// Starts the connection and returns once the TLS handshake completes.
    /// Fails fast on `.waiting` (unreachable host, refused connection).
    public func start() async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let once = Once(cont)
            connection.stateUpdateHandler = { [self] state in
                switch state {
                case .ready:
                    once.resume(with: .success(()))
                    receiveNext()
                case .waiting(let error), .failed(let error):
                    once.resume(with: .failure(error))
                    continuation.finish(throwing: error)
                    connection.cancel()
                case .cancelled:
                    once.resume(with: .failure(CancellationError()))
                    continuation.finish()
                default:
                    break
                }
            }
            connection.start(queue: queue)
        }
    }

    public func send(_ message: Message) async throws {
        let data = try codec.encode(message)
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            connection.send(
                content: data,
                completion: .contentProcessed { error in
                    if let error { cont.resume(throwing: error) } else { cont.resume() }
                }
            )
        }
    }

    public func close() {
        connection.cancel()
    }

    private func receiveNext() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) {
            [self] data, _, isComplete, error in
            if let data, !data.isEmpty {
                do {
                    for line in try framer.append(data) {
                        do {
                            continuation.yield(try codec.decode(line))
                        } catch {
                            // A line from an authenticated peer that does not decode
                            // (newer protocol, bug) is skipped, not fatal. The error can
                            // quote values, so it is logged as private.
                            Self.logger.error(
                                "Skipped an undecodable line of \(line.count, privacy: .public) bytes: \(String(describing: error), privacy: .private)"
                            )
                        }
                    }
                } catch {
                    Self.logger.error("Closing: \(String(describing: error), privacy: .public)")
                    continuation.finish(throwing: error)
                    connection.cancel()
                    return
                }
            }
            if let error {
                continuation.finish(throwing: error)
                return
            }
            if isComplete {
                continuation.finish()
                return
            }
            receiveNext()
        }
    }
}
