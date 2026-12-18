import Foundation
import Network
import Testing
import PairedLink

/// Listener advertised over Bonjour and clients that connect by service name,
/// as apps do after browsing.
@Suite(.serialized) struct BonjourTests {
    private static let type = "_pairedlinktest._tcp"

    private func advertised(_ entry: PSKEntry) async throws -> (Listener<TestMessage>, NWEndpoint) {
        let name = "PairedLink test \(UUID().uuidString.prefix(8))"
        let listener = Listener<TestMessage>(
            keys: [entry], advertisement: .init(name: name, type: Self.type))
        _ = try await listener.start()
        let endpoint = NWEndpoint.service(name: name, type: Self.type, domain: "local.", interface: nil)
        return (listener, endpoint)
    }

    @Test(.timeLimit(.minutes(1)))
    func rightKeyConnects() async throws {
        let entry = PSKEntry(identity: "app", key: .generate())
        let (listener, endpoint) = try await advertised(entry)
        defer { listener.stop() }
        let client = Client<TestMessage>(endpoint: endpoint, entry: entry)
        defer { client.close() }
        try await client.connect()
        try await client.send(.ping(1))
    }

    /// A service can resolve to many addresses. A wrong key must fail on the first
    /// one, not hang while Network tries the rest.
    @Test(.timeLimit(.minutes(1)))
    func wrongKeyFailsFastAsKeyMismatch() async throws {
        let (listener, endpoint) = try await advertised(PSKEntry(identity: "app", key: .generate()))
        defer { listener.stop() }
        let client = Client<TestMessage>(endpoint: endpoint, entry: PSKEntry(identity: "app", key: .generate()))
        defer { client.close() }
        let start = ContinuousClock.now
        do {
            try await client.connect()
            Issue.record("a wrong key must not connect")
        } catch {
            #expect(ConnectionFailure.classify(error) == .keyMismatch)
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test(.timeLimit(.minutes(1)))
    func closeWhileConnectingEndsConnect() async throws {
        let client = Client<TestMessage>(
            endpoint: .service(name: "Nobody \(UUID())", type: Self.type, domain: "local.", interface: nil),
            entry: PSKEntry(identity: "app", key: .generate()))
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            client.close()
        }
        await #expect(throws: (any Error).self) { try await client.connect() }
    }
}
