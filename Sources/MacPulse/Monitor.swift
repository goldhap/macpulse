import Foundation
import SwiftUI
import UserNotifications
import MacPulseCore

@MainActor
final class Monitor: ObservableObject {
    let fanClient = FanControlClient()
    @Published var cpu = CPUSnapshot()
    @Published var memory = MemorySnapshot()
    @Published var battery = BatterySnapshot()
    @Published var volumes: [VolumeInfo] = []
    @Published var network = NetworkSnapshot()
    @Published var processes: [ProcessInfoRow] = []
    @Published var system = SystemSnapshot()
    @Published var thermal = ThermalSnapshot()
    @Published var gpus: [GPUReading] = []
    @Published var smart = SMARTSnapshot()
    @Published var diskReadBps: Double? = nil
    @Published var diskWriteBps: Double? = nil
    @Published var lastUpdated: Date? = nil
    @Published var paused = false
    @Published var alertHistory: [FiredAlert] = []
    @Published var historySamples: [MetricSample] = []

    @Published var cpuHistory = HistoryBuffer()
    @Published var memoryHistory = HistoryBuffer()
    @Published var downHistory = HistoryBuffer()
    @Published var upHistory = HistoryBuffer()
    @Published var tempHistory = HistoryBuffer()
    @Published var fanHistory = HistoryBuffer()
    @Published var gpuHistory = HistoryBuffer()

    private let cpuCollector = CPUCollector()
    private let networkCollector = NetworkCollector()
    private let processCollector = ProcessCollector()
    private let thermalCollector = ThermalCollector()
    private let diskCollector = DiskActivityCollector()
    private var alertEngine = AlertEngine()
    private var timer: Timer?
    private var tick = 0
    private var lastHistorySave = Date.distantPast
    private var lastSMARTSample = Date.distantPast

    var refreshInterval: Double {
        let v = UserDefaults.standard.double(forKey: "refreshInterval")
        return v >= 0.5 ? v : 2.0
    }
    var alertConfig: AlertConfig {
        get {
            guard let data = UserDefaults.standard.data(forKey: "alertConfig"),
                  let cfg = try? JSONDecoder().decode(AlertConfig.self, from: data)
            else { return AlertConfig() }
            return cfg
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) {
                UserDefaults.standard.set(data, forKey: "alertConfig")
            }
            objectWillChange.send()
        }
    }
    var retentionHours: Double {
        let v = UserDefaults.standard.double(forKey: "historyRetentionHours")
        return v > 0 ? v : 24
    }

    func start() {
        guard timer == nil else { return }
        system = sampleSystem()
        loadPersisted()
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
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func setPaused(_ value: Bool) {
        paused = value
        if value { timer?.invalidate(); timer = nil; savePersisted() }
        else { sample(); schedule() }
    }

    private func sample() {
        tick += 1
        cpu = cpuCollector.sample()
        memory = sampleMemory()
        network = networkCollector.sample()
        thermal = thermalCollector.sample()
        let disk = diskCollector.sample()
        diskReadBps = disk.readBps; diskWriteBps = disk.writeBps
        if let v = cpu.totalPercent { cpuHistory.append(v) }
        if let v = memory.usedPercent { memoryHistory.append(v) }
        if let v = network.downBytesPerSec { downHistory.append(v) }
        if let v = network.upBytesPerSec { upHistory.append(v) }
        if let v = thermal.cpuTemp { tempHistory.append(v) }
        if let v = thermal.fans.first?.rpm { fanHistory.append(v) }
        // Slower-changing data less often to keep idle cost tiny.
        if tick % 5 == 1 {
            battery = sampleBattery()
            volumes = sampleVolumes()
            gpus = sampleGPUs()
            if let v = gpus.compactMap(\.utilizationPercent).max() { gpuHistory.append(v) }
            processes = processCollector.sample()
            system.uptime = ProcessInfo.processInfo.systemUptime
        }
        if Date().timeIntervalSince(lastSMARTSample) > 300 {
            lastSMARTSample = Date()
            Task.detached(priority: .utility) { [weak self] in
                let result = sampleSMART()
                await MainActor.run { self?.smart = result }
            }
        }
        recordHistory()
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
        // One stored sample per tick is plenty; retention prunes the rest.
        historySamples.append(MetricSample(
            date: Date(), cpuPercent: cpu.totalPercent, memoryPercent: memory.usedPercent,
            cpuTempCelsius: thermal.cpuTemp, fanRPM: thermal.fans.first?.rpm,
            gpuPercent: gpus.compactMap(\.utilizationPercent).max(),
            netDownBps: network.downBytesPerSec, netUpBps: network.upBytesPerSec,
            batteryPercent: battery.percent))
        historySamples = HistoryLogic.prune(historySamples, now: Date(),
                                            retentionHours: retentionHours)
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
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        if let data = try? enc.encode(historySamples) {
            try? data.write(to: supportDir.appendingPathComponent("history.json"),
                            options: .atomic)
        }
        if let data = try? enc.encode(alertHistory) {
            try? data.write(to: supportDir.appendingPathComponent("alerts.json"),
                            options: .atomic)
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
            cfg.memoryPressureCritical && memory.pressureLevel >= 4,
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
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
    private func postNotifications(_ alerts: [FiredAlert]) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            if settings.authorizationStatus == .notDetermined {
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { Self.deliver(alerts) }
                }
            } else if settings.authorizationStatus == .authorized
                        || settings.authorizationStatus == .provisional {
                Self.deliver(alerts)
            }
            // Denied: alert stays in in-app history only. No nagging.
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

    var topCPU: [ProcessInfoRow] {
        processes.sorted { ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1) }.prefix(5).map { $0 }
    }
    var topMemory: [ProcessInfoRow] {
        processes.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(5).map { $0 }
    }
    /// Live "needs attention" list for the dashboard (separate from fired-alert history).
    var alerts: [(title: String, detail: String, health: Health)] {
        var out: [(String, String, Health)] = []
        let cpuH = AlertLogic.cpuHealth(percent: cpu.totalPercent)
        if cpuH != .normal, cpuH != .unavailable {
            out.append(("CPU load is \(cpuH.rawValue.lowercased())",
                        "Top process: \(topCPU.first?.name ?? "—"). Check Processes if this stays high.", cpuH))
        }
        let memH = AlertLogic.memoryHealth(usedPercent: memory.usedPercent,
                                           pressureLevel: memory.pressureLevel)
        if memH == .high || memH == .elevated {
            out.append(("Memory pressure is \(memH.rawValue.lowercased())",
                        "macOS is compressing memory. Closing heavy apps helps; cached files are not a problem.", memH))
        }
        if let hottest = thermal.hottest, hottest.celsius >= alertConfig.temperatureCelsius {
            out.append(("Temperature high",
                        "\(hottest.label) at \(Format.temperature(celsius: hottest.celsius, fahrenheit: false)). See Sensors & Fans for fan speeds.", .high))
        }
        if smart.isWarning {
            out.append(("Drive health warning",
                        "\(smart.mediaName ?? "Internal drive") SMART: \(smart.status ?? "unknown"). Back up important data.", .high))
        }
        if let vol = volumes.first {
            let h = AlertLogic.storageHealth(freePercent: vol.freePercent)
            if h == .high || h == .elevated {
                out.append(("Storage is running low",
                            "\(vol.name) has \(Format.bytes(vol.free)) free. Freeing space avoids update and swap problems.", h))
            }
        }
        let batH = AlertLogic.batteryHealth(percent: battery.percent, isCharging: battery.isCharging)
        if batH == .high || batH == .elevated {
            out.append(("Battery is low", "Plug in soon to avoid throttling and shutdown.", batH))
        }
        return out
    }
}
