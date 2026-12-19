import Foundation

// MARK: - Formatting (pure, unit-tested)

public enum Format {
    public static func percent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.0f%%", min(max(value, 0), 999))
    }

    public static func percent1(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.1f%%", min(max(value, 0), 999))
    }

    /// Human byte size, binary units (matches Activity Monitor closely enough).
    public static func bytes(_ value: UInt64?) -> String {
        guard let value else { return "—" }
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var v = Double(value)
        var i = 0
        while v >= 1024, i < units.count - 1 { v /= 1024; i += 1 }
        if i == 0 { return "\(value) B" }
        return v >= 100 ? String(format: "%.0f %@", v, units[i])
                        : String(format: "%.1f %@", v, units[i])
    }

    public static func bytesPerSecond(_ value: Double?) -> String {
        guard let value, value.isFinite, value >= 0 else { return "—" }
        return bytes(UInt64(value)) + "/s"
    }

    public static func duration(seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let s = Int(seconds)
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return "\(d)d \(h)h" }
        if h > 0 { return "\(h)h \(m)m" }
        return "\(m)m"
    }

    public static func temperature(celsius: Double?, fahrenheit: Bool) -> String {
        guard let celsius, celsius.isFinite else { return "—" }
        if fahrenheit { return String(format: "%.0f°F", celsius * 9 / 5 + 32) }
        return String(format: "%.0f°C", celsius)
    }
}

// MARK: - History ring buffer (pure, unit-tested)

public struct HistoryPoint: Equatable, Sendable {
    public var date: Date
    /// nil is an explicit gap: missing, unavailable or paused data.
    /// It must never be drawn or averaged as zero/continuous data.
    public var value: Double?
    public init(date: Date, value: Double?) {
        self.date = date
        self.value = value?.isFinite == true ? value : nil
    }
}

public struct HistoryBuffer: Equatable, Sendable {
    public private(set) var points: [HistoryPoint] = []
    public let capacity: Int
    public init(capacity: Int = 120) { self.capacity = max(1, capacity) }
    public var values: [Double] { points.compactMap(\.value) }
    public mutating func append(_ v: Double, at date: Date = Date()) {
        append(v as Double?, at: date)
    }
    public mutating func append(_ v: Double?, at date: Date = Date()) {
        points.append(HistoryPoint(date: date, value: v))
        if points.count > capacity { points.removeFirst(points.count - capacity) }
    }
    public mutating func appendGap(at date: Date = Date()) { append(nil, at: date) }
    public var last: Double? { points.last?.value ?? nil }
    public var maxValue: Double { values.max() ?? 0 }
    public var duration: TimeInterval {
        guard let first = points.first, let last = points.last else { return 0 }
        return max(0, last.date.timeIntervalSince(first.date))
    }
    public var periodLabel: String {
        guard points.count > 1 else { return "Collecting samples" }
        let seconds = duration
        if seconds < 90 { return "Last \(max(1, Int(seconds.rounded()))) sec" }
        if seconds < 5400 { return "Last ~\(max(1, Int((seconds / 60).rounded()))) min" }
        return "Last ~\(String(format: "%.1f", seconds / 3600)) hr"
    }
}

// MARK: - Status / alert logic (pure, unit-tested)

public enum Health: String, Equatable, Sendable {
    case normal = "Normal"
    case elevated = "Elevated"
    case high = "High"
    case unavailable = "Unavailable"
}

public enum AlertLogic {
    public static func cpuHealth(percent: Double?) -> Health {
        guard let p = percent else { return .unavailable }
        if p >= 90 { return .high }
        if p >= 70 { return .elevated }
        return .normal
    }
    public static func memoryHealth(usedPercent: Double?, pressureLevel: Int?) -> Health {
        // kern.memorystatus_vm_pressure_level: 1 normal, 2 warning, 4 critical.
        // nil pressure = could not be read: that is unavailable, never normal
        // (a very high used% is still honestly elevated on its own).
        if let pressureLevel {
            if pressureLevel >= 4 { return .high }
            if pressureLevel == 2 { return .elevated }
        }
        guard let p = usedPercent else { return .unavailable }
        if p >= 95 { return .elevated }
        return pressureLevel == nil ? .unavailable : .normal
    }
    public static func storageHealth(freePercent: Double?) -> Health {
        guard let p = freePercent else { return .unavailable }
        if p < 5 { return .high }
        if p < 10 { return .elevated }
        return .normal
    }
    public static func batteryHealth(percent: Double?, isCharging: Bool) -> Health {
        guard let p = percent else { return .unavailable }
        if p <= 10, !isCharging { return .high }
        if p <= 20, !isCharging { return .elevated }
        return .normal
    }
    /// Dedupe: fire only when crossing into a worse state, not every sample.
    public static func shouldNotify(previous: Health, current: Health) -> Bool {
        let rank: [Health: Int] = [.unavailable: -1, .normal: 0, .elevated: 1, .high: 2]
        return (rank[current] ?? 0) > (rank[previous] ?? 0) && current != .normal
    }
}
