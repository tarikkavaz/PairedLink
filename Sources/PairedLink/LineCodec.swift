import Foundation

/// Newline-delimited JSON: one message per line, keys sorted, dates as ISO 8601.
/// Splitting the byte stream into lines is `LineFramer`'s job.
public struct LineCodec<Message: Codable & Sendable>: Sendable {
    public init() {}

    private var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// The encoded message plus the trailing newline.
    public func encode(_ message: Message) throws -> Data {
        var data = try encoder.encode(message)
        data.append(0x0A)
        return data
    }

    /// Decodes one line, without its newline.
    public func decode(_ line: Data) throws -> Message {
        try decoder.decode(Message.self, from: line)
    }
}
