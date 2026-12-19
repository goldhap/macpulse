import SwiftUI
import MacPulseCore

// MARK: - Design helpers

extension Health {
    var color: Color {
        switch self {
        case .normal: return .green
        case .elevated: return .orange
        case .high: return .red
        case .unavailable: return .secondary
        }
    }
    var icon: String {
        switch self {
        case .normal: return "checkmark.circle.fill"
        case .elevated: return "exclamationmark.triangle.fill"
        case .high: return "exclamationmark.octagon.fill"
        case .unavailable: return "questionmark.circle"
        }
    }
}

struct Sparkline: View {
    var values: [Double]
    var color: Color = .accentColor
    var fixedMax: Double? = nil
    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1 else { return }
            let maxV = fixedMax ?? max(values.max() ?? 1, 1)
            let stepX = size.width / CGFloat(values.count - 1)
            var line = Path()
            for (i, v) in values.enumerated() {
                let x = CGFloat(i) * stepX
                let y = size.height - CGFloat(min(v / maxV, 1)) * (size.height - 4) - 2
                if i == 0 { line.move(to: CGPoint(x: x, y: y)) }
                else { line.addLine(to: CGPoint(x: x, y: y)) }
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .color(color.opacity(0.15)))
            ctx.stroke(line, with: .color(color), lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }
}

struct Card<Content: View>: View {
    var title: String
    var icon: String
    var health: Health = .normal
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(.secondary)
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                Label(health.rawValue, systemImage: health.icon)
                    .font(.caption).foregroundStyle(health.color)
                    .labelStyle(.titleAndIcon)
            }
            content
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.quaternary))
    }
}

struct BigValue: View {
    var value: String
    var caption: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct BarRow: View {
    var label: String
    var percent: Double?
    var detail: String
    var color: Color = .accentColor
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule().fill(color)
                        .frame(width: geo.size.width * CGFloat(min(max((percent ?? 0) / 100, 0), 1)))
                }
            }.frame(height: 6)
        }
    }
}

// MARK: - Overview

struct OverviewView: View {
    @EnvironmentObject var monitor: Monitor
    @AppStorage("showCPUCard") var showCPU = true
    @AppStorage("showMemoryCard") var showMemory = true
    @AppStorage("showBatteryCard") var showBattery = true
    @AppStorage("showStorageCard") var showStorage = true
    @AppStorage("showNetworkCard") var showNetwork = true
    @AppStorage("showSensorsCard") var showSensors = true
    @AppStorage("showGPUCard") var showGPU = true
    @AppStorage("cardOrder") var cardOrder = "cpu,memory,sensors,battery,storage,network,gpu,processes"
    @AppStorage("useFahrenheit") var fahrenheit = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if !monitor.alerts.isEmpty { alertsCard }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
                    ForEach(OrderLogic.resolve(stored: cardOrder,
                        known: ["cpu", "memory", "sensors", "battery", "storage",
                                "network", "gpu", "processes"]), id: \.self) { card in
                        switch card {
                        case "cpu": if showCPU { cpuCard }
                        case "memory": if showMemory { memoryCard }
                        case "sensors": if showSensors { sensorsCard }
                        case "battery": if showBattery { batteryCard }
                        case "storage": if showStorage { storageCard }
                        case "network": if showNetwork { networkCard }
                        case "gpu": if showGPU { gpuCard }
                        default: topProcessesCard
                        }
                    }
                }
            }
            .padding(18)
        }
        .navigationTitle("Overview")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(monitor.alerts.isEmpty ? "Your Mac looks normal" : "Something needs attention")
                    .font(.title2.weight(.semibold))
                Text("\(monitor.system.model) · \(monitor.system.osVersion) · up \(Format.duration(seconds: monitor.system.uptime))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let updated = monitor.lastUpdated {
                Text(monitor.paused ? "Paused" : "Updated \(updated.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Button(monitor.paused ? "Resume" : "Pause") { monitor.setPaused(!monitor.paused) }
        }
    }

    private var alertsCard: some View {
        Card(title: "Needs attention", icon: "bell.badge", health: .elevated) {
            ForEach(Array(monitor.alerts.enumerated()), id: \.offset) { _, alert in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: alert.health.icon).foregroundStyle(alert.health.color)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(alert.title).font(.callout.weight(.medium))
                        Text(alert.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var cpuCard: some View {
        Card(title: "CPU", icon: "cpu",
             health: AlertLogic.cpuHealth(percent: monitor.cpu.totalPercent)) {
            BigValue(value: Format.percent(monitor.cpu.totalPercent),
                     caption: "\(monitor.system.cores) cores · load \(monitor.cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " / "))")
            Sparkline(values: monitor.cpuHistory.values, color: .blue, fixedMax: 100)
                .frame(height: 44)
            if let top = monitor.topCPU.first {
                Text("Top: \(top.name) \(Format.percent(top.cpuPercent))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var memoryCard: some View {
        Card(title: "Memory", icon: "memorychip",
             health: AlertLogic.memoryHealth(usedPercent: monitor.memory.usedPercent,
                                             pressureLevel: monitor.memory.pressureLevel)) {
            BigValue(value: Format.percent(monitor.memory.usedPercent),
                     caption: "\(Format.bytes(monitor.memory.used)) of \(Format.bytes(monitor.memory.total)) used")
            Sparkline(values: monitor.memoryHistory.values, color: .purple, fixedMax: 100)
                .frame(height: 44)
            Text("Pressure: \(["", "Normal", "Warning", "", "Critical"][min(monitor.memory.pressureLevel, 4)]) · Swap \(Format.bytes(monitor.memory.swapUsed))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var batteryCard: some View {
        Card(title: "Battery", icon: monitor.battery.isCharging ? "battery.100.bolt" : "battery.75",
             health: monitor.battery.present
                ? AlertLogic.batteryHealth(percent: monitor.battery.percent, isCharging: monitor.battery.isCharging)
                : .unavailable) {
            if monitor.battery.present {
                BigValue(value: Format.percent(monitor.battery.percent),
                         caption: monitor.battery.isCharging ? "Charging"
                            : (monitor.battery.onAC ? "On AC power" : "On battery"))
                if let mins = monitor.battery.minutesRemaining {
                    Text("~\(mins / 60)h \(mins % 60)m \(monitor.battery.isCharging ? "to full" : "remaining")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Cycles \(monitor.battery.cycleCount.map(String.init) ?? "—") · Health \(Format.percent(monitor.battery.healthPercent))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("No internal battery detected (desktop Mac or unavailable).")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
    private var storageCard: some View {
        Card(title: "Storage", icon: "internaldrive",
             health: AlertLogic.storageHealth(freePercent: monitor.volumes.first?.freePercent)) {
            if let vol = monitor.volumes.first {
                BigValue(value: Format.bytes(vol.free), caption: "free on \(vol.name)")
                BarRow(label: "Used", percent: vol.usedPercent,
                       detail: "\(Format.bytes(vol.total.map { $0 - (vol.free ?? 0) })) / \(Format.bytes(vol.total))")
            } else {
                Text("No volumes reported.").foregroundStyle(.secondary)
            }
        }
    }
    private var networkCard: some View {
        Card(title: "Network", icon: "network") {
            HStack(spacing: 18) {
                BigValue(value: Format.bytesPerSecond(monitor.network.downBytesPerSec), caption: "Download")
                BigValue(value: Format.bytesPerSecond(monitor.network.upBytesPerSec), caption: "Upload")
            }
            Sparkline(values: monitor.downHistory.values, color: .teal).frame(height: 36)
            Text(monitor.network.interfaces.map { "\($0.name)\($0.ip.map { " · \($0)" } ?? "")" }.joined(separator: "   "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var sensorsCard: some View {
        Card(title: "Sensors & Fans", icon: "thermometer",
             health: !monitor.thermal.smcAvailable ? .unavailable
                : (monitor.thermal.hottest?.celsius ?? 0) >= monitor.alertConfig.temperatureCelsius
                    ? .high : .normal) {
            if monitor.thermal.smcAvailable {
                BigValue(value: Format.temperature(celsius: monitor.thermal.cpuTemp,
                                                   fahrenheit: fahrenheit),
                         caption: "CPU temperature")
                Sparkline(values: monitor.tempHistory.values, color: .red).frame(height: 36)
                ForEach(monitor.thermal.fans) { fan in
                    Text("Fan \(fan.index + 1): \(fan.rpm.map { "\(Int($0)) RPM" } ?? "Unavailable") · \(fan.mode == 0 ? "Automatic" : fan.mode == 1 ? "Manual" : "Mode unknown")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if monitor.thermal.fans.isEmpty {
                    Text("No fans reported.").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("SMC unavailable on this Mac — temperatures and fans cannot be read.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
    private var gpuCard: some View {
        Card(title: "GPU", icon: "gpu",
             health: monitor.gpus.compactMap(\.utilizationPercent).isEmpty ? .unavailable : .normal) {
            if monitor.gpus.isEmpty {
                Text("No GPU statistics reported.").foregroundStyle(.secondary)
            }
            ForEach(monitor.gpus) { gpu in
                VStack(alignment: .leading, spacing: 2) {
                    Text(gpu.name).font(.callout.weight(.medium))
                    Text(gpu.utilizationPercent.map { "Utilization \(Format.percent($0))" }
                         ?? "Utilization unavailable from this driver")
                        .font(.caption).foregroundStyle(.secondary)
                    if let used = gpu.vramUsedBytes {
                        Text("Video memory \(Format.bytes(used))\(gpu.vramTotalBytes.map { " / \(Format.bytes($0))" } ?? "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
    private var topProcessesCard: some View {
        Card(title: "Top processes", icon: "list.bullet.rectangle") {
            ForEach(monitor.topCPU.prefix(4)) { p in
                HStack {
                    Text(p.name).lineLimit(1)
                    Spacer()
                    Text(Format.percent(p.cpuPercent)).monospacedDigit().foregroundStyle(.secondary)
                    Text(Format.bytes(p.memoryBytes)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .trailing)
                }.font(.callout)
            }
        }
    }
}

// MARK: - Detail sections

struct CPUView: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "CPU usage", icon: "cpu",
                     health: AlertLogic.cpuHealth(percent: monitor.cpu.totalPercent)) {
                    BigValue(value: Format.percent1(monitor.cpu.totalPercent),
                             caption: monitor.system.cpuName)
                    Sparkline(values: monitor.cpuHistory.values, color: .blue, fixedMax: 100)
                        .frame(height: 80)
                }
                Card(title: "Per core", icon: "square.grid.4x3.fill") {
                    if monitor.cpu.perCorePercent.isEmpty {
                        Text("Collecting first sample…").foregroundStyle(.secondary)
                    }
                    ForEach(Array(monitor.cpu.perCorePercent.enumerated()), id: \.offset) { i, v in
                        BarRow(label: "Core \(i + 1)", percent: v, detail: Format.percent(v), color: .blue)
                    }
                }
                Card(title: "Top CPU processes", icon: "flame") {
                    ForEach(monitor.topCPU) { p in
                        HStack { Text(p.name); Spacer()
                            Text(Format.percent1(p.cpuPercent)).monospacedDigit() }
                    }
                }
            }.padding(18)
        }.navigationTitle("CPU")
    }
}

struct MemoryView: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let m = monitor.memory
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "Memory", icon: "memorychip",
                     health: AlertLogic.memoryHealth(usedPercent: m.usedPercent, pressureLevel: m.pressureLevel)) {
                    BigValue(value: "\(Format.bytes(m.used)) used",
                             caption: "of \(Format.bytes(m.total)) · \(Format.percent(m.usedPercent))")
                    Sparkline(values: monitor.memoryHistory.values, color: .purple, fixedMax: 100)
                        .frame(height: 80)
                    BarRow(label: "App memory", percent: pct(m.app, m.total), detail: Format.bytes(m.app), color: .purple)
                    BarRow(label: "Wired", percent: pct(m.wired, m.total), detail: Format.bytes(m.wired), color: .indigo)
                    BarRow(label: "Compressed", percent: pct(m.compressed, m.total), detail: Format.bytes(m.compressed), color: .pink)
                    BarRow(label: "Cached files", percent: pct(m.cached, m.total), detail: Format.bytes(m.cached), color: .gray)
                    Text("Cached files use otherwise-idle RAM to speed things up — macOS frees them instantly when apps need memory. High cache is not a problem.")
                        .font(.caption).foregroundStyle(.secondary)
                    Text("Swap: \(Format.bytes(m.swapUsed)) used of \(Format.bytes(m.swapTotal)) · Pressure level \(m.pressureLevel) (1 normal, 2 warning, 4 critical)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Card(title: "Top memory processes", icon: "list.bullet") {
                    ForEach(monitor.topMemory) { p in
                        HStack { Text(p.name); Spacer()
                            Text(Format.bytes(p.memoryBytes)).monospacedDigit() }
                    }
                }
            }.padding(18)
        }.navigationTitle("Memory")
    }
    private func pct(_ v: UInt64?, _ total: UInt64) -> Double? {
        guard let v, total > 0 else { return nil }
        return Double(v) / Double(total) * 100
    }
}

struct StorageView: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(monitor.volumes) { vol in
                    Card(title: vol.name, icon: vol.isInternal ? "internaldrive" : "externaldrive",
                         health: AlertLogic.storageHealth(freePercent: vol.freePercent)) {
                        BigValue(value: "\(Format.bytes(vol.free)) free",
                                 caption: "\(vol.path) · \(vol.isInternal ? "Internal" : "External")")
                        BarRow(label: "Used", percent: vol.usedPercent,
                               detail: "\(Format.percent(vol.usedPercent)) of \(Format.bytes(vol.total))")
                    }
                }
                Card(title: "Drive activity", icon: "arrow.up.arrow.down") {
                    HStack(spacing: 24) {
                        BigValue(value: Format.bytesPerSecond(monitor.diskReadBps), caption: "Read")
                        BigValue(value: Format.bytesPerSecond(monitor.diskWriteBps), caption: "Write")
                    }
                    Text("All block storage devices combined (IOBlockStorageDriver counters).")
                        .font(.caption).foregroundStyle(.secondary)
                }
                smartCard
            }.padding(18)
        }.navigationTitle("Storage")
    }
    private var smartCard: some View {
        let smart = monitor.smart
        return Card(title: "SMART health", icon: "heart.text.square",
                    health: smart.status == nil ? .unavailable
                        : smart.isWarning ? .high : .normal) {
            if let status = smart.status {
                BigValue(value: status,
                         caption: "\(smart.mediaName ?? "Internal drive") (\(smart.device))")
                if let t = smart.temperatureCelsius {
                    row("Drive temperature", Format.temperature(celsius: t, fahrenheit: false))
                }
                if let used = smart.percentageUsed {
                    row("Wear (percentage used)", Format.percent(used))
                }
                if let spare = smart.availableSparePercent {
                    row("Available spare", Format.percent(spare))
                }
                if let hours = smart.powerOnHours { row("Power-on hours", String(hours)) }
                if let errors = smart.mediaErrors { row("Media errors", String(errors)) }
                if let at = smart.sampledAt {
                    Text("Checked \(at.formatted(date: .omitted, time: .shortened)) via diskutil. Not every drive exposes SMART data; external drives often do not.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("SMART status unavailable for \(smart.device). The drive may not expose it, or diskutil could not read it.")
                    .foregroundStyle(.secondary)
            }
        }
    }
    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit() }
            .font(.callout)
    }
}

struct NetworkView: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "Throughput", icon: "network") {
                    HStack(spacing: 24) {
                        BigValue(value: Format.bytesPerSecond(monitor.network.downBytesPerSec), caption: "Download")
                        BigValue(value: Format.bytesPerSecond(monitor.network.upBytesPerSec), caption: "Upload")
                    }
                    Text("Download history").font(.caption).foregroundStyle(.secondary)
                    Sparkline(values: monitor.downHistory.values, color: .teal).frame(height: 70)
                    Text("Upload history").font(.caption).foregroundStyle(.secondary)
                    Sparkline(values: monitor.upHistory.values, color: .orange).frame(height: 70)
                }
                Card(title: "Interfaces", icon: "cable.connector") {
                    if monitor.network.interfaces.isEmpty {
                        Text("No active interfaces reported.").foregroundStyle(.secondary)
                    }
                    ForEach(monitor.network.interfaces, id: \.name) { iface in
                        HStack { Text(iface.name).monospaced(); Spacer()
                            Text(iface.ip ?? "no IPv4").foregroundStyle(.secondary).monospaced() }
                    }
                    Text("Local addresses only. MacPulse never contacts an external service to find your public IP.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(18)
        }.navigationTitle("Network")
    }
}

struct BatteryView: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let b = monitor.battery
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "Battery", icon: "battery.75",
                     health: b.present ? AlertLogic.batteryHealth(percent: b.percent, isCharging: b.isCharging) : .unavailable) {
                    if b.present {
                        BigValue(value: Format.percent(b.percent),
                                 caption: b.isCharging ? "Charging" : (b.onAC ? "On AC power" : "On battery"))
                        BarRow(label: "Charge", percent: b.percent, detail: Format.percent(b.percent), color: .green)
                        detailRow("Cycle count", b.cycleCount.map(String.init) ?? "Unavailable")
                        detailRow("Health (max vs design capacity)", Format.percent(b.healthPercent))
                        detailRow("Max capacity", b.maxCapacitymAh.map { "\($0) mAh" } ?? "Unavailable")
                        detailRow("Design capacity", b.designCapacitymAh.map { "\($0) mAh" } ?? "Unavailable")
                        if let mins = b.minutesRemaining {
                            detailRow(b.isCharging ? "Time to full" : "Time remaining", "~\(mins / 60)h \(mins % 60)m")
                        }
                    } else {
                        Text("No internal battery detected. On a desktop Mac these metrics do not apply.")
                            .foregroundStyle(.secondary)
                    }
                }
            }.padding(18)
        }.navigationTitle("Battery")
    }
    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit() }
            .font(.callout)
    }
}

struct ProcessesView: View {
    @EnvironmentObject var monitor: Monitor
    @State private var search = ""
    @State private var sortByCPU = true
    @State private var pendingQuit: ProcessInfoRow?
    var rows: [ProcessInfoRow] {
        let filtered = search.isEmpty ? monitor.processes
            : monitor.processes.filter { $0.name.localizedCaseInsensitiveContains(search) }
        return filtered.sorted {
            sortByCPU ? ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1)
                      : $0.memoryBytes > $1.memoryBytes
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Sort", selection: $sortByCPU) {
                    Text("CPU").tag(true); Text("Memory").tag(false)
                }.pickerStyle(.segmented).frame(width: 180)
                Spacer()
                Text("\(rows.count) processes").font(.caption).foregroundStyle(.secondary)
            }.padding(12)
            Table(rows) {
                TableColumn("Name") { Text($0.name).lineLimit(1) }
                TableColumn("PID") { Text(String($0.pid)).monospacedDigit() }.width(60)
                TableColumn("CPU") { Text(Format.percent1($0.cpuPercent)).monospacedDigit() }.width(70)
                TableColumn("Memory") { Text(Format.bytes($0.memoryBytes)).monospacedDigit() }.width(90)
                TableColumn("Threads") { Text(String($0.threads)).monospacedDigit() }.width(70)
                TableColumn("") { row in
                    Button(role: .destructive) { pendingQuit = row } label: {
                        Image(systemName: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                    .disabled(row.pid <= 1 || row.pid == ProcessInfo.processInfo.processIdentifier)
                    .help("Quit process")
                }.width(36)
            }
        }
        .searchable(text: $search, prompt: "Search processes")
        .navigationTitle("Processes")
        .confirmationDialog("Quit \(pendingQuit?.name ?? "")?",
                            isPresented: Binding(get: { pendingQuit != nil },
                                                 set: { if !$0 { pendingQuit = nil } })) {
            Button("Quit Process", role: .destructive) {
                if let p = pendingQuit { kill(p.pid, SIGTERM) }
                pendingQuit = nil
            }
            Button("Cancel", role: .cancel) { pendingQuit = nil }
        } message: {
            Text("Sends a normal quit signal (SIGTERM). Unsaved work in that app may be lost.")
        }
    }
}

struct SystemView: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let s = monitor.system
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "This Mac", icon: "desktopcomputer") {
                    row("Model", s.model)
                    row("Processor", s.cpuName)
                    row("Cores", String(s.cores))
                    row("Memory", Format.bytes(s.memoryTotal))
                    row("macOS", s.osVersion)
                    row("Uptime", Format.duration(seconds: s.uptime))
                    row("Hostname", s.hostname)
                    Button("Copy system summary") {
                        let text = "\(s.model) · \(s.cpuName) · \(s.cores) cores · \(Format.bytes(s.memoryTotal)) RAM · \(s.osVersion)"
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                    }
                }
                Card(title: "Hardware access notes", icon: "info.circle") {
                    Text("Temperatures/fans: SMC (undocumented). GPU: IOAccelerator statistics (undocumented). SMART: diskutil. Manual fan control is disabled until a privileged helper is installed and verified — see Sensors & Fans.")
                }.font(.callout)
            }.padding(18)
        }.navigationTitle("System")
    }
    private func row(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value) }.font(.callout)
    }
}

// MARK: - Menu bar popover

struct MenuPopoverView: View {
    @EnvironmentObject var monitor: Monitor
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("MacPulse").font(.headline)
                Spacer()
                Text(monitor.alerts.isEmpty ? "Normal" : "\(monitor.alerts.count) alert(s)")
                    .font(.caption)
                    .foregroundStyle(monitor.alerts.isEmpty ? Color.green : Color.orange)
            }
            popRow("cpu", "CPU", Format.percent(monitor.cpu.totalPercent))
            Sparkline(values: monitor.cpuHistory.values, color: .blue, fixedMax: 100).frame(height: 30)
            popRow("memorychip", "Memory", Format.percent(monitor.memory.usedPercent))
            Sparkline(values: monitor.memoryHistory.values, color: .purple, fixedMax: 100).frame(height: 30)
            if let t = monitor.thermal.cpuTemp {
                popRow("thermometer", "CPU temp",
                       Format.temperature(celsius: t, fahrenheit: false))
            }
            ForEach(monitor.thermal.fans) { fan in
                popRow("fan", "Fan \(fan.index + 1)",
                       fan.rpm.map { "\(Int($0)) RPM" } ?? "Unavailable")
            }
            if let util = monitor.gpus.compactMap(\.utilizationPercent).max() {
                popRow("gpu", "GPU", Format.percent(util))
            }
            popRow("network", "Network",
                   "↓ \(Format.bytesPerSecond(monitor.network.downBytesPerSec))  ↑ \(Format.bytesPerSecond(monitor.network.upBytesPerSec))")
            if monitor.battery.present {
                popRow(monitor.battery.isCharging ? "battery.100.bolt" : "battery.75",
                       "Battery", Format.percent(monitor.battery.percent))
            }
            if let vol = monitor.volumes.first {
                popRow("internaldrive", "Storage free", Format.bytes(vol.free))
            }
            Divider()
            HStack {
                Button("Open Dashboard") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button(monitor.paused ? "Resume" : "Pause") { monitor.setPaused(!monitor.paused) }
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 300)
    }
    private func popRow(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
            Text(label)
            Spacer()
            Text(value).monospacedDigit().foregroundStyle(.secondary)
        }.font(.callout)
    }
}
