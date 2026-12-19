import SwiftUI
import UniformTypeIdentifiers
import MacPulseCore

// MARK: - Sensors & Fans

struct SensorsView: View {
    @EnvironmentObject var monitor: Monitor
    @AppStorage("useFahrenheit") private var fahrenheit = false
    @State private var confirmFanInfo = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !monitor.thermal.smcAvailable {
                    Card(title: "Sensors unavailable", icon: "thermometer",
                         health: .unavailable) {
                        Text("The SMC (system management controller) could not be opened on this Mac, so temperature and fan readings are unavailable. MacPulse will not guess these values.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    fansCard
                    sensorsCard
                }
                fanControlCard
                Text("Temperatures and fan speeds come from the SMC via an undocumented interface (no public API exists). Labels follow conventional SMC key naming; readings that are absent or implausible on this Mac are hidden, never invented.")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(18)
        }.navigationTitle("Sensors & Fans")
    }

    private var fansCard: some View {
        Card(title: "Fans", icon: "fan",
             health: monitor.thermal.fans.isEmpty ? .unavailable : .normal) {
            if monitor.thermal.fans.isEmpty {
                Text("No fans reported — this may be a fanless Mac, or fan data is unavailable.")
                    .foregroundStyle(.secondary)
            }
            ForEach(monitor.thermal.fans) { fan in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text("Fan \(fan.index + 1)").font(.callout.weight(.medium))
                        Spacer()
                        Text(fan.rpm.map { "\(Int($0)) RPM" } ?? "Unavailable")
                            .font(.title3.weight(.semibold).monospacedDigit())
                    }
                    if let rpm = fan.rpm, let mn = fan.minRPM, let mx = fan.maxRPM, mx > mn {
                        BarRow(label: "Speed", percent: (rpm - mn) / (mx - mn) * 100,
                               detail: "min \(Int(mn)) · max \(Int(mx)) RPM", color: .cyan)
                    }
                    Text("Mode: \(fan.mode == 0 ? "Automatic (macOS)" : fan.mode == 1 ? "Manual" : "Unknown")\(fan.targetRPM.map { " · target \(Int($0)) RPM" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Sparkline(values: monitor.fanHistory.values, color: .cyan).frame(height: 40)
            Text("Fan 1 speed history").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var sensorsCard: some View {
        Card(title: "Temperatures", icon: "thermometer",
             health: (monitor.thermal.hottest?.celsius ?? 0) >= monitor.alertConfig.temperatureCelsius
                ? .high : .normal) {
            if let hottest = monitor.thermal.hottest {
                BigValue(value: Format.temperature(celsius: hottest.celsius, fahrenheit: fahrenheit),
                         caption: "Hottest: \(hottest.label)")
            }
            Sparkline(values: monitor.tempHistory.values, color: .red).frame(height: 44)
            Text("CPU temperature history").font(.caption).foregroundStyle(.secondary)
            ForEach(monitor.thermal.sensors) { sensor in
                HStack {
                    Text(sensor.label)
                    Text(sensor.key).font(.caption.monospaced()).foregroundStyle(.tertiary)
                    Spacer()
                    Text(Format.temperature(celsius: sensor.celsius, fahrenheit: fahrenheit))
                        .monospacedDigit()
                        .foregroundStyle(sensor.celsius >= 90 ? .red
                                         : sensor.celsius >= 75 ? .orange : .primary)
                }.font(.callout)
            }
            if let at = monitor.thermal.sampledAt {
                Text("Sampled \(at.formatted(date: .omitted, time: .standard)) · warning threshold \(Format.temperature(celsius: monitor.alertConfig.temperatureCelsius, fahrenheit: fahrenheit)) (Settings → Alerts)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var fanControlCard: some View {
        Card(title: "Manual fan control", icon: "fan.badge.minus", health: .unavailable) {
            Label("Disabled — not verified safe on this Mac yet",
                  systemImage: "lock.shield").font(.callout.weight(.medium))
            Text("macOS controls the fans automatically and thermal protections stay fully in charge. Manual control needs a privileged helper running as root; an unprivileged SMC write was tested on this Mac and is rejected, so MacPulse cannot change fan speeds by itself. Installing a helper requires your admin password and explicit approval — MacPulse will never ask for it in chat or simulate control.")
                .font(.callout).foregroundStyle(.secondary)
            Button("How fan control would work…") { confirmFanInfo = true }
        }
        .alert("Manual fan control", isPresented: $confirmFanInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A future helper (installed by you with admin approval) would: clamp speeds to each fan's reported min/max, refuse manual mode at critical temperatures, restore automatic control on quit/sleep/helper failure where possible, and verify every change by reading the fan back. Until that helper exists and is verified on this exact Mac, control stays disabled. See docs/FAN-CONTROL.md in the repo.")
        }
    }
}

// MARK: - GPU

struct GPUView: View {
    @EnvironmentObject var monitor: Monitor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if monitor.gpus.isEmpty {
                    Card(title: "GPU unavailable", icon: "gpu", health: .unavailable) {
                        Text("No GPU accelerator reported statistics on this Mac.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(monitor.gpus) { gpu in
                    Card(title: gpu.name, icon: "gpu",
                         health: gpu.utilizationPercent == nil ? .unavailable : .normal) {
                        if let util = gpu.utilizationPercent {
                            BigValue(value: Format.percent(util), caption: "Utilization")
                            BarRow(label: "Utilization", percent: util,
                                   detail: Format.percent1(util), color: .pink)
                        } else {
                            Text("Utilization: Unavailable — this GPU driver does not report a utilization percentage. MacPulse shows memory figures instead of guessing.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                        if let used = gpu.vramUsedBytes {
                            detailRow("Video memory in use",
                                      "\(Format.bytes(used))\(gpu.vramTotalBytes.map { " of \(Format.bytes($0))" } ?? "")")
                        }
                        if let sys = gpu.systemMemoryUsedBytes {
                            detailRow("System memory in use by GPU", Format.bytes(sys))
                        }
                    }
                }
                Card(title: "GPU history", icon: "chart.line.uptrend.xyaxis") {
                    Sparkline(values: monitor.gpuHistory.values, color: .pink, fixedMax: 100)
                        .frame(height: 60)
                    Text("Highest reported GPU utilization. Gaps mean no GPU reported utilization — they are not zeros.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.padding(18)
        }.navigationTitle("GPU")
    }
    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack { Text(label).foregroundStyle(.secondary); Spacer(); Text(value).monospacedDigit() }
            .font(.callout)
    }
}

// MARK: - Alerts & History

struct AlertsView: View {
    @EnvironmentObject var monitor: Monitor
    @State private var confirmClearAlerts = false
    @State private var confirmClearHistory = false
    @State private var rangeHours = 1.0
    @State private var exportMessage: String? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Card(title: "Alert history", icon: "bell",
                     health: monitor.alertHistory.isEmpty ? .normal : .elevated) {
                    if monitor.alertHistory.isEmpty {
                        Text("No alerts have fired. Thresholds are in Settings → Alerts; notifications are only requested when the first alert fires.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(monitor.alertHistory.prefix(30)) { alert in
                        VStack(alignment: .leading, spacing: 1) {
                            HStack {
                                Text(alert.title).font(.callout.weight(.medium))
                                Spacer()
                                Text(alert.date.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Text(alert.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if !monitor.alertHistory.isEmpty {
                        Button("Clear alert history…", role: .destructive) { confirmClearAlerts = true }
                    }
                }
                historyCard
            }.padding(18)
        }
        .navigationTitle("Alerts & History")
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

    private var ranged: [MetricSample] {
        HistoryLogic.inRange(monitor.historySamples, now: Date(), hours: rangeHours)
    }

    private var historyCard: some View {
        Card(title: "History", icon: "clock.arrow.circlepath") {
            HStack {
                Picker("Range", selection: $rangeHours) {
                    Text("15 min").tag(0.25)
                    Text("1 hour").tag(1.0)
                    Text("6 hours").tag(6.0)
                    Text("24 hours").tag(24.0)
                }.pickerStyle(.segmented).frame(width: 340)
                Spacer()
                Text("\(ranged.count) samples · keeping \(Int(monitor.retentionHours))h")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("CPU %").font(.caption).foregroundStyle(.secondary)
            Sparkline(values: ranged.compactMap(\.cpuPercent), color: .blue, fixedMax: 100)
                .frame(height: 60)
            Text("CPU temperature °C").font(.caption).foregroundStyle(.secondary)
            Sparkline(values: ranged.compactMap(\.cpuTempCelsius), color: .red)
                .frame(height: 60)
            Text("Missing samples are gaps (app closed/paused or sensor unavailable) — never interpolated or shown as zero.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Export CSV…") { export(format: "csv") }
                Button("Export JSON…") { export(format: "json") }
                Spacer()
                Button("Clear History…", role: .destructive) { confirmClearHistory = true }
            }
            Text("Export contains only the metric samples above (timestamps, CPU/memory %, CPU temperature, fan RPM, GPU %, network rates, battery %). No process names, hostnames, IPs, or serial numbers.")
                .font(.caption).foregroundStyle(.secondary)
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
