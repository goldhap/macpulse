import SwiftUI
import UniformTypeIdentifiers
import MacPulseCore

// MARK: - Sensors & Fans

struct SensorsView: View {
    var embedded = false
    @EnvironmentObject var monitor: Monitor
    @AppStorage("useFahrenheit") private var fahrenheit = false
    @State private var confirmInstall = false
    @State private var confirmUninstall = false
    @State private var pendingManual: (fan: Int, rpm: Double)? = nil
    @State private var targetRPM: [Int: Double] = [:]

    var body: some View {
        Group { if embedded { content } else { ScrollView { content } } }
            .navigationTitle("Sensors & Fans")
    }
    private var content: some View {
            VStack(alignment: .leading, spacing: 14) {
                if !monitor.thermal.smcAvailable {
                    Card(title: "Sensors unavailable", icon: "thermometer", accent: MP.sensors,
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
    }

    private var fansCard: some View {
        Card(title: "Fans", icon: "fan", accent: MP.fan,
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
                               detail: "min \(Int(mn)) · max \(Int(mx)) RPM", color: MP.fan)
                    }
                    Text("Mode: \(fan.mode == 0 ? "Automatic (macOS)" : fan.mode == 1 ? "Manual" : "Unknown")\(fan.targetRPM.map { " · target \(Int($0)) RPM" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Sparkline(values: monitor.fanHistory.values, color: MP.fan, fixedMax: 6000).frame(height: 40)
            Text("Fan 1 speed history").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var sensorsCard: some View {
        Card(title: "Temperatures", icon: "thermometer", accent: MP.sensors,
             health: (monitor.thermal.hottest?.celsius ?? 0) >= monitor.alertConfig.temperatureCelsius
                ? .high : .normal) {
            if let hottest = monitor.thermal.hottest {
                BigValue(value: Format.temperature(celsius: hottest.celsius, fahrenheit: fahrenheit),
                         caption: "Hottest: \(hottest.label)")
            }
            Sparkline(values: monitor.tempHistory.values, color: MP.sensors, fixedMax: 100).frame(height: 44)
            Text("CPU temperature history").font(.caption).foregroundStyle(.secondary)
            ForEach(monitor.thermal.sensors) { sensor in
                HStack {
                    Text(sensor.label)
                    Text(sensor.key).font(.caption.monospaced()).foregroundStyle(.tertiary)
                    Spacer()
                    Text(Format.temperature(celsius: sensor.celsius, fahrenheit: fahrenheit))
                        .font(.callout.weight(.semibold).monospacedDigit())
                        .foregroundStyle(sensor.celsius >= 90 ? .red
                                         : sensor.celsius >= 75 ? .orange : .primary)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background((sensor.celsius >= 90 ? Color.red
                                     : sensor.celsius >= 75 ? Color.orange : Color.primary)
                                    .opacity(0.08), in: Capsule())
                }.font(.callout)
            }
            if let at = monitor.thermal.sampledAt {
                Text("Sampled \(at.formatted(date: .omitted, time: .standard)) · warning threshold \(Format.temperature(celsius: monitor.alertConfig.temperatureCelsius, fahrenheit: fahrenheit)) (Settings → Alerts)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var fanControlCard: some View {
        let client = monitor.fanClient
        return Card(title: "Manual fan control", icon: "fan.badge.minus", accent: MP.fan,
                    health: client.manualActive ? .elevated
                        : client.isInstalled ? .normal : .unavailable) {
            switch client.state {
            case .unknown:
                Label("Checking fan helper…", systemImage: "hourglass")
                    .font(.callout.weight(.medium))
            case .notInstalled, .error:
                Label("Helper not installed — fans are automatic (macOS)",
                      systemImage: "lock.shield").font(.callout.weight(.medium))
                Text("Changing fan speeds needs a small privileged helper daemon running as root; MacPulse itself cannot write to the SMC (verified on this Mac). Installing it asks for your admin password in macOS's own dialog — MacPulse never sees it. The helper only sets fan speeds within each fan's reported min/max, refuses manual mode at critical temperatures, and restores automatic control when MacPulse quits, crashes, or the Mac sleeps.")
                    .font(.callout).foregroundStyle(.secondary)
                Button("Install Fan Helper…") { confirmInstall = true }
                    .disabled(client.busy)
            case .installed(let manual, let status):
                if manual {
                    Label("Manual control ACTIVE — macOS automatic control is overridden",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(.orange)
                    Button("Return to Automatic") { client.returnToAutomatic() }
                        .buttonStyle(.borderedProminent).disabled(client.busy)
                } else {
                    Label("Helper installed — fans are automatic (macOS)",
                          systemImage: "checkmark.shield").font(.callout.weight(.medium))
                }
                Text(status).font(.caption.monospaced()).foregroundStyle(.secondary)
                ForEach(monitor.thermal.fans) { fan in
                    if let mn = fan.minRPM, let mx = fan.maxRPM, mx > mn {
                        HStack {
                            Text("Fan \(fan.index + 1)").font(.callout.weight(.medium))
                            Slider(value: Binding(
                                get: { targetRPM[fan.index] ?? fan.targetRPM ?? mn },
                                set: { targetRPM[fan.index] = $0 }),
                                   in: mn...mx, step: 50)
                            Text("\(Int(targetRPM[fan.index] ?? fan.targetRPM ?? mn)) RPM")
                                .font(.callout.monospacedDigit()).frame(width: 90, alignment: .trailing)
                            Button("Set") {
                                pendingManual = (fan.index,
                                                 targetRPM[fan.index] ?? fan.targetRPM ?? mn)
                            }.disabled(client.busy)
                        }
                        Text("Range \(Int(mn))–\(Int(mx)) RPM (fan's own reported limits; the helper clamps to this)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("Manual mode is refused if CPU temperature is unknown or ≥100 °C. Quitting MacPulse, a crash, or sleep restores automatic control.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Uninstall Fan Helper…", role: .destructive) { confirmUninstall = true }
                    .disabled(client.busy)
            }
            if let message = client.lastMessage {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
        .onAppear { client.refreshStatus() }
        .confirmationDialog("Install the MacPulse fan helper?",
                            isPresented: $confirmInstall) {
            Button("Install Helper") { client.installHelper() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("macOS will ask for your admin password next. This installs a background daemon (com.prem.macpulse.fanhelper) that runs as root and can set fan speeds when MacPulse asks. It does nothing else, accepts commands only from MacPulse, and can be removed any time with Uninstall Fan Helper.")
        }
        .confirmationDialog("Uninstall the MacPulse fan helper?",
                            isPresented: $confirmUninstall) {
            Button("Uninstall Helper", role: .destructive) { client.uninstallHelper() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Fans return to automatic control and the helper daemon is removed. macOS will ask for your admin password.")
        }
        .confirmationDialog("Enable manual fan control?",
                            isPresented: Binding(get: { pendingManual != nil },
                                                 set: { if !$0 { pendingManual = nil } })) {
            Button("Set Fan Manually") {
                if let pending = pendingManual {
                    client.setFan(index: pending.fan, rpm: pending.rpm)
                }
                pendingManual = nil
            }
            Button("Cancel", role: .cancel) { pendingManual = nil }
        } message: {
            Text("Fan \((pendingManual?.fan ?? 0) + 1) will run at \(Int(pendingManual?.rpm ?? 0)) RPM and macOS will no longer adjust it automatically while manual mode is active. Higher speeds are louder and use more power; lower speeds let the Mac run hotter. Use Return to Automatic to hand control back — quitting MacPulse or sleeping the Mac also restores automatic.")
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
                    Card(title: "GPU unavailable", icon: "display", accent: MP.gpu, health: .unavailable) {
                        Text("No GPU accelerator reported statistics on this Mac.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(monitor.gpus) { gpu in
                    Card(title: gpu.name, icon: "display", accent: MP.gpu,
                         health: gpu.utilizationPercent == nil ? .unavailable : .normal) {
                        if let util = gpu.utilizationPercent {
                            BigValue(value: Format.percent(util), caption: "Utilization")
                            BarRow(label: "Utilization", percent: util,
                                   detail: Format.percent1(util), color: MP.gpu)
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
                Card(title: "GPU history", icon: "chart.line.uptrend.xyaxis", accent: MP.gpu) {
                    Sparkline(values: monitor.gpuHistory.values, color: MP.gpu, fixedMax: 100)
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
                Card(title: "Alert history", icon: "bell", accent: MP.processes,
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
        Card(title: "History", icon: "clock.arrow.circlepath", accent: MP.cpu) {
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
            Sparkline(values: ranged.compactMap(\.cpuPercent), color: MP.cpu, fixedMax: 100)
                .frame(height: 60)
            Text("CPU temperature °C").font(.caption).foregroundStyle(.secondary)
            Sparkline(values: ranged.compactMap(\.cpuTempCelsius), color: MP.sensors)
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
