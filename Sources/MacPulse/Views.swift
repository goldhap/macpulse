import SwiftUI
import MacPulseCore

// MARK: - Design system

/// Shared visual tokens: one accent per metric, used consistently in cards,
/// charts, sidebar and popover so the eye learns "blue = CPU" etc.
enum MP {
    static let cpu = Color.blue
    static let memory = Color.purple
    static let sensors = Color.red
    static let fan = Color.cyan
    static let battery = Color.green
    static let storage = Color.indigo
    static let network = Color.teal
    static let gpu = Color.pink
    static let processes = Color.orange
    static let corner: CGFloat = 16
}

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

/// Small coloured rounded-square icon, like System Settings / iStat.
struct IconChip: View {
    var icon: String
    var color: Color
    var size: CGFloat = 26
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [color.opacity(0.85), color],
                                       startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
            .shadow(color: color.opacity(0.35), radius: 3, y: 1)
    }
}

struct HealthPill: View {
    var health: Health
    var body: some View {
        Label(health.rawValue, systemImage: health.icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(health.color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(health.color.opacity(0.13), in: Capsule())
    }
}

/// Smooth area chart: Catmull-Rom curve, gradient fill, faint gridlines,
/// glowing last point. Pure Canvas — no per-frame cost beyond redraw.
struct Sparkline: View {
    var values: [Double]
    var color: Color = .accentColor
    var fixedMax: Double? = nil
    var body: some View {
        Canvas { ctx, size in
            // Gridlines at 25/50/75%
            for f in [0.25, 0.5, 0.75] {
                var g = Path()
                g.move(to: CGPoint(x: 0, y: size.height * f))
                g.addLine(to: CGPoint(x: size.width, y: size.height * f))
                ctx.stroke(g, with: .color(.primary.opacity(0.06)), lineWidth: 1)
            }
            guard values.count > 1 else { return }
            let maxV = fixedMax ?? max(values.max() ?? 1, 1)
            let stepX = size.width / CGFloat(values.count - 1)
            let pts: [CGPoint] = values.enumerated().map { i, v in
                CGPoint(x: CGFloat(i) * stepX,
                        y: size.height - CGFloat(min(max(v / maxV, 0), 1)) * (size.height - 6) - 3)
            }
            var line = Path()
            line.move(to: pts[0])
            for i in 1..<pts.count {
                let p0 = pts[max(i - 2, 0)], p1 = pts[i - 1], p2 = pts[i]
                let p3 = pts[min(i + 1, pts.count - 1)]
                let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
                let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
                line.addCurve(to: p2, control1: c1, control2: c2)
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            ctx.fill(fill, with: .linearGradient(
                Gradient(colors: [color.opacity(0.32), color.opacity(0.02)]),
                startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
            ctx.stroke(line, with: .color(color),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let last = pts.last {
                ctx.fill(Path(ellipseIn: CGRect(x: last.x - 5, y: last.y - 5, width: 10, height: 10)),
                         with: .color(color.opacity(0.25)))
                ctx.fill(Path(ellipseIn: CGRect(x: last.x - 2.5, y: last.y - 2.5, width: 5, height: 5)),
                         with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

struct Card<Content: View>: View {
    var title: String
    var icon: String
    var accent: Color = .accentColor
    var health: Health = .normal
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                IconChip(icon: icon, color: accent)
                Text(title).font(.subheadline.weight(.semibold))
                Spacer()
                HealthPill(health: health)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: MP.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MP.corner, style: .continuous)
            .strokeBorder(.primary.opacity(0.08)))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 2)
    }
}

struct BigValue: View {
    var value: String
    var caption: String
    var tint: Color = .primary
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 32, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(caption).font(.caption).foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }
}

struct BarRow: View {
    var label: String
    var percent: Double?
    var detail: String
    var color: Color = .accentColor
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label).font(.caption)
                Spacer()
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.08))
                    Capsule()
                        .fill(LinearGradient(colors: [color.opacity(0.75), color],
                                             startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(geo.size.width * CGFloat(min(max((percent ?? 0) / 100, 0), 1)),
                                          (percent ?? 0) > 0 ? 6 : 0))
                        .animation(.easeOut(duration: 0.45), value: percent)
                }
            }.frame(height: 7)
        }
    }
}

/// Label/value row with hairline separators handled by caller stacks.
struct DetailRow: View {
    var label: String
    var value: String
    var body: some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit().multilineTextAlignment(.trailing)
        }.font(.callout)
    }
}

// MARK: - Overview

struct OverviewView: View {
    var embedded = false   // snapshot rendering (ImageRenderer can't do ScrollView)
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
        Group {
            if embedded { content } else { ScrollView { content } }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Overview")
    }

    private var content: some View {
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
            .padding(20)
    }

    private var header: some View {
        let ok = monitor.alerts.isEmpty
        return HStack(alignment: .center, spacing: 16) {
            ZStack {
                Circle().fill((ok ? Color.green : Color.orange).opacity(0.16))
                    .frame(width: 54, height: 54)
                Image(systemName: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 26)).foregroundStyle(ok ? .green : .orange)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(ok ? "Your Mac looks normal" : "Something needs attention")
                    .font(.title2.weight(.bold))
                Text("\(monitor.system.model) · \(monitor.system.osVersion) · up \(Format.duration(seconds: monitor.system.uptime))")
                    .font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    chip("cpu", Format.percent(monitor.cpu.totalPercent), MP.cpu)
                    if let t = monitor.thermal.cpuTemp {
                        chip("thermometer", Format.temperature(celsius: t, fahrenheit: fahrenheit), MP.sensors)
                    }
                    if let rpm = monitor.thermal.fans.first?.rpm {
                        chip("fan", "\(Int(rpm)) RPM", MP.fan)
                    }
                    if monitor.battery.present {
                        chip(monitor.battery.isCharging ? "battery.100.bolt" : "battery.75",
                             Format.percent(monitor.battery.percent), MP.battery)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                if let updated = monitor.lastUpdated {
                    Label(monitor.paused ? "Paused" : "Live · \(updated.formatted(date: .omitted, time: .standard))",
                          systemImage: monitor.paused ? "pause.circle" : "dot.radiowaves.left.and.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(monitor.paused ? "Resume" : "Pause") { monitor.setPaused(!monitor.paused) }
                    .buttonStyle(.bordered)
            }
        }
        .padding(18)
        .background(LinearGradient(colors: [(ok ? Color.green : Color.orange).opacity(0.14),
                                            Color.clear],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: MP.corner + 4, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MP.corner + 4, style: .continuous)
            .strokeBorder(.primary.opacity(0.07)))
    }

    private func chip(_ icon: String, _ text: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.12), in: Capsule())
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
        Card(title: "CPU", icon: "cpu", accent: MP.cpu,
             health: AlertLogic.cpuHealth(percent: monitor.cpu.totalPercent)) {
            BigValue(value: Format.percent(monitor.cpu.totalPercent),
                     caption: "\(monitor.system.cores) cores · load \(monitor.cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " / "))")
            Sparkline(values: monitor.cpuHistory.values, color: MP.cpu, fixedMax: 100)
                .frame(height: 44)
            if let top = monitor.topCPU.first {
                Text("Top: \(top.name) \(Format.percent(top.cpuPercent))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private var memoryCard: some View {
        Card(title: "Memory", icon: "memorychip", accent: MP.memory,
             health: AlertLogic.memoryHealth(usedPercent: monitor.memory.usedPercent,
                                             pressureLevel: monitor.memory.pressureLevel)) {
            BigValue(value: Format.percent(monitor.memory.usedPercent),
                     caption: "\(Format.bytes(monitor.memory.used)) of \(Format.bytes(monitor.memory.total)) used")
            Sparkline(values: monitor.memoryHistory.values, color: MP.memory, fixedMax: 100)
                .frame(height: 44)
            Text("Pressure: \(["", "Normal", "Warning", "", "Critical"][min(monitor.memory.pressureLevel, 4)]) · Swap \(Format.bytes(monitor.memory.swapUsed))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var batteryCard: some View {
        Card(title: "Battery", icon: monitor.battery.isCharging ? "battery.100.bolt" : "battery.75", accent: MP.battery,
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
        Card(title: "Storage", icon: "internaldrive", accent: MP.storage,
             health: AlertLogic.storageHealth(freePercent: monitor.volumes.first?.freePercent)) {
            if let vol = monitor.volumes.first {
                BigValue(value: Format.bytes(vol.free), caption: "free on \(vol.name)")
                BarRow(label: "Used", percent: vol.usedPercent,
                       detail: "\(Format.bytes(vol.total.map { $0 - (vol.free ?? 0) })) / \(Format.bytes(vol.total))",
                       color: MP.storage)
            } else {
                Text("No volumes reported.").foregroundStyle(.secondary)
            }
        }
    }
    private var networkCard: some View {
        Card(title: "Network", icon: "network", accent: MP.network) {
            HStack(spacing: 18) {
                BigValue(value: Format.bytesPerSecond(monitor.network.downBytesPerSec), caption: "Download")
                BigValue(value: Format.bytesPerSecond(monitor.network.upBytesPerSec), caption: "Upload")
            }
            Sparkline(values: monitor.downHistory.values, color: MP.network).frame(height: 36)
            let addressed = monitor.network.interfaces.filter { $0.ip != nil }
            if addressed.isEmpty {
                Text("No addressed interfaces").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(addressed.prefix(3), id: \.name) { iface in
                HStack {
                    Text(iface.name).font(.caption.weight(.semibold).monospaced())
                    Spacer()
                    Text(iface.ip ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
    }
    private var sensorsCard: some View {
        Card(title: "Sensors & Fans", icon: "thermometer", accent: MP.sensors,
             health: !monitor.thermal.smcAvailable ? .unavailable
                : (monitor.thermal.hottest?.celsius ?? 0) >= monitor.alertConfig.temperatureCelsius
                    ? .high : .normal) {
            if monitor.thermal.smcAvailable {
                BigValue(value: Format.temperature(celsius: monitor.thermal.cpuTemp,
                                                   fahrenheit: fahrenheit),
                         caption: "CPU temperature")
                Sparkline(values: monitor.tempHistory.values, color: MP.sensors, fixedMax: 100).frame(height: 36)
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
        Card(title: "GPU", icon: "display", accent: MP.gpu,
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
        Card(title: "Top processes", icon: "list.bullet.rectangle", accent: MP.processes) {
            ForEach(Array(monitor.topCPU.prefix(4).enumerated()), id: \.element.id) { i, p in
                HStack(spacing: 8) {
                    Text("\(i + 1)").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                        .frame(width: 14)
                    Text(p.name).lineLimit(1)
                    Spacer()
                    Text(Format.percent(p.cpuPercent)).monospacedDigit()
                        .foregroundStyle(MP.processes).fontWeight(.semibold)
                    Text(Format.bytes(p.memoryBytes)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .trailing)
                }.font(.callout)
                if i < 3 { Divider().opacity(0.5) }
            }
        }
    }
}

// MARK: - Detail sections

struct CPUView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        Group { if embedded { content } else { ScrollView { content } } }
            .navigationTitle("CPU")
    }
    private var content: some View {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "CPU usage", icon: "cpu", accent: MP.cpu,
                     health: AlertLogic.cpuHealth(percent: monitor.cpu.totalPercent)) {
                    BigValue(value: Format.percent1(monitor.cpu.totalPercent),
                             caption: monitor.system.cpuName)
                    Sparkline(values: monitor.cpuHistory.values, color: MP.cpu, fixedMax: 100)
                        .frame(height: 80)
                }
                Card(title: "Per core", icon: "square.grid.4x3.fill", accent: MP.cpu) {
                    if monitor.cpu.perCorePercent.isEmpty {
                        Text("Collecting first sample…").foregroundStyle(.secondary)
                    }
                    ForEach(Array(monitor.cpu.perCorePercent.enumerated()), id: \.offset) { i, v in
                        BarRow(label: "Core \(i + 1)", percent: v, detail: Format.percent(v), color: MP.cpu)
                    }
                }
                Card(title: "Top CPU processes", icon: "flame", accent: MP.processes) {
                    ForEach(monitor.topCPU) { p in
                        HStack { Text(p.name); Spacer()
                            Text(Format.percent1(p.cpuPercent)).monospacedDigit() }
                    }
                }
            }.padding(18)
    }
}

struct MemoryView: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let m = monitor.memory
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "Memory", icon: "memorychip", accent: MP.memory,
                     health: AlertLogic.memoryHealth(usedPercent: m.usedPercent, pressureLevel: m.pressureLevel)) {
                    BigValue(value: "\(Format.bytes(m.used)) used",
                             caption: "of \(Format.bytes(m.total)) · \(Format.percent(m.usedPercent))")
                    Sparkline(values: monitor.memoryHistory.values, color: MP.memory, fixedMax: 100)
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
                Card(title: "Top memory processes", icon: "list.bullet", accent: MP.memory) {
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
                Card(title: "Drive activity", icon: "arrow.up.arrow.down", accent: MP.storage) {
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
        return Card(title: "SMART health", icon: "heart.text.square", accent: MP.battery,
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
                Card(title: "Throughput", icon: "network", accent: MP.network) {
                    HStack(spacing: 24) {
                        BigValue(value: Format.bytesPerSecond(monitor.network.downBytesPerSec), caption: "Download")
                        BigValue(value: Format.bytesPerSecond(monitor.network.upBytesPerSec), caption: "Upload")
                    }
                    Text("Download history").font(.caption).foregroundStyle(.secondary)
                    Sparkline(values: monitor.downHistory.values, color: MP.network).frame(height: 70)
                    Text("Upload history").font(.caption).foregroundStyle(.secondary)
                    Sparkline(values: monitor.upHistory.values, color: .orange).frame(height: 70)
                }
                Card(title: "Interfaces", icon: "cable.connector", accent: MP.network) {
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
                Card(title: "Battery", icon: "battery.75", accent: MP.battery,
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
                Card(title: "This Mac", icon: "desktopcomputer", accent: MP.cpu) {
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
                Card(title: "Hardware access notes", icon: "info.circle", accent: .gray) {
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
    @AppStorage("useFahrenheit") private var fahrenheit = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                IconChip(icon: "waveform.path.ecg", color: MP.cpu, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("MacPulse").font(.headline)
                    Text(monitor.system.model).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                HealthPill(health: monitor.alerts.isEmpty ? .normal : .elevated)
            }
            metric("cpu", "CPU", Format.percent(monitor.cpu.totalPercent), MP.cpu,
                   monitor.cpuHistory.values, 100)
            metric("memorychip", "Memory", Format.percent(monitor.memory.usedPercent), MP.memory,
                   monitor.memoryHistory.values, 100)
            VStack(spacing: 7) {
                if let t = monitor.thermal.cpuTemp {
                    popRow("thermometer", "CPU temp",
                           Format.temperature(celsius: t, fahrenheit: fahrenheit), MP.sensors)
                }
                ForEach(monitor.thermal.fans) { fan in
                    popRow("fan", "Fan \(fan.index + 1)",
                           fan.rpm.map { "\(Int($0)) RPM" } ?? "Unavailable", MP.fan)
                }
                if let util = monitor.gpus.compactMap(\.utilizationPercent).max() {
                    popRow("display", "GPU", Format.percent(util), MP.gpu)
                }
                popRow("network", "Network",
                       "↓ \(Format.bytesPerSecond(monitor.network.downBytesPerSec))  ↑ \(Format.bytesPerSecond(monitor.network.upBytesPerSec))",
                       MP.network)
                if monitor.battery.present {
                    popRow(monitor.battery.isCharging ? "battery.100.bolt" : "battery.75",
                           "Battery", Format.percent(monitor.battery.percent), MP.battery)
                }
                if let vol = monitor.volumes.first {
                    popRow("internaldrive", "Storage free", Format.bytes(vol.free), MP.storage)
                }
            }
            .padding(10)
            .background(.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            HStack(spacing: 8) {
                Button {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                } label: { Label("Dashboard", systemImage: "gauge.with.dots.needle.50percent") }
                .buttonStyle(.borderedProminent)
                Button(monitor.paused ? "Resume" : "Pause") { monitor.setPaused(!monitor.paused) }
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 320)
    }
    private func metric(_ icon: String, _ label: String, _ value: String,
                        _ color: Color, _ history: [Double], _ maxV: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(color).frame(width: 18)
                Text(label).font(.callout.weight(.medium))
                Spacer()
                Text(value).font(.callout.weight(.bold).monospacedDigit())
                    .foregroundStyle(color)
            }
            Sparkline(values: history, color: color, fixedMax: maxV).frame(height: 34)
        }
    }
    private func popRow(_ icon: String, _ label: String, _ value: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(color)
            Text(label)
            Spacer()
            Text(value).monospacedDigit().fontWeight(.medium)
        }.font(.callout)
    }
}
