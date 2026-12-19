import SwiftUI
import ServiceManagement
import MacPulseCore

enum AppSection: String, CaseIterable, Identifiable {
    case overview = "Overview", cpu = "CPU", memory = "Memory", sensors = "Sensors", fans = "Fans"
    case gpu = "GPU", storage = "Storage", network = "Network", battery = "Battery"
    case processes = "Processes", alerts = "Alerts & History", system = "System"
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .overview: return MP.cpu
        case .cpu: return MP.cpu
        case .memory: return MP.memory
        case .sensors: return MP.sensors
        case .fans: return MP.fan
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
        case .fans: return "fan.fill"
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
    @State private var monitor = Monitor()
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
                .environment(monitor)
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
            MenuPopoverView().environment(monitor)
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
                parts.append("CPU \(monitor.cpu.totalPercent.map { Format.percent($0) } ?? "n/a")")
            case "memory" where menuShowMemory:
                parts.append("MEM \(monitor.memory.usedPercent.map { Format.percent($0) } ?? "n/a")")
            case "temp" where menuShowTemp:
                parts.append(monitor.thermal.cpuTemp.map {
                    Format.temperature(celsius: $0, fahrenheit: fahrenheit) } ?? "Temp n/a")
            case "fan" where menuShowFan:
                parts.append(monitor.thermal.fans.first?.rpm.map { "\(Int($0)) RPM" } ?? "Fan n/a")
            case "gpu" where menuShowGPU:
                parts.append("GPU \(monitor.gpus.compactMap(\.utilizationPercent).max().map { Format.percent($0) } ?? "n/a")")
            case "network" where menuShowNetwork:
                parts.append("↓\(monitor.network.downBytesPerSec.map { Format.bytesPerSecond($0) } ?? "n/a")")
            case "battery" where menuShowBattery:
                parts.append(monitor.battery.present
                    ? "\(monitor.battery.percent.map { Format.percent($0) } ?? "n/a")\(monitor.battery.isCharging ? "⚡" : "")"
                    : "Battery n/a")
            default: break
            }
        }
        return parts.joined(separator: "  ")
    }
}

struct ContentView: View {
    @State private var section: AppSection? = .overview
    @AppStorage("hasOnboarded") private var hasOnboarded = false

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                Section {
                    SidebarRow(section: .overview)
                }
                Section("Performance") {
                    SidebarRow(section: .cpu); SidebarRow(section: .memory); SidebarRow(section: .gpu); SidebarRow(section: .processes)
                }
                Section("Hardware") {
                    SidebarRow(section: .sensors); SidebarRow(section: .fans); SidebarRow(section: .battery); SidebarRow(section: .storage); SidebarRow(section: .network)
                }
                Section {
                    SidebarRow(section: .alerts); SidebarRow(section: .system)
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 232, ideal: 248, max: 290)
            .safeAreaInset(edge: .bottom) { SidebarFooter() }
        } detail: {
            switch section ?? .overview {
            case .overview: OverviewView(onOpenSection: { name in
                section = AppSection.allCases.first { $0.rawValue.lowercased() == name } ?? .overview
            })
            case .cpu: CPUView()
            case .memory: MemoryView()
            case .sensors: SensorsView()
            case .fans: FansView()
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

}

/// One sidebar row as its own view: it reads its live value from
/// Monitor, so the 2 s tick re-renders only the rows whose value
/// changed — previously ContentView's body read every metric and
/// rebuilt the whole split view (detail included) each tick, which
/// fought table scrolling (v0.7.3).
private struct SidebarRow: View {
    let section: AppSection
    @Environment(Monitor.self) private var monitor
    @AppStorage("useFahrenheit") private var fahrenheit = false
    var body: some View {
        let value = liveValue
        HStack(spacing: 9) {
            IconChip(icon: section.icon, color: section.color, size: 24)
            Text(section.rawValue)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 6)
            if let value {
                Text(value).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()
            }
        }
        .tag(section)
        .padding(.vertical, 1)
        .help(value.map { "\(section.rawValue) — \($0)" } ?? section.rawValue)
        .accessibilityLabel(value.map { "\(section.rawValue), \($0)" } ?? section.rawValue)
    }
    private var liveValue: String? {
        switch section {
        case .cpu: return monitor.cpu.totalPercent.map { Format.percent($0) } ?? "n/a"
        case .memory: return monitor.memory.usedPercent.map { Format.percent($0) } ?? "n/a"
        case .sensors: return monitor.thermal.cpuTemp.map {
            Format.temperature(celsius: $0, fahrenheit: fahrenheit) } ?? "n/a"
        case .fans: return monitor.thermal.fans.first?.rpm.map { "\(Int($0)) RPM" } ?? "n/a"
        case .gpu: return monitor.gpus.compactMap(\.utilizationPercent).max()
            .map { Format.percent($0) } ?? "n/a"
        case .battery: return monitor.battery.present
            ? (monitor.battery.percent.map { Format.percent($0) } ?? "n/a") : "n/a"
        case .storage: return monitor.volumes.first?.free.map { Format.bytes($0) } ?? "n/a"
        case .network: return "↓\(monitor.network.downBytesPerSec.map { Format.bytesPerSecond($0) } ?? "n/a")"
        case .alerts: return monitor.alerts.isEmpty ? nil : "\(monitor.alerts.count)"
        default: return nil
        }
    }
}

private struct SidebarFooter: View {
    @Environment(Monitor.self) private var monitor
    var body: some View {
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
    var embedded = false   // snapshot rendering (ImageRenderer can't do ScrollView)
    var initialTab = 0
    var monitor: Monitor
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
    @AppStorage("cardOrder") private var cardOrder = "cpu,memory,sensors,fans,battery,storage,network,gpu,processes"
    @AppStorage("showCPUCard") private var showCPUCard = true
    @AppStorage("showMemoryCard") private var showMemoryCard = true
    @AppStorage("showBatteryCard") private var showBatteryCard = true
    @AppStorage("showStorageCard") private var showStorageCard = true
    @AppStorage("showNetworkCard") private var showNetworkCard = true
    @AppStorage("showSensorsCard") private var showSensorsCard = true
    @AppStorage("showFansCard") private var showFansCard = true
    @AppStorage("showGPUCard") private var showGPUCard = true
    @AppStorage("historyRetentionHours") private var retentionHours = 24.0
    @AppStorage("dashboardDensity") private var dashboardDensity = "comfortable"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var launchAtLogin: Bool?
    @State private var tab: Int
    @State private var confirmReset = false

    init(embedded: Bool = false, monitor: Monitor, initialTab: Int = 0) {
        self.embedded = embedded
        self.initialTab = initialTab
        self.monitor = monitor
        _tab = State(initialValue: initialTab)
    }

    private var alertBinding: Binding<AlertConfig> {
        Binding(get: { monitor.alertConfig }, set: { monitor.alertConfig = $0 })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                IconChip(icon: "waveform.path.ecg", color: MP.cpu, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacPulse Settings").font(.title3.weight(.bold))
                    Text("Monitoring, menu bar, dashboard and alerts — all local to this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                HealthPill(health: monitor.overallStatus == .normal ? .normal
                           : monitor.overallStatus == .needsAttention ? .elevated
                           : monitor.overallStatus == .paused ? .elevated : .unavailable,
                           label: monitor.overallStatus == .normal ? "Normal"
                               : monitor.overallStatus == .needsAttention ? "Needs attention"
                               : monitor.overallStatus == .paused ? "Paused"
                               : monitor.overallStatus == .stale ? "Stale" : "Insufficient data")
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(LinearGradient(colors: [MP.cpu.opacity(0.16), .clear],
                                       startPoint: .topLeading, endPoint: .bottomTrailing))
            Divider()
            HStack(spacing: 6) {
                tabButton(0, "General", "gearshape.fill", .gray)
                tabButton(1, "Menu Bar", "menubar.rectangle", MP.cpu)
                tabButton(2, "Dashboard", "square.grid.2x2.fill", MP.memory)
                tabButton(3, "Alerts", "bell.fill", MP.processes)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Divider()
            Group {
                switch tab {
                case 1: menuBarTab
                case 2: dashboardTab
                case 3: alertsTab
                default: generalTab
                }
            }
        }
        .frame(width: 540, height: 640)
        .onAppear { monitor.fanClient.refreshStatus() }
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

    private func tabButton(_ index: Int, _ label: String, _ icon: String,
                           _ color: Color) -> some View {
        Button {
            tab = index
        } label: {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tab == index ? .white : color)
                    .frame(width: 38, height: 38)
                    .background(tab == index ? color : color.opacity(0.14),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(label).font(.caption.weight(tab == index ? .bold : .medium))
                    .foregroundStyle(tab == index ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(tab == index ? color.opacity(0.10) : .clear,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }.buttonStyle(.plain)
    }

    // Custom card-based settings (grouped Form renders blank in
    // ImageRenderer snapshots and looks plain; these match the app design).
    private func section<Content: View>(_ title: String, _ icon: String,
                                        _ color: Color,
                                        @ViewBuilder content: () -> Content) -> some View {
        Card(title: title, icon: icon, accent: color) { content() }
    }
    private func toggleRow(_ label: String, _ icon: String, _ color: Color,
                           _ binding: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.13),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(label).font(.callout)
            Spacer()
            // Custom switch: native Toggle renders as a placeholder in
            // ImageRenderer snapshots; this matches macOS switch look.
            Button {
                if reduceMotion { binding.wrappedValue.toggle() } else { withAnimation(.easeOut(duration: 0.18)) { binding.wrappedValue.toggle() } }
            } label: {
                Capsule()
                    .fill(binding.wrappedValue ? Color.green : Color.primary.opacity(0.22))
                    .frame(width: 46, height: 27)
                    .overlay(alignment: binding.wrappedValue ? .trailing : .leading) {
                        Circle().fill(.white)
                            .frame(width: 23, height: 23)
                            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                            .padding(2)
                    }
            }.buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(binding.wrappedValue ? "On" : "Off")
        }.padding(.vertical, 2)
    }
    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
    @ViewBuilder
    private func settingsScroll<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if embedded {
            LazyVStack(alignment: .leading, spacing: 14) { content() }
                .padding(16)
                .background(Color(nsColor: .windowBackgroundColor))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) { content() }
                    .padding(16)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var generalTab: some View {
        settingsScroll {
            section("Monitoring", "waveform.path.ecg", MP.cpu) {
                HStack {
                    Text("Refresh every").font(.callout)
                    Spacer()
                    PillPicker(selection: $refreshInterval, options: [
                        (1.0, "1s"), (2.0, "2s"), (5.0, "5s")], accent: MP.cpu)
                        .onChange(of: refreshInterval) { monitor.restartTimer() }
                }
                Divider().opacity(0.45)
                toggleRow("Pause monitoring", "pause.circle.fill", .orange,
                          Binding(get: { monitor.paused },
                                  set: { monitor.setPaused($0) }))
                Divider().opacity(0.45)
                HStack {
                    Text("Keep history for").font(.callout)
                    Spacer()
                    PillPicker(selection: $retentionHours, options: [
                        (1.0, "1h"), (6.0, "6h"), (24.0, "24h"), (168.0, "7 days")],
                        accent: MP.cpu)
                }
                note("History is stored only on this Mac (Application Support/MacPulse). Export or clear it in Alerts & History.")
            }
            section("Units & appearance", "paintbrush.fill", MP.memory) {
                toggleRow("Temperatures in Fahrenheit", "thermometer", MP.sensors, $fahrenheit)
                Divider().opacity(0.45)
                HStack {
                    Text("Appearance").font(.callout)
                    Spacer()
                    PillPicker(selection: $appearance, options: [
                        ("system", "System"), ("light", "Light"), ("dark", "Dark")],
                        accent: MP.memory)
                }
            }
            section("General", "gearshape.fill", .gray) {
                // Reading ServiceManagement can block on an XPC reply. Only
                // query it when General opens. Initial reads must never register.
                toggleRow("Launch at login", "power", .green, Binding(
                    get: { launchAtLogin ?? false },
                    set: { enabled in
                        do {
                            if enabled { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                            launchAtLogin = enabled
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }))
                    .disabled(launchAtLogin == nil)
                    .task {
                        if embedded { return }
                        launchAtLogin = nil
                        let enabled = await Task.detached(priority: .utility) {
                            SMAppService.mainApp.status == .enabled
                        }.value
                        if !Task.isCancelled { launchAtLogin = enabled }
                    }
                Divider().opacity(0.45)
                Button(role: .destructive) { confirmReset = true } label: {
                    Label("Reset settings…", systemImage: "arrow.counterclockwise")
                }
            }
            section("About", "info.circle.fill", .indigo) {
                note("MacPulse — local-first, no analytics, no accounts. Sensors/fans/GPU/SMART use undocumented SMC/IOKit interfaces, documented in the README.")
                note(monitor.fanClient.statusSummary)
            }
        }
    }

    private func orderRows(order: Binding<String>, known: [String],
                           labels: [String: String]) -> some View {
        let resolved = OrderLogic.resolve(stored: order.wrappedValue, known: known)
        return VStack(spacing: 0) {
            ForEach(Array(resolved.enumerated()), id: \.element) { i, item in
                HStack(spacing: 10) {
                    Text("\(i + 1)").font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(.secondary).frame(width: 18)
                    Text(labels[item] ?? item).font(.callout)
                    Spacer()
                    Button { order.wrappedValue = OrderLogic.move(resolved, item: item, by: -1)
                        .joined(separator: ",") } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).help("Move up")
                        .disabled(i == 0)
                    Button { order.wrappedValue = OrderLogic.move(resolved, item: item, by: 1)
                        .joined(separator: ",") } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).help("Move down")
                        .disabled(i == resolved.count - 1)
                }.padding(.vertical, 5)
                if i < resolved.count - 1 { Divider().opacity(0.45) }
            }
        }
    }

    private var menuBarTab: some View {
        settingsScroll {
            section("Show in menu bar", "menubar.rectangle", MP.cpu) {
                toggleRow("CPU", "cpu", MP.cpu, $menuShowCPU)
                Divider().opacity(0.45)
                toggleRow("Memory", "memorychip", MP.memory, $menuShowMemory)
                Divider().opacity(0.45)
                toggleRow("CPU temperature", "thermometer", MP.sensors, $menuShowTemp)
                Divider().opacity(0.45)
                toggleRow("Fan speed", "fan.fill", MP.fan, $menuShowFan)
                Divider().opacity(0.45)
                toggleRow("GPU (when reported)", "display", MP.gpu, $menuShowGPU)
                Divider().opacity(0.45)
                toggleRow("Network download", "network", MP.network, $menuShowNetwork)
                Divider().opacity(0.45)
                toggleRow("Battery", "battery.75", MP.battery, $menuShowBattery)
                note("Selected metrics that cannot be read show n/a, never zero. If space is tight (notch), turn items off — the popover always shows every metric, including Unavailable states.")
            }
            section("Order", "list.number", .indigo) {
                orderRows(order: $menuOrder,
                          known: ["cpu", "memory", "temp", "fan", "gpu", "network", "battery"],
                          labels: ["cpu": "CPU", "memory": "Memory", "temp": "Temperature",
                                   "fan": "Fan", "gpu": "GPU", "network": "Network",
                                   "battery": "Battery"])
            }
        }
    }

    private var dashboardTab: some View {
        settingsScroll {
            section("Dashboard density", "rectangle.compress.vertical", MP.cpu) {
                HStack {
                    Text("Overview layout").font(.callout)
                    Spacer()
                    PillPicker(selection: $dashboardDensity, options: [
                        ("comfortable", "Comfortable"), ("compact", "Compact")],
                        accent: MP.cpu)
                }
                note("Compact keeps the same cards and readings with tighter spacing, so CPU, memory, temperature, fans, battery, storage and network fit on one screen where space allows. You can also switch it from the Overview header. Your choice is remembered.")
            }
            section("Show cards", "square.grid.2x2.fill", MP.memory) {
                toggleRow("CPU", "cpu", MP.cpu, $showCPUCard)
                Divider().opacity(0.45)
                toggleRow("Memory", "memorychip", MP.memory, $showMemoryCard)
                Divider().opacity(0.45)
                toggleRow("Sensors", "thermometer", MP.sensors, $showSensorsCard)
                Divider().opacity(0.45)
                toggleRow("Fans", "fan.fill", MP.fan, $showFansCard)
                Divider().opacity(0.45)
                toggleRow("Battery", "battery.75", MP.battery, $showBatteryCard)
                Divider().opacity(0.45)
                toggleRow("Storage", "internaldrive", MP.storage, $showStorageCard)
                Divider().opacity(0.45)
                toggleRow("Network", "network", MP.network, $showNetworkCard)
                Divider().opacity(0.45)
                toggleRow("GPU", "display", MP.gpu, $showGPUCard)
            }
            section("Card order", "list.number", .indigo) {
                orderRows(order: $cardOrder,
                          known: ["cpu", "memory", "sensors", "fans", "battery", "storage",
                                  "network", "gpu", "processes"],
                          labels: ["cpu": "CPU", "memory": "Memory",
                                   "sensors": "Sensors", "fans": "Fans", "battery": "Battery",
                                   "storage": "Storage", "network": "Network",
                                   "gpu": "GPU", "processes": "Top processes"])
            }
        }
    }

    private var alertsTab: some View {
        settingsScroll {
            section("Alerts", "bell.fill", MP.processes) {
                toggleRow("Enable alerts", "bell.fill", MP.processes, alertBinding.enabled)
                Divider().opacity(0.45)
                Stepper("CPU sustained ≥ \(Int(alertBinding.wrappedValue.cpuPercent))%",
                        value: alertBinding.cpuPercent, in: 50...100, step: 5)
                Stepper("…for \(Int(alertBinding.wrappedValue.cpuSustainSeconds)) seconds",
                        value: alertBinding.cpuSustainSeconds, in: 10...600, step: 10)
                Stepper("Temperature ≥ \(Int(alertBinding.wrappedValue.temperatureCelsius))°C",
                        value: alertBinding.temperatureCelsius, in: 60...110, step: 1)
                Divider().opacity(0.45)
                toggleRow("Memory pressure critical", "memorychip", MP.memory,
                          alertBinding.memoryPressureCritical)
                Divider().opacity(0.45)
                Stepper("Storage free < \(Int(alertBinding.wrappedValue.storageFreePercent))%",
                        value: alertBinding.storageFreePercent, in: 1...50, step: 1)
                Stepper("Battery ≤ \(Int(alertBinding.wrappedValue.batteryPercent))% (not charging)",
                        value: alertBinding.batteryPercent, in: 5...50, step: 5)
                Divider().opacity(0.45)
                toggleRow("Drive SMART warning", "heart.text.square.fill", .green,
                          alertBinding.smartWarning)
                note("Each alert fires once when its condition starts, then stays quiet while it continues (30-minute cooldown). Fired alerts are kept in Alerts & History even if notifications are denied.")
            }
            section("Notifications", "bell.badge.fill", .orange) {
                Button { monitor.requestNotificationPermission() } label: {
                    Label("Enable notifications…", systemImage: "bell.badge")
                }.buttonStyle(.borderedProminent)
                note("Permission is requested only here or when the first alert fires — never at launch.")
            }
        }
    }
}
