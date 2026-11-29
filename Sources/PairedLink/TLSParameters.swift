import Foundation
import Network
import Security

/// One pre-shared key and the identity it is sent under.
///
/// A client holds one entry. A listener can hold several, one per paired device:
/// the TLS stack picks the key by the identity the client sends, so removing an
/// entry (and restarting the listener) revokes that device alone. A client whose
/// identity the listener does not know fails with TLS status -9864, see
/// `ConnectionFailure.isUnknownIdentity(_:)`.
public struct PSKEntry: Hashable, Sendable {
    public let identity: Data
    public let key: PairingKey

    public init(identity: Data, key: PairingKey) {
        self.identity = identity
        self.key = key
    }

    public init(identity: String, key: PairingKey) {
        self.init(identity: Data(identity.utf8), key: key)
    }
}

/// TCP keepalive timing. The default notices a silent peer (sleeping Mac,
/// dropped Wi-Fi) in about 15 s: 5 s idle, then 3 probes 3 s apart.
public struct Keepalive: Equatable, Sendable {
    public var idle: Int
    public var interval: Int
    public var count: Int

    public init(idle: Int, interval: Int, count: Int) {
        self.idle = idle
        self.interval = interval
        self.count = count
    }

    public static let standard = Keepalive(idle: 5, interval: 3, count: 3)
}

public enum TLSParameters {
    /// TLS 1.2 with the single cipher suite TLS_PSK_WITH_AES_128_GCM_SHA256.
    /// Network.framework offers external PSKs only with TLS 1.2. Both sides must
    /// hold a matching entry; a wrong key fails the handshake.
    public static func make(entries: [PSKEntry], keepalive: Keepalive = .standard) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(
            options,
            tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!
        )
        for entry in entries {
            let psk = entry.key.data.withUnsafeBytes { DispatchData(bytes: $0) }
            let identity = entry.identity.withUnsafeBytes { DispatchData(bytes: $0) }
            sec_protocol_options_add_pre_shared_key(
                options,
                psk as __DispatchData,
                identity as __DispatchData
            )
        }
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = keepalive.idle
        tcp.keepaliveInterval = keepalive.interval
        tcp.keepaliveCount = keepalive.count
        return NWParameters(tls: tls, tcp: tcp)
    }
}
