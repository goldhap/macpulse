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
        XCTAssertEqual(h.values, [3, 4])
        XCTAssertNil(h.last) // NaN is an explicit gap, never data
    }
    func testHistoryBufferKeepsTimestampsAndGaps() {
        var h = HistoryBuffer(capacity: 10)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        h.append(10, at: t0)
        h.append(nil, at: t0.addingTimeInterval(120))
        h.append(30, at: t0.addingTimeInterval(240))
        XCTAssertEqual(h.points.count, 3)
        XCTAssertNil(h.points[1].value)
        XCTAssertEqual(h.values, [10, 30])
        XCTAssertEqual(h.duration, 240)
        XCTAssertEqual(h.periodLabel, "Last ~4 min")
        XCTAssertEqual(h.last, 30)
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

final class NetworkRateTrackerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 4_000_000)
    func testFirstSampleUnavailableNotZero() {
        var tracker = NetworkRateTracker()
        let r = tracker.sample(counters: [InterfaceCounter(name: "en0", downBytes: 1_000_000, upBytes: 500_000)], now: t0)
        XCTAssertNil(r.downBytesPerSec)
        XCTAssertNil(r.upBytesPerSec)
        XCTAssertNil(r.perInterface.first?.downBytesPerSec)
    }
    func testPhysicalAggregateExcludesVPNDoubleCount() {
        var tracker = NetworkRateTracker()
        _ = tracker.sample(counters: [
            InterfaceCounter(name: "en0", downBytes: 0, upBytes: 0),
            InterfaceCounter(name: "utun6", downBytes: 0, upBytes: 0),
            InterfaceCounter(name: "bridge0", downBytes: 0, upBytes: 0)], now: t0)
        // Same 2 MB crosses en0 and the tunnel; aggregate must count it once.
        let r = tracker.sample(counters: [
            InterfaceCounter(name: "en0", downBytes: 2_000_000, upBytes: 200_000),
            InterfaceCounter(name: "utun6", downBytes: 2_000_000, upBytes: 200_000),
            InterfaceCounter(name: "bridge0", downBytes: 2_000_000, upBytes: 200_000)],
            now: t0.addingTimeInterval(2))
        XCTAssertEqual(r.downBytesPerSec, 1_000_000)
        XCTAssertEqual(r.upBytesPerSec, 100_000)
        // Per-interface tunnel rate is still reported.
        XCTAssertEqual(r.perInterface.first { $0.name == "utun6" }?.downBytesPerSec, 1_000_000)
    }
    func testCounterResetRebaselinesWithoutHugeSpeed() {
        var tracker = NetworkRateTracker()
        _ = tracker.sample(counters: [InterfaceCounter(name: "en0", downBytes: 9_000_000_000, upBytes: 9_000_000)], now: t0)
        let reset = tracker.sample(counters: [InterfaceCounter(name: "en0", downBytes: 1_000, upBytes: 500)],
                                   now: t0.addingTimeInterval(2))
        XCTAssertNil(reset.downBytesPerSec) // unavailable, not wrapping-subtraction garbage
        let next = tracker.sample(counters: [InterfaceCounter(name: "en0", downBytes: 3_000, upBytes: 1_500)],
                                  now: t0.addingTimeInterval(4))
        XCTAssertEqual(next.downBytesPerSec, 1_000)
        XCTAssertEqual(next.upBytesPerSec, 500)
    }
    func testInterfaceRemovalAndAddition() {
        var tracker = NetworkRateTracker()
        _ = tracker.sample(counters: [
            InterfaceCounter(name: "en0", downBytes: 0, upBytes: 0),
            InterfaceCounter(name: "en5", downBytes: 0, upBytes: 0)], now: t0)
        // en5 removed: aggregate unavailable this tick, en0 rate still known.
        let removed = tracker.sample(counters: [
            InterfaceCounter(name: "en0", downBytes: 2_000, upBytes: 0)],
            now: t0.addingTimeInterval(2))
        XCTAssertNil(removed.downBytesPerSec)
        XCTAssertEqual(removed.perInterface.first?.downBytesPerSec, 1_000)
        // en7 appears with a big cumulative counter: no burst in aggregate.
        let added = tracker.sample(counters: [
            InterfaceCounter(name: "en0", downBytes: 4_000, upBytes: 0),
            InterfaceCounter(name: "en7", downBytes: 500_000_000, upBytes: 0)],
            now: t0.addingTimeInterval(4))
        XCTAssertEqual(added.downBytesPerSec, 1_000)
        XCTAssertNil(added.perInterface.first { $0.name == "en7" }?.downBytesPerSec)
    }
    func testLongGapRebaselines() {
        var tracker = NetworkRateTracker()
        _ = tracker.sample(counters: [InterfaceCounter(name: "en0", downBytes: 0, upBytes: 0)], now: t0)
        let r = tracker.sample(counters: [InterfaceCounter(name: "en0", downBytes: 10_000_000, upBytes: 0)],
                               now: t0.addingTimeInterval(3600)) // sleep
        XCTAssertNil(r.downBytesPerSec)
    }
}

final class StatusLogicTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 5_000_000)
    func testMissingDataIsNotNormal() {
        XCTAssertEqual(StatusLogic.overall(paused: false, hasAttentionItems: false,
                                           essentialDataAvailable: false,
                                           lastUpdated: now, now: now, staleAfter: 10),
                       .notEnoughData)
        XCTAssertEqual(StatusLogic.overall(paused: false, hasAttentionItems: false,
                                           essentialDataAvailable: true,
                                           lastUpdated: nil, now: now, staleAfter: 10),
                       .notEnoughData)
    }
    func testPausedAndStaleAndAttention() {
        XCTAssertEqual(StatusLogic.overall(paused: true, hasAttentionItems: false,
                                           essentialDataAvailable: true,
                                           lastUpdated: now, now: now, staleAfter: 10), .paused)
        XCTAssertEqual(StatusLogic.overall(paused: false, hasAttentionItems: false,
                                           essentialDataAvailable: true,
                                           lastUpdated: now.addingTimeInterval(-60),
                                           now: now, staleAfter: 10), .stale)
        XCTAssertEqual(StatusLogic.overall(paused: false, hasAttentionItems: true,
                                           essentialDataAvailable: true,
                                           lastUpdated: now, now: now, staleAfter: 10),
                       .needsAttention)
        XCTAssertEqual(StatusLogic.overall(paused: false, hasAttentionItems: false,
                                           essentialDataAvailable: true,
                                           lastUpdated: now, now: now, staleAfter: 10), .normal)
    }
    func testMemoryPressureUnavailable() {
        XCTAssertEqual(AlertLogic.memoryHealth(usedPercent: 50, pressureLevel: nil), .unavailable)
        XCTAssertEqual(AlertLogic.memoryHealth(usedPercent: nil, pressureLevel: nil), .unavailable)
        XCTAssertEqual(AlertLogic.memoryHealth(usedPercent: 99, pressureLevel: nil), .elevated)
        XCTAssertEqual(AlertLogic.memoryHealth(usedPercent: 50, pressureLevel: 1), .normal)
    }
}

final class ProcessQuitTests: XCTestCase {
    func testValidateDecisions() {
        XCTAssertEqual(ProcessQuit.validate(pid: 1, expectedStart: 1, currentStart: 1, selfPID: 99),
                       .protectedProcess)
        XCTAssertEqual(ProcessQuit.validate(pid: 99, expectedStart: 1, currentStart: 1, selfPID: 99),
                       .protectedProcess)
        XCTAssertEqual(ProcessQuit.validate(pid: 123, expectedStart: 1, currentStart: nil, selfPID: 99),
                       .alreadyExited)
        XCTAssertEqual(ProcessQuit.validate(pid: 123, expectedStart: 1, currentStart: 2, selfPID: 99),
                       .identityChanged)
        XCTAssertNil(ProcessQuit.validate(pid: 123, expectedStart: 1, currentStart: 1, selfPID: 99))
    }
    func testQuitDisposableProcessAndIdentityGuard() throws {
        let sleep = Process()
        sleep.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleep.arguments = ["30"]
        try sleep.run()
        let pid = sleep.processIdentifier
        let start = ProcessQuit.startTime(pid: pid)
        XCTAssertNotNil(start)
        // Wrong identity (simulated PID reuse): must refuse, process stays alive.
        XCTAssertEqual(ProcessQuit.quit(pid: pid, expectedStart: (start ?? 0) + 100),
                       .identityChanged)
        XCTAssertTrue(sleep.isRunning)
        // Correct identity: SIGTERM delivered, process exits.
        XCTAssertNil(ProcessQuit.quit(pid: pid, expectedStart: start))
        sleep.waitUntilExit()
        XCTAssertFalse(sleep.isRunning)
        // Already gone: clear failure, not silent success.
        XCTAssertEqual(ProcessQuit.quit(pid: pid, expectedStart: start), .alreadyExited)
    }
}

final class FanPresetTests: XCTestCase {
    func testPresetRPMWithinRange() {
        XCTAssertEqual(FanPreset.quiet.rpm(min: 1836, max: 5616), 1836)
        XCTAssertEqual(FanPreset.max.rpm(min: 1836, max: 5616), 5616)
        let b = FanPreset.balanced.rpm(min: 1700, max: 5200)
        XCTAssertTrue(b > 1700 && b < 5200)
        XCTAssertEqual(FanPreset.performance.rpm(min: 2000, max: 2000), 2000)
    }
    func testSuggestion() {
        XCTAssertNil(FanSuggestion.preset(cpuTempCelsius: nil))
        XCTAssertNil(FanSuggestion.preset(cpuTempCelsius: 45))
        XCTAssertEqual(FanSuggestion.preset(cpuTempCelsius: 65), .balanced)
        XCTAssertEqual(FanSuggestion.preset(cpuTempCelsius: 80), .performance)
        XCTAssertEqual(FanSuggestion.preset(cpuTempCelsius: 90), .max)
        XCTAssertNil(FanSuggestion.preset(cpuTempCelsius: 100))
    }
}
