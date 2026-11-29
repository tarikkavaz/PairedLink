import Foundation
import Network
import Testing
import PairedLink

@Suite struct ConnectionFailureTests {
    @Test func wrongKeyHandshakeIsAKeyMismatch() {
        #expect(ConnectionFailure.classify(NWError.tls(-9820)) == .keyMismatch)
    }

    @Test func unknownIdentityIsAKeyMismatchAndDetectable() {
        #expect(ConnectionFailure.classify(NWError.tls(-9864)) == .keyMismatch)
        #expect(ConnectionFailure.isUnknownIdentity(NWError.tls(-9864)))
        #expect(!ConnectionFailure.isUnknownIdentity(NWError.tls(-9820)))
        #expect(!ConnectionFailure.isUnknownIdentity(CancellationError()))
    }

    @Test(arguments: [Int32(-9805), -9806, -9816])
    func peerClosingIsNoAnswer(status: Int32) {
        #expect(ConnectionFailure.classify(NWError.tls(status)) == .noAnswer)
    }

    @Test(arguments: [Int32(-65570), -65555])
    func policyDeniedIsLocalNetworkDenied(code: Int32) {
        #expect(ConnectionFailure.classify(NWError.dns(code)) == .localNetworkDenied)
    }

    @Test func otherErrorsAreNoAnswer() {
        #expect(ConnectionFailure.classify(NWError.dns(-65537)) == .noAnswer)
        #expect(ConnectionFailure.classify(NWError.posix(.ECONNREFUSED)) == .noAnswer)
        #expect(ConnectionFailure.classify(NWError.posix(.EHOSTUNREACH)) == .noAnswer)
        #expect(ConnectionFailure.classify(CancellationError()) == .noAnswer)
    }
}
