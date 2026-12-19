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

private struct CompactDashboardKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var mpCompact: Bool {
        get { self[CompactDashboardKey.self] }
        set { self[CompactDashboardKey.self] = newValue }
    }
}

/// Wrapping layout for header chips: full labels wrap instead of truncating.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 0
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, width > 0, x + size.width > width {
                y += rowHeight + spacing; x = 0; rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width > 0 ? width : maxX, height: y + rowHeight)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += rowHeight + spacing; x = bounds.minX; rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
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
            .shadow(color: color.opacity(0.18), radius: 2, y: 1)
    }
}

struct HealthPill: View {
    var health: Health
    var label: String? = nil
    var detail: String? = nil
    @Environment(\.colorSchemeContrast) private var contrast
    var explanation: String {
        if let detail { return detail }
        switch health {
        case .normal: return "Normal means the latest available reading is within MacPulse's thresholds. Missing, stale or paused data is never shown as Normal."
        case .elevated: return "Elevated means this reading is above MacPulse's normal threshold and may need attention."
        case .high: return "High means this reading is well above MacPulse's threshold and should be checked."
        case .unavailable: return "Unavailable means MacPulse could not read this value. It is not treated as zero or Normal."
        }
    }
    var body: some View {
        Label(label ?? health.rawValue, systemImage: health.icon)
            .font(.caption2.weight(.semibold))
            .lineLimit(1).fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(contrast == .increased ? Color.primary : health.color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(health.color.opacity(contrast == .increased ? 0.22 : 0.13), in: Capsule())
            .overlay(Capsule().strokeBorder(health.color.opacity(contrast == .increased ? 0.8 : 0)))
            .help(explanation)
            .accessibilityLabel(label ?? health.rawValue)
            .accessibilityHint(explanation)
    }
}

/// Smooth area chart with explicit gaps. Missing/paused samples break
/// the line instead of being joined as if data were continuous.
struct Sparkline: View {
    var points: [HistoryPoint]
    var color: Color = .accentColor
    var fixedMax: Double? = nil
    var expectedInterval: TimeInterval? = nil

    init(points: [HistoryPoint], color: Color = .accentColor,
         fixedMax: Double? = nil, expectedInterval: TimeInterval? = nil) {
        self.points = points; self.color = color; self.fixedMax = fixedMax
        self.expectedInterval = expectedInterval
    }
    init(values: [Double], color: Color = .accentColor, fixedMax: Double? = nil) {
        let now = Date()
        self.points = values.enumerated().map {
            HistoryPoint(date: now.addingTimeInterval(Double($0.offset - values.count + 1)), value: $0.element)
        }
        self.color = color; self.fixedMax = fixedMax
    }

    var body: some View {
        Canvas { ctx, size in
            for f in [0.25, 0.5, 0.75] {
                var g = Path()
                g.move(to: CGPoint(x: 0, y: size.height * f))
                g.addLine(to: CGPoint(x: size.width, y: size.height * f))
                ctx.stroke(g, with: .color(.primary.opacity(0.06)), lineWidth: 1)
            }
            let present = points.compactMap(\.value)
            guard present.count > 1, let firstDate = points.first?.date,
                  let lastDate = points.last?.date else { return }
            let maxV = fixedMax ?? max(present.max() ?? 1, 1)
            let span = max(lastDate.timeIntervalSince(firstDate), 1)
            func point(_ p: HistoryPoint) -> CGPoint? {
                guard let v = p.value else { return nil }
                let x = size.width * CGFloat(p.date.timeIntervalSince(firstDate) / span)
                let y = size.height - CGFloat(min(max(v / maxV, 0), 1)) * (size.height - 6) - 3
                return CGPoint(x: x, y: y)
            }
            var segments: [[CGPoint]] = []
            var current: [CGPoint] = []
            var previousDate: Date?
            for p in points {
                let gapByTime: Bool = {
                    guard let expectedInterval, let previousDate else { return false }
                    return p.date.timeIntervalSince(previousDate) > max(expectedInterval * 3, expectedInterval + 5)
                }()
                if p.value == nil || gapByTime {
                    if current.count > 1 { segments.append(current) }
                    current = []
                    if p.value == nil { previousDate = p.date; continue }
                }
                if let pt = point(p) { current.append(pt) }
                previousDate = p.date
            }
            if current.count > 1 { segments.append(current) }
            for pts in segments {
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
                fill.addLine(to: CGPoint(x: pts.last!.x, y: size.height))
                fill.addLine(to: CGPoint(x: pts.first!.x, y: size.height))
                fill.closeSubpath()
                ctx.fill(fill, with: .linearGradient(
                    Gradient(colors: [color.opacity(0.26), color.opacity(0.02)]),
                    startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)))
                ctx.stroke(line, with: .color(color),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let lastPoint = points.last, let last = point(lastPoint) {
                ctx.fill(Path(ellipseIn: CGRect(x: last.x - 4, y: last.y - 4, width: 8, height: 8)),
                         with: .color(color.opacity(0.18)))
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
    var health: Health? = nil
    @ViewBuilder var content: Content
    @Environment(\.mpCompact) private var compact
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(spacing: 8) {
                IconChip(icon: icon, color: accent, size: compact ? 22 : 26)
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).layoutPriority(1)
                Spacer()
                if let health { HealthPill(health: health) }
            }
            content
        }
        .padding(compact ? 11 : 16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: MP.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MP.corner, style: .continuous)
            .strokeBorder(.primary.opacity(contrast == .increased ? 0.35 : 0.08)))
        .shadow(color: .black.opacity(0.04), radius: 4, y: 1)
    }
}

struct BigValue: View {
    var value: String
    var caption: String
    var tint: Color = .primary
    @Environment(\.mpCompact) private var compact
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: compact ? 24 : 32, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .contentTransition(reduceMotion ? .identity : .numericText())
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: percent)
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
    var densityOverride: String? = nil
    var onOpenSection: (String) -> Void = { _ in }
    @State private var showStatusHelp = false
    @EnvironmentObject var monitor: Monitor
    @AppStorage("showCPUCard") var showCPU = true
    @AppStorage("showMemoryCard") var showMemory = true
    @AppStorage("showBatteryCard") var showBattery = true
    @AppStorage("showStorageCard") var showStorage = true
    @AppStorage("showNetworkCard") var showNetwork = true
    @AppStorage("showSensorsCard") var showSensors = true
    @AppStorage("showFansCard") var showFans = true
    @AppStorage("showGPUCard") var showGPU = true
    @AppStorage("cardOrder") var cardOrder = "cpu,memory,sensors,fans,battery,storage,network,gpu,processes"
    @AppStorage("useFahrenheit") var fahrenheit = false
    @AppStorage("dashboardDensity") var dashboardDensity = "comfortable"
    private var compact: Bool { (densityOverride ?? dashboardDensity) == "compact" }

    var body: some View {
        Group {
            if embedded { content } else { ScrollView { content } }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Overview")
    }

    private var content: some View {
            VStack(alignment: .leading, spacing: compact ? 10 : 14) {
                header
                if !monitor.alerts.isEmpty { alertsCard }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 240 : 250), spacing: compact ? 10 : 14)], spacing: compact ? 10 : 14) {
                    ForEach(OrderLogic.resolve(stored: cardOrder,
                        known: ["cpu", "memory", "sensors", "fans", "battery", "storage",
                                "network", "gpu", "processes"]), id: \.self) { card in
                        switch card {
                        case "cpu": if showCPU { cpuCard }
                        case "memory": if showMemory { memoryCard }
                        case "sensors": if showSensors { sensorsCard }
                        case "fans": if showFans { fansCard }
                        case "battery": if showBattery { batteryCard }
                        case "storage": if showStorage { storageCard }
                        case "network": if showNetwork { networkCard }
                        case "gpu": if showGPU { gpuCard }
                        default: topProcessesCard
                        }
                    }
                }
            }
            .padding(compact ? 14 : 20)
            .environment(\.mpCompact, compact)
    }

    private var header: some View {
        // Missing/stale/paused data is never presented as "normal".
        let status = monitor.overallStatus
        let ok = status == .normal
        let statusColor: Color = ok ? .green
            : status == .needsAttention ? .orange : .secondary
        let statusIcon = ok ? "checkmark.seal.fill"
            : status == .needsAttention ? "exclamationmark.triangle.fill"
            : status == .paused ? "pause.circle.fill" : "questionmark.circle.fill"
        let statusTitle: String = {
            switch status {
            case .normal: return "Your Mac looks normal"
            case .needsAttention: return "Something needs attention"
            case .notEnoughData: return "Insufficient data"
            case .paused: return "Monitoring paused"
            case .stale: return "Data may be stale"
            }
        }()
        return HStack(alignment: .center, spacing: compact ? 12 : 16) {
            ZStack {
                Circle().fill(statusColor.opacity(0.16))
                    .frame(width: compact ? 42 : 54, height: compact ? 42 : 54)
                Image(systemName: statusIcon)
                    .font(.system(size: compact ? 21 : 26)).foregroundStyle(statusColor)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(statusTitle)
                        .font(compact ? .title3.weight(.bold) : .title2.weight(.bold))
                    Button { showStatusHelp.toggle() } label: {
                        Label("Info", systemImage: "info.circle")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered).controlSize(.small)
                    .help("What Normal and the other statuses mean")
                    .accessibilityLabel("Status meaning")
                    .popover(isPresented: $showStatusHelp, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Status meaning").font(.headline)
                            Text("Normal: the latest available essential readings are within MacPulse's thresholds and no warning is active.")
                            Text("Needs attention: a reading crossed its warning threshold. Use Open in the warning card to go to that section.")
                            Text("Insufficient data, Paused or Stale: MacPulse does not have a fresh complete reading, so it does not claim Normal.")
                            Text("Unavailable on a card means that value could not be read; it is never treated as zero.")
                        }
                        .font(.callout)
                        .padding(16)
                        .frame(width: 340)
                    }
                }
                Text("\(monitor.system.model) · \(monitor.system.osVersion) · up \(Format.duration(seconds: monitor.system.uptime))")
                    .font(.caption).foregroundStyle(.secondary)
                FlowLayout(spacing: 6) {
                    chip("cpu", monitor.cpu.totalPercent.map { Format.percent($0) } ?? "CPU unavailable", MP.cpu)
                    if let t = monitor.thermal.cpuTemp {
                        chip("thermometer", Format.temperature(celsius: t, fahrenheit: fahrenheit), MP.sensors)
                    }
                    if let rpm = monitor.thermal.fans.first?.rpm {
                        chip("fan", "\(Int(rpm)) RPM", MP.fan)
                    }
                    if monitor.battery.present {
                        chip(monitor.battery.isCharging ? "battery.100.bolt" : "battery.75",
                             monitor.battery.percent.map { Format.percent($0) } ?? "Unavailable", MP.battery)
                    }
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                PillPicker(selection: Binding(
                    get: { compact ? "compact" : "comfortable" },
                    set: { dashboardDensity = $0 }), options: [
                    ("comfortable", "Comfortable"), ("compact", "Compact"),
                ], accent: MP.cpu)
                .help("Compact fits CPU, memory, temperature, fans, battery, storage and network on one screen where space allows")
                .accessibilityLabel("Dashboard density")
                if let updated = monitor.lastUpdated {
                    Label(monitor.paused ? "Paused" : "Live · \(updated.formatted(date: .omitted, time: .standard))",
                          systemImage: monitor.paused ? "pause.circle" : "dot.radiowaves.left.and.right")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(monitor.paused ? "Resume" : "Pause") { monitor.setPaused(!monitor.paused) }
                        .help(monitor.paused ? "Resume monitoring" : "Pause monitoring")
                        .accessibilityLabel(monitor.paused ? "Resume monitoring" : "Pause monitoring")
                    .buttonStyle(.bordered)
            }
        }
        .padding(compact ? 13 : 18)
        .background(LinearGradient(colors: [statusColor.opacity(0.14),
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
                    Spacer()
                    Button("Open") { onOpenSection(alert.section) }
                        .buttonStyle(.bordered)
                        .help("Open the related section")
                        .accessibilityLabel("Open related section for \(alert.title)")
                }
            }
        }
    }

    private var cpuCard: some View {
        Card(title: "CPU", icon: "cpu", accent: MP.cpu,
             health: AlertLogic.cpuHealth(percent: monitor.cpu.totalPercent)) {
            BigValue(value: monitor.cpu.totalPercent.map { Format.percent($0) } ?? "Unavailable",
                     caption: monitor.cpu.totalPercent == nil ? "CPU usage could not be read" : "\(monitor.system.cores) cores · load \(monitor.cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " / "))")
            Sparkline(points: monitor.cpuHistory.points, color: MP.cpu, fixedMax: 100,
                      expectedInterval: monitor.refreshInterval)
                .frame(height: compact ? 28 : 44)
            Text(monitor.cpuHistory.periodLabel).font(.caption2).foregroundStyle(.secondary)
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
            BigValue(value: monitor.memory.usedPercent.map { Format.percent($0) } ?? "Unavailable",
                     caption: monitor.memory.usedPercent == nil ? "Memory usage could not be read" : "\(Format.bytes(monitor.memory.used)) of \(Format.bytes(monitor.memory.total)) used")
            Sparkline(points: monitor.memoryHistory.points, color: MP.memory, fixedMax: 100,
                      expectedInterval: monitor.refreshInterval)
                .frame(height: compact ? 28 : 44)
            Text(monitor.memoryHistory.periodLabel).font(.caption2).foregroundStyle(.secondary)
            Text("Pressure: \(monitor.memory.pressureLevel.map { ["", "Normal", "Warning", "", "Critical"][min(max($0, 0), 4)] } ?? "Unavailable") · Swap \(Format.bytes(monitor.memory.swapUsed))")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private var batteryCard: some View {
        Card(title: "Battery", icon: monitor.battery.isCharging ? "battery.100.bolt" : "battery.75", accent: MP.battery,
             health: monitor.battery.present
                ? AlertLogic.batteryHealth(percent: monitor.battery.percent, isCharging: monitor.battery.isCharging)
                : .unavailable) {
            if monitor.battery.present {
                BigValue(value: monitor.battery.percent.map { Format.percent($0) } ?? "Unavailable",
                         caption: monitor.battery.isCharging ? "Charging"
                            : (monitor.battery.onAC ? "On AC power" : "On battery"))
                if let mins = monitor.battery.minutesRemaining {
                    Text("~\(mins / 60)h \(mins % 60)m \(monitor.battery.isCharging ? "to full" : "remaining")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !compact {
                    Text("Cycles \(monitor.battery.cycleCount.map(String.init) ?? "Unavailable") · Health \(monitor.battery.healthPercent.map { Format.percent($0) } ?? "Unavailable")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Unavailable — no internal battery detected (desktop Mac or battery could not be read).")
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
                Text("Unavailable — no volumes reported.").foregroundStyle(.secondary)
            }
        }
    }
    private var networkCard: some View {
        Card(title: "Network", icon: "network", accent: MP.network,
             health: monitor.network.downBytesPerSec == nil && monitor.network.upBytesPerSec == nil ? .unavailable : .normal) {
            HStack(spacing: compact ? 12 : 18) {
                BigValue(value: monitor.network.downBytesPerSec.map { Format.bytesPerSecond($0) } ?? "Unavailable", caption: "Download")
                BigValue(value: monitor.network.upBytesPerSec.map { Format.bytesPerSecond($0) } ?? "Unavailable", caption: "Upload")
            }
            Sparkline(points: monitor.downHistory.points, color: MP.network,
                      expectedInterval: monitor.refreshInterval).frame(height: compact ? 26 : 36)
            Text("\(monitor.downHistory.periodLabel) · download").font(.caption2).foregroundStyle(.secondary)
            if !compact {
                Text("Physical interfaces (en*) total — VPN tunnel traffic excluded so it is not counted twice.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            let addressed = monitor.network.interfaces.filter { $0.ip != nil }
            if addressed.isEmpty {
                Text("No addressed interfaces").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(addressed.prefix(compact ? 1 : 3), id: \.name) { iface in
                HStack {
                    Text(iface.name).font(.caption.weight(.semibold).monospaced())
                    Spacer()
                    Text(iface.ip ?? "").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            }
        }
    }
    private var sensorsCard: some View {
        Card(title: "Sensors", icon: "thermometer", accent: MP.sensors,
             health: !monitor.thermal.smcAvailable ? .unavailable
                : (monitor.thermal.hottest?.celsius ?? 0) >= monitor.alertConfig.temperatureCelsius
                    ? .high : .normal) {
            if monitor.thermal.smcAvailable {
                BigValue(value: monitor.thermal.cpuTemp.map { Format.temperature(celsius: $0, fahrenheit: fahrenheit) } ?? "Unavailable",
                         caption: monitor.thermal.cpuTemp == nil ? "CPU temperature could not be read" : "CPU temperature")
                Sparkline(points: monitor.tempHistory.points, color: MP.sensors, fixedMax: 100,
                          expectedInterval: monitor.refreshInterval * 2).frame(height: compact ? 26 : 36)
                Text(monitor.tempHistory.periodLabel).font(.caption2).foregroundStyle(.secondary)
                Text(monitor.thermal.hottest.map { "Hottest: \($0.label) \(Format.temperature(celsius: $0.celsius, fahrenheit: fahrenheit))" }
                     ?? "\(monitor.thermal.sensors.count) temperature sensors")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Unavailable — SMC cannot be read on this Mac, so temperatures are unknown.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
    private var fansCard: some View {
        Card(title: "Fans", icon: "fan.fill", accent: MP.fan,
             health: !monitor.thermal.smcAvailable ? .unavailable
                : monitor.fanClient.manualActive ? .elevated : .normal) {
            if monitor.thermal.smcAvailable {
                BigValue(value: monitor.thermal.fans.first?.rpm.map { "\(Int($0)) RPM" } ?? "Unavailable",
                         caption: monitor.fanClient.manualActive
                            ? "Fan 1 · Manual override" : "Fan 1 · Automatic (macOS)")
                Sparkline(points: monitor.fanHistory.points, color: MP.fan, fixedMax: 6000,
                          expectedInterval: monitor.refreshInterval * 2).frame(height: compact ? 26 : 36)
                Text(monitor.fanHistory.periodLabel).font(.caption2).foregroundStyle(.secondary)
                if !compact {
                    ForEach(monitor.thermal.fans) { fan in
                        Text("Fan \(fan.index + 1): \(fan.rpm.map { "\(Int($0)) RPM" } ?? "Unavailable") · \(fan.mode == 0 ? "Automatic" : fan.mode == 1 ? "Manual" : "Mode unknown")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if monitor.thermal.fans.isEmpty {
                    Text("No fans reported.").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("Unavailable — SMC cannot be read on this Mac, so fan speeds are unknown.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
    private var gpuCard: some View {
        Card(title: "GPU", icon: "display", accent: MP.gpu,
             health: monitor.gpus.compactMap(\.utilizationPercent).isEmpty ? .unavailable : .normal) {
            if monitor.gpus.isEmpty {
                Text("Unavailable — no GPU statistics reported.").foregroundStyle(.secondary)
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
        Card(title: "Top processes", icon: "list.bullet.rectangle", accent: MP.processes,
             health: monitor.topCPU.isEmpty ? .unavailable : .normal) {
            if monitor.topCPU.isEmpty {
                Text("Unavailable — collecting the first process sample.").foregroundStyle(.secondary)
            }
            ForEach(Array(monitor.topCPU.prefix(compact ? 3 : 4).enumerated()), id: \.element.id) { i, p in
                HStack(spacing: 8) {
                    Text("\(i + 1)").font(.caption2.weight(.bold)).foregroundStyle(.tertiary)
                        .frame(width: 14)
                    Text(p.name).lineLimit(compact ? 2 : 1).help(p.name)
                    Spacer()
                    Text(Format.percent(p.cpuPercent)).monospacedDigit()
                        .foregroundStyle(MP.processes).fontWeight(.semibold)
                    Text(Format.bytes(p.memoryBytes)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: compact ? 64 : 72, alignment: .trailing)
                }.font(.callout)
                if i < (compact ? 2 : 3) { Divider().opacity(0.5) }
            }
        }
    }
}

// Detail sections live in DetailViews.swift (v0.5 redesign).

// MARK: - Menu bar popover

struct MenuPopoverView: View {
    @EnvironmentObject var monitor: Monitor
    @Environment(\.openWindow) private var openWindow
    @AppStorage("useFahrenheit") private var fahrenheit = false
    private var popoverHealth: Health {
        switch monitor.overallStatus {
        case .normal: return .normal
        case .needsAttention: return monitor.alerts.contains { $0.health == .high } ? .high : .elevated
        case .paused: return .elevated
        case .notEnoughData, .stale: return .unavailable
        }
    }
    private var popoverStatusLabel: String {
        switch monitor.overallStatus {
        case .normal: return "Normal"
        case .needsAttention: return "Needs attention"
        case .paused: return "Paused"
        case .notEnoughData: return "Insufficient data"
        case .stale: return "Stale"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                IconChip(icon: "waveform.path.ecg", color: MP.cpu, size: 28)
                VStack(alignment: .leading, spacing: 0) {
                    Text("MacPulse").font(.headline)
                    Text(monitor.system.model).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer()
                HealthPill(health: popoverHealth, label: popoverStatusLabel)
            }
            metric("cpu", "CPU", monitor.cpu.totalPercent.map { Format.percent($0) } ?? "Unavailable", MP.cpu,
                   monitor.cpuHistory, 100)
            metric("memorychip", "Memory", monitor.memory.usedPercent.map { Format.percent($0) } ?? "Unavailable", MP.memory,
                   monitor.memoryHistory, 100)
            VStack(spacing: 7) {
                popRow("thermometer", "CPU temp",
                       monitor.thermal.cpuTemp.map { Format.temperature(celsius: $0, fahrenheit: fahrenheit) } ?? "Unavailable", MP.sensors)
                if monitor.thermal.fans.isEmpty {
                    popRow("fan", "Fans", "Unavailable", MP.fan)
                }
                ForEach(monitor.thermal.fans) { fan in
                    popRow("fan", "Fan \(fan.index + 1)",
                           fan.rpm.map { "\(Int($0)) RPM" } ?? "Unavailable", MP.fan)
                }
                popRow("display", "GPU",
                       monitor.gpus.compactMap(\.utilizationPercent).max().map { Format.percent($0) } ?? "Unavailable", MP.gpu)
                popRow("network", "Network",
                       "↓ \(monitor.network.downBytesPerSec.map { Format.bytesPerSecond($0) } ?? "Unavailable")  ↑ \(monitor.network.upBytesPerSec.map { Format.bytesPerSecond($0) } ?? "Unavailable")",
                       MP.network)
                popRow(monitor.battery.isCharging ? "battery.100.bolt" : "battery.75",
                       "Battery", monitor.battery.present ? (monitor.battery.percent.map { Format.percent($0) } ?? "Unavailable") : "Unavailable", MP.battery)
                popRow("internaldrive", "Storage free",
                       monitor.volumes.first?.free.map { Format.bytes($0) } ?? "Unavailable", MP.storage)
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
                        .help(monitor.paused ? "Resume monitoring" : "Pause monitoring")
                        .accessibilityLabel(monitor.paused ? "Resume monitoring" : "Pause monitoring")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 320)
    }
    private func metric(_ icon: String, _ label: String, _ value: String,
                        _ color: Color, _ history: HistoryBuffer, _ maxV: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: icon).foregroundStyle(color).frame(width: 18)
                Text(label).font(.callout.weight(.medium))
                Spacer()
                Text(value).font(.callout.weight(.bold).monospacedDigit())
                    .foregroundStyle(color)
            }
            Sparkline(points: history.points, color: color, fixedMax: maxV,
                      expectedInterval: monitor.refreshInterval).frame(height: 30)
            Text(history.periodLabel).font(.caption2).foregroundStyle(.secondary)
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
