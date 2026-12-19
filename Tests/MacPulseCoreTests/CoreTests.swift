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

final class Phase23CoreTests: XCTestCase {
    func testAlertEngineDedupeAndCooldown() {
        var engine = AlertEngine()
        var cfg = AlertConfig(); cfg.cooldownSeconds = 1800; cfg.cpuSustainSeconds = 60
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let hot: [AlertKind: (Bool, String, String)] = [.temperature: (true, "Hot", "x")]
        XCTAssertEqual(engine.evaluate(now: t0, config: cfg, cpuPercent: 10, conditions: hot).count, 1)
        // Still hot: no repeat.
        XCTAssertEqual(engine.evaluate(now: t0.addingTimeInterval(60), config: cfg,
                                       cpuPercent: 10, conditions: hot).count, 0)
        // Clears, then hot again inside cooldown: still quiet.
        _ = engine.evaluate(now: t0.addingTimeInterval(120), config: cfg, cpuPercent: 10,
                            conditions: [.temperature: (false, "", "")])
        XCTAssertEqual(engine.evaluate(now: t0.addingTimeInterval(180), config: cfg,
                                       cpuPercent: 10, conditions: hot).count, 0)
        // After cooldown and a clear in between: fires again.
        _ = engine.evaluate(now: t0.addingTimeInterval(1900), config: cfg, cpuPercent: 10,
                            conditions: [.temperature: (false, "", "")])
        XCTAssertEqual(engine.evaluate(now: t0.addingTimeInterval(1960), config: cfg,
                                       cpuPercent: 10, conditions: hot).count, 1)
    }
    func testAlertEngineCPUSustainAndDisabled() {
        var engine = AlertEngine()
        var cfg = AlertConfig(); cfg.cpuPercent = 90; cfg.cpuSustainSeconds = 60
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertTrue(engine.evaluate(now: t0, config: cfg, cpuPercent: 99, conditions: [:]).isEmpty)
        XCTAssertTrue(engine.evaluate(now: t0.addingTimeInterval(30), config: cfg,
                                      cpuPercent: 99, conditions: [:]).isEmpty)
        XCTAssertEqual(engine.evaluate(now: t0.addingTimeInterval(61), config: cfg,
                                       cpuPercent: 99, conditions: [:]).first?.kind, .cpu)
        cfg.enabled = false
        var engine2 = AlertEngine()
        XCTAssertTrue(engine2.evaluate(now: t0, config: cfg, cpuPercent: 99,
                                       conditions: [.battery: (true, "Low", "x")]).isEmpty)
    }
    func testHistoryPruneAndRange() {
        let now = Date(timeIntervalSince1970: 3_000_000)
        let samples = (0..<10).map { MetricSample(date: now.addingTimeInterval(Double($0 - 9) * 3600)) }
        XCTAssertEqual(HistoryLogic.prune(samples, now: now, retentionHours: 6).count, 7)
        XCTAssertEqual(HistoryLogic.inRange(samples, now: now, hours: 1).count, 2)
        XCTAssertEqual(HistoryLogic.prune(samples, now: now, retentionHours: 1000, maxCount: 3).count, 3)
    }
    func testExportMissingValuesStayEmpty() {
        let sample = MetricSample(date: Date(timeIntervalSince1970: 0), cpuPercent: 12.5)
        let csv = Exporter.csv([sample])
        XCTAssertTrue(csv.hasPrefix("timestamp_iso8601,cpu_percent"))
        XCTAssertTrue(csv.contains("12.50"))
        XCTAssertFalse(csv.contains(",0.00")) // missing != zero
        let json = Exporter.json([sample])
        XCTAssertTrue(json.contains("\"cpuPercent\" : 12.5"))
        XCTAssertFalse(json.contains("batteryPercent"))
    }
    func testFanControlValidation() {
        XCTAssertEqual(FanControlLogic.clampedRPM(requested: 100, minRPM: 1800, maxRPM: 5600), 1800)
        XCTAssertEqual(FanControlLogic.clampedRPM(requested: 9999, minRPM: 1800, maxRPM: 5600), 5600)
        XCTAssertEqual(FanControlLogic.clampedRPM(requested: 3000, minRPM: 1800, maxRPM: 5600), 3000)
        XCTAssertNil(FanControlLogic.clampedRPM(requested: 3000, minRPM: 5600, maxRPM: 1800))
        XCTAssertNil(FanControlLogic.clampedRPM(requested: .nan, minRPM: 1800, maxRPM: 5600))
        XCTAssertTrue(FanControlLogic.mayEnableManual(cpuTempCelsius: 60))
        XCTAssertFalse(FanControlLogic.mayEnableManual(cpuTempCelsius: 101))
        XCTAssertFalse(FanControlLogic.mayEnableManual(cpuTempCelsius: nil))
    }
    func testOrderLogic() {
        XCTAssertEqual(OrderLogic.resolve(stored: "b,a,b,x", known: ["a", "b", "c"]),
                       ["b", "a", "c"])
        XCTAssertEqual(OrderLogic.resolve(stored: "", known: ["a", "b"]), ["a", "b"])
        XCTAssertEqual(OrderLogic.move(["a", "b", "c"], item: "b", by: -1), ["b", "a", "c"])
        XCTAssertEqual(OrderLogic.move(["a", "b", "c"], item: "a", by: -1), ["a", "b", "c"])
        XCTAssertEqual(OrderLogic.move(["a", "b", "c"], item: "c", by: 1), ["a", "b", "c"])
    }
    func testSensorSanity() {
        XCTAssertEqual(SensorLogic.plausibleTemperature(54.1), 54.1)
        XCTAssertNil(SensorLogic.plausibleTemperature(0.91)) // bogus TC0T on MBP16,1
        XCTAssertNil(SensorLogic.plausibleTemperature(200))
        XCTAssertNil(SensorLogic.plausibleTemperature(nil))
        XCTAssertEqual(SensorLogic.plausibleRPM(1848), 1848)
        XCTAssertNil(SensorLogic.plausibleRPM(-1))
    }
    func testAlertConfigRoundTrip() throws {
        var cfg = AlertConfig(); cfg.temperatureCelsius = 88; cfg.enabled = false
        let data = try JSONEncoder().encode(cfg)
        XCTAssertEqual(try JSONDecoder().decode(AlertConfig.self, from: data), cfg)
    }
    func testFanWatchdog() {
        let now = Date()
        XCTAssertFalse(FanWatchdogLogic.shouldRestore(manualActive: false, lastHeartbeat: nil, now: now))
        XCTAssertTrue(FanWatchdogLogic.shouldRestore(manualActive: true, lastHeartbeat: nil, now: now))
        XCTAssertFalse(FanWatchdogLogic.shouldRestore(manualActive: true, lastHeartbeat: now.addingTimeInterval(-5), now: now))
        XCTAssertTrue(FanWatchdogLogic.shouldRestore(manualActive: true, lastHeartbeat: now.addingTimeInterval(-16), now: now))
    }
    func testFanHelperPeer() {
        XCTAssertTrue(FanHelperPeerLogic.isAllowedPeer(identifier: "com.prem.macpulse"))
        XCTAssertFalse(FanHelperPeerLogic.isAllowedPeer(identifier: "com.evil.app"))
        XCTAssertFalse(FanHelperPeerLogic.isAllowedPeer(identifier: nil))
    }
}
