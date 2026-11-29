# PairedLink

A small Swift package for a paired, encrypted link between apps on the same network: Bonjour discovery, TLS 1.2 with a pre-shared key, and newline-delimited JSON over one persistent TCP connection. Each app brings its own `Codable` message type. There is no server, account or certificate.

It started as the transport of [VirtualRemote](https://github.com/tarikkavaz/VirtualRemote) and works on macOS 14 and iOS 17 or later, with no AppKit or UIKit.

## Pieces

- `PairingKey`: a 120-bit secret, shown as six groups of four Crockford base32 characters to type once on the other device.
- `PSKEntry` and `TLSParameters`: a key plus the identity it is sent under, turned into `NWParameters` (TLS 1.2, `TLS_PSK_WITH_AES_128_GCM_SHA256`, TCP keepalive that notices a silent peer in about 15 s).
- `Listener<Message>`: accepts clients that hold one of its keys, on a fixed or system-picked port, optionally advertised over Bonjour with a TXT record. Authenticated channels arrive on `channels`.
- `Client<Message>`: connects to a Bonjour endpoint or to a plain host and port (for example over Tailscale).
- `Channel<Message>`: one connection. `incoming` is an `AsyncThrowingStream` of messages; `send(_:)` writes one. A line that does not decode is logged (subsystem `PairedLink`) and skipped.
- `Browser`: lists the services of one Bonjour type with their TXT records, and reports when Local Network access is denied.
- `ConnectionFailure`: sorts errors into local network denied, key mismatch and no answer.
- `KeyStoring` and `KeychainKeyStore`: keys in the Keychain, with the service name and `kSecAttrAccessible` chosen by the app.
- `LineFramer` and `LineCodec<Message>`: the framing and the JSON coding (sorted keys, ISO 8601 dates), 1 MiB line limit.

## Example

```swift
enum Message: Codable, Sendable { case hello(String), ping }

// Host
let key = PairingKey.generate()  // show key.displayString to the user
let listener = Listener<Message>(
    keys: [PSKEntry(identity: "myapp", key: key)],
    port: 52790,
    advertisement: .init(name: "Mac mini", type: "_myapp._tcp", txt: ["v": "1"])
)
try await listener.start()
for await channel in listener.channels {
    Task { for try await message in channel.incoming { print(message) } }
}

// Client
let client = Client<Message>(host: "mini.local", port: 52790, entry: PSKEntry(identity: "myapp", key: key))
try await client.connect()
try await client.send(.hello("Air"))
```

## Per-device keys

A listener can hold several entries, one per paired device. The TLS stack picks the key by the identity the client sends, so each device can be revoked alone with `replaceKeys(_:)`, which restarts the listener on the same port. A removed device fails with TLS status -9864 (`ConnectionFailure.isUnknownIdentity(_:)`).

The listener cannot tell which identity an accepted connection used, so a client that should be recognised names itself in its first message. Only a device that already holds a valid key can connect at all.

## Apps

- On iOS, list the service type in `NSBonjourServices` and add `NSLocalNetworkUsageDescription`, or browsing fails without a clear error. On macOS, add `NSLocalNetworkUsageDescription`.
- Test the link from a signed app bundle. A bare command-line tool can fail with "Network is down" on macOS 15 and later.

## License

MIT
