import Foundation

/// Splits a byte stream into newline-terminated lines.
public struct LineFramer: Sendable {
    public enum FrameError: Error, Equatable { case lineTooLong }

    /// The default line limit: 1 MiB.
    public static let defaultMaxLineLength = 1 << 20

    private var buffer = Data()
    public let maxLineLength: Int

    public init(maxLineLength: Int = LineFramer.defaultMaxLineLength) {
        self.maxLineLength = maxLineLength
    }

    /// Returns the complete, non-empty lines in the data seen so far.
    public mutating func append(_ data: Data) throws -> [Data] {
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
            if line.count > maxLineLength { throw FrameError.lineTooLong }
            if !line.isEmpty { lines.append(line) }
        }
        if buffer.count > maxLineLength { throw FrameError.lineTooLong }
        return lines
    }
}
