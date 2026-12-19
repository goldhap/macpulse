import Foundation
import SwiftUI
import UserNotifications
import Observation
import MacPulseCore

/// One tick of collected data, produced off the main actor.
struct SampleBundle: Sendable {
    var cpu: CPUSnapshot
    var memory: MemorySnapshot
    var network: NetworkSnapshot
    var thermal: ThermalSnapshot?
    var diskReadBps: Double?
    var diskWriteBps: Double?
    // Slow-changing data, present only on slow ticks.
    var battery: BatterySnapshot?
    var volumes: [VolumeInfo]?
    var gpus: [GPUReading]?
    var processes: [ProcessInfoRow]?
}

/// Owns every collector and does all sampling off the main actor.
///
/// Profiling on Prem's Mac (2026-12-19, v0.5.0): with the window closed
/// (menu bar only) MacPulse still averaged 3.83% CPU over 30 s, and
/// `sample` showed Monitor.sample() — mostly SMC reads — plus SwiftUI
/// flush on the main thread. Collectors now run here; the main actor
/// only applies finished snapshots to observable state.
actor SamplingEngine {
    private let cpuCollector = CPUCollector()
    private let networkCollector = NetworkCollector()
    private let processCollector = ProcessCollector()
    private let thermalCollector = ThermalCollector()
    private let diskCollector = DiskActivityCollector()

    func sample(includeSlow: Bool, includeVolumes: Bool,
                includeThermal: Bool) -> SampleBundle {
        let disk = diskCollector.sample()
        var bundle = SampleBundle(
            cpu: cpuCollector.sample(),
            memory: sampleMemory(),
            network: networkCollector.sample(),
            // SMC reads are the priciest collector (profiled 2026-12-19);
            // temperatures/fans change slowly, so they sample at half
            // the refresh rate.
            thermal: includeThermal ? thermalCollector.sample() : nil,
            diskReadBps: disk.readBps, diskWriteBps: disk.writeBps)
        if includeSlow {
            bundle.battery = sampleBattery()
            bundle.gpus = sampleGPUs()
            bundle.processes = processCollector.sample()
        }
        if includeVolumes {
            bundle.volumes = sampleVolumes()
        }
        return bundle
    }
}

/// @Observable (Observation framework): SwiftUI tracks which properties
/// each view actually reads, so a CPU tick no longer re-renders the
/// whole window (sidebar + detail + menu bar) the way the single
/// ObservableObject objectWillChange did — that full-tree invalidation
/// every 2 s was the main scrolling-jank cause (v0.7.2).
@MainActor
@Observable
final class Monitor {
    let fanClient = FanControlClient()
    var cpu = CPUSnapshot()
    var memory = MemorySnapshot()
    var battery = BatterySnapshot()
    var volumes: [VolumeInfo] = []
    var network = NetworkSnapshot()
    var processes: [ProcessInfoRow] = []
    /// Bumps on each process sample so views can cache sorted rows.
    private(set) var processSampleID = 0
    /// Cached at process-sample time so views never re-sort ~700 rows
    /// on every render (that was part of the Processes-page CPU cost).
    private(set) var topCPU: [ProcessInfoRow] = []
    private(set) var topMemory: [ProcessInfoRow] = []
    var system = SystemSnapshot()
    var thermal = ThermalSnapshot()
    var gpus: [GPUReading] = []
    var smart = SMARTSnapshot()
    var diskReadBps: Double? = nil
    var diskWriteBps: Double? = nil
    var lastUpdated: Date? = nil
    var paused = false
    var alertHistory: [FiredAlert] = []
    var historySamples: [MetricSample] = []

    var cpuHistory = HistoryBuffer()
    var memoryHistory = HistoryBuffer()
    var downHistory = HistoryBuffer()
    var upHistory = HistoryBuffer()
    var tempHistory = HistoryBuffer()
    var fanHistory = HistoryBuffer()
    var gpuHistory = HistoryBuffer()

    // Nested @Observable: views reading fanClient.state/manualActive
    // track those properties directly, no forwarding needed.
    @ObservationIgnored private let engine = SamplingEngine()
    @ObservationIgnored private var alertEngine = AlertEngine()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var tick = 0
    @ObservationIgnored private var samplingInFlight = false
    @ObservationIgnored private var lastHistorySave = Date.distantPast
    @ObservationIgnored private var lastSMARTSample = Date.distantPast

    var refreshInterval: Double {
        let v = UserDefaults.standard.double(forKey: "refreshInterval")
        return v >= 0.5 ? v : 2.0
    }
    /// Cached: this was JSON-decoded from UserDefaults on every tick
    /// (evaluateAlerts + alerts + overallStatus all read it).
    @ObservationIgnored private var cachedAlertConfig: AlertConfig?
    /// Bumped when alertConfig changes so views reading it re-render.
    private(set) var alertConfigVersion = 0
    var alertConfig: AlertConfig {
        get {
            _ = alertConfigVersion  // register Observation dependency
            if let cachedAlertConfig { return cachedAlertConfig }
            let cfg: AlertConfig
            if let data = UserDefaults.standard.data(forKey: "alertConfig"),
               let decoded = try? JSONDecoder().decode(AlertConfig.self, from: data) {
                cfg = decoded
            } else { cfg = AlertConfig() }
            cachedAlertConfig = cfg
            return cfg
        }
        set {
            cachedAlertConfig = newValue
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "alertConfig")
            }
            alertConfigVersion += 1
        }
    }
    var retentionHours: Double {
        let v = UserDefaults.standard.double(forKey: "historyRetentionHours")
        return v > 0 ? v : 24
    }

    /// Honest overall status: paused / stale / not-enough-data are
    /// distinct from normal (see StatusLogic).
    var overallStatus: OverallStatus {
        StatusLogic.overall(
            paused: paused,
            hasAttentionItems: !alerts.isEmpty,
            essentialDataAvailable: cpu.totalPercent != nil
                && memory.usedPercent != nil && memory.pressureLevel != nil,
            lastUpdated: lastUpdated, now: Date(),
            staleAfter: max(refreshInterval * 4, 10))
    }

    func start() {
        guard timer == nil, !paused else { return }
        if system.cores == 0 {
            system = sampleSystem()
            loadPersisted()
            fanClient.refreshStatus()
        }
        sample()
        schedule()
    }
    func restartTimer() {
        timer?.invalidate(); timer = nil
        if !paused { schedule() }
    }
    private func schedule() {
        let t = Timer(timeInterval: refreshInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
        t.tolerance = refreshInterval * 0.2
        // .default, not .common: ticks pause during menu tracking and
        // window-resize drags instead of competing with them on the
        // main thread, then resume (v0.7.3 scroll smoothness).
        RunLoop.main.add(t, forMode: .default)
        timer = t
    }
    func setPaused(_ value: Bool) {
        paused = value
        if value { timer?.invalidate(); timer = nil; savePersisted() }
        else { sample(); schedule() }
    }

    private func sample() {
        // Never let ticks overlap: if a sample is still running when the
        // timer fires, skip this tick instead of queueing work.
        guard !samplingInFlight else { return }
        samplingInFlight = true
        tick += 1
        let includeSlow = tick % 5 == 1
        let includeVolumes = tick % 15 == 1
        let includeThermal = tick % 2 == 1
        let engine = self.engine
        Task { [weak self] in
            let bundle = await engine.sample(includeSlow: includeSlow,
                                             includeVolumes: includeVolumes,
                                             includeThermal: includeThermal)
            guard let self else { return }
            self.samplingInFlight = false
            // A pause during sampling wins: don't publish stale-as-live.
            guard !self.paused else { return }
            self.apply(bundle)
        }
        if Date().timeIntervalSince(lastSMARTSample) > 300 {
            lastSMARTSample = Date()
            Task { [weak self] in
                let result = await Task.detached(priority: .utility) {
                    sampleSMART()
                }.value
                self?.smart = result
            }
        }
    }

    private func apply(_ bundle: SampleBundle) {
        cpu = bundle.cpu
        memory = bundle.memory
        network = bundle.network
        if let thermal = bundle.thermal { self.thermal = thermal }
        diskReadBps = bundle.diskReadBps
        diskWriteBps = bundle.diskWriteBps
        let sampledAt = Date()
        // Missing readings are explicit gaps, never omitted in a way that
        // makes a chart look continuous or averaged as zero.
        cpuHistory.append(cpu.totalPercent, at: sampledAt)
        memoryHistory.append(memory.usedPercent, at: sampledAt)
        downHistory.append(network.downBytesPerSec, at: sampledAt)
        upHistory.append(network.upBytesPerSec, at: sampledAt)
        if bundle.thermal != nil {
            tempHistory.append(thermal.cpuTemp, at: sampledAt)
            fanHistory.append(thermal.fans.first?.rpm, at: sampledAt)
        }
        if let battery = bundle.battery { self.battery = battery }
        if let volumes = bundle.volumes { self.volumes = volumes }
        if let gpus = bundle.gpus {
            self.gpus = gpus
            gpuHistory.append(gpus.compactMap(\.utilizationPercent).max(), at: sampledAt)
        }
        if let processes = bundle.processes {
            self.processes = processes
            processSampleID += 1
            topCPU = processes.sorted { ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1) }
                .prefix(5).map { $0 }
            topMemory = processes.sorted { $0.memoryBytes > $1.memoryBytes }
                .prefix(5).map { $0 }
            system.uptime = ProcessInfo.processInfo.systemUptime
        }
        // Record one stored sample per slow tick (~10 s at the default
        // refresh): plenty for history/export, and it keeps the
        // history array from invalidating views every 2 s.
        if bundle.processes != nil { recordHistory() }
        evaluateAlerts()
        lastUpdated = Date()
    }

    // MARK: History persistence (local JSON in Application Support)

    private var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory,
                                            in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("MacPulse", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private func recordHistory() {
        historySamples.append(MetricSample(
            date: Date(), cpuPercent: cpu.totalPercent, memoryPercent: memory.usedPercent,
            cpuTempCelsius: thermal.cpuTemp, fanRPM: thermal.fans.first?.rpm,
            gpuPercent: gpus.compactMap(\.utilizationPercent).max(),
            netDownBps: network.downBytesPerSec, netUpBps: network.upBytesPerSec,
            batteryPercent: battery.percent))
        // Amortized prune: samples are chronological, so drop from the
        // front only while the oldest is expired (no full-array filter
        // copy on every tick).
        let cutoff = Date().addingTimeInterval(-max(0, retentionHours) * 3600)
        var drop = 0
        while drop < historySamples.count, historySamples[drop].date < cutoff { drop += 1 }
        if historySamples.count - drop > 50_000 {
            drop = historySamples.count - 50_000
        }
        if drop > 0 { historySamples.removeFirst(drop) }
        if Date().timeIntervalSince(lastHistorySave) > 30 { savePersisted() }
    }
    func clearHistory() {
        historySamples = []
        cpuHistory = HistoryBuffer(); memoryHistory = HistoryBuffer()
        downHistory = HistoryBuffer(); upHistory = HistoryBuffer()
        tempHistory = HistoryBuffer(); fanHistory = HistoryBuffer(); gpuHistory = HistoryBuffer()
        savePersisted()
    }
    func clearAlertHistory() {
        alertHistory = []
        savePersisted()
    }
    func savePersisted() {
        lastHistorySave = Date()
        // Encode + write off the main actor: history can reach tens of
        // thousands of samples, and encoding that on the main thread
        // every 30 s was a visible CPU spike.
        let samples = historySamples
        let alerts = alertHistory
        let dir = supportDir
        Task.detached(priority: .utility) {
            let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
            if let data = try? enc.encode(samples) {
                try? data.write(to: dir.appendingPathComponent("history.json"),
                                options: .atomic)
            }
            if let data = try? enc.encode(alerts) {
                try? data.write(to: dir.appendingPathComponent("alerts.json"),
                                options: .atomic)
            }
        }
    }
    private func loadPersisted() {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: supportDir.appendingPathComponent("history.json")),
           let samples = try? dec.decode([MetricSample].self, from: data) {
            historySamples = HistoryLogic.prune(samples, now: Date(),
                                                retentionHours: retentionHours)
        }
        if let data = try? Data(contentsOf: supportDir.appendingPathComponent("alerts.json")),
           let alerts = try? dec.decode([FiredAlert].self, from: data) {
            alertHistory = alerts
        }
    }

    // MARK: Alerts

    private func evaluateAlerts() {
        let cfg = alertConfig
        let hottest = thermal.hottest
        var conditions: [AlertKind: (Bool, String, String)] = [:]
        conditions[.temperature] = (
            (hottest?.celsius ?? 0) >= cfg.temperatureCelsius,
            "Temperature high",
            "\(hottest?.label ?? "Sensor") is at \(Format.temperature(celsius: hottest?.celsius, fahrenheit: false)) (threshold \(Int(cfg.temperatureCelsius))°C). Fans should ramp up; check for blocked vents or heavy load.")
        conditions[.memoryPressure] = (
            cfg.memoryPressureCritical && (memory.pressureLevel ?? 0) >= 4,
            "Memory pressure critical",
            "macOS is under critical memory pressure. Closing heavy apps helps; cached files are not a problem.")
        let freePct = volumes.first?.freePercent
        conditions[.storage] = (
            (freePct ?? 100) < cfg.storageFreePercent,
            "Storage running low",
            "\(volumes.first?.name ?? "Startup disk") has \(Format.bytes(volumes.first?.free)) free (\(Format.percent(freePct))). Freeing space avoids update and swap problems.")
        conditions[.battery] = (
            battery.present && !battery.isCharging && (battery.percent ?? 100) <= cfg.batteryPercent,
            "Battery low",
            "Battery is at \(Format.percent(battery.percent)) and not charging. Plug in to avoid throttling and shutdown.")
        conditions[.smart] = (
            cfg.smartWarning && smart.isWarning,
            "Drive health warning",
            "\(smart.mediaName ?? "Internal drive") SMART status: \(smart.status ?? "unknown")\(smart.mediaErrors.map { ", media errors \($0)" } ?? ""). Back up important data and consider drive service.")
        let fired = alertEngine.evaluate(now: Date(), config: cfg,
                                         cpuPercent: cpu.totalPercent,
                                         conditions: conditions)
        guard !fired.isEmpty else { return }
        alertHistory = Array((fired + alertHistory).prefix(200))
        savePersisted()
        postNotifications(fired)
    }

    /// Notification permission is requested only when the first alert fires
    /// (or from Settings), never at launch.
    func requestNotificationPermission() {
        Task {
            _ = try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound])
        }
    }
    private func postNotifications(_ alerts: [FiredAlert]) {
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined:
                if (try? await center.requestAuthorization(options: [.alert, .sound])) == true {
                    Self.deliver(alerts)
                }
            case .authorized, .provisional:
                Self.deliver(alerts)
            default:
                break // Denied: alert stays in in-app history only. No nagging.
            }
        }
    }
    private nonisolated static func deliver(_ alerts: [FiredAlert]) {
        for alert in alerts {
            let content = UNMutableNotificationContent()
            content.title = "MacPulse: \(alert.title)"
            content.body = alert.detail
            content.sound = .default
            let request = UNNotificationRequest(identifier: alert.id, content: content,
                                                trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }

    // MARK: Derived

    /// Live "needs attention" list for the dashboard (separate from fired-alert history).
    var alerts: [(title: String, detail: String, health: Health, section: String)] {
        var out: [(String, String, Health, String)] = []
        let cpuH = AlertLogic.cpuHealth(percent: cpu.totalPercent)
        if cpuH != .normal, cpuH != .unavailable {
            out.append(("CPU load is \(cpuH.rawValue.lowercased())",
                        "Top process: \(topCPU.first?.name ?? "Unavailable"). Check Processes if this stays high.", cpuH, "processes"))
        }
        let memH = AlertLogic.memoryHealth(usedPercent: memory.usedPercent,
                                           pressureLevel: memory.pressureLevel)
        if memH == .high || memH == .elevated {
            out.append(("Memory pressure is \(memH.rawValue.lowercased())",
                        "macOS is compressing memory. Closing heavy apps helps; cached files are not a problem.", memH, "memory"))
        }
        if let hottest = thermal.hottest, hottest.celsius >= alertConfig.temperatureCelsius {
            out.append(("Temperature high",
                        "\(hottest.label) at \(Format.temperature(celsius: hottest.celsius, fahrenheit: false)). See the Fans tab for fan speeds.", .high, "fans"))
        }
        if smart.isWarning {
            out.append(("Drive health warning",
                        "\(smart.mediaName ?? "Internal drive") SMART: \(smart.status ?? "unknown"). Back up important data.", .high, "storage"))
        }
        if let vol = volumes.first {
            let h = AlertLogic.storageHealth(freePercent: vol.freePercent)
            if h == .high || h == .elevated {
                out.append(("Storage is running low",
                            "\(vol.name) has \(Format.bytes(vol.free)) free. Freeing space avoids update and swap problems.", h, "storage"))
            }
        }
        let batH = AlertLogic.batteryHealth(percent: battery.percent, isCharging: battery.isCharging)
        if batH == .high || batH == .elevated {
            out.append(("Battery is low", "Plug in soon to avoid throttling and shutdown.", batH, "battery"))
        }
        return out
    }
}
