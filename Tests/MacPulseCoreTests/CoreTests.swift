import XCTest
@testable import MacPulseCore

final class CoreTests: XCTestCase {
    func testPercentFormatting() {
        XCTAssertEqual(Format.percent(42.4), "42%")
        XCTAssertEqual(Format.percent(nil), "—")
        XCTAssertEqual(Format.percent(.nan), "—")
        XCTAssertEqual(Format.percent1(42.44), "42.4%")
    }
    func testBytesFormatting() {
        XCTAssertEqual(Format.bytes(512), "512 B")
        XCTAssertEqual(Format.bytes(1024), "1.0 KB")
        XCTAssertEqual(Format.bytes(1536 * 1024 * 1024), "1.5 GB")
        XCTAssertEqual(Format.bytes(nil), "—")
        XCTAssertEqual(Format.bytesPerSecond(2048), "2.0 KB/s")
        XCTAssertEqual(Format.bytesPerSecond(-5), "—")
    }
    func testDurationAndTemperature() {
        XCTAssertEqual(Format.duration(seconds: 90061), "1d 1h")
        XCTAssertEqual(Format.duration(seconds: 3660), "1h 1m")
        XCTAssertEqual(Format.temperature(celsius: 100, fahrenheit: true), "212°F")
        XCTAssertEqual(Format.temperature(celsius: nil, fahrenheit: false), "—")
    }
    func testHistoryBufferCapsAndRejectsNaN() {
        var h = HistoryBuffer(capacity: 3)
        for v in [1.0, 2, 3, 4] { h.append(v) }
        XCTAssertEqual(h.values, [2, 3, 4])
        h.append(.nan)
        XCTAssertEqual(h.values, [2, 3, 4])
        XCTAssertEqual(h.last, 4)
    }
    func testHealthThresholds() {
        XCTAssertEqual(AlertLogic.cpuHealth(percent: 50), .normal)
        XCTAssertEqual(AlertLogic.cpuHealth(percent: 75), .elevated)
        XCTAssertEqual(AlertLogic.cpuHealth(percent: 95), .high)
        XCTAssertEqual(AlertLogic.cpuHealth(percent: nil), .unavailable)
        XCTAssertEqual(AlertLogic.memoryHealth(usedPercent: 50, pressureLevel: 4), .high)
        XCTAssertEqual(AlertLogic.memoryHealth(usedPercent: 50, pressureLevel: 2), .elevated)
        XCTAssertEqual(AlertLogic.storageHealth(freePercent: 3), .high)
        XCTAssertEqual(AlertLogic.batteryHealth(percent: 5, isCharging: true), .normal)
        XCTAssertEqual(AlertLogic.batteryHealth(percent: 5, isCharging: false), .high)
    }
    func testNotificationDedupe() {
        XCTAssertTrue(AlertLogic.shouldNotify(previous: .normal, current: .high))
        XCTAssertFalse(AlertLogic.shouldNotify(previous: .high, current: .high))
        XCTAssertFalse(AlertLogic.shouldNotify(previous: .high, current: .normal))
    }
}
