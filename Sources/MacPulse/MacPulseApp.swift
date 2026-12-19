import SwiftUI
import ServiceManagement
import MacPulseCore

enum AppSection: String, CaseIterable, Identifiable {
    case overview = "Overview", cpu = "CPU", memory = "Memory", sensors = "Sensors & Fans"
    case gpu = "GPU", storage = "Storage", network = "Network", battery = "Battery"
    case processes = "Processes", alerts = "Alerts & History", system = "System"
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .overview: return MP.cpu
        case .cpu: return MP.cpu
        case .memory: return MP.memory
        case .sensors: return MP.sensors
        case .gpu: return MP.gpu
        case .alerts: return MP.processes
        case .storage: return MP.storage
        case .network: return MP.network
        case .battery: return MP.battery
        case .processes: return MP.processes
        case .system: return .gray
        }
    }
    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
        case .sensors: return "thermometer"
        case .gpu: return "display"
        case .alerts: return "bell"
        case .storage: return "internaldrive"
        case .network: return "network"
        case .battery: return "battery.75"
        case .processes: return "list.bullet.rectangle"
        case .system: return "desktopcomputer"
        }
    }
}

@main
struct MacPulseApp: App {
    init() {
        if CommandLine.arguments.contains("--dump-metrics") { dumpMetricsAndExit() }
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"),
           i + 1 < CommandLine.arguments.count {
            MainActor.assumeIsolated { snapshotAndExit(to: CommandLine.arguments[i + 1]) }
        }
        handleFanCLIAndExitIfNeeded()
    }
    @StateObject private var monitor = Monitor()
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("menuShowCPU") private var menuShowCPU = true
    @AppStorage("menuShowMemory") private var menuShowMemory = true
    @AppStorage("menuShowNetwork") private var menuShowNetwork = false
    @AppStorage("menuShowBattery") private var menuShowBattery = false
    @AppStorage("menuShowTemp") private var menuShowTemp = false
    @AppStorage("menuShowFan") private var menuShowFan = false
    @AppStorage("menuShowGPU") private var menuShowGPU = false
    @AppStorage("menuOrder") private var menuOrder = "cpu,memory,temp,fan,gpu,network,battery"
    @AppStorage("useFahrenheit") private var fahrenheit = false

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(monitor)
                .preferredColorScheme(appearance == "light" ? .light
                                      : appearance == "dark" ? .dark : nil)
                .onAppear { monitor.start() }
                .onReceive(NotificationCenter.default.publisher(
                    for: NSApplication.willTerminateNotification)) { _ in
                    // Best-effort immediate restore; the helper watchdog
                    // (heartbeat loss/disconnect) covers crash/force-quit.
                    monitor.fanClient.restoreAutomaticOnQuit()
                    monitor.savePersisted()
                }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        MenuBarExtra {
            MenuPopoverView().environmentObject(monitor)
                .onAppear { monitor.start() }
        } label: {
            HStack(spacing: 4) {
                if let icon = Self.menuBarIcon {
                    Image(nsImage: icon)
                } else {
                    Image(systemName: "waveform.path.ecg")
                }
                if !menuLabel.isEmpty { Text(menuLabel) }
            }
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(monitor: monitor)
        }
    }

    /// Template pulse icon from the bundle (tints with the menu bar).
    static let menuBarIcon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 20, height: 20)
        image.isTemplate = true
        return image
    }()

    private var menuLabel: String {
        let known = ["cpu", "memory", "temp", "fan", "gpu", "network", "battery"]
        var parts: [String] = []
        for item in OrderLogic.resolve(stored: menuOrder, known: known) {
            switch item {
            case "cpu" where menuShowCPU:
                parts.append("CPU \(Format.percent(monitor.cpu.totalPercent))")
            case "memory" where menuShowMemory:
                parts.append("MEM \(Format.percent(monitor.memory.usedPercent))")
            case "temp" where menuShowTemp:
                if let t = monitor.thermal.cpuTemp {
                    parts.append(Format.temperature(celsius: t, fahrenheit: fahrenheit))
                }
            case "fan" where menuShowFan:
                if let rpm = monitor.thermal.fans.first?.rpm {
                    parts.append("\(Int(rpm)) RPM")
                }
            case "gpu" where menuShowGPU:
                if let util = monitor.gpus.compactMap(\.utilizationPercent).max() {
                    parts.append("GPU \(Format.percent(util))")
                }
            case "network" where menuShowNetwork:
                parts.append("↓\(Format.bytesPerSecond(monitor.network.downBytesPerSec))")
            case "battery" where menuShowBattery && monitor.battery.present:
                parts.append("\(Format.percent(monitor.battery.percent))\(monitor.battery.isCharging ? "⚡" : "")")
            default: break
            }
        }
        return parts.joined(separator: "  ")
    }
}

struct ContentView: View {
    @EnvironmentObject var monitor: Monitor
    @State private var section: AppSection? = .overview
    @AppStorage("hasOnboarded") private var hasOnboarded = false

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Section {
                    row(.overview)
                }
                Section("Performance") {
                    row(.cpu); row(.memory); row(.gpu); row(.processes)
                }
                Section("Hardware") {
                    row(.sensors); row(.battery); row(.storage); row(.network)
                }
                Section {
                    row(.alerts); row(.system)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 260)
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 8) {
                    Circle().fill(monitor.paused ? Color.orange : Color.green)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(monitor.system.model).font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(monitor.paused ? "Monitoring paused" : "Monitoring live")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(10)
                .background(.regularMaterial)
            }
        } detail: {
            switch section ?? .overview {
            case .overview: OverviewView()
            case .cpu: CPUView()
            case .memory: MemoryView()
            case .sensors: SensorsView()
            case .gpu: GPUView()
            case .alerts: AlertsView()
            case .storage: StorageView()
            case .network: NetworkView()
            case .battery: BatteryView()
            case .processes: ProcessesView()
            case .system: SystemView()
            }
        }
        .frame(minWidth: 860, minHeight: 560)
        .sheet(isPresented: Binding(get: { !hasOnboarded },
                                     set: { if !$0 { hasOnboarded = true } })) {
            OnboardingView { hasOnboarded = true }
        }
    }

    @ViewBuilder
    private func row(_ s: AppSection) -> some View {
        HStack(spacing: 9) {
            IconChip(icon: s.icon, color: s.color, size: 24)
            Text(s.rawValue)
            Spacer()
            if let v = liveValue(s) {
                Text(v).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .tag(s)
        .padding(.vertical, 1)
    }

    private func liveValue(_ s: AppSection) -> String? {
        switch s {
        case .cpu: return Format.percent(monitor.cpu.totalPercent)
        case .memory: return Format.percent(monitor.memory.usedPercent)
        case .sensors: return monitor.thermal.cpuTemp.map {
            Format.temperature(celsius: $0, fahrenheit: false) }
        case .gpu: return monitor.gpus.compactMap(\.utilizationPercent).max()
            .map { Format.percent($0) }
        case .battery: return monitor.battery.present
            ? Format.percent(monitor.battery.percent) : nil
        case .storage: return monitor.volumes.first.map { Format.bytes($0.free) }
        case .network: return "↓\(Format.bytesPerSecond(monitor.network.downBytesPerSec))"
        case .alerts: return monitor.alerts.isEmpty ? nil : "\(monitor.alerts.count)"
        default: return nil
        }
    }
}


struct OnboardingView: View {
    var done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            IconChip(icon: "waveform.path.ecg", color: MP.cpu, size: 56)
            Text("Welcome to MacPulse").font(.title.weight(.bold))
            Text("Live CPU, memory, battery, storage, network and processes — plus a menu bar readout so you can keep an eye on your Mac without opening the window.")
            Label("Local-first: no accounts, no analytics, nothing leaves your Mac.", systemImage: "lock.shield")
            Label("Honest data: unavailable metrics say so instead of guessing.", systemImage: "checkmark.seal")
            Label("Lightweight: designed to idle under 1% CPU.", systemImage: "leaf")
            HStack {
                Spacer()
                Button("Skip") { done() }
                Button("Get Started") { done() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}

struct SettingsView: View {
    @ObservedObject var monitor: Monitor
    @AppStorage("refreshInterval") private var refreshInterval = 2.0
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("useFahrenheit") private var fahrenheit = false
    @AppStorage("menuShowCPU") private var menuShowCPU = true
    @AppStorage("menuShowMemory") private var menuShowMemory = true
    @AppStorage("menuShowNetwork") private var menuShowNetwork = false
    @AppStorage("menuShowBattery") private var menuShowBattery = false
    @AppStorage("menuShowTemp") private var menuShowTemp = false
    @AppStorage("menuShowFan") private var menuShowFan = false
    @AppStorage("menuShowGPU") private var menuShowGPU = false
    @AppStorage("menuOrder") private var menuOrder = "cpu,memory,temp,fan,gpu,network,battery"
    @AppStorage("cardOrder") private var cardOrder = "cpu,memory,sensors,battery,storage,network,gpu,processes"
    @AppStorage("showCPUCard") private var showCPUCard = true
    @AppStorage("showMemoryCard") private var showMemoryCard = true
    @AppStorage("showBatteryCard") private var showBatteryCard = true
    @AppStorage("showStorageCard") private var showStorageCard = true
    @AppStorage("showNetworkCard") private var showNetworkCard = true
    @AppStorage("showSensorsCard") private var showSensorsCard = true
    @AppStorage("showGPUCard") private var showGPUCard = true
    @AppStorage("historyRetentionHours") private var retentionHours = 24.0
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmReset = false

    private var alertBinding: Binding<AlertConfig> {
        Binding(get: { monitor.alertConfig }, set: { monitor.alertConfig = $0 })
    }

    var body: some View {
        TabView {
            generalTab.tabItem { Label("General", systemImage: "gearshape") }
            menuBarTab.tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }
            dashboardTab.tabItem { Label("Dashboard", systemImage: "square.grid.2x2") }
            alertsTab.tabItem { Label("Alerts", systemImage: "bell") }
        }
        .frame(width: 520, height: 600)
        .confirmationDialog("Reset all MacPulse settings?", isPresented: $confirmReset) {
            Button("Reset", role: .destructive) {
                if let domain = Bundle.main.bundleIdentifier {
                    UserDefaults.standard.removePersistentDomain(forName: domain)
                }
                monitor.restartTimer()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var generalTab: some View {
        Form {
            Section("Monitoring") {
                Picker("Refresh every", selection: $refreshInterval) {
                    Text("1 second").tag(1.0)
                    Text("2 seconds").tag(2.0)
                    Text("5 seconds").tag(5.0)
                }
                .onChange(of: refreshInterval) { monitor.restartTimer() }
                Toggle("Pause monitoring", isOn: Binding(
                    get: { monitor.paused }, set: { monitor.setPaused($0) }))
                Picker("Keep history for", selection: $retentionHours) {
                    Text("1 hour").tag(1.0)
                    Text("6 hours").tag(6.0)
                    Text("24 hours").tag(24.0)
                    Text("7 days").tag(168.0)
                }
                Text("History is stored only on this Mac (Application Support/MacPulse). Export or clear it in Alerts & History.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Units & appearance") {
                Toggle("Temperatures in Fahrenheit", isOn: $fahrenheit)
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
            }
            Section("General") {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Button("Reset settings…", role: .destructive) { confirmReset = true }
            }
            Section("About") {
                Text("MacPulse — local-first, no analytics, no accounts. Sensors/fans/GPU/SMART use undocumented SMC/IOKit interfaces, documented in the README. Manual fan control is disabled until a privileged helper is installed and verified (docs/FAN-CONTROL.md).")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }

    private func orderRows(order: Binding<String>, known: [String],
                           labels: [String: String]) -> some View {
        let resolved = OrderLogic.resolve(stored: order.wrappedValue, known: known)
        return ForEach(resolved, id: \.self) { item in
            HStack {
                Text(labels[item] ?? item)
                Spacer()
                Button { order.wrappedValue = OrderLogic.move(resolved, item: item, by: -1)
                    .joined(separator: ",") } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(.borderless).help("Move up")
                Button { order.wrappedValue = OrderLogic.move(resolved, item: item, by: 1)
                    .joined(separator: ",") } label: { Image(systemName: "chevron.down") }
                    .buttonStyle(.borderless).help("Move down")
            }
        }
    }

    private var menuBarTab: some View {
        Form {
            Section("Show in menu bar") {
                Toggle("CPU", isOn: $menuShowCPU)
                Toggle("Memory", isOn: $menuShowMemory)
                Toggle("CPU temperature", isOn: $menuShowTemp)
                Toggle("Fan speed", isOn: $menuShowFan)
                Toggle("GPU (when reported)", isOn: $menuShowGPU)
                Toggle("Network download", isOn: $menuShowNetwork)
                Toggle("Battery", isOn: $menuShowBattery)
                Text("Unavailable metrics are omitted, never shown as zero. If space is tight (notch), turn items off — the popover always shows everything.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Order") {
                orderRows(order: $menuOrder,
                          known: ["cpu", "memory", "temp", "fan", "gpu", "network", "battery"],
                          labels: ["cpu": "CPU", "memory": "Memory", "temp": "Temperature",
                                   "fan": "Fan", "gpu": "GPU", "network": "Network",
                                   "battery": "Battery"])
            }
        }.formStyle(.grouped)
    }

    private var dashboardTab: some View {
        Form {
            Section("Show cards") {
                Toggle("CPU", isOn: $showCPUCard)
                Toggle("Memory", isOn: $showMemoryCard)
                Toggle("Sensors & Fans", isOn: $showSensorsCard)
                Toggle("Battery", isOn: $showBatteryCard)
                Toggle("Storage", isOn: $showStorageCard)
                Toggle("Network", isOn: $showNetworkCard)
                Toggle("GPU", isOn: $showGPUCard)
            }
            Section("Card order") {
                orderRows(order: $cardOrder,
                          known: ["cpu", "memory", "sensors", "battery", "storage",
                                  "network", "gpu", "processes"],
                          labels: ["cpu": "CPU", "memory": "Memory",
                                   "sensors": "Sensors & Fans", "battery": "Battery",
                                   "storage": "Storage", "network": "Network",
                                   "gpu": "GPU", "processes": "Top processes"])
            }
        }.formStyle(.grouped)
    }

    private var alertsTab: some View {
        Form {
            Section("Alerts") {
                Toggle("Enable alerts", isOn: alertBinding.enabled)
                Stepper("CPU sustained ≥ \(Int(alertBinding.wrappedValue.cpuPercent))%",
                        value: alertBinding.cpuPercent, in: 50...100, step: 5)
                Stepper("for \(Int(alertBinding.wrappedValue.cpuSustainSeconds)) seconds",
                        value: alertBinding.cpuSustainSeconds, in: 10...600, step: 10)
                Stepper("Temperature ≥ \(Int(alertBinding.wrappedValue.temperatureCelsius))°C",
                        value: alertBinding.temperatureCelsius, in: 60...110, step: 1)
                Toggle("Memory pressure critical", isOn: alertBinding.memoryPressureCritical)
                Stepper("Storage free < \(Int(alertBinding.wrappedValue.storageFreePercent))%",
                        value: alertBinding.storageFreePercent, in: 1...50, step: 1)
                Stepper("Battery ≤ \(Int(alertBinding.wrappedValue.batteryPercent))% (not charging)",
                        value: alertBinding.batteryPercent, in: 5...50, step: 5)
                Toggle("Drive SMART warning", isOn: alertBinding.smartWarning)
                Text("Each alert fires once when its condition starts, then stays quiet while it continues (30-minute cooldown). Fired alerts are kept in Alerts & History even if notifications are denied.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Enable notifications…") { monitor.requestNotificationPermission() }
                Text("Permission is requested only here or when the first alert fires — never at launch.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
}
