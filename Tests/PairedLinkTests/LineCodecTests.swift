import Foundation
import Testing
import PairedLink

enum TestMessage: Codable, Equatable, Sendable {
    case ping(Int)
    case text(String)
    case stamp(Date)
}

@Suite struct LineCodecTests {
    let codec = LineCodec<TestMessage>()

    @Test func encodesOneLineWithNewline() throws {
        let data = try codec.encode(.text("a\nb"))
        #expect(data.last == 0x0A)
        #expect(data.dropLast().contains(0x0A) == false)
    }

    @Test func roundTrips() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        for message in [TestMessage.ping(7), .text("hi"), .stamp(date)] {
            #expect(try codec.decode(codec.encode(message).dropLast()) == message)
        }
    }

    @Test func keysAreSortedAndDatesAreISO8601() throws {
        struct Pair: Codable, Sendable { var b: Int; var a: Date }
        let line = try LineCodec<Pair>().encode(Pair(b: 1, a: Date(timeIntervalSince1970: 0)))
        #expect(String(decoding: line, as: UTF8.self) == "{\"a\":\"1970-01-01T00:00:00Z\",\"b\":1}\n")
    }

    @Test func garbageThrows() {
        #expect(throws: (any Error).self) { try codec.decode(Data("not json".utf8)) }
    }
}
