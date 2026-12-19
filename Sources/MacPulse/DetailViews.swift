import SwiftUI
import UniformTypeIdentifiers
import MacPulseCore

// MARK: - Detail-tab design system (v0.5)
//
// Every section follows the same premium pattern so tabs feel like one app:
// gradient hero header (big live value + health + chips) → stat-tile grid →
// big hoverable chart → polished detail lists. Accent colour per metric
// matches the Overview cards and sidebar.

/// Page scaffold: scrolls in the app, static when snapshot-rendering
/// (ImageRenderer cannot render ScrollView).
struct DetailPage<Content: View>: View {
    var embedded = false
    var title: String
    @ViewBuilder var content: Content
    var body: some View {
        Group {
            if embedded { inner } else { ScrollView { inner } }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(title)
    }
    private var inner: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct HeroChip: Identifiable {
    var id: String { icon + text }
    var icon: String
    var text: String
    var color: Color
}

/// Gradient hero header: icon, title/subtitle, chips, giant live value.
struct HeroHeader: View {
    var icon: String
    var title: String
    var subtitle: String
    var value: String
    var valueCaption: String
    var accent: Color
    var health: Health = .normal
    var chips: [HeroChip] = []
    var body: some View {
        HStack(alignment: .center, spacing: 18) {
            IconChip(icon: icon, color: accent, size: 58)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(title).font(.title.weight(.bold))
                    HealthPill(health: health)
                }
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
                    .lineLimit(2)
                if !chips.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(chips) { chip in
                            Label(chip.text, systemImage: chip.icon)
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(chip.color)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(chip.color.opacity(0.13), in: Capsule())
                        }
                    }.padding(.top, 2)
                }
            }
            Spacer(minLength: 12)
            VStack(alignment: .trailing, spacing: 1) {
                Text(value)
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(LinearGradient(
                        colors: [accent, accent.opacity(0.65)],
                        startPoint: .top, endPoint: .bottom))
                    .contentTransition(.numericText())
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(valueCaption).font(.caption).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(20)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: MP.corner + 6, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: MP.corner + 6, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.20), accent.opacity(0.03), .clear],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            })
        .overlay(RoundedRectangle(cornerRadius: MP.corner + 6, style: .continuous)
            .strokeBorder(accent.opacity(0.22)))
        .shadow(color: accent.opacity(0.14), radius: 14, y: 4)
    }
}

/// One stat tile in a grid: tinted icon, label, big value, sub-caption.
struct StatTile: View {
    var icon: String
    var label: String
    var value: String
    var sub: String = ""
    var accent: Color
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 24, height: 24)
                    .background(accent.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
            if !sub.isEmpty {
                Text(sub).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial,
                    in: RoundedRectangle(cornerRadius: MP.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: MP.corner, style: .continuous)
            .strokeBorder(.primary.opacity(0.07)))
        .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
    }
}

struct TileGrid<Content: View>: View {
    var minWidth: CGFloat = 205
    @ViewBuilder var content: Content
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: 12)],
                  spacing: 12) { content }
    }
}

/// Big chart card: gradient area chart, axis labels, avg/peak stats,
/// hover/drag crosshair with value tooltip.
struct ChartCard: View {
    var title: String
    var icon: String
    var values: [Double]
    var color: Color
    var fixedMax: Double? = nil
    var format: (Double) -> String = { String(format: "%.0f", $0) }
    var footnote: String? = nil
    @State private var hoverIndex: Int? = nil

    /// Cap drawn points so long history ranges stay smooth and cheap.
    private var drawn: [Double] {
        guard values.count > 240 else { return values }
        let stride = Double(values.count - 1) / 239.0
        return (0..<240).map { values[Int((Double($0) * stride).rounded())] }
    }
    private var maxV: Double { fixedMax ?? max(values.max() ?? 1, 1) }
    private var avg: Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    var body: some View {
        Card(title: title, icon: icon, accent: color) {
            HStack(spacing: 18) {
                stat("Now", values.last.map(format) ?? "—")
                stat("Average", avg.map(format) ?? "—")
                stat("Peak", values.max().map(format) ?? "—")
                Spacer()
                if let i = hoverIndex, drawn.indices.contains(i) {
                    Text(format(drawn[i]))
                        .font(.callout.weight(.bold).monospacedDigit())
                        .foregroundStyle(color)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                        .background(color.opacity(0.14), in: Capsule())
                }
            }
            ZStack(alignment: .topLeading) {
                Sparkline(values: drawn, color: color, fixedMax: fixedMax)
                Text(format(maxV)).font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary).offset(x: 2, y: 0)
                VStack {
                    Spacer()
                    Text(format(0)).font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary).offset(x: 2)
                }
                GeometryReader { geo in
                    if let i = hoverIndex, drawn.count > 1 {
                        let x = geo.size.width * CGFloat(i) / CGFloat(drawn.count - 1)
                        Path { p in
                            p.move(to: CGPoint(x: x, y: 0))
                            p.addLine(to: CGPoint(x: x, y: geo.size.height))
                        }.stroke(color.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        Circle().fill(color).frame(width: 8, height: 8)
                            .position(x: x, y: geo.size.height
                                - CGFloat(min(max(drawn[i] / maxV, 0), 1)) * (geo.size.height - 6) - 3)
                    }
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { g in
                                guard drawn.count > 1, geo.size.width > 0 else { return }
                                let f = min(max(g.location.x / geo.size.width, 0), 1)
                                hoverIndex = Int((f * CGFloat(drawn.count - 1)).rounded())
                            }
                            .onEnded { _ in hoverIndex = nil })
                }
            }
            .frame(height: 150)
            if values.count < 2 {
                Text("Collecting samples — the chart fills in as MacPulse monitors.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let footnote {
                Text(footnote).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label.uppercased()).font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            Text(value).font(.callout.weight(.bold).monospacedDigit())
        }
    }
}

/// Circular gauge with the value in the middle.
struct RingGauge: View {
    var percent: Double?
    var color: Color
    var centerText: String
    var caption: String
    var size: CGFloat = 128
    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.09), lineWidth: 13)
            Circle()
                .trim(from: 0, to: CGFloat(min(max((percent ?? 0) / 100, 0), 1)))
                .stroke(LinearGradient(colors: [color.opacity(0.6), color],
                                       startPoint: .bottomLeading, endPoint: .topTrailing),
                        style: StrokeStyle(lineWidth: 13, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.5), value: percent)
            VStack(spacing: 1) {
                Text(centerText)
                    .font(.system(size: size * 0.24, weight: .bold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text(caption).font(.caption2).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(2)
            }.padding(16)
        }
        .frame(width: size, height: size)
    }
}

/// Segmented stacked bar with legend (memory breakdown, storage, …).
struct StackedBar: View {
    var segments: [(label: String, value: Double, color: Color)]
    var total: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(LinearGradient(colors: [seg.color.opacity(0.8), seg.color],
                                                 startPoint: .top, endPoint: .bottom))
                            .frame(width: total > 0
                                   ? max(geo.size.width * CGFloat(seg.value / total) - 2, seg.value > 0 ? 5 : 0)
                                   : 0)
                    }
                    Spacer(minLength: 0)
                }
            }.frame(height: 20)
            .background(.primary.opacity(0.06),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            HStack(spacing: 14) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, seg in
                    HStack(spacing: 5) {
                        Circle().fill(seg.color).frame(width: 8, height: 8)
                        Text(seg.label).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

/// Process rows with a relative-load bar — used in CPU/Memory/Processes.
struct ProcessRows: View {
    var rows: [ProcessInfoRow]
    var metric: (ProcessInfoRow) -> String
    var fraction: (ProcessInfoRow) -> Double   // 0…1 relative bar
    var accent: Color
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, p in
                HStack(spacing: 10) {
                    Text("\(i + 1)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(i == 0 ? accent : Color.secondary.opacity(0.55),
                                    in: Circle())
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(p.name).font(.callout.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text(metric(p))
                                .font(.callout.weight(.bold).monospacedDigit())
                                .foregroundStyle(accent)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.primary.opacity(0.07))
                                Capsule().fill(LinearGradient(
                                    colors: [accent.opacity(0.7), accent],
                                    startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(geo.size.width * CGFloat(min(max(fraction(p), 0), 1)), 4))
                            }
                        }.frame(height: 5)
                    }
                }
                .padding(.vertical, 7)
                if i < rows.count - 1 { Divider().opacity(0.45) }
            }
            if rows.isEmpty {
                Text("Collecting first sample…").foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            }
        }
    }
}

struct EmptyNote: View {
    var icon: String
    var text: String
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
            Text(text).font(.callout).foregroundStyle(.secondary)
            Spacer()
        }.padding(.vertical, 6)
    }
}

// MARK: - CPU

struct CPUView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    @AppStorage("useFahrenheit") private var fahrenheit = false
    var body: some View {
        DetailPage(embedded: embedded, title: "CPU") {
            HeroHeader(icon: "cpu", title: "CPU", subtitle: monitor.system.cpuName,
                       value: Format.percent1(monitor.cpu.totalPercent),
                       valueCaption: "total usage now", accent: MP.cpu,
                       health: AlertLogic.cpuHealth(percent: monitor.cpu.totalPercent),
                       chips: chips)
            TileGrid {
                StatTile(icon: "square.grid.3x3.fill", label: "Cores",
                         value: "\(monitor.system.cores)",
                         sub: "logical processors", accent: MP.cpu)
                StatTile(icon: "gauge.with.dots.needle.33percent", label: "Load average",
                         value: monitor.cpu.loadAverage.first.map { String(format: "%.2f", $0) } ?? "—",
                         sub: "1 / 5 / 15 min: \(monitor.cpu.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " · "))",
                         accent: .indigo)
                StatTile(icon: "flame.fill", label: "Top process",
                         value: monitor.topCPU.first.map { Format.percent1($0.cpuPercent) } ?? "—",
                         sub: monitor.topCPU.first?.name ?? "Collecting…", accent: MP.processes)
                StatTile(icon: "thermometer", label: "CPU temperature",
                         value: Format.temperature(celsius: monitor.thermal.cpuTemp, fahrenheit: fahrenheit),
                         sub: monitor.thermal.fans.first?.rpm.map { "Fan 1 at \(Int($0)) RPM" } ?? "SMC sensor",
                         accent: MP.sensors)
            }
            ChartCard(title: "CPU usage history", icon: "chart.line.uptrend.xyaxis",
                      values: monitor.cpuHistory.values, color: MP.cpu, fixedMax: 100,
                      format: { Format.percent($0) },
                      footnote: "Drag across the chart to inspect a sample. 100% = all cores busy.")
            Card(title: "Per core", icon: "square.grid.4x3.fill", accent: MP.cpu) {
                if monitor.cpu.perCorePercent.isEmpty {
                    EmptyNote(icon: "hourglass", text: "Collecting first sample…")
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 12)], spacing: 12) {
                        ForEach(Array(monitor.cpu.perCorePercent.enumerated()), id: \.offset) { i, v in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("Core \(i + 1)").font(.caption.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(Format.percent(v))
                                        .font(.callout.weight(.bold).monospacedDigit())
                                        .foregroundStyle(v >= 85 ? .red : v >= 60 ? .orange : MP.cpu)
                                }
                                GeometryReader { geo in
                                    ZStack(alignment: .bottom) {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(.primary.opacity(0.07))
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(LinearGradient(
                                                colors: [(v >= 85 ? Color.red : v >= 60 ? Color.orange : MP.cpu).opacity(0.65),
                                                         v >= 85 ? Color.red : v >= 60 ? Color.orange : MP.cpu],
                                                startPoint: .bottom, endPoint: .top))
                                            .frame(height: max(geo.size.height * CGFloat(min(max(v / 100, 0), 1)), 4))
                                            .animation(.easeOut(duration: 0.45), value: v)
                                    }
                                }.frame(height: 54)
                            }
                            .padding(11)
                            .background(.primary.opacity(0.035),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
            Card(title: "Top CPU processes", icon: "flame", accent: MP.processes) {
                ProcessRows(rows: monitor.topCPU,
                            metric: { Format.percent1($0.cpuPercent) },
                            fraction: { ($0.cpuPercent ?? 0) / max(monitor.topCPU.first?.cpuPercent ?? 1, 1) },
                            accent: MP.processes)
            }
        }
    }
    private var chips: [HeroChip] {
        var out = [HeroChip(icon: "square.grid.3x3.fill",
                            text: "\(monitor.system.cores) cores", color: MP.cpu)]
        if let load = monitor.cpu.loadAverage.first {
            out.append(HeroChip(icon: "gauge.with.dots.needle.33percent",
                                text: "load \(String(format: "%.2f", load))", color: .indigo))
        }
        if let t = monitor.thermal.cpuTemp {
            out.append(HeroChip(icon: "thermometer",
                                text: Format.temperature(celsius: t, fahrenheit: fahrenheit),
                                color: MP.sensors))
        }
        return out
    }
}

// MARK: - Memory

struct MemoryView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let m = monitor.memory
        DetailPage(embedded: embedded, title: "Memory") {
            HeroHeader(icon: "memorychip", title: "Memory",
                       subtitle: "\(Format.bytes(m.used)) used of \(Format.bytes(m.total)) installed",
                       value: Format.percent(m.usedPercent), valueCaption: "memory used",
                       accent: MP.memory,
                       health: AlertLogic.memoryHealth(usedPercent: m.usedPercent,
                                                       pressureLevel: m.pressureLevel),
                       chips: [
                        HeroChip(icon: "waveform.path.ecg", text: "Pressure \(pressureLabel)",
                                 color: pressureColor),
                        HeroChip(icon: "arrow.left.arrow.right",
                                 text: "Swap \(Format.bytes(m.swapUsed))", color: .pink),
                        HeroChip(icon: "tray.full", text: "Cached \(Format.bytes(m.cached))",
                                 color: .gray),
                       ])
            Card(title: "Where the memory goes", icon: "chart.pie.fill", accent: MP.memory) {
                StackedBar(segments: [
                    ("App", Double(m.app ?? 0), .purple),
                    ("Wired", Double(m.wired ?? 0), .indigo),
                    ("Compressed", Double(m.compressed ?? 0), .pink),
                    ("Cached files", Double(m.cached ?? 0), .gray),
                    ("Free", Double(m.free ?? 0), .green.opacity(0.7)),
                ], total: Double(max(m.total, 1)))
                Text("Cached files use otherwise-idle RAM to speed things up — macOS frees them instantly when apps need memory. High cache is not a problem; watch pressure and swap instead.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            TileGrid {
                StatTile(icon: "app.fill", label: "App memory", value: Format.bytes(m.app),
                         sub: pctText(m.app, m.total), accent: .purple)
                StatTile(icon: "lock.fill", label: "Wired", value: Format.bytes(m.wired),
                         sub: "kernel · cannot be paged out", accent: .indigo)
                StatTile(icon: "archivebox.fill", label: "Compressed", value: Format.bytes(m.compressed),
                         sub: pctText(m.compressed, m.total), accent: .pink)
                StatTile(icon: "tray.full.fill", label: "Cached files", value: Format.bytes(m.cached),
                         sub: "freed instantly when needed", accent: .gray)
                StatTile(icon: "checkmark.circle.fill", label: "Free", value: Format.bytes(m.free),
                         sub: pctText(m.free, m.total), accent: .green)
                StatTile(icon: "arrow.left.arrow.right", label: "Swap used",
                         value: Format.bytes(m.swapUsed),
                         sub: "of \(Format.bytes(m.swapTotal)) swap", accent: .orange)
            }
            ChartCard(title: "Memory used history", icon: "chart.line.uptrend.xyaxis",
                      values: monitor.memoryHistory.values, color: MP.memory, fixedMax: 100,
                      format: { Format.percent($0) },
                      footnote: "Used = app + wired + compressed (Activity Monitor definition).")
            Card(title: "Top memory processes", icon: "list.bullet", accent: MP.memory) {
                ProcessRows(rows: monitor.topMemory,
                            metric: { Format.bytes($0.memoryBytes) },
                            fraction: { Double($0.memoryBytes) / Double(max(monitor.topMemory.first?.memoryBytes ?? 1, 1)) },
                            accent: MP.memory)
            }
        }
    }
    private var pressureLabel: String {
        guard let level = monitor.memory.pressureLevel else { return "Unavailable" }
        return ["", "Normal", "Warning", "", "Critical"][min(max(level, 0), 4)]
    }
    private var pressureColor: Color {
        guard let level = monitor.memory.pressureLevel else { return .secondary }
        return level >= 4 ? .red : level == 2 ? .orange : .green
    }
    private func pctText(_ v: UInt64?, _ total: UInt64) -> String {
        guard let v, total > 0 else { return "—" }
        return "\(Format.percent(Double(v) / Double(total) * 100)) of RAM"
    }
}

// MARK: - GPU

struct GPUView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let best = monitor.gpus.compactMap(\.utilizationPercent).max()
        DetailPage(embedded: embedded, title: "GPU") {
            HeroHeader(icon: "display", title: "GPU",
                       subtitle: monitor.gpus.map(\.name).joined(separator: "  ·  "),
                       value: best.map { Format.percent($0) } ?? "—",
                       valueCaption: best == nil ? "utilization not reported" : "busiest GPU now",
                       accent: MP.gpu, health: best == nil ? .unavailable : .normal,
                       chips: monitor.gpus.map {
                           HeroChip(icon: "display",
                                    text: $0.utilizationPercent.map { Format.percent($0) } ?? "no util data",
                                    color: MP.gpu)
                       })
            if monitor.gpus.isEmpty {
                Card(title: "GPU unavailable", icon: "display", accent: MP.gpu, health: .unavailable) {
                    EmptyNote(icon: "questionmark.circle",
                              text: "No GPU accelerator reported statistics on this Mac.")
                }
            }
            ForEach(monitor.gpus) { gpu in
                Card(title: gpu.name, icon: "display", accent: MP.gpu,
                     health: gpu.utilizationPercent == nil ? .unavailable : .normal) {
                    HStack(alignment: .center, spacing: 20) {
                        RingGauge(percent: gpu.utilizationPercent, color: MP.gpu,
                                  centerText: gpu.utilizationPercent.map { Format.percent($0) } ?? "—",
                                  caption: gpu.utilizationPercent == nil
                                      ? "utilization unavailable" : "utilization")
                        VStack(alignment: .leading, spacing: 10) {
                            if gpu.utilizationPercent == nil {
                                Text("This GPU driver does not report a utilization percentage, so MacPulse shows memory figures instead of guessing.")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                            if let used = gpu.vramUsedBytes {
                                BarRow(label: "Video memory", percent: vramPct(gpu),
                                       detail: "\(Format.bytes(used))\(gpu.vramTotalBytes.map { " / \(Format.bytes($0))" } ?? "")",
                                       color: MP.gpu)
                            }
                            if let sys = gpu.systemMemoryUsedBytes {
                                DetailRow(label: "System memory in use by GPU",
                                          value: Format.bytes(sys))
                            }
                            if gpu.vramUsedBytes == nil && gpu.systemMemoryUsedBytes == nil {
                                Text("No memory figures reported either.")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            ChartCard(title: "GPU utilization history", icon: "chart.line.uptrend.xyaxis",
                      values: monitor.gpuHistory.values, color: MP.gpu, fixedMax: 100,
                      format: { Format.percent($0) },
                      footnote: "Highest reported GPU utilization. Gaps mean no GPU reported utilization — they are not zeros.")
        }
    }
    private func vramPct(_ gpu: GPUReading) -> Double? {
        guard let used = gpu.vramUsedBytes, let total = gpu.vramTotalBytes, total > 0
        else { return nil }
        return Double(used) / Double(total) * 100
    }
}

// MARK: - Storage

struct StorageView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let main = monitor.volumes.first
        DetailPage(embedded: embedded, title: "Storage") {
            HeroHeader(icon: "internaldrive", title: "Storage",
                       subtitle: main.map { "\($0.name) · \(Format.bytes($0.total)) total" } ?? "Volumes",
                       value: Format.bytes(main?.free), valueCaption: "free on startup disk",
                       accent: MP.storage,
                       health: AlertLogic.storageHealth(freePercent: main?.freePercent),
                       chips: [
                        HeroChip(icon: "arrow.down.circle.fill",
                                 text: "Read \(Format.bytesPerSecond(monitor.diskReadBps))", color: .teal),
                        HeroChip(icon: "arrow.up.circle.fill",
                                 text: "Write \(Format.bytesPerSecond(monitor.diskWriteBps))", color: .orange),
                        HeroChip(icon: "heart.text.square.fill",
                                 text: "SMART \(monitor.smart.status ?? "—")",
                                 color: monitor.smart.isWarning ? .red : .green),
                       ])
            ForEach(monitor.volumes) { vol in
                Card(title: vol.name,
                     icon: vol.isInternal ? "internaldrive.fill" : "externaldrive.fill",
                     accent: MP.storage,
                     health: AlertLogic.storageHealth(freePercent: vol.freePercent)) {
                    HStack(alignment: .center, spacing: 20) {
                        RingGauge(percent: vol.usedPercent, color: MP.storage,
                                  centerText: Format.percent(vol.usedPercent),
                                  caption: "used", size: 112)
                        VStack(alignment: .leading, spacing: 9) {
                            BarRow(label: "Used", percent: vol.usedPercent,
                                   detail: "\(Format.bytes(usedBytes(vol))) / \(Format.bytes(vol.total))",
                                   color: MP.storage)
                            DetailRow(label: "Free", value: Format.bytes(vol.free))
                            DetailRow(label: "Location",
                                      value: "\(vol.path) · \(vol.isInternal ? "Internal" : "External")")
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
            if monitor.volumes.isEmpty {
                Card(title: "Volumes", icon: "internaldrive", accent: MP.storage, health: .unavailable) {
                    EmptyNote(icon: "questionmark.circle", text: "No volumes reported.")
                }
            }
            TileGrid(minWidth: 300) {
                StatTile(icon: "arrow.down.circle.fill", label: "Disk read",
                         value: Format.bytesPerSecond(monitor.diskReadBps),
                         sub: "all block devices", accent: .teal)
                StatTile(icon: "arrow.up.circle.fill", label: "Disk write",
                         value: Format.bytesPerSecond(monitor.diskWriteBps),
                         sub: "all block devices", accent: .orange)
            }
            smartCard
        }
    }
    private func usedBytes(_ vol: VolumeInfo) -> UInt64? {
        guard let total = vol.total, let free = vol.free else { return nil }
        return total - min(free, total)
    }
    private var smartCard: some View {
        let smart = monitor.smart
        return Card(title: "Drive health (SMART)", icon: "heart.text.square.fill",
                    accent: .green,
                    health: smart.status == nil ? .unavailable
                        : smart.isWarning ? .high : .normal) {
            if let status = smart.status {
                HStack(spacing: 12) {
                    Image(systemName: smart.isWarning
                          ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(smart.isWarning ? .red : .green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(status).font(.title3.weight(.bold))
                        Text("\(smart.mediaName ?? "Internal drive") (\(smart.device))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                TileGrid(minWidth: 150) {
                    if let t = smart.temperatureCelsius {
                        StatTile(icon: "thermometer", label: "Drive temp",
                                 value: Format.temperature(celsius: t, fahrenheit: false),
                                 accent: MP.sensors)
                    }
                    if let used = smart.percentageUsed {
                        StatTile(icon: "hourglass", label: "Wear used",
                                 value: Format.percent(used),
                                 sub: "NVMe percentage used", accent: .orange)
                    }
                    if let spare = smart.availableSparePercent {
                        StatTile(icon: "shield.fill", label: "Spare left",
                                 value: Format.percent(spare), accent: .green)
                    }
                    if let hours = smart.powerOnHours {
                        StatTile(icon: "clock.fill", label: "Power-on hours",
                                 value: "\(hours)", accent: .indigo)
                    }
                    if let errors = smart.mediaErrors {
                        StatTile(icon: "exclamationmark.octagon.fill", label: "Media errors",
                                 value: "\(errors)", accent: errors > 0 ? .red : .green)
                    }
                }
                if let at = smart.sampledAt {
                    Text("Checked \(at.formatted(date: .omitted, time: .shortened)) via diskutil, refreshed every ~5 minutes. Not every drive exposes SMART data; external drives often do not.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                EmptyNote(icon: "questionmark.circle",
                          text: "SMART status unavailable for \(smart.device). The drive may not expose it, or diskutil could not read it.")
            }
        }
    }
}

// MARK: - Network

struct NetworkView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    private var addressed: [NetworkInterfaceInfo] {
        monitor.network.interfaces.filter { $0.ip != nil }
    }
    var body: some View {
        DetailPage(embedded: embedded, title: "Network") {
            hero
            tiles
            ChartCard(title: "Download history", icon: "arrow.down.circle",
                      values: monitor.downHistory.values, color: MP.network,
                      format: { Format.bytesPerSecond($0) })
            ChartCard(title: "Upload history", icon: "arrow.up.circle",
                      values: monitor.upHistory.values, color: .orange,
                      format: { Format.bytesPerSecond($0) })
            interfacesCard
        }
    }
    private var hero: some View {
            HeroHeader(icon: "network", title: "Network",
                       subtitle: addressed.isEmpty
                           ? "No addressed interfaces"
                           : addressed.map { "\($0.name) \($0.ip ?? "")" }.joined(separator: "  ·  "),
                       value: Format.bytesPerSecond(monitor.network.downBytesPerSec),
                       valueCaption: "download now · physical interfaces total", accent: MP.network,
                       chips: [
                        HeroChip(icon: "arrow.down.circle.fill",
                                 text: "↓ \(Format.bytesPerSecond(monitor.network.downBytesPerSec))",
                                 color: MP.network),
                        HeroChip(icon: "arrow.up.circle.fill",
                                 text: "↑ \(Format.bytesPerSecond(monitor.network.upBytesPerSec))",
                                 color: .orange),
                        HeroChip(icon: "cable.connector",
                                 text: "\(addressed.count) interface\(addressed.count == 1 ? "" : "s")",
                                 color: .indigo),
                       ])
    }
    private var tiles: some View {
            TileGrid {
                StatTile(icon: "arrow.down.circle.fill", label: "Download",
                         value: Format.bytesPerSecond(monitor.network.downBytesPerSec),
                         sub: "peak \(Format.bytesPerSecond(monitor.downHistory.maxValue))",
                         accent: MP.network)
                StatTile(icon: "arrow.up.circle.fill", label: "Upload",
                         value: Format.bytesPerSecond(monitor.network.upBytesPerSec),
                         sub: "peak \(Format.bytesPerSecond(monitor.upHistory.maxValue))",
                         accent: .orange)
                StatTile(icon: "cable.connector", label: "Interfaces",
                         value: "\(addressed.count)",
                         sub: addressed.map(\.name).joined(separator: ", "), accent: .indigo)
            }
    }
    private var interfacesCard: some View {
            Card(title: "Interfaces", icon: "cable.connector", accent: MP.network) {
                if addressed.isEmpty {
                    EmptyNote(icon: "wifi.slash", text: "No addressed interfaces reported.")
                }
                ForEach(addressed.indices, id: \.self) { i in
                    interfaceRow(addressed[i])
                    if i < addressed.count - 1 { Divider().opacity(0.45) }
                }
                let inactive = monitor.network.interfaces.filter { $0.ip == nil }
                if !inactive.isEmpty {
                    Text("Inactive (no IPv4): \(inactive.map(\.name).joined(separator: ", "))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Download/upload totals count physical interfaces (en*) only. VPN tunnels (utun), bridges and AirDrop (awdl) carry the same bytes as the physical interface, so they are shown per-interface below but excluded from the total to avoid double-counting. A rate shows — when a counter resets, an interface appears/disappears, or data is not yet available.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Local addresses only. MacPulse never contacts an external service to find your public IP.")
                    .font(.caption).foregroundStyle(.secondary)
            }
    }
    private func interfaceRow(_ iface: NetworkInterfaceInfo) -> some View {
        HStack(spacing: 10) {
            Image(systemName: iface.ip == nil ? "circle.dashed" : "checkmark.circle.fill")
                .foregroundStyle(iface.ip == nil ? Color.secondary : Color.green)
            Text(iface.name).font(.callout.weight(.semibold).monospaced())
            Text(interfaceKind(iface.name)).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Text("↓\(Format.bytesPerSecond(iface.downBytesPerSec)) ↑\(Format.bytesPerSecond(iface.upBytesPerSec))")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Text(iface.ip ?? "no IPv4")
                .font(.callout.monospaced())
                .foregroundStyle(iface.ip == nil ? Color.secondary : Color.primary)
                .padding(.horizontal, 8).padding(.vertical, 2)
                .background(Color.primary.opacity(0.06), in: Capsule())
        }.padding(.vertical, 5)
    }
    private func interfaceKind(_ name: String) -> String {
        if name.hasPrefix("en") { return "Ethernet / Wi-Fi" }
        if name.hasPrefix("utun") { return "VPN tunnel" }
        if name.hasPrefix("bridge") { return "Bridge" }
        if name.hasPrefix("awdl") { return "AirDrop / AWDL" }
        if name.hasPrefix("llw") { return "Low-latency WLAN" }
        return ""
    }
}

// MARK: - Battery

struct BatteryView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        let b = monitor.battery
        DetailPage(embedded: embedded, title: "Battery") {
            HeroHeader(icon: b.isCharging ? "battery.100.bolt" : "battery.75",
                       title: "Battery",
                       subtitle: b.present
                           ? (b.isCharging ? "Charging" : (b.onAC ? "On AC power, not charging" : "Running on battery"))
                           : "No internal battery detected",
                       value: Format.percent(b.percent), valueCaption: "charge level",
                       accent: MP.battery,
                       health: b.present
                           ? AlertLogic.batteryHealth(percent: b.percent, isCharging: b.isCharging)
                           : .unavailable,
                       chips: batteryChips)
            if b.present {
                Card(title: "Charge", icon: "bolt.fill", accent: MP.battery) {
                    HStack(alignment: .center, spacing: 22) {
                        RingGauge(percent: b.percent,
                                  color: (b.percent ?? 100) <= 20 && !b.isCharging ? .red : MP.battery,
                                  centerText: Format.percent(b.percent),
                                  caption: b.isCharging ? "charging" : "remaining", size: 140)
                        VStack(alignment: .leading, spacing: 10) {
                            BarRow(label: "Charge level", percent: b.percent,
                                   detail: Format.percent(b.percent), color: MP.battery)
                            if let mins = b.minutesRemaining {
                                DetailRow(label: b.isCharging ? "Time to full" : "Time remaining",
                                          value: "~\(mins / 60)h \(mins % 60)m")
                            }
                            DetailRow(label: "Power source",
                                      value: b.onAC ? "AC adapter" : "Battery")
                            Text(b.isCharging
                                 ? "Charging now — macOS manages the charge rate to protect battery health."
                                 : (b.onAC ? "Plugged in. macOS may hold the charge below 100% to slow ageing."
                                    : "On battery. Heavy CPU/GPU load drains it fastest; see Processes."))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                TileGrid {
                    StatTile(icon: "heart.fill", label: "Health",
                             value: Format.percent(b.healthPercent),
                             sub: "max vs design capacity", accent: .green)
                    StatTile(icon: "arrow.triangle.2.circlepath", label: "Cycle count",
                             value: b.cycleCount.map(String.init) ?? "—",
                             sub: "full charge cycles", accent: .indigo)
                    StatTile(icon: "battery.100", label: "Max capacity",
                             value: b.maxCapacitymAh.map { "\($0) mAh" } ?? "—",
                             sub: "what it holds today", accent: MP.battery)
                    StatTile(icon: "battery.100percent", label: "Design capacity",
                             value: b.designCapacitymAh.map { "\($0) mAh" } ?? "—",
                             sub: "when it was new", accent: .gray)
                }
            } else {
                Card(title: "Battery", icon: "battery.75", accent: MP.battery, health: .unavailable) {
                    EmptyNote(icon: "desktopcomputer",
                              text: "No internal battery detected. On a desktop Mac these metrics do not apply.")
                }
            }
        }
    }
    private var batteryChips: [HeroChip] {
        let b = monitor.battery
        guard b.present else { return [] }
        var out = [HeroChip(icon: b.isCharging ? "bolt.fill" : "powerplug.fill",
                            text: b.isCharging ? "Charging" : (b.onAC ? "On AC" : "On battery"),
                            color: MP.battery)]
        if let h = b.healthPercent {
            out.append(HeroChip(icon: "heart.fill", text: "Health \(Format.percent(h))", color: .green))
        }
        if let c = b.cycleCount {
            out.append(HeroChip(icon: "arrow.triangle.2.circlepath", text: "\(c) cycles", color: .indigo))
        }
        return out
    }
}

// MARK: - Sensors

struct SensorsView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    @AppStorage("useFahrenheit") private var fahrenheit = false

    var body: some View {
        DetailPage(embedded: embedded, title: "Sensors") {
            HeroHeader(icon: "thermometer", title: "Sensors",
                       subtitle: monitor.thermal.hottest.map { "Hottest: \($0.label)" }
                           ?? "SMC temperature readings",
                       value: Format.temperature(celsius: monitor.thermal.cpuTemp,
                                                 fahrenheit: fahrenheit),
                       valueCaption: "CPU temperature", accent: MP.sensors,
                       health: !monitor.thermal.smcAvailable ? .unavailable
                           : (monitor.thermal.hottest?.celsius ?? 0)
                               >= monitor.alertConfig.temperatureCelsius ? .high : .normal,
                       chips: chips)
            if !monitor.thermal.smcAvailable {
                Card(title: "Sensors unavailable", icon: "thermometer", accent: MP.sensors,
                     health: .unavailable) {
                    EmptyNote(icon: "questionmark.circle",
                              text: "The SMC (system management controller) could not be opened on this Mac, so temperature readings are unavailable. MacPulse will not guess these values. Fan speeds and control are in the Fans tab.")
                }
            } else {
                ChartCard(title: "CPU temperature history", icon: "thermometer",
                          values: monitor.tempHistory.values, color: MP.sensors, fixedMax: 100,
                          format: { Format.temperature(celsius: $0, fahrenheit: fahrenheit) },
                          footnote: "Warning threshold \(Format.temperature(celsius: monitor.alertConfig.temperatureCelsius, fahrenheit: fahrenheit)) (Settings → Alerts).")
                sensorsSection
            }
            Text("Temperatures come from the SMC via an undocumented interface (no public API exists). Labels follow conventional SMC key naming; readings that are absent or implausible on this Mac are hidden, never invented. Fan speeds and fan control are in the Fans tab.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var chips: [HeroChip] {
        var out: [HeroChip] = []
        if let h = monitor.thermal.hottest {
            out.append(HeroChip(icon: "flame.fill",
                                text: "Hottest \(Format.temperature(celsius: h.celsius, fahrenheit: fahrenheit))",
                                color: MP.sensors))
        }
        out.append(HeroChip(icon: "thermometer.medium",
                            text: "\(monitor.thermal.sensors.count) sensors", color: .orange))
        return out
    }

    private var sensorsSection: some View {
        Card(title: "Temperatures", icon: "thermometer", accent: MP.sensors,
             health: (monitor.thermal.hottest?.celsius ?? 0)
                 >= monitor.alertConfig.temperatureCelsius ? .high : .normal) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 12)], spacing: 12) {
                ForEach(monitor.thermal.sensors) { sensor in
                    let color: Color = sensor.celsius >= 90 ? .red
                        : sensor.celsius >= 78 ? .orange
                        : sensor.celsius >= 62 ? Color(red: 0.85, green: 0.55, blue: 0.05)
                        : sensor.celsius >= 45 ? .teal : .green
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Image(systemName: "thermometer")
                                .font(.caption.weight(.semibold)).foregroundStyle(color)
                            Text(sensor.label).font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Text(sensor.key).font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                        }
                        Text(Format.temperature(celsius: sensor.celsius, fahrenheit: fahrenheit))
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit().foregroundStyle(color)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.primary.opacity(0.07))
                                Capsule().fill(LinearGradient(
                                    colors: [color.opacity(0.65), color],
                                    startPoint: .leading, endPoint: .trailing))
                                    .frame(width: max(geo.size.width
                                        * CGFloat(min(max(sensor.celsius / 110, 0), 1)), 4))
                            }
                        }.frame(height: 5)
                    }
                    .padding(12)
                    .background(color.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(color.opacity(0.14)))
                }
            }
            if let at = monitor.thermal.sampledAt {
                Text("Sampled \(at.formatted(date: .omitted, time: .standard)) · green cool · amber warm · orange ≥78° · red ≥90°")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

}

// MARK: - Fans

struct FansView: View {
    var embedded = false
    init(embedded: Bool = false, initialManual: Bool = false) {
        self.embedded = embedded
        _modeChoice = State(initialValue: initialManual ? .manual : .automatic)
        _selectedPreset = State(initialValue: initialManual ? .balanced : nil)
    }
    @EnvironmentObject var monitor: Monitor
    @AppStorage("useFahrenheit") private var fahrenheit = false
    @State private var confirmInstall = false
    @State private var confirmUninstall = false
    @State private var targetRPM: [Int: Double] = [:]
    @State private var modeChoice: FanModeChoice = .automatic
    @State private var selectedPreset: FanPreset? = nil
    @State private var confirmApply = false

    var body: some View {
        DetailPage(embedded: embedded, title: "Fans") {
            HeroHeader(icon: "fan.fill", title: "Fans",
                       subtitle: monitor.fanClient.manualActive
                           ? "Manual override active — macOS is not adjusting speeds"
                           : "Automatic — macOS controls the fans",
                       value: monitor.thermal.fans.first?.rpm.map { "\(Int($0))" } ?? "—",
                       valueCaption: monitor.thermal.fans.count > 1
                           ? "Fan 1 RPM now" : "RPM now", accent: MP.fan,
                       health: !monitor.thermal.smcAvailable ? .unavailable
                           : monitor.fanClient.manualActive ? .elevated : .normal,
                       chips: chips)
            if !monitor.thermal.smcAvailable {
                Card(title: "Fans unavailable", icon: "fan", accent: MP.fan,
                     health: .unavailable) {
                    EmptyNote(icon: "questionmark.circle",
                              text: "The SMC (system management controller) could not be opened on this Mac, so fan readings are unavailable. MacPulse will not guess these values.")
                }
            } else {
                fansSection
            }
            fanControlCard
            Text("Fan speeds come from the SMC via an undocumented interface (no public API exists). Temperature sensors are in the Sensors tab.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var chips: [HeroChip] {
        var out: [HeroChip] = [
            HeroChip(icon: monitor.fanClient.manualActive ? "hand.raised.fill" : "checkmark.shield.fill",
                     text: monitor.fanClient.manualActive ? "Manual" : "Automatic",
                     color: monitor.fanClient.manualActive ? .orange : .green),
        ]
        for fan in monitor.thermal.fans {
            out.append(HeroChip(icon: "fan.fill",
                                text: fan.rpm.map { "Fan \(fan.index + 1) \(Int($0)) RPM" }
                                    ?? "Fan \(fan.index + 1) —",
                                color: MP.fan))
        }
        if let t = monitor.thermal.cpuTemp {
            out.append(HeroChip(icon: "thermometer",
                                text: "CPU \(Format.temperature(celsius: t, fahrenheit: fahrenheit))",
                                color: MP.sensors))
        }
        return out
    }

    private var fansSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if monitor.thermal.fans.isEmpty {
                Card(title: "Fans", icon: "fan", accent: MP.fan, health: .unavailable) {
                    EmptyNote(icon: "fan.slash",
                              text: "No fans reported — this may be a fanless Mac, or fan data is unavailable.")
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 430), spacing: 14)], spacing: 14) {
                    ForEach(monitor.thermal.fans) { fan in fanCard(fan) }
                }
                ChartCard(title: "Fan 1 speed history", icon: "fan",
                          values: monitor.fanHistory.values, color: MP.fan, fixedMax: 6000,
                          format: { "\(Int($0)) RPM" })
            }
        }
    }

    private func fanCard(_ fan: FanReading) -> some View {
        let pct: Double? = {
            guard let rpm = fan.rpm, let mn = fan.minRPM, let mx = fan.maxRPM, mx > mn
            else { return nil }
            return (rpm - mn) / (mx - mn) * 100
        }()
        return Card(title: "Fan \(fan.index + 1)", icon: "fan.fill", accent: MP.fan,
                    health: fan.mode == 1 ? .elevated : .normal) {
            HStack(alignment: .center, spacing: 18) {
                RingGauge(percent: pct, color: MP.fan,
                          centerText: fan.rpm.map { "\(Int($0))" } ?? "—",
                          caption: "RPM now", size: 116)
                VStack(alignment: .leading, spacing: 8) {
                    Label(fan.mode == 0 ? "Automatic (macOS)"
                          : fan.mode == 1 ? "Manual override" : "Mode unknown",
                          systemImage: fan.mode == 1 ? "hand.raised.fill" : "checkmark.circle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(fan.mode == 1 ? .orange : .green)
                    DetailRow(label: "Range",
                              value: "\(fan.minRPM.map { "\(Int($0))" } ?? "—")–\(fan.maxRPM.map { "\(Int($0))" } ?? "—") RPM")
                    DetailRow(label: "Target",
                              value: fan.targetRPM.map { "\(Int($0)) RPM" } ?? "Unavailable")
                    if let pct {
                        BarRow(label: "Speed", percent: pct,
                               detail: Format.percent(pct), color: MP.fan)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: Fan control (mode selector + presets + per-fan sliders)

    private enum FanModeChoice { case automatic, manual }

    private var fanControlCard: some View {
        let client = monitor.fanClient
        return Card(title: "Fan control", icon: "fan.fill", accent: MP.fan,
                    health: client.manualActive ? .elevated
                        : client.isInstalled ? .normal : .unavailable) {
            switch client.state {
            case .unknown:
                Label("Checking fan helper…", systemImage: "hourglass")
                    .font(.callout.weight(.medium))
            case .notInstalled, .error:
                fanStatusBanner(manual: false,
                                text: "Automatic — macOS controls the fans",
                                sub: "Helper not installed, so manual control is unavailable.")
                Text("Changing fan speeds needs a small privileged helper daemon running as root; MacPulse itself cannot write to the SMC (verified on this Mac). Installing asks for your admin password in macOS's own dialog — MacPulse never sees it. The helper only sets speeds within each fan's reported min/max, refuses manual mode at critical temperatures, and restores automatic control when MacPulse quits, crashes, or the Mac sleeps.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Install Fan Helper…") { confirmInstall = true }
                    .buttonStyle(.borderedProminent).disabled(client.busy)
            case .installed(let manual, _):
                fanStatusBanner(manual: manual,
                                text: manual ? "Manual — you control the fans"
                                             : "Automatic — macOS controls the fans",
                                sub: manual ? "macOS will not adjust speeds until you return to Automatic."
                                            : "Helper installed and verified. Pick Manual below to take over.")
                modeSelector(manualActive: manual)
                if modeChoice == .manual {
                    suggestionBanner
                    presetGrid
                    ForEach(monitor.thermal.fans) { fan in fanSlider(fan) }
                    applyBar(manualActive: manual)
                }
                if manual {
                    Button {
                        client.returnToAutomatic()
                        modeChoice = .automatic
                        selectedPreset = nil
                    } label: {
                        Label("Return to Automatic", systemImage: "arrow.uturn.backward.circle.fill")
                            .font(.callout.weight(.bold))
                            .frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent).tint(.orange)
                    .disabled(client.busy)
                }
                HStack(spacing: 6) {
                    Image(systemName: "shield.checkered").foregroundStyle(.green)
                    Text("Safety: speeds clamp to each fan's own min/max · manual refused if CPU temp unknown or ≥100 °C · quitting, crashing or sleeping restores Automatic.")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Uninstall helper…") { confirmUninstall = true }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(.red)
                        .disabled(client.busy)
                }
            }
            if let message = client.lastMessage {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            client.refreshStatus()
            syncDraftFromFans()
            if let selectedPreset { applyPreset(selectedPreset) }
            if client.manualActive { modeChoice = .manual }
        }
        .onChange(of: client.manualActive) { _, manual in
            if manual { modeChoice = .manual }
        }
        .confirmationDialog("Install the MacPulse fan helper?",
                            isPresented: $confirmInstall) {
            Button("Install Helper") { client.installHelper() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS will ask for your admin password next. This installs a background daemon (com.prem.macpulse.fanhelper) that runs as root and can set fan speeds when MacPulse asks. It does nothing else, accepts commands only from MacPulse, and can be removed any time with Uninstall helper.")
        }
        .confirmationDialog("Uninstall the MacPulse fan helper?",
                            isPresented: $confirmUninstall) {
            Button("Uninstall Helper", role: .destructive) { client.uninstallHelper() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Fans return to automatic control and the helper daemon is removed. macOS will ask for your admin password.")
        }
        .confirmationDialog("Enable manual fan control?",
                            isPresented: $confirmApply) {
            Button("Apply Manual Speeds") {
                client.setFans(draftTargets)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(applySummary + "\n\nmacOS will no longer adjust the fans automatically while manual mode is active. Higher speeds are louder and use more power; lower speeds let the Mac run hotter. Return to Automatic hands control back — quitting MacPulse or sleeping the Mac also restores automatic.")
        }
    }

    private func fanStatusBanner(manual: Bool, text: String, sub: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: manual ? "hand.raised.fill" : "checkmark.shield.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(manual ? .orange : .green)
            VStack(alignment: .leading, spacing: 2) {
                Text(text).font(.headline)
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(manual ? "MANUAL" : "AUTOMATIC")
                .font(.caption2.weight(.heavy))
                .foregroundStyle(manual ? .orange : .green)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background((manual ? Color.orange : Color.green).opacity(0.14), in: Capsule())
        }
        .padding(12)
        .background((manual ? Color.orange : Color.green).opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder((manual ? Color.orange : Color.green).opacity(0.2)))
    }

    private func modeSelector(manualActive: Bool) -> some View {
        HStack(spacing: 10) {
            modeOption(.automatic, icon: "sparkles", title: "Automatic",
                       detail: "macOS decides — recommended",
                       manualActive: manualActive)
            modeOption(.manual, icon: "slider.horizontal.3", title: "Manual",
                       detail: "Presets + per-fan speeds",
                       manualActive: manualActive)
        }
    }

    private func modeOption(_ mode: FanModeChoice, icon: String, title: String,
                            detail: String, manualActive: Bool) -> some View {
        let selected = modeChoice == mode
        return Button {
            if mode == .automatic {
                if manualActive { monitor.fanClient.returnToAutomatic() }
                modeChoice = .automatic
                selectedPreset = nil
            } else {
                modeChoice = .manual
                syncDraftFromFans()
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(selected ? .white : MP.fan)
                    .frame(width: 36, height: 36)
                    .background(selected ? MP.fan : MP.fan.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.callout.weight(.bold))
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? MP.fan : .secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? MP.fan.opacity(0.1) : Color.primary.opacity(0.03),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(selected ? MP.fan.opacity(0.55) : Color.primary.opacity(0.08),
                              lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) fan mode\(selected ? ", selected" : "")")
    }

    private var suggestionBanner: some View {
        let temp = monitor.thermal.cpuTemp
        let suggested = FanSuggestion.preset(cpuTempCelsius: temp)
        return HStack(spacing: 10) {
            Image(systemName: "thermometer.medium")
                .foregroundStyle(MP.sensors)
            Text(FanSuggestion.message(cpuTempCelsius: temp))
                .font(.callout).foregroundStyle(.secondary)
            Spacer()
            if let suggested {
                Button("Use \(suggested.title)") { applyPreset(suggested) }
                    .buttonStyle(.bordered).controlSize(.small)
            }
        }
        .padding(10)
        .background(MP.sensors.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var presetGrid: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            ForEach(FanPreset.allCases, id: \.self) { preset in
                let selected = selectedPreset == preset
                Button { applyPreset(preset) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Image(systemName: presetIcon(preset))
                                .foregroundStyle(selected ? .white : MP.fan)
                            Text(preset.title).font(.callout.weight(.bold))
                                .foregroundStyle(selected ? .white : .primary)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark").font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        Text(preset.detail).font(.caption)
                            .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                        Text(presetRPMText(preset)).font(.caption2.monospacedDigit())
                            .foregroundStyle(selected ? .white.opacity(0.85) : .secondary)
                    }
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(selected
                        ? AnyShapeStyle(LinearGradient(colors: [MP.fan, MP.fan.opacity(0.7)],
                                                       startPoint: .topLeading, endPoint: .bottomTrailing))
                        : AnyShapeStyle(Color.primary.opacity(0.035)),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(selected ? MP.fan : Color.primary.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(preset.title) preset, \(preset.detail)")
            }
        }
    }

    private func presetIcon(_ preset: FanPreset) -> String {
        switch preset {
        case .quiet: return "speaker.slash.fill"
        case .balanced: return "scalemass.fill"
        case .performance: return "bolt.fill"
        case .max: return "wind"
        }
    }

    private func presetRPMText(_ preset: FanPreset) -> String {
        let parts = monitor.thermal.fans.compactMap { fan -> String? in
            guard let mn = fan.minRPM, let mx = fan.maxRPM else { return nil }
            return "\(Int(preset.rpm(min: mn, max: mx)))"
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " / ") + " RPM"
    }

    private func applyPreset(_ preset: FanPreset) {
        selectedPreset = preset
        for fan in monitor.thermal.fans {
            if let mn = fan.minRPM, let mx = fan.maxRPM {
                targetRPM[fan.index] = preset.rpm(min: mn, max: mx)
            }
        }
    }

    private func fanSlider(_ fan: FanReading) -> some View {
        Group {
            if let mn = fan.minRPM, let mx = fan.maxRPM, mx > mn {
                let draft = targetRPM[fan.index] ?? fan.targetRPM ?? fan.rpm ?? mn
                let pct = (draft - mn) / (mx - mn) * 100
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Label("Fan \(fan.index + 1)", systemImage: "fan.fill")
                            .font(.callout.weight(.bold)).foregroundStyle(MP.fan)
                        Text("now \(fan.rpm.map { "\(Int($0))" } ?? "—") RPM")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int(draft))")
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .monospacedDigit().foregroundStyle(MP.fan)
                        Text("RPM target · \(Int(pct))%")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 10) {
                        Image(systemName: "fan").font(.caption).foregroundStyle(.secondary)
                        Slider(value: Binding(
                            get: { targetRPM[fan.index] ?? fan.targetRPM ?? fan.rpm ?? mn },
                            set: { targetRPM[fan.index] = $0; selectedPreset = nil }),
                               in: mn...mx, step: 50)
                        .tint(MP.fan)
                        Image(systemName: "fan.fill").foregroundStyle(MP.fan)
                    }
                    HStack {
                        Text("Quiet \(Int(mn))").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        if let rpm = fan.rpm {
                            let delta = Int(draft - rpm)
                            Text(delta == 0 ? "same as now"
                                 : delta > 0 ? "+\(delta) RPM vs now" : "\(delta) RPM vs now")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(delta > 0 ? .orange : .secondary)
                        }
                        Spacer()
                        Text("Max \(Int(mx))").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(12)
                .background(.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Fan \(fan.index + 1) target \(Int(draft)) RPM, now \(fan.rpm.map { "\(Int($0))" } ?? "unknown") RPM")
            }
        }
    }

    private var draftTargets: [(index: Int, rpm: Double)] {
        monitor.thermal.fans.compactMap { fan in
            guard let mn = fan.minRPM, let mx = fan.maxRPM, mx > mn else { return nil }
            let rpm = min(max(targetRPM[fan.index] ?? fan.targetRPM ?? fan.rpm ?? mn, mn), mx)
            return (fan.index, rpm)
        }
    }

    private var applySummary: String {
        draftTargets.map { "Fan \($0.index + 1): \(Int($0.rpm)) RPM" }
            .joined(separator: "\n")
            + (selectedPreset.map { "\nPreset: \($0.title)" } ?? "\nCustom speeds")
    }

    private func applyBar(manualActive: Bool) -> some View {
        HStack(spacing: 10) {
            Text(selectedPreset.map { "\($0.title) preset selected" } ?? "Custom speeds")
                .font(.callout.weight(.medium)).foregroundStyle(.secondary)
            Spacer()
            Button {
                syncDraftFromFans()
                selectedPreset = nil
            } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                .buttonStyle(.bordered)
            Button {
                confirmApply = true
            } label: {
                Label(manualActive ? "Update Manual Speeds" : "Apply Manual Speeds",
                      systemImage: "fan.fill")
                    .font(.callout.weight(.bold)).padding(.vertical, 2)
            }
            .buttonStyle(.borderedProminent).tint(MP.fan)
            .disabled(monitor.fanClient.busy || draftTargets.isEmpty)
        }
    }

    private func syncDraftFromFans() {
        for fan in monitor.thermal.fans where targetRPM[fan.index] == nil {
            targetRPM[fan.index] = fan.targetRPM ?? fan.rpm ?? fan.minRPM
        }
    }
}


// MARK: - Processes

struct ProcessesView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    @State private var search = ""
    @State private var sortByCPU = true
    @State private var pendingQuit: ProcessInfoRow?
    @State private var quitError: String?
    /// Sorted/filtered rows are cached and recomputed only when the
    /// process list, search, or sort changes — previously `rows` was a
    /// computed property re-sorting ~700 rows several times per render,
    /// and renders happen on every 2 s tick.
    @State private var rows: [ProcessInfoRow] = []
    private func recomputeRows() {
        let filtered = search.isEmpty ? monitor.processes
            : monitor.processes.filter { $0.name.localizedCaseInsensitiveContains(search) }
        rows = filtered.sorted {
            sortByCPU ? ($0.cpuPercent ?? -1) > ($1.cpuPercent ?? -1)
                      : $0.memoryBytes > $1.memoryBytes
        }
    }
    var body: some View {
        Group {
            if embedded { embeddedContent } else { appContent }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Processes")
        .onAppear { recomputeRows() }
        .onChange(of: monitor.processSampleID) { _, _ in recomputeRows() }
        .onChange(of: search) { _, _ in recomputeRows() }
        .onChange(of: sortByCPU) { _, _ in recomputeRows() }
        .alert("Could not quit process", isPresented: Binding(
            get: { quitError != nil }, set: { if !$0 { quitError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(quitError ?? "") }
        .confirmationDialog("Quit \(pendingQuit?.name ?? "")?",
                            isPresented: Binding(get: { pendingQuit != nil },
                                                 set: { if !$0 { pendingQuit = nil } })) {
            Button("Quit Process", role: .destructive) {
                if let p = pendingQuit {
                    // Identity-verified quit: refuses if the PID was
                    // reused, and surfaces permission/other failures.
                    if let failure = ProcessQuit.quit(pid: p.pid,
                                                      expectedStart: p.startTime) {
                        quitError = "\(p.name) (PID \(p.pid)): \(failure.message)"
                    }
                }
                pendingQuit = nil
            }
            Button("Cancel", role: .cancel) { pendingQuit = nil }
        } message: {
            Text("Sends a normal quit signal (SIGTERM). Unsaved work in that app may be lost.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 16) {
            HeroHeader(icon: "list.bullet.rectangle.fill", title: "Processes",
                       subtitle: "Everything running on this Mac, live",
                       value: "\(monitor.processes.count)", valueCaption: "processes",
                       accent: MP.processes,
                       chips: [
                        HeroChip(icon: "cpu",
                                 text: "CPU \(Format.percent(monitor.cpu.totalPercent))", color: MP.cpu),
                        HeroChip(icon: "memorychip",
                                 text: "Memory \(Format.percent(monitor.memory.usedPercent))", color: MP.memory),
                        HeroChip(icon: "flame.fill",
                                 text: monitor.topCPU.first.map { "Top \($0.name)" } ?? "—",
                                 color: MP.processes),
                       ])
            TileGrid {
                StatTile(icon: "flame.fill", label: "Top CPU",
                         value: monitor.topCPU.first.map { Format.percent1($0.cpuPercent) } ?? "—",
                         sub: monitor.topCPU.first?.name ?? "Collecting…", accent: MP.processes)
                StatTile(icon: "memorychip", label: "Top memory",
                         value: monitor.topMemory.first.map { Format.bytes($0.memoryBytes) } ?? "—",
                         sub: monitor.topMemory.first?.name ?? "Collecting…", accent: MP.memory)
                StatTile(icon: "cpu", label: "Total CPU",
                         value: Format.percent1(monitor.cpu.totalPercent),
                         sub: "\(monitor.system.cores) cores", accent: MP.cpu)
                StatTile(icon: "list.bullet", label: "Showing",
                         value: "\(rows.count)",
                         sub: search.isEmpty ? "all processes" : "matching “\(search)”",
                         accent: .indigo)
            }
        }
    }

    private var compactHeader: some View {
        HeroHeader(icon: "list.bullet.rectangle.fill", title: "Processes",
                   subtitle: "Everything running on this Mac, live · top CPU \(monitor.topCPU.first.map { "\($0.name) \(Format.percent1($0.cpuPercent))" } ?? "—") · top memory \(monitor.topMemory.first.map { "\($0.name) \(Format.bytes($0.memoryBytes))" } ?? "—")",
                   value: "\(monitor.processes.count)", valueCaption: "processes",
                   accent: MP.processes,
                   chips: [
                    HeroChip(icon: "cpu",
                             text: "CPU \(Format.percent(monitor.cpu.totalPercent))", color: MP.cpu),
                    HeroChip(icon: "memorychip",
                             text: "Memory \(Format.percent(monitor.memory.usedPercent))", color: MP.memory),
                   ])
    }

    private var appContent: some View {
        VStack(spacing: 0) {
            // Compact header: the table is the point of this page, so the
            // hero no longer takes a third of the window.
            compactHeader.padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 4)
            HStack {
                PillPicker(selection: $sortByCPU, options: [
                    (true, "CPU"), (false, "Memory"),
                ], accent: MP.processes)
                Spacer()
                Text("\(rows.count) processes · click ✕ to quit (asks first)")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(.horizontal, 20).padding(.vertical, 10)
            // Equatable wrapper: rows only change on the ~10 s process
            // sample, so the NSTableView is not re-diffed on every
            // 2 s tick (profiled: table updates + CA commits dominated
            // Processes-screen CPU).
            ProcessTable(rows: rows) { pendingQuit = $0 }
                .equatable()
        }
        .searchable(text: $search, prompt: "Search processes")
    }

    private var embeddedContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Card(title: "Top processes by CPU", icon: "flame", accent: MP.processes) {
                ProcessRows(rows: Array(rows.prefix(14)),
                            metric: { Format.percent1($0.cpuPercent) },
                            fraction: { ($0.cpuPercent ?? 0) / max(rows.first?.cpuPercent ?? 1, 1) },
                            accent: MP.processes)
            }
        }.padding(20)
    }

    private func loadColor(_ row: ProcessInfoRow) -> Color {
        let cpu = row.cpuPercent ?? 0
        return cpu >= 50 ? .red : cpu >= 20 ? .orange : cpu >= 5 ? .yellow : .green
    }
}


/// The process table isolated as an Equatable view: SwiftUI skips
/// re-rendering (and NSTableView re-diffing ~480 rows) while `rows`
/// is unchanged between process samples.
private struct ProcessTable: View, Equatable {
    let rows: [ProcessInfoRow]
    let onQuit: (ProcessInfoRow) -> Void
    nonisolated static func == (lhs: ProcessTable, rhs: ProcessTable) -> Bool {
        lhs.rows == rhs.rows
    }
    var body: some View {
        Table(rows) {
            TableColumn("Name") { row in
                HStack(spacing: 8) {
                    Circle().fill(loadColor(row)).frame(width: 8, height: 8)
                    Text(row.name).lineLimit(1)
                }
            }
            TableColumn("PID") { Text(String($0.pid)).monospacedDigit()
                .foregroundStyle(.secondary) }.width(64)
            TableColumn("CPU") { row in
                HStack(spacing: 8) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.primary.opacity(0.08))
                            Capsule().fill(MP.processes)
                                .frame(width: max(geo.size.width
                                    * CGFloat(min((row.cpuPercent ?? 0) / 100, 1)), 3))
                        }
                    }.frame(width: 56, height: 6)
                    Text(Format.percent1(row.cpuPercent)).monospacedDigit()
                        .fontWeight(.semibold)
                }
            }.width(140)
            TableColumn("Memory") { Text(Format.bytes($0.memoryBytes)).monospacedDigit() }
                .width(96)
            TableColumn("Threads") { Text(String($0.threads)).monospacedDigit()
                .foregroundStyle(.secondary) }.width(72)
            TableColumn("") { row in
                Button(role: .destructive) { onQuit(row) } label: {
                    Image(systemName: "xmark.circle")
                }
                .buttonStyle(.borderless)
                .disabled(row.pid <= 1 || row.pid == ProcessInfo.processInfo.processIdentifier)
                .help("Quit \(row.name) (asks first)")
                .accessibilityLabel("Quit \(row.name), PID \(row.pid)")
            }.width(36)
        }
    }
    private func loadColor(_ row: ProcessInfoRow) -> Color {
        let cpu = row.cpuPercent ?? 0
        return cpu >= 50 ? .red : cpu >= 20 ? .orange : cpu >= 5 ? .yellow : .green
    }
}

// MARK: - Alerts & History

struct AlertsView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    @State private var confirmClearAlerts = false
    @State private var confirmClearHistory = false
    @State private var rangeHours = 1.0
    @State private var exportMessage: String? = nil
    /// Cached range filter: history can hold tens of thousands of
    /// samples and `ranged` was recomputed several times per render.
    @State private var ranged: [MetricSample] = []
    private func recomputeRanged() {
        ranged = HistoryLogic.inRange(monitor.historySamples, now: Date(), hours: rangeHours)
    }

    var body: some View {
        DetailPage(embedded: embedded, title: "Alerts & History") {
            HeroHeader(icon: "bell.fill", title: "Alerts & History",
                       subtitle: monitor.paused ? "Monitoring paused — alerts are not being evaluated"
                           : monitor.overallStatus == .notEnoughData ? "Not enough data yet to judge"
                           : monitor.overallStatus == .stale ? "Data may be stale"
                           : monitor.alerts.isEmpty ? "Everything looks normal right now"
                           : "\(monitor.alerts.count) thing(s) need attention",
                       value: "\(monitor.alertHistory.count)",
                       valueCaption: "alerts fired (kept history)", accent: MP.processes,
                       health: monitor.overallStatus == .normal ? .normal
                           : monitor.overallStatus == .needsAttention ? .elevated : .unavailable,
                       chips: [
                        HeroChip(icon: "clock.arrow.circlepath",
                                 text: "\(ranged.count) samples in range", color: MP.cpu),
                        HeroChip(icon: "internaldrive",
                                 text: "Keeping \(Int(monitor.retentionHours))h", color: MP.storage),
                        HeroChip(icon: "lock.shield.fill", text: "Stored only on this Mac",
                                 color: .green),
                       ])
            if !monitor.alerts.isEmpty {
                Card(title: "Needs attention now", icon: "exclamationmark.triangle.fill",
                     accent: .orange, health: .elevated) {
                    ForEach(Array(monitor.alerts.enumerated()), id: \.offset) { _, alert in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: alert.health.icon)
                                .foregroundStyle(alert.health.color)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(alert.title).font(.callout.weight(.semibold))
                                Text(alert.detail).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            historySection
            Card(title: "Alert history", icon: "bell", accent: MP.processes,
                 health: monitor.alertHistory.isEmpty ? .normal : .elevated) {
                if monitor.alertHistory.isEmpty {
                    EmptyNote(icon: "checkmark.seal.fill",
                              text: "No alerts have fired. Thresholds are in Settings → Alerts; notifications are only requested when the first alert fires.")
                }
                ForEach(Array(monitor.alertHistory.prefix(30).enumerated()), id: \.element.id) { i, alert in
                    HStack(alignment: .top, spacing: 11) {
                        Image(systemName: "bell.badge.fill")
                            .foregroundStyle(.orange)
                            .frame(width: 30, height: 30)
                            .background(Color.orange.opacity(0.13),
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text(alert.title).font(.callout.weight(.semibold))
                                Spacer()
                                Text(alert.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(alert.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 4)
                    if i < min(monitor.alertHistory.count, 30) - 1 { Divider().opacity(0.45) }
                }
                if !monitor.alertHistory.isEmpty {
                    Button("Clear alert history…", role: .destructive) { confirmClearAlerts = true }
                }
            }
        }
        .onAppear { recomputeRanged() }
        .onChange(of: rangeHours) { _, _ in recomputeRanged() }
        .onChange(of: monitor.historySamples.count) { _, _ in recomputeRanged() }
        .confirmationDialog("Clear alert history?", isPresented: $confirmClearAlerts) {
            Button("Clear", role: .destructive) { monitor.clearAlertHistory() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Clear all recorded history?", isPresented: $confirmClearHistory) {
            Button("Clear History", role: .destructive) { monitor.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Stored metric samples on this Mac will be deleted. This cannot be undone.")
        }
        .alert("Export", isPresented: Binding(get: { exportMessage != nil },
                                              set: { if !$0 { exportMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(exportMessage ?? "") }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card(title: "History range", icon: "clock.arrow.circlepath", accent: MP.cpu) {
                HStack(spacing: 14) {
                    PillPicker(selection: $rangeHours, options: [
                        (0.25, "15 min"), (1.0, "1 hour"), (6.0, "6 hours"), (24.0, "24 hours"),
                    ], accent: MP.cpu)
                    Spacer()
                    Text("\(ranged.count) samples · keeping \(Int(monitor.retentionHours))h")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("Missing samples are gaps (app closed/paused or sensor unavailable) — never interpolated or shown as zero.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ChartCard(title: "CPU % history", icon: "cpu",
                      values: ranged.compactMap(\.cpuPercent), color: MP.cpu, fixedMax: 100,
                      format: { Format.percent($0) })
            ChartCard(title: "CPU temperature history", icon: "thermometer",
                      values: ranged.compactMap(\.cpuTempCelsius), color: MP.sensors,
                      format: { Format.temperature(celsius: $0, fahrenheit: false) })
            ChartCard(title: "Memory % history", icon: "memorychip",
                      values: ranged.compactMap(\.memoryPercent), color: MP.memory, fixedMax: 100,
                      format: { Format.percent($0) })
            Card(title: "Export", icon: "square.and.arrow.up", accent: .indigo) {
                HStack(spacing: 10) {
                    Button { export(format: "csv") } label: {
                        Label("Export CSV…", systemImage: "tablecells")
                    }.buttonStyle(.borderedProminent)
                    Button { export(format: "json") } label: {
                        Label("Export JSON…", systemImage: "curlybraces")
                    }.buttonStyle(.bordered)
                    Spacer()
                    Button("Clear History…", role: .destructive) { confirmClearHistory = true }
                }
                Text("Export contains only metric samples (timestamps, CPU/memory %, CPU temperature, fan RPM, GPU %, network rates, battery %). No process names, hostnames, IPs, or serial numbers.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func export(format: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "macpulse-history.\(format)"
        panel.allowedContentTypes = [format == "csv" ? .commaSeparatedText : .json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let text = format == "csv" ? Exporter.csv(ranged) : Exporter.json(ranged)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            exportMessage = "Exported \(ranged.count) samples to \(url.lastPathComponent)."
        } catch {
            exportMessage = "Export failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - System

struct SystemView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    @State private var copied = false
    var body: some View {
        let s = monitor.system
        DetailPage(embedded: embedded, title: "System") {
            HeroHeader(icon: "desktopcomputer", title: s.model,
                       subtitle: "\(s.cpuName) · \(s.osVersion)",
                       value: Format.duration(seconds: s.uptime), valueCaption: "uptime",
                       accent: .gray,
                       chips: [
                        HeroChip(icon: "cpu", text: "\(s.cores) cores", color: MP.cpu),
                        HeroChip(icon: "memorychip", text: "\(Format.bytes(s.memoryTotal)) RAM",
                                 color: MP.memory),
                        HeroChip(icon: "battery.75",
                                 text: monitor.battery.present
                                     ? "Battery \(Format.percent(monitor.battery.percent))" : "Desktop",
                                 color: MP.battery),
                       ])
            TileGrid {
                StatTile(icon: "desktopcomputer", label: "Model", value: s.model,
                         sub: s.hostname, accent: .gray)
                StatTile(icon: "cpu", label: "Processor", value: shortCPU(s.cpuName),
                         sub: "\(s.cores) logical cores", accent: MP.cpu)
                StatTile(icon: "memorychip", label: "Memory", value: Format.bytes(s.memoryTotal),
                         sub: "\(Format.percent(monitor.memory.usedPercent)) used now",
                         accent: MP.memory)
                StatTile(icon: "apple.logo", label: "macOS", value: shortOS(s.osVersion),
                         sub: s.osVersion, accent: .indigo)
                StatTile(icon: "internaldrive", label: "Storage free",
                         value: Format.bytes(monitor.volumes.first?.free),
                         sub: monitor.volumes.first?.name ?? "—", accent: MP.storage)
                StatTile(icon: "clock.fill", label: "Uptime",
                         value: Format.duration(seconds: s.uptime),
                         sub: "since last restart", accent: .teal)
            }
            Card(title: "This Mac", icon: "info.circle.fill", accent: .gray) {
                DetailRow(label: "Model", value: s.model)
                Divider().opacity(0.45)
                DetailRow(label: "Processor", value: s.cpuName)
                Divider().opacity(0.45)
                DetailRow(label: "Cores", value: String(s.cores))
                Divider().opacity(0.45)
                DetailRow(label: "Memory", value: Format.bytes(s.memoryTotal))
                Divider().opacity(0.45)
                DetailRow(label: "macOS", value: s.osVersion)
                Divider().opacity(0.45)
                DetailRow(label: "Hostname", value: s.hostname)
                Divider().opacity(0.45)
                DetailRow(label: "Uptime", value: Format.duration(seconds: s.uptime))
                Button {
                    let text = "\(s.model) · \(s.cpuName) · \(s.cores) cores · \(Format.bytes(s.memoryTotal)) RAM · \(s.osVersion)"
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copied!" : "Copy system summary",
                          systemImage: copied ? "checkmark.circle.fill" : "doc.on.doc")
                }.buttonStyle(.borderedProminent)
            }
            Card(title: "How MacPulse reads hardware", icon: "lock.shield.fill", accent: .green) {
                note("cpu", MP.cpu, "CPU / memory / processes",
                     "Mach host statistics and libproc — the same sources Activity Monitor uses.")
                note("thermometer", MP.sensors, "Temperatures",
                     "SMC via an undocumented interface (no public API exists). Absent or implausible readings are hidden, never invented. See the Sensors tab.")
                note("display", MP.gpu, "GPU",
                     "IOAccelerator statistics. If a driver reports no utilization, the UI says unavailable instead of guessing.")
                note("heart.text.square.fill", .green, "Drive health",
                     "SMART via diskutil every ~5 minutes.")
                note("fan.fill", MP.fan, "Fan control",
                     monitor.fanClient.statusSummary)
                note("lock.shield.fill", .indigo, "Privacy",
                     "Local-first: no accounts, no analytics, no network calls. History stays on this Mac.")
            }
        }
    }
    private func note(_ icon: String, _ color: Color, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon).foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.13),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.semibold))
                Text(text).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }.padding(.vertical, 3)
    }
    private func shortCPU(_ name: String) -> String {
        // "Intel(R) Core(TM) i9-9880H CPU @ 2.30GHz" → "i9-9880H"
        for token in name.split(separator: " ") where token.contains("-") && token.count > 3 {
            return String(token)
        }
        return name
    }
    private func shortOS(_ version: String) -> String {
        // "Version 26.5.2 (Build …)" → "26.5.2"
        let parts = version.split(separator: " ")
        return parts.count > 1 ? String(parts[1]) : version
    }
}

/// Custom pill selector — prettier than segmented Picker and renders in
/// ImageRenderer snapshots (segmented Picker shows a placeholder there).
struct PillPicker<Value: Hashable>: View {
    @Binding var selection: Value
    var options: [(Value, String)]
    var accent: Color = .accentColor
    var body: some View {
        HStack(spacing: 3) {
            ForEach(options.indices, id: \.self) { i in
                let (value, label) = options[i]
                Button {
                    selection = value
                } label: {
                    Text(label).font(.callout.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .foregroundStyle(selection == value ? Color.white : Color.primary)
                        .background(selection == value ? accent : Color.clear, in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(.primary.opacity(0.07), in: Capsule())
    }
}
