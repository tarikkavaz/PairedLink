import Foundation
import Network

/// Finds listeners of one Bonjour service type on the local network.
public enum Browser {
    public struct Service: Hashable, Sendable {
        public let name: String
        public let endpoint: NWEndpoint
        /// The TXT record. Empty when the listener sets none.
        public let txt: [String: String]

        public init(name: String, endpoint: NWEndpoint, txt: [String: String] = [:]) {
            self.name = name
            self.endpoint = endpoint
            self.txt = txt
        }

        // Identity is the service, so a changed or late-arriving TXT record never
        // makes a listener look like a different one.
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.name == rhs.name && lhs.endpoint == rhs.endpoint
        }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(name)
            hasher.combine(endpoint)
        }
    }

    public enum Event: Equatable, Sendable {
        /// The full current list, sorted by name, each time it changes.
        case services([Service])
        /// The system refuses local network access, so nothing can be found.
        case localNetworkDenied
        /// The browser works (again).
        case ready
    }

    /// Browses `type` (for example `_myapp._tcp`) until the stream is dropped.
    /// On iOS the type must also be listed in `NSBonjourServices`, or browsing
    /// fails without a clear error.
    public static func events(type: String, domain: String? = nil) -> AsyncStream<Event> {
        AsyncStream { continuation in
            // The TXT variant is needed to receive each service's TXT record.
            let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: domain), using: .tcp)
            browser.browseResultsChangedHandler = { results, _ in
                let services = results.compactMap { result -> Service? in
                    guard case .service(let name, _, _, _) = result.endpoint else { return nil }
                    var txt: [String: String] = [:]
                    if case .bonjour(let record) = result.metadata {
                        txt = record.dictionary
                    }
                    return Service(name: name, endpoint: result.endpoint, txt: txt)
                }
                continuation.yield(.services(services.sorted { $0.name < $1.name }))
            }
            browser.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    continuation.yield(.ready)
                case .waiting(let error), .failed(let error):
                    if ConnectionFailure.classify(error) == .localNetworkDenied {
                        continuation.yield(.localNetworkDenied)
                    }
                default:
                    break
                }
            }
            browser.start(queue: DispatchQueue(label: "pairedlink.browser"))
            continuation.onTermination = { _ in browser.cancel() }
        }
    }
}
