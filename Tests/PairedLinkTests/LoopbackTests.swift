import Foundation
import Network
import Testing
import PairedLink

/// Listener and clients on localhost, no Bonjour.
@Suite(.serialized) struct LoopbackTests {
    private func firstChannel(_ listener: Listener<TestMessage>) async -> Channel<TestMessage>? {
        var it = listener.channels.makeAsyncIterator()
        return await it.next()
    }

    private func connected(_ port: UInt16, _ entry: PSKEntry) async throws -> Client<TestMessage> {
        let client = Client<TestMessage>(host: "127.0.0.1", port: port, entry: entry)
        try await client.connect()
        return client
    }

    @Test(.timeLimit(.minutes(1)))
    func messagesFlowBothWays() async throws {
        let entry = PSKEntry(identity: "app", key: .generate())
        let listener = Listener<TestMessage>(keys: [entry])
        defer { listener.stop() }
        let port = try await listener.start()

        let client = try await connected(port, entry)
        defer { client.close() }
        let server = try #require(await firstChannel(listener))
        defer { server.close() }

        try await client.send(.ping(1))
        var serverIt = server.incoming.makeAsyncIterator()
        #expect(try await serverIt.next() == .ping(1))

        try await server.send(.text("pong"))
        var clientIt = client.messages.makeAsyncIterator()
        #expect(try await clientIt.next() == .text("pong"))
    }

    @Test(.timeLimit(.minutes(1)))
    func wrongKeyIsRejected() async throws {
        let listener = Listener<TestMessage>(keys: [PSKEntry(identity: "app", key: .generate())])
        defer { listener.stop() }
        let port = try await listener.start()
        let client = Client<TestMessage>(
            host: "127.0.0.1", port: port, entry: PSKEntry(identity: "app", key: .generate()))
        defer { client.close() }
        do {
            try await client.connect()
            Issue.record("a wrong key must not connect")
        } catch {
            #expect(ConnectionFailure.classify(error) == .keyMismatch)
            #expect(!ConnectionFailure.isUnknownIdentity(error))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func listenerPicksTheKeyByIdentity() async throws {
        let a = PSKEntry(identity: "device-a", key: .generate())
        let b = PSKEntry(identity: "device-b", key: .generate())
        let listener = Listener<TestMessage>(keys: [a, b])
        defer { listener.stop() }
        let port = try await listener.start()

        let clientA = try await connected(port, a)
        defer { clientA.close() }
        let clientB = try await connected(port, b)
        defer { clientB.close() }

        // A device's identity with another device's key fails.
        let crossed = Client<TestMessage>(
            host: "127.0.0.1", port: port, entry: PSKEntry(identity: "device-a", key: b.key))
        defer { crossed.close() }
        await #expect(throws: (any Error).self) { try await crossed.connect() }
    }

    @Test(.timeLimit(.minutes(1)))
    func unknownIdentityIsDetectable() async throws {
        let listener = Listener<TestMessage>(keys: [PSKEntry(identity: "device-a", key: .generate())])
        defer { listener.stop() }
        let port = try await listener.start()
        let stranger = Client<TestMessage>(
            host: "127.0.0.1", port: port, entry: PSKEntry(identity: "device-z", key: .generate()))
        defer { stranger.close() }
        do {
            try await stranger.connect()
            Issue.record("an unknown identity must not connect")
        } catch {
            #expect(ConnectionFailure.isUnknownIdentity(error))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func replaceKeysRevokesOnTheSamePortAndKeepsOpenChannels() async throws {
        let a = PSKEntry(identity: "device-a", key: .generate())
        let b = PSKEntry(identity: "device-b", key: .generate())
        let listener = Listener<TestMessage>(keys: [a, b])
        defer { listener.stop() }
        let port = try await listener.start()

        let clientA = try await connected(port, a)
        defer { clientA.close() }
        let serverA = try #require(await firstChannel(listener))

        try await listener.replaceKeys([a])

        // B is revoked, A still connects on the same port.
        let clientB = Client<TestMessage>(host: "127.0.0.1", port: port, entry: b)
        defer { clientB.close() }
        do {
            try await clientB.connect()
            Issue.record("a revoked identity must not connect")
        } catch {
            #expect(ConnectionFailure.isUnknownIdentity(error))
        }
        let again = try await connected(port, a)
        again.close()

        // The channel opened before the restart still works.
        try await serverA.send(.ping(2))
        var it = clientA.messages.makeAsyncIterator()
        #expect(try await it.next() == .ping(2))
    }

    @Test(.timeLimit(.minutes(1)))
    func fixedPortIsUsed() async throws {
        // Ask the system for a free port, then bind to it explicitly.
        let probe = Listener<TestMessage>(keys: [PSKEntry(identity: "x", key: .generate())])
        let free = try await probe.start()
        probe.stop()

        let entry = PSKEntry(identity: "app", key: .generate())
        let listener = Listener<TestMessage>(keys: [entry], port: free)
        defer { listener.stop() }
        #expect(try await listener.start() == free)
        let client = try await connected(free, entry)
        client.close()
    }

    @Test(.timeLimit(.minutes(1)))
    func undecodableLineIsSkipped() async throws {
        let entry = PSKEntry(identity: "app", key: .generate())
        let listener = Listener<TestMessage>(keys: [entry])
        defer { listener.stop() }
        let port = try await listener.start()

        // A newer peer: `ping` encodes like TestMessage.ping, `future` is unknown to it.
        let newer = Client<NewerMessage>(host: "127.0.0.1", port: port, entry: entry)
        defer { newer.close() }
        try await newer.connect()
        let server = try #require(await firstChannel(listener))
        defer { server.close() }

        try await newer.send(.future(1))
        try await newer.send(.ping(9))

        var it = server.incoming.makeAsyncIterator()
        #expect(try await it.next() == .ping(9))
    }
}

private enum NewerMessage: Codable, Sendable {
    case ping(Int)
    case future(Int)
}
