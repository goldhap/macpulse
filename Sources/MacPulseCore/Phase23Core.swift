import Foundation

// MARK: - Alert configuration & engine (pure, unit-tested)

public struct AlertConfig: Codable, Equatable {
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

public enum AlertKind: String, Codable, CaseIterable {
    case cpu, temperature, memoryPressure, storage, battery, smart
}

public struct FiredAlert: Codable, Equatable, Identifiable {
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
public struct AlertEngine: Equatable {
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

public struct MetricSample: Codable, Equatable {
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
// Manual control itself is disabled in the app until a privileged helper is
// installed and verified (see docs/FAN-CONTROL.md). These rules are what any
// future helper must enforce; they are tested now so the safety logic is ready.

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
