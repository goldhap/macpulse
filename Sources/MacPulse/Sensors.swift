import Foundation
import IOKit
import MacPulseCore

// MARK: - SMC client (undocumented interface — see README "Phase 2/3 notes")
//
// There is no documented public API for temperatures or fans on macOS.
// This uses the AppleSMC user client (IOConnectCallStructMethod, selector 2)
// with the well-known 80-byte SMCParamStruct layout, read-only. Verified on
// MacBookPro16,1 / macOS 26.5.2 (2026-12-19): 2 fans, F0Ac/F1Ac in `flt `,
// temperatures in `sp78`. Writes from an unprivileged process fail on this
// Mac (tested with a harmless F0Md=0 write) — manual fan control therefore
// needs a privileged helper (docs/FAN-CONTROL.md); the helper is
// installed and verified on Prem's Mac (2026-12-19) and the UI shows its
// live status. Nothing in this file ever writes to the SMC.

final class SMCClient {
    private var connection: io_connect_t = 0
    private(set) var available = false
    /// Key metadata (size/type) never changes for a given key, so it is
    /// read once and cached. Profiling (2026-12-19) showed the two-call
    /// read (keyinfo + bytes) for ~37 keys every 2 s was the single
    /// biggest sampling cost; caching halves the SMC calls per tick.
    private var keyInfoCache: [String: (size: Int, type: String, info: [UInt8])] = [:]

    init() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        available = IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS
    }
    deinit { if connection != 0 { IOServiceClose(connection) } }

    private func call(_ buffer: [UInt8]) -> [UInt8]? {
        guard available else { return nil }
        var input = buffer
        var output = [UInt8](repeating: 0, count: 80)
        var outputSize = 80
        let kr = IOConnectCallStructMethod(connection, 2, &input, 80, &output, &outputSize)
        return kr == KERN_SUCCESS ? output : nil
    }

    /// Read one SMC key. Returns (type, raw bytes) or nil if absent/rejected.
    func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        let chars = Array(key.utf8)
        guard chars.count == 4 else { return nil }
        var query = [UInt8](repeating: 0, count: 80)
        // key field is a host-endian UInt32 of the fourCC value.
        query[0] = chars[3]; query[1] = chars[2]; query[2] = chars[1]; query[3] = chars[0]
        let size: Int, type: String, info: [UInt8]
        if let cached = keyInfoCache[key] {
            (size, type, info) = cached
        } else {
            query[42] = 9 // SMC_CMD_READ_KEYINFO
            guard let fetched = call(query), fetched[40] == 0 else { return nil }
            let fetchedSize = Int(fetched[28]) | Int(fetched[29]) << 8
                | Int(fetched[30]) << 16 | Int(fetched[31]) << 24
            guard fetchedSize > 0, fetchedSize <= 32 else { return nil }
            size = fetchedSize
            type = String(bytes: [fetched[35], fetched[34], fetched[33], fetched[32]],
                          encoding: .ascii) ?? "????"
            info = fetched
            keyInfoCache[key] = (size, type, info)
        }
        var request = query
        request[42] = 5 // SMC_CMD_READ_BYTES
        for i in 28...36 { request[i] = info[i] } // dataSize/dataType/attributes
        guard let out = call(request), out[40] == 0 else { return nil }
        return (type, Array(out[48..<(48 + size)]))
    }

    func double(_ key: String) -> Double? {
        guard let (type, bytes) = read(key) else { return nil }
        return Self.decode(type: type, bytes: bytes)
    }

    static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8
                | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let v = Double(Float(bitPattern: bits))
            return v.isFinite ? v : nil
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            return Double(Int(bytes[0]) << 8 | Int(bytes[1])) / 4.0
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256.0
        case "ui8 ":
            return bytes.first.map { Double($0) }
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(Int(bytes[0]) << 8 | Int(bytes[1]))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            return Double(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16
                          | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        default:
            return nil
        }
    }
}

// MARK: - Sensor / fan models

struct SensorReading: Identifiable, Sendable {
    var id: String { key }
    var key: String
    var label: String
    var celsius: Double
}

struct FanReading: Identifiable, Sendable {
    var id: Int { index }
    var index: Int
    var rpm: Double?
    var minRPM: Double?
    var maxRPM: Double?
    var targetRPM: Double?
    var mode: Int? // 0 = automatic (F<n>Md), 1 = manual, nil = unknown
}

struct ThermalSnapshot: Sendable {
    var smcAvailable = false
    var sensors: [SensorReading] = []
    var fans: [FanReading] = []
    var sampledAt: Date? = nil
    var cpuTemp: Double? {
        sensors.first { $0.key == "TC0P" }?.celsius
            ?? sensors.filter { $0.key.hasPrefix("TC") }.map(\.celsius).max()
    }
    var hottest: SensorReading? { sensors.max { $0.celsius < $1.celsius } }
}

/// Conventional SMC temperature keys. Labels follow long-standing community
/// naming (iStat/Stats); keys not listed here are never guessed at. Any key
/// that is absent or implausible on a given Mac is simply not shown.
private let sensorCatalog: [(key: String, label: String)] = [
    ("TC0P", "CPU proximity"), ("TC0E", "CPU PECI"), ("TC0F", "CPU diode"),
    ("TC1C", "CPU core 1"), ("TC2C", "CPU core 2"), ("TC3C", "CPU core 3"),
    ("TC4C", "CPU core 4"), ("TC5C", "CPU core 5"), ("TC6C", "CPU core 6"),
    ("TC7C", "CPU core 7"), ("TC8C", "CPU core 8"), ("TCMX", "CPU hottest core"),
    ("TG0P", "GPU proximity"), ("TG1P", "GPU 2 proximity"),
    ("TB0T", "Battery"), ("TB1T", "Battery 2"), ("TB2T", "Battery 3"),
    ("TM0P", "Memory proximity"), ("TW0P", "Wi-Fi proximity"),
    ("TPCD", "PCH die"), ("Th1H", "Heatpipe 1"), ("Th2H", "Heatpipe 2"),
    ("Ts0P", "Palm rest left"), ("Ts1P", "Palm rest right"),
    ("TaLC", "Airflow left"), ("TaRC", "Airflow right"),
]

final class ThermalCollector {
    private let smc = SMCClient()
    /// Fan count and min/max RPM are hardware constants; read once.
    private var fanStatics: [(min: Double?, max: Double?)]? = nil
    func sample() -> ThermalSnapshot {
        var snap = ThermalSnapshot()
        snap.smcAvailable = smc.available
        guard smc.available else { return snap }
        snap.sampledAt = Date()
        for entry in sensorCatalog {
            if let t = SensorLogic.plausibleTemperature(smc.double(entry.key)) {
                snap.sensors.append(SensorReading(key: entry.key, label: entry.label, celsius: t))
            }
        }
        if fanStatics == nil {
            let fanCount = smc.double("FNum").map { Int($0) } ?? 0
            fanStatics = (0..<min(max(fanCount, 0), 8)).map { i in
                (min: SensorLogic.plausibleRPM(smc.double("F\(i)Mn")),
                 max: SensorLogic.plausibleRPM(smc.double("F\(i)Mx")))
            }
        }
        for (i, statics) in (fanStatics ?? []).enumerated() {
            snap.fans.append(FanReading(
                index: i,
                rpm: SensorLogic.plausibleRPM(smc.double("F\(i)Ac")),
                minRPM: statics.min,
                maxRPM: statics.max,
                targetRPM: SensorLogic.plausibleRPM(smc.double("F\(i)Tg")),
                mode: smc.double("F\(i)Md").map { Int($0) }))
        }
        return snap
    }
}

// MARK: - GPU (IOAccelerator registry — undocumented PerformanceStatistics)

struct GPUReading: Identifiable, Sendable {
    var id: String { name }
    var name: String
    var utilizationPercent: Double?   // nil when the driver doesn't report it
    var vramUsedBytes: UInt64?
    var vramTotalBytes: UInt64?
    var systemMemoryUsedBytes: UInt64?
}

func sampleGPUs() -> [GPUReading] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                       IOServiceMatching("IOAccelerator"),
                                       &iterator) == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iterator) }
    var gpus: [GPUReading] = []
    while true {
        let service = IOIteratorNext(iterator)
        if service == 0 { break }
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = props?.takeRetainedValue() as? [String: Any] else { continue }
        let ioClass = dict["IOClass"] as? String ?? "GPU"
        let name: String
        if ioClass.contains("Intel") { name = "Intel integrated GPU" }
        else if ioClass.contains("AMD") || ioClass.contains("Radeon") { name = "AMD Radeon discrete GPU" }
        else if ioClass.contains("AGX") || ioClass.contains("Apple") { name = "Apple GPU" }
        else { name = ioClass }
        let stats = dict["PerformanceStatistics"] as? [String: Any] ?? [:]
        func num(_ key: String) -> Double? {
            (stats[key] as? NSNumber)?.doubleValue
        }
        var gpu = GPUReading(name: name)
        // Apple Silicon / Intel report "Device Utilization %"; the AMD Navi14
        // driver on MacBookPro16,1 does not — that stays honestly unavailable.
        if let util = num("Device Utilization %"), util >= 0, util <= 100 {
            gpu.utilizationPercent = util
        }
        if let v = num("inUseVidMemoryBytes"), v >= 0 { gpu.vramUsedBytes = UInt64(v) }
        if let v = num("inUseSysMemoryBytes"), v >= 0 { gpu.systemMemoryUsedBytes = UInt64(v) }
        if let mb = (dict["VRAM,totalMB"] as? NSNumber)?.doubleValue, mb > 0 {
            gpu.vramTotalBytes = UInt64(mb * 1024 * 1024)
        }
        if !gpus.contains(where: { $0.name == gpu.name }) { gpus.append(gpu) }
    }
    return gpus
}

// MARK: - Disk activity (IOBlockStorageDriver Statistics deltas)

final class DiskActivityCollector {
    private var previous: (read: UInt64, write: UInt64, time: Date)?
    func sample() -> (readBps: Double?, writeBps: Double?) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == KERN_SUCCESS else { return (nil, nil) }
        defer { IOObjectRelease(iterator) }
        var read: UInt64 = 0, write: UInt64 = 0, found = false
        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }
            defer { IOObjectRelease(service) }
            var props: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = props?.takeRetainedValue() as? [String: Any],
                  let stats = dict["Statistics"] as? [String: Any] else { continue }
            if let r = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value { read += r; found = true }
            if let w = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value { write += w; found = true }
        }
        guard found else { return (nil, nil) }
        let now = Date()
        defer { previous = (read, write, now) }
        guard let prev = previous else { return (nil, nil) }
        let dt = now.timeIntervalSince(prev.time)
        // Counter reset/wrap or long gap (sleep): unavailable this tick,
        // never a wrapping-subtraction spike.
        guard dt > 0.1, dt <= 60, read >= prev.read, write >= prev.write
        else { return (nil, nil) }
        return (Double(read - prev.read) / dt, Double(write - prev.write) / dt)
    }
}

// MARK: - SMART health via diskutil (system tool, no admin needed)
//
// `diskutil info -plist <disk>` exposes SMARTStatus plus, on NVMe drives,
// SMARTDeviceSpecificKeysMayVaryNotGuaranteed (temperature in Kelvin,
// percentage used, available spare, power-on hours, media errors). The key
// name itself warns the keys may vary — everything is optional and shown
// only when present. Sampled rarely (every ~5 min) because it spawns a tool.

struct SMARTSnapshot: Sendable {
    var device: String = "disk0"
    var mediaName: String? = nil
    var status: String? = nil          // e.g. "Verified", "Failing"
    var temperatureCelsius: Double? = nil
    var percentageUsed: Double? = nil  // NVMe wear estimate
    var availableSparePercent: Double? = nil
    var powerOnHours: Int? = nil
    var mediaErrors: Int? = nil
    var sampledAt: Date? = nil
    var isWarning: Bool {
        if let status, status.lowercased() != "verified" { return true }
        if let errors = mediaErrors, errors > 0 { return true }
        if let used = percentageUsed, used >= 90 { return true }
        return false
    }
}

func sampleSMART(device: String = "disk0") -> SMARTSnapshot {
    var snap = SMARTSnapshot(device: device)
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
    process.arguments = ["info", "-plist", device]
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = Pipe()
    do { try process.run() } catch { return snap }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0,
          let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
          let dict = plist as? [String: Any] else { return snap }
    snap.sampledAt = Date()
    snap.mediaName = dict["MediaName"] as? String
    snap.status = dict["SMARTStatus"] as? String
    if let keys = dict["SMARTDeviceSpecificKeysMayVaryNotGuaranteed"] as? [String: Any] {
        func int64(_ base: String) -> Int? {
            // 128-bit counters are split into _0 (low) and _1 (high) 64-bit parts.
            guard let low = (keys[base + "_0"] as? NSNumber)?.int64Value else { return nil }
            let high = (keys[base + "_1"] as? NSNumber)?.int64Value ?? 0
            return high == 0 ? Int(low) : nil // overflow-scale values: don't guess
        }
        if let kelvin = (keys["TEMPERATURE"] as? NSNumber)?.doubleValue, kelvin > 200, kelvin < 400 {
            snap.temperatureCelsius = kelvin - 273.15
        }
        snap.percentageUsed = (keys["PERCENTAGE_USED"] as? NSNumber)?.doubleValue
        snap.availableSparePercent = (keys["AVAILABLE_SPARE"] as? NSNumber)?.doubleValue
        snap.powerOnHours = int64("POWER_ON_HOURS")
        snap.mediaErrors = int64("MEDIA_ERRORS")
    }
    return snap
}
