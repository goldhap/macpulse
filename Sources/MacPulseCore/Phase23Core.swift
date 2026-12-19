import Foundation

// MARK: - Alert configuration & engine (pure, unit-tested)

public struct AlertConfig: Codable, Equatable, Sendable {
    public var enabled: Bool = true
    public var cpuPercent: Double = 90          // sustained
    public var cpuSustainSeconds: Double = 60
    public var temperatureCelsius: Double = 95
    public var memoryPressureCritical: Bool = true
    public var storageFreePercent: Double = 10
    public var batteryPercent: Double = 15
    public var smartWarning: Bool = true
    public var cooldownSeconds: Double = 1800   // don't repeat same alert for 30 min
    public init() {}
}

public enum AlertKind: String, Codable, CaseIterable, Sendable {
    case cpu, temperature, memoryPressure, storage, battery, smart
}

public struct FiredAlert: Codable, Equatable, Identifiable, Sendable {
    public var id: String { "\(kind.rawValue)-\(Int(date.timeIntervalSince1970))" }
    public var kind: AlertKind
    public var title: String
    public var detail: String
    public var date: Date
    public init(kind: AlertKind, title: String, detail: String, date: Date) {
        self.kind = kind; self.title = title; self.detail = detail; self.date = date
    }
}

/// Stateful dedupe: an alert fires when its condition becomes true, then not
/// again while it stays true, and not again within the cooldown after clearing.
public struct AlertEngine: Equatable, Sendable {
    public private(set) var active: Set<AlertKind> = []
    public private(set) var lastFired: [AlertKind: Date] = [:]
    private var cpuAboveSince: Date? = nil
    public init() {}

    /// conditions: kind -> (isTrue, title, detail). CPU handled specially for sustain.
    public mutating func evaluate(now: Date, config: AlertConfig,
                                  cpuPercent: Double?,
                                  conditions: [AlertKind: (Bool, String, String)]) -> [FiredAlert] {
        guard config.enabled else { active = []; cpuAboveSince = nil; return [] }
        var all = conditions
        // Sustained CPU: true only after staying above threshold for the window.
        if let cpu = cpuPercent, cpu >= config.cpuPercent {
            if cpuAboveSince == nil { cpuAboveSince = now }
        } else { cpuAboveSince = nil }
        let cpuSustained = cpuAboveSince.map { now.timeIntervalSince($0) >= config.cpuSustainSeconds } ?? false
        all[.cpu] = (cpuSustained, "CPU load sustained high",
                     "CPU has been at or above \(Int(config.cpuPercent))% for \(Int(config.cpuSustainSeconds))s. Check Processes for the top consumer.")

        var fired: [FiredAlert] = []
        for kind in AlertKind.allCases {
            let (isTrue, title, detail) = all[kind] ?? (false, "", "")
            if isTrue, !active.contains(kind) {
                let cooled = lastFired[kind].map { now.timeIntervalSince($0) >= config.cooldownSeconds } ?? true
                if cooled {
                    fired.append(FiredAlert(kind: kind, title: title, detail: detail, date: now))
                    lastFired[kind] = now
                }
                active.insert(kind)
            } else if !isTrue {
                active.remove(kind)
            }
        }
        return fired
    }
}

// MARK: - Timestamped history, retention, export (pure, unit-tested)

public struct MetricSample: Codable, Equatable, Sendable {
    public var date: Date
    public var cpuPercent: Double?
    public var memoryPercent: Double?
    public var cpuTempCelsius: Double?
    public var fanRPM: Double?
    public var gpuPercent: Double?
    public var netDownBps: Double?
    public var netUpBps: Double?
    public var batteryPercent: Double?
    public init(date: Date, cpuPercent: Double? = nil, memoryPercent: Double? = nil,
                cpuTempCelsius: Double? = nil, fanRPM: Double? = nil, gpuPercent: Double? = nil,
                netDownBps: Double? = nil, netUpBps: Double? = nil, batteryPercent: Double? = nil) {
        self.date = date; self.cpuPercent = cpuPercent; self.memoryPercent = memoryPercent
        self.cpuTempCelsius = cpuTempCelsius; self.fanRPM = fanRPM; self.gpuPercent = gpuPercent
        self.netDownBps = netDownBps; self.netUpBps = netUpBps; self.batteryPercent = batteryPercent
    }
}

public enum HistoryLogic {
    /// Keep samples newer than retention; also hard-cap count to bound disk/RAM.
    public static func prune(_ samples: [MetricSample], now: Date,
                             retentionHours: Double, maxCount: Int = 50_000) -> [MetricSample] {
        let cutoff = now.addingTimeInterval(-max(0, retentionHours) * 3600)
        var kept = samples.filter { $0.date >= cutoff }
        if kept.count > maxCount { kept.removeFirst(kept.count - maxCount) }
        return kept
    }
    public static func inRange(_ samples: [MetricSample], now: Date, hours: Double) -> [MetricSample] {
        let cutoff = now.addingTimeInterval(-hours * 3600)
        return samples.filter { $0.date >= cutoff }
    }
}

public enum Exporter {
    static let columns = ["timestamp_iso8601", "cpu_percent", "memory_percent",
                          "cpu_temp_celsius", "fan_rpm", "gpu_percent",
                          "net_down_bps", "net_up_bps", "battery_percent"]
    private static func num(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "" } // missing stays empty, never 0
        return String(format: "%.2f", v)
    }
    public static func csv(_ samples: [MetricSample]) -> String {
        let iso = ISO8601DateFormatter()
        var lines = [columns.joined(separator: ",")]
        for s in samples {
            lines.append([iso.string(from: s.date), num(s.cpuPercent), num(s.memoryPercent),
                          num(s.cpuTempCelsius), num(s.fanRPM), num(s.gpuPercent),
                          num(s.netDownBps), num(s.netUpBps), num(s.batteryPercent)]
                .joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }
    public static func json(_ samples: [MetricSample]) -> String {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(samples),
              let text = String(data: data, encoding: .utf8) else { return "[]" }
        return text
    }
}

// MARK: - Fan control validation (pure, unit-tested)
// Manual control requires the privileged helper (installed and verified
// on Prem's Mac 2026-12-19; see docs/FAN-CONTROL.md). These rules are
// enforced by the helper itself and unit-tested here.

public enum FanControlLogic {
    /// Clamp a requested RPM into the fan's reported [min, max]; nil if range invalid.
    public static func clampedRPM(requested: Double, minRPM: Double, maxRPM: Double) -> Double? {
        guard requested.isFinite, minRPM.isFinite, maxRPM.isFinite,
              minRPM > 0, maxRPM > minRPM else { return nil }
        return min(max(requested, minRPM), maxRPM)
    }
    /// Refuse manual control when temperature is already critical — automatic
    /// thermal protection must never be undermined.
    public static func mayEnableManual(cpuTempCelsius: Double?, criticalCelsius: Double = 100) -> Bool {
        guard let t = cpuTempCelsius, t.isFinite else { return false } // unknown temp = no
        return t < criticalCelsius
    }
}

// MARK: - Ordering helpers (dashboard cards / menu bar, pure, unit-tested)

public enum OrderLogic {
    /// Parse a stored comma-separated order, dropping unknowns/dupes and
    /// appending any known items missing from the stored list.
    public static func resolve(stored: String, known: [String]) -> [String] {
        var out: [String] = []
        for item in stored.split(separator: ",").map(String.init) {
            if known.contains(item), !out.contains(item) { out.append(item) }
        }
        for item in known where !out.contains(item) { out.append(item) }
        return out
    }
    public static func move(_ order: [String], item: String, by delta: Int) -> [String] {
        guard let i = order.firstIndex(of: item) else { return order }
        let j = i + delta
        guard j >= 0, j < order.count else { return order }
        var copy = order
        copy.swapAt(i, j)
        return copy
    }
}

// MARK: - Sensor sanity (pure, unit-tested)

public enum SensorLogic {
    /// Plausible temperature window; bogus SMC values (e.g. TC0T ≈ 0.9 °C on
    /// MacBookPro16,1) are rejected instead of displayed.
    public static func plausibleTemperature(_ celsius: Double?) -> Double? {
        guard let t = celsius, t.isFinite, t > 5, t < 120 else { return nil }
        return t
    }
    public static func plausibleRPM(_ rpm: Double?) -> Double? {
        guard let r = rpm, r.isFinite, r >= 0, r < 20000 else { return nil }
        return r
    }
}

// MARK: - Network counter rates (pure, unit-tested)
//
// getifaddrs byte counters are cumulative per interface. Summing every
// interface first and subtracting (the old approach) breaks when an
// interface appears/disappears or a counter resets, and double-counts
// traffic that crosses both a physical interface and a VPN tunnel
// (utun), a bridge, or AWDL. This tracker keeps a baseline per
// interface, re-baselines safely on add/remove/reset/wrap, and only
// aggregates physical interfaces (en*) so VPN traffic is not counted
// twice. Per-interface rates are still reported for every interface.

public struct InterfaceCounter: Equatable, Sendable {
    public var name: String
    public var downBytes: UInt64
    public var upBytes: UInt64
    /// Whether this interface counts toward the aggregate total.
    /// Physical interfaces only: utun (VPN), bridge, awdl/llw (AirDrop),
    /// ap (hotspot), gif/stf tunnels and lo all carry traffic that is
    /// already counted on the underlying en* interface. The collector
    /// additionally requires an IPv4 address, which excludes virtual
    /// en* interfaces (e.g. VM/host-only adapters with no IPv4).
    public var isPhysical: Bool
    public init(name: String, downBytes: UInt64, upBytes: UInt64,
                isPhysical: Bool? = nil) {
        self.name = name; self.downBytes = downBytes; self.upBytes = upBytes
        self.isPhysical = isPhysical ?? name.hasPrefix("en")
    }
}

public struct InterfaceRate: Equatable, Sendable {
    public var name: String
    public var downBytesPerSec: Double?
    public var upBytesPerSec: Double?
    public var isPhysical: Bool
    public init(name: String, downBytesPerSec: Double?, upBytesPerSec: Double?, isPhysical: Bool) {
        self.name = name; self.downBytesPerSec = downBytesPerSec
        self.upBytesPerSec = upBytesPerSec; self.isPhysical = isPhysical
    }
}

public struct NetworkRates: Equatable, Sendable {
    /// Aggregate over physical (en*) interfaces only — VPN tunnel bytes
    /// are excluded so the same traffic is never counted twice.
    /// nil when there is not enough trustworthy data (first sample,
    /// a physical interface reset/was removed, long gap such as sleep).
    public var downBytesPerSec: Double?
    public var upBytesPerSec: Double?
    public var perInterface: [InterfaceRate]
    public init(downBytesPerSec: Double?, upBytesPerSec: Double?, perInterface: [InterfaceRate]) {
        self.downBytesPerSec = downBytesPerSec; self.upBytesPerSec = upBytesPerSec
        self.perInterface = perInterface
    }
}

public struct NetworkRateTracker: Equatable, Sendable {
    private var previous: [String: InterfaceCounter] = [:]
    private var previousTime: Date?
    public init() {}

    public mutating func sample(counters: [InterfaceCounter], now: Date) -> NetworkRates {
        let current = Dictionary(counters.map { ($0.name, $0) },
                                 uniquingKeysWith: { first, _ in first })
        defer { previous = current; previousTime = now }
        guard let prevTime = previousTime else {
            // First sample: baselines only, rates are unavailable — not zero.
            return NetworkRates(downBytesPerSec: nil, upBytesPerSec: nil,
                                perInterface: counters.map {
                                    InterfaceRate(name: $0.name, downBytesPerSec: nil,
                                                  upBytesPerSec: nil, isPhysical: $0.isPhysical) })
        }
        let dt = now.timeIntervalSince(prevTime)
        guard dt > 0.1, dt <= 60 else {
            // Too soon, or a long gap (sleep/clock change): re-baseline.
            return NetworkRates(downBytesPerSec: nil, upBytesPerSec: nil,
                                perInterface: counters.map {
                                    InterfaceRate(name: $0.name, downBytesPerSec: nil,
                                                  upBytesPerSec: nil, isPhysical: $0.isPhysical) })
        }
        var rates: [InterfaceRate] = []
        var aggDown = 0.0, aggUp = 0.0
        var aggregateTrustworthy = true
        var sawPhysical = false
        // A previously-seen physical interface vanishing mid-stream means
        // the aggregate would silently drop its traffic: say unavailable
        // for this tick instead of showing a wrong smaller number.
        for (name, old) in previous where old.isPhysical && current[name] == nil {
            aggregateTrustworthy = false
        }
        for counter in counters {
            var downRate: Double?, upRate: Double?
            if let old = previous[counter.name] {
                if counter.downBytes >= old.downBytes, counter.upBytes >= old.upBytes {
                    downRate = Double(counter.downBytes - old.downBytes) / dt
                    upRate = Double(counter.upBytes - old.upBytes) / dt
                } else {
                    // Counter went backwards: reset or wrap. Either way the
                    // delta is unknowable — re-baseline, report unavailable
                    // for this interface this tick, never a huge wrapping
                    // subtraction result.
                    if counter.isPhysical { aggregateTrustworthy = false }
                }
            }
            // New interface: baseline only this tick (its cumulative bytes
            // must not appear as one giant burst).
            rates.append(InterfaceRate(name: counter.name, downBytesPerSec: downRate,
                                       upBytesPerSec: upRate, isPhysical: counter.isPhysical))
            if counter.isPhysical {
                sawPhysical = true
                if let downRate, let upRate {
                    aggDown += downRate; aggUp += upRate
                } else if previous[counter.name] != nil {
                    aggregateTrustworthy = false
                }
            }
        }
        let aggregateOK = aggregateTrustworthy && sawPhysical
        return NetworkRates(downBytesPerSec: aggregateOK ? aggDown : nil,
                            upBytesPerSec: aggregateOK ? aggUp : nil,
                            perInterface: rates)
    }
}

// MARK: - Overall status (pure, unit-tested)
//
// Missing/stale/paused data must never read as "normal".

public enum OverallStatus: Equatable, Sendable {
    case normal
    case needsAttention
    case notEnoughData
    case paused
    case stale
}

public enum StatusLogic {
    /// - Parameters:
    ///   - hasAttentionItems: live alerts list is non-empty.
    ///   - essentialDataAvailable: CPU and memory (incl. pressure) read OK.
    ///   - lastUpdated: when the last successful sample landed.
    ///   - staleAfter: seconds after which data counts as stale
    ///     (callers pass a few refresh intervals).
    public static func overall(paused: Bool, hasAttentionItems: Bool,
                               essentialDataAvailable: Bool,
                               lastUpdated: Date?, now: Date,
                               staleAfter: TimeInterval) -> OverallStatus {
        if paused { return .paused }
        guard let lastUpdated else { return .notEnoughData }
        if now.timeIntervalSince(lastUpdated) > staleAfter { return .stale }
        if hasAttentionItems { return .needsAttention }
        if !essentialDataAvailable { return .notEnoughData }
        return .normal
    }
}
