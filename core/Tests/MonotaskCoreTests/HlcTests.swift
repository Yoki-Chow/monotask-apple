import XCTest
@testable import MonotaskCore

final class HlcTests: XCTestCase {
    func test_formatIsFixedWidthAndParseRoundTrips() throws {
        let h = try Hlc(1_769_931_245_123, 42, "a1b2c3d4")
        XCTAssertEqual(h.value, "0001769931245123-00042-a1b2c3d4")
        XCTAssertEqual(try Hlc.parse(h.value), h)
    }

    func test_lexicographicStringOrderMatchesLogicalOrder() throws {
        var samples = [
            try Hlc(100, 0, "aaaaaaaa"),
            try Hlc(100, 1, "aaaaaaaa"),
            try Hlc(100, 1, "bbbbbbbb"),
            try Hlc(101, 0, "00000000"),
            try Hlc(1_769_931_245_123, 99_999, "ffffffff"),
        ]
        samples.shuffle()
        let byString = samples.sorted { $0.value < $1.value }
        let byLogic = samples.sorted { $0 < $1 }
        XCTAssertEqual(byString, byLogic, "position diverges: 字典序必须等于逻辑序")
    }

    func test_tickIsMonotonicInsideOneMillisecondAndAcrossClockRollback() throws {
        var physical = 5000
        let clock = HlcClock(nodeId: "a1b2c3d4", physicalMillis: { physical })

        let first = try clock.tick()
        XCTAssertEqual(first.millis, 5000)
        XCTAssertEqual(first.counter, 0)

        let second = try clock.tick()
        XCTAssertEqual(second.millis, 5000)
        XCTAssertEqual(second.counter, 1)

        physical = 4000
        let third = try clock.tick()
        XCTAssertEqual(third.millis, 5000, "物理时钟回拨不得倒退")
        XCTAssertEqual(third.counter, 2)
        XCTAssertGreaterThan(third.value, second.value)
    }

    func test_rejectsMalformedValues() {
        XCTAssertThrowsError(try Hlc(100, 0, "SHORT")) { error in
            XCTAssertEqual(error as? MonotaskError, .malformedHlc("nodeId must be 8 lowercase hex chars: SHORT"))
        }
        XCTAssertThrowsError(try Hlc(100, 0, "A1B2C3D4"), "nodeId 大写非法")
        XCTAssertThrowsError(try Hlc(100, 100_000, "a1b2c3d4"), "counter 超 99999 非法")
        XCTAssertThrowsError(try Hlc.parse("nope")) { error in
            XCTAssertEqual(error as? MonotaskError, .malformedHlc("nope"))
        }
        XCTAssertThrowsError(try Hlc.parse("0000000000000100-00001-abcdefgh-xyz"))
        XCTAssertThrowsError(try Hlc.parse("100-1-a1b2c3d4-extra"))
    }
}
