import Foundation
import Darwin
import IOKit
import IOKit.ps
import MacPulseCore

// MARK: - Models

struct CPUSnapshot: Sendable {
    var totalPercent: Double? = nil
    var perCorePercent: [Double] = []
    var loadAverage: [Double] = []
}
struct MemorySnapshot: Sendable {
    var total: UInt64 = 0
    var used: UInt64? = nil
    var app: UInt64? = nil
    var wired: UInt64? = nil
    var compressed: UInt64? = nil
    var cached: UInt64? = nil
    var free: UInt64? = nil
    var swapUsed: UInt64? = nil
    var swapTotal: UInt64? = nil
    /// nil = could not be read (unavailable, never assumed normal)
    var pressureLevel: Int? = nil
    var usedPercent: Double? {
        guard let used, total > 0 else { return nil }
        return Double(used) / Double(total) * 100
    }
}
struct BatterySnapshot: Sendable {
    var present = false
    var percent: Double? = nil
    var isCharging = false
    var onAC = false
    var minutesRemaining: Int? = nil
    var cycleCount: Int? = nil
    var healthPercent: Double? = nil
    var designCapacitymAh: Int? = nil
    var maxCapacitymAh: Int? = nil
}
struct VolumeInfo: Identifiable, Sendable {
    var id: String { path }
    var name: String
    var path: String
    var total: UInt64?
    var free: UInt64?
    var isInternal: Bool
    var usedPercent: Double? {
        guard let total, let free, total > 0 else { return nil }
        return Double(total - min(free, total)) / Double(total) * 100
    }
    var freePercent: Double? {
        guard let total, let free, total > 0 else { return nil }
        return Double(free) / Double(total) * 100
    }
}
struct NetworkInterfaceInfo: Identifiable, Sendable {
    var id: String { name }
    var name: String
    var ip: String?
    var downBytesPerSec: Double?
    var upBytesPerSec: Double?
    var isPhysical: Bool
}
struct NetworkSnapshot: Sendable {
    /// Aggregate over physical (en*) interfaces only; VPN/bridge/AWDL
    /// traffic is excluded so it is not double-counted. nil = not
    /// enough trustworthy data yet (first sample, reset, removal).
    var downBytesPerSec: Double? = nil
    var upBytesPerSec: Double? = nil
    var interfaces: [NetworkInterfaceInfo] = []
}
struct ProcessInfoRow: Identifiable, Sendable, Equatable {
    var id: Int32 { pid }
    var pid: Int32
    var name: String
    var cpuPercent: Double?
    var memoryBytes: UInt64
    var threads: Int32
    /// Process start time (epoch seconds) captured at listing, used to
    /// detect PID reuse before signalling. nil if unreadable.
    var startTime: Double? = nil
}
struct SystemSnapshot: Sendable {
    var model: String = "—"
    var cpuName: String = "—"
    var cores: Int = 0
    var memoryTotal: UInt64 = 0
    var osVersion: String = "—"
    var uptime: TimeInterval = 0
    var hostname: String = "—"
}

// MARK: - sysctl helpers

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [CChar](repeating: 0, count: size)
    guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
    return String(cString: buf)
}
func sysctlInt(_ name: String) -> Int? {
    var value: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    return Int(value)
}

// MARK: - CPU (host_processor_info, documented Mach API)

final class CPUCollector {
    private var previous: [[UInt32]] = [] // per core [user, system, idle, nice]
    func sample() -> CPUSnapshot {
        var snap = CPUSnapshot()
        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 { snap.loadAverage = loads }

        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO,
                                     &cpuCount, &info, &infoCount)
        guard kr == KERN_SUCCESS, let info else { return snap }
        defer {
            vm_deallocate(mach_task_self_,
                          vm_address_t(bitPattern: info),
                          vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.size))
        }
        let states = Int(CPU_STATE_MAX)
        var current: [[UInt32]] = []
        for core in 0..<Int(cpuCount) {
            var ticks: [UInt32] = []
            for s in 0..<states {
                ticks.append(UInt32(bitPattern: info[core * states + s]))
            }
            current.append(ticks)
        }
        if previous.count == current.count {
            var perCore: [Double] = []
            var totalBusy = 0.0, totalAll = 0.0
            for i in current.indices {
                let d = zip(current[i], previous[i]).map { Double($0 &- $1) }
                let idle = d[Int(CPU_STATE_IDLE)]
                let all = d.reduce(0, +)
                let busy = all - idle
                perCore.append(all > 0 ? busy / all * 100 : 0)
                totalBusy += busy; totalAll += all
            }
            snap.perCorePercent = perCore
            snap.totalPercent = totalAll > 0 ? totalBusy / totalAll * 100 : nil
        }
        previous = current
        return snap
    }
}

// MARK: - Memory (host_statistics64 HOST_VM_INFO64)

func sampleMemory() -> MemorySnapshot {
    var snap = MemorySnapshot()
    snap.total = ProcessInfo.processInfo.physicalMemory
    snap.pressureLevel = sysctlInt("kern.memorystatus_vm_pressure_level")

    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let kr = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
        }
    }
    if kr == KERN_SUCCESS {
        // host_page_size instead of the shared mutable vm_kernel_page_size
        // global (not concurrency-safe under strict checking).
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let page = UInt64(pageSize)
        let appPages = stats.internal_page_count > stats.purgeable_count
            ? stats.internal_page_count - stats.purgeable_count : 0
        snap.app = UInt64(appPages) * page
        snap.wired = UInt64(stats.wire_count) * page
        snap.compressed = UInt64(stats.compressor_page_count) * page
        snap.cached = (UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) * page
        // free_count includes speculative pages, which are also in cached (external) — subtract to avoid double-counting.
        snap.free = UInt64(stats.free_count > stats.speculative_count ? stats.free_count - stats.speculative_count : 0) * page
        snap.used = (snap.app ?? 0) + (snap.wired ?? 0) + (snap.compressed ?? 0)
    }
    // Swap via vm.swapusage (xsw_usage)
    struct XSWUsage {
        var total: UInt64 = 0
        var avail: UInt64 = 0
        var used: UInt64 = 0
        var pagesize: UInt32 = 0
        var encrypted: Int32 = 0
    }
    var swap = XSWUsage()
    var size = MemoryLayout<XSWUsage>.size
    if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 {
        snap.swapTotal = swap.total
        snap.swapUsed = swap.used
    }
    return snap
}

// MARK: - Battery (IOKit power sources + AppleSmartBattery registry)

func sampleBattery() -> BatterySnapshot {
    var snap = BatterySnapshot()
    if let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
       let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any] else { continue }
            if (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType {
                snap.present = true
                if let cur = desc[kIOPSCurrentCapacityKey] as? Int,
                   let max = desc[kIOPSMaxCapacityKey] as? Int, max > 0 {
                    snap.percent = Double(cur) / Double(max) * 100
                }
                snap.isCharging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
                snap.onAC = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
                let mins = snap.isCharging
                    ? desc[kIOPSTimeToFullChargeKey] as? Int
                    : desc[kIOPSTimeToEmptyKey] as? Int
                if let mins, mins > 0 { snap.minutesRemaining = mins }
            }
        }
    }
    // Cycle count / capacity health from the battery registry entry (read-only).
    let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                              IOServiceMatching("AppleSmartBattery"))
    if service != 0 {
        defer { IOObjectRelease(service) }
        var props: Unmanaged<CFMutableDictionary>?
        if IORegistryEntryCreateCFProperties(service, &props, kCFAllocatorDefault, 0) == KERN_SUCCESS,
           let dict = props?.takeRetainedValue() as? [String: Any] {
            snap.cycleCount = dict["CycleCount"] as? Int
            snap.designCapacitymAh = dict["DesignCapacity"] as? Int
            snap.maxCapacitymAh = (dict["AppleRawMaxCapacity"] as? Int) ?? (dict["MaxCapacity"] as? Int)
            if let design = snap.designCapacitymAh, let max = snap.maxCapacitymAh, design > 0 {
                snap.healthPercent = Double(max) / Double(design) * 100
            }
            if dict["CycleCount"] != nil { snap.present = true }
        }
    }
    return snap
}

// MARK: - Storage (FileManager volume resources)

func sampleVolumes() -> [VolumeInfo] {
    let keys: [URLResourceKey] = [.volumeNameKey, .volumeTotalCapacityKey,
                                  .volumeAvailableCapacityForImportantUsageKey,
                                  .volumeIsInternalKey, .volumeIsBrowsableKey]
    guard let urls = FileManager.default.mountedVolumeURLs(
        includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) else { return [] }
    return urls.compactMap { url in
        guard let v = try? url.resourceValues(forKeys: Set(keys)),
              v.volumeIsBrowsable == true else { return nil }
        return VolumeInfo(
            name: v.volumeName ?? url.lastPathComponent,
            path: url.path,
            total: v.volumeTotalCapacity.map { UInt64($0) },
            free: v.volumeAvailableCapacityForImportantUsage.map { UInt64($0) },
            isInternal: v.volumeIsInternal ?? false)
    }.sorted { ($0.isInternal ? 0 : 1, $0.name) < ($1.isInternal ? 0 : 1, $1.name) }
}

// MARK: - Network (getifaddrs counters, local only — no external calls)

final class NetworkCollector {
    private var tracker = NetworkRateTracker()
    func sample() -> NetworkSnapshot {
        var snap = NetworkSnapshot()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return snap }
        defer { freeifaddrs(ifaddr) }
        var counters: [InterfaceCounter] = []
        var ips: [String: String] = [:]
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            let name = String(cString: cur.pointee.ifa_name)
            let flags = Int32(cur.pointee.ifa_flags)
            if name != "lo0", (flags & IFF_UP) != 0 {
                if cur.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                   let data = cur.pointee.ifa_data {
                    let ifData = data.assumingMemoryBound(to: if_data.self).pointee
                    counters.append(InterfaceCounter(
                        name: name,
                        downBytes: UInt64(ifData.ifi_ibytes),
                        upBytes: UInt64(ifData.ifi_obytes)))
                }
                if cur.pointee.ifa_addr?.pointee.sa_family == UInt8(AF_INET) {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(cur.pointee.ifa_addr, socklen_t(cur.pointee.ifa_addr.pointee.sa_len),
                                   &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        ips[name] = String(cString: host)
                    }
                }
            }
            ptr = cur.pointee.ifa_next
        }
        // Aggregate = addressed physical interfaces only (see
        // InterfaceCounter.isPhysical): an en* with no IPv4 is a
        // virtual/host-only adapter whose bytes would double-count.
        let addressedCounters = counters.map { counter -> InterfaceCounter in
            var c = counter
            c.isPhysical = counter.name.hasPrefix("en") && ips[counter.name] != nil
            return c
        }
        let rates = tracker.sample(counters: addressedCounters, now: Date())
        snap.downBytesPerSec = rates.downBytesPerSec
        snap.upBytesPerSec = rates.upBytesPerSec
        snap.interfaces = rates.perInterface
            .sorted { $0.name < $1.name }
            .map { NetworkInterfaceInfo(name: $0.name, ip: ips[$0.name],
                                        downBytesPerSec: $0.downBytesPerSec,
                                        upBytesPerSec: $0.upBytesPerSec,
                                        isPhysical: $0.isPhysical) }
        return snap
    }
}

// MARK: - Processes (libproc)

final class ProcessCollector {
    private var previousCPUTime: [Int32: (time: UInt64, date: Date)] = [:]
    func sample() -> [ProcessInfoRow] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        guard filled > 0 else { return [] }
        let now = Date()
        var rows: [ProcessInfoRow] = []
        var seen = Set<Int32>()
        for pid in pids.prefix(Int(filled)) where pid > 0 {
            var info = proc_taskinfo()
            let size = Int32(MemoryLayout<proc_taskinfo>.size)
            guard proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size else { continue }
            var nameBuf = [CChar](repeating: 0, count: 256)
            let nameLen = proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            let name = nameLen > 0 ? String(cString: nameBuf) : "pid \(pid)"
            let cpuTime = info.pti_total_user + info.pti_total_system // mach absolute-ish ns units
            var cpuPercent: Double? = nil
            if let prev = previousCPUTime[pid] {
                let dt = now.timeIntervalSince(prev.date)
                if dt > 0.1, cpuTime >= prev.time {
                    // proc_taskinfo times are in mach time units; on Intel/Apple Silicon
                    // the timebase ratio is applied via mach_timebase_info below.
                    cpuPercent = Double(cpuTime - prev.time) * Self.timebaseRatio / (dt * 1e9) * 100
                }
            }
            previousCPUTime[pid] = (cpuTime, now)
            seen.insert(pid)
            rows.append(ProcessInfoRow(pid: pid, name: name, cpuPercent: cpuPercent,
                                       memoryBytes: info.pti_resident_size,
                                       threads: info.pti_threadnum,
                                       startTime: ProcessQuit.startTime(pid: pid)))
        }
        previousCPUTime = previousCPUTime.filter { seen.contains($0.key) }
        return rows
    }
    private static let timebaseRatio: Double = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb.denom == 0 ? 1 : Double(tb.numer) / Double(tb.denom)
    }()
}

// MARK: - System

func sampleSystem() -> SystemSnapshot {
    var s = SystemSnapshot()
    s.model = sysctlString("hw.model") ?? "—"
    s.cpuName = sysctlString("machdep.cpu.brand_string")
        ?? sysctlString("hw.model") ?? "—"
    s.cores = ProcessInfo.processInfo.processorCount
    s.memoryTotal = ProcessInfo.processInfo.physicalMemory
    let v = ProcessInfo.processInfo.operatingSystemVersion
    s.osVersion = "macOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    s.uptime = ProcessInfo.processInfo.systemUptime
    s.hostname = ProcessInfo.processInfo.hostName
    return s
}

// MARK: - CLI verification dump (`MacPulse --dump-metrics`)
/// Prints two samples 2s apart as plain text and exits. Used to cross-check
/// collector values against top/vm_stat/pmset/df. No GUI is shown.
func dumpMetricsAndExit() -> Never {
    let cpuC = CPUCollector(); let netC = NetworkCollector(); let procC = ProcessCollector()
    _ = cpuC.sample(); _ = netC.sample(); _ = procC.sample()
    Thread.sleep(forTimeInterval: 2)
    let cpu = cpuC.sample(); let mem = sampleMemory(); let bat = sampleBattery()
    let vols = sampleVolumes(); let net = netC.sample(); let procs = procC.sample()
    let sys = sampleSystem()
    func d(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "nil" }
    func u(_ v: UInt64?) -> String { v.map(String.init) ?? "nil" }
    print("model=\(sys.model) cpuName=\(sys.cpuName) cores=\(sys.cores) ramBytes=\(sys.memoryTotal) os=\(sys.osVersion) uptimeSec=\(Int(sys.uptime))")
    print("cpuTotalPercent=\(d(cpu.totalPercent)) perCore=\(cpu.perCorePercent.map { String(format: "%.1f", $0) }.joined(separator: ",")) load=\(cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: ","))")
    print("memTotal=\(mem.total) memUsed=\(u(mem.used)) memApp=\(u(mem.app)) memWired=\(u(mem.wired)) memCompressed=\(u(mem.compressed)) memCached=\(u(mem.cached)) memFree=\(u(mem.free)) swapUsed=\(u(mem.swapUsed)) swapTotal=\(u(mem.swapTotal)) pressure=\(mem.pressureLevel.map(String.init) ?? "unavailable")")
    print("batteryPresent=\(bat.present) batteryPercent=\(d(bat.percent)) charging=\(bat.isCharging) onAC=\(bat.onAC) minutesRemaining=\(bat.minutesRemaining.map(String.init) ?? "nil") cycles=\(bat.cycleCount.map(String.init) ?? "nil") healthPercent=\(d(bat.healthPercent))")
    for v in vols { print("volume name=\(v.name) path=\(v.path) total=\(u(v.total)) free=\(u(v.free)) internal=\(v.isInternal)") }
    print("netDownBps=\(d(net.downBytesPerSec)) netUpBps=\(d(net.upBytesPerSec)) interfaces=\(net.interfaces.map { "\($0.name):\($0.ip ?? "-"):down=\(d($0.downBytesPerSec))" }.joined(separator: ","))")
    let thermal = ThermalCollector().sample()
    print("smcAvailable=\(thermal.smcAvailable) cpuTempC=\(d(thermal.cpuTemp)) hottest=\(thermal.hottest.map { "\($0.key):\(String(format: "%.1f", $0.celsius))" } ?? "nil") sensorCount=\(thermal.sensors.count)")
    for sensor in thermal.sensors { print("sensor \(sensor.key) \(sensor.label) \(String(format: "%.2f", sensor.celsius))") }
    for fan in thermal.fans { print("fan\(fan.index) rpm=\(d(fan.rpm)) min=\(d(fan.minRPM)) max=\(d(fan.maxRPM)) target=\(d(fan.targetRPM)) mode=\(fan.mode.map(String.init) ?? "nil")") }
    for gpu in sampleGPUs() { print("gpu name=\(gpu.name) utilPercent=\(d(gpu.utilizationPercent)) vramUsed=\(u(gpu.vramUsedBytes)) vramTotal=\(u(gpu.vramTotalBytes)) sysMemUsed=\(u(gpu.systemMemoryUsedBytes))") }
    let smart = sampleSMART()
    print("smart device=\(smart.device) media=\(smart.mediaName ?? "nil") status=\(smart.status ?? "nil") tempC=\(d(smart.temperatureCelsius)) percentageUsed=\(d(smart.percentageUsed)) spare=\(d(smart.availableSparePercent)) powerOnHours=\(smart.powerOnHours.map(String.init) ?? "nil") mediaErrors=\(smart.mediaErrors.map(String.init) ?? "nil") warning=\(smart.isWarning)")
    print("processCount=\(procs.count)")
    for p in procs.sorted(by: { ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1) }).prefix(5) {
        print("topCPU pid=\(p.pid) name=\(p.name) cpuPercent=\(d(p.cpuPercent)) memBytes=\(p.memoryBytes)")
    }
    exit(0)
}
