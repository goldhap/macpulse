import Foundation
import SwiftUI
import MacPulseCore

@MainActor
final class Monitor: ObservableObject {
    @Published var cpu = CPUSnapshot()
    @Published var memory = MemorySnapshot()
    @Published var battery = BatterySnapshot()
    @Published var volumes: [VolumeInfo] = []
    @Published var network = NetworkSnapshot()
    @Published var processes: [ProcessInfoRow] = []
    @Published var system = SystemSnapshot()
    @Published var lastUpdated: Date? = nil
    @Published var paused = false

    @Published var cpuHistory = HistoryBuffer()
    @Published var memoryHistory = HistoryBuffer()
    @Published var downHistory = HistoryBuffer()
    @Published var upHistory = HistoryBuffer()

    private let cpuCollector = CPUCollector()
    private let networkCollector = NetworkCollector()
    private let processCollector = ProcessCollector()
    private var timer: Timer?
    private var tick = 0

    var refreshInterval: Double {
        let v = UserDefaults.standard.double(forKey: "refreshInterval")
        return v >= 0.5 ? v : 2.0
    }

    func start() {
        guard timer == nil else { return }
        system = sampleSystem()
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
        if value { timer?.invalidate(); timer = nil }
        else { sample(); schedule() }
    }

    private func sample() {
        tick += 1
        cpu = cpuCollector.sample()
        memory = sampleMemory()
        network = networkCollector.sample()
        if let v = cpu.totalPercent { cpuHistory.append(v) }
        if let v = memory.usedPercent { memoryHistory.append(v) }
        if let v = network.downBytesPerSec { downHistory.append(v) }
        if let v = network.upBytesPerSec { upHistory.append(v) }
        // Slower-changing data less often to keep idle cost tiny.
        if tick % 5 == 1 {
            battery = sampleBattery()
            volumes = sampleVolumes()
            system.uptime = ProcessInfo.processInfo.systemUptime
        }
        if tick % 2 == 1 {
            processes = processCollector.sample()
        }
        lastUpdated = Date()
    }

    var topCPU: [ProcessInfoRow] {
        processes.sorted { ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1) }.prefix(5).map { $0 }
    }
    var topMemory: [ProcessInfoRow] {
        processes.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(5).map { $0 }
    }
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
