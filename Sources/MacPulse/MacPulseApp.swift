import SwiftUI
import ServiceManagement
import MacPulseCore

enum AppSection: String, CaseIterable, Identifiable {
    case overview = "Overview", cpu = "CPU", memory = "Memory", storage = "Storage"
    case network = "Network", battery = "Battery", processes = "Processes", system = "System"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .cpu: return "cpu"
        case .memory: return "memorychip"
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
    }
    @StateObject private var monitor = Monitor()
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("menuShowCPU") private var menuShowCPU = true
    @AppStorage("menuShowMemory") private var menuShowMemory = true
    @AppStorage("menuShowNetwork") private var menuShowNetwork = false
    @AppStorage("menuShowBattery") private var menuShowBattery = false

    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .environmentObject(monitor)
                .preferredColorScheme(appearance == "light" ? .light
                                      : appearance == "dark" ? .dark : nil)
                .onAppear { monitor.start() }
        }
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        MenuBarExtra {
            MenuPopoverView().environmentObject(monitor)
                .onAppear { monitor.start() }
        } label: {
            Text(menuLabel)
        }
        .menuBarExtraStyle(.window)

        Settings {
            SettingsView(monitor: monitor)
        }
    }

    private var menuLabel: String {
        var parts: [String] = []
        if menuShowCPU { parts.append("CPU \(Format.percent(monitor.cpu.totalPercent))") }
        if menuShowMemory { parts.append("MEM \(Format.percent(monitor.memory.usedPercent))") }
        if menuShowNetwork {
            parts.append("↓\(Format.bytesPerSecond(monitor.network.downBytesPerSec))")
        }
        if menuShowBattery, monitor.battery.present {
            parts.append("\(Format.percent(monitor.battery.percent))\(monitor.battery.isCharging ? "⚡" : "")")
        }
        return parts.isEmpty ? "◉" : parts.joined(separator: "  ")
    }
}

struct ContentView: View {
    @EnvironmentObject var monitor: Monitor
    @State private var section: AppSection? = .overview
    @AppStorage("hasOnboarded") private var hasOnboarded = false

    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: $section) { s in
                Label(s.rawValue, systemImage: s.icon).tag(s)
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(monitor.system.model).font(.caption.weight(.medium))
                    Text(monitor.paused ? "Monitoring paused" : "Monitoring live")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
        } detail: {
            switch section ?? .overview {
            case .overview: OverviewView()
            case .cpu: CPUView()
            case .memory: MemoryView()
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

struct OnboardingView: View {
    var done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 40)).foregroundStyle(.tint)
            Text("Welcome to MacPulse").font(.title.weight(.semibold))
            Text("Live CPU, memory, battery, storage, network and processes — plus a menu bar readout so you can keep an eye on your Mac without opening the window.")
            Label("Local-first: no accounts, no analytics, nothing leaves your Mac.", systemImage: "lock.shield")
            Label("Honest data: unavailable metrics say so instead of guessing.", systemImage: "checkmark.seal")
            Label("Lightweight: designed to idle under 1% CPU.", systemImage: "leaf")
            HStack {
                Spacer()
                Button("Skip") { done() }
                Button("Get Started") { done() }.keyboardShortcut(.defaultAction)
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
    @AppStorage("menuShowCPU") private var menuShowCPU = true
    @AppStorage("menuShowMemory") private var menuShowMemory = true
    @AppStorage("menuShowNetwork") private var menuShowNetwork = false
    @AppStorage("menuShowBattery") private var menuShowBattery = false
    @AppStorage("showCPUCard") private var showCPUCard = true
    @AppStorage("showMemoryCard") private var showMemoryCard = true
    @AppStorage("showBatteryCard") private var showBatteryCard = true
    @AppStorage("showStorageCard") private var showStorageCard = true
    @AppStorage("showNetworkCard") private var showNetworkCard = true
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var confirmReset = false

    var body: some View {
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
            }
            Section("Menu bar") {
                Toggle("CPU", isOn: $menuShowCPU)
                Toggle("Memory", isOn: $menuShowMemory)
                Toggle("Network download", isOn: $menuShowNetwork)
                Toggle("Battery", isOn: $menuShowBattery)
                Text("If space is tight (notch), turn items off — the popover always shows everything.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Dashboard cards") {
                Toggle("CPU", isOn: $showCPUCard)
                Toggle("Memory", isOn: $showMemoryCard)
                Toggle("Battery", isOn: $showBatteryCard)
                Toggle("Storage", isOn: $showStorageCard)
                Toggle("Network", isOn: $showNetworkCard)
            }
            Section("General") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("system")
                    Text("Light").tag("light")
                    Text("Dark").tag("dark")
                }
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
                Text("MacPulse Phase 1 — local-first, no analytics. Sensors/fans/GPU/SMART in Phase 2; fan control, alerts and export in Phase 3.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 460, height: 560)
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
}
