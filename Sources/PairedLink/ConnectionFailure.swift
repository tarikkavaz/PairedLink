import Foundation
import Network

/// Why a connection or a browse failed, as far as the error says.
public enum ConnectionFailure: Equatable, Sendable {
    /// The system refused local network access to this app.
    case localNetworkDenied
    /// The TLS handshake failed: the key or the identity is not the listener's.
    case keyMismatch
    /// Unreachable, refused, timed out, or anything else.
    case noAnswer

    public static func classify(_ error: Error) -> ConnectionFailure {
        guard let error = error as? NWError else { return .noAnswer }
        switch error {
        case .dns(let code):
            // kDNSServiceErr_PolicyDenied and kDNSServiceErr_NoAuth
            return (code == -65570 || code == -65555) ? .localNetworkDenied : .noAnswer
        case .tls(let status):
            // errSSLClosedGraceful, errSSLClosedAbort, errSSLClosedNoNotify: the peer went
            // away, which says nothing about the key. Anything else is a failed handshake
            // (a wrong key shows as -9820, "bad MAC"; an unknown identity as -9864).
            return [-9805, -9806, -9816].contains(status) ? .noAnswer : .keyMismatch
        default:
            return .noAnswer
        }
    }

    /// The listener does not know this client's PSK identity (TLS status -9864,
    /// "unknown PSK identity"): with per-device keys, the device was removed.
    /// `classify` reports this as `.keyMismatch`.
    public static func isUnknownIdentity(_ error: Error) -> Bool {
        if case .tls(let status) = error as? NWError { return status == -9864 }
        return false
    }
}
