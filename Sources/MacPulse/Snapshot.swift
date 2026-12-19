import SwiftUI
import AppKit

/// `--snapshot <dir>`: render every tab to PNG with ImageRenderer using
/// live sampled data, then exit. Lets us visually verify UI over SSH where
/// screencapture is blocked. Not part of normal use.
@MainActor
func snapshotAndExit(to dir: String) -> Never {
    let monitor = Monitor()
    monitor.start()
    // Let the timer tick so histories/processes have real points
    // (processes/battery/GPU sample every 5th tick).
    RunLoop.main.run(until: Date().addingTimeInterval(11))
    monitor.fanClient.refreshStatus()
    RunLoop.main.run(until: Date().addingTimeInterval(2))
    let fm = FileManager.default
    try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)

    func render<V: View>(_ name: String, _ view: V, size: CGSize, dark: Bool) {
        let renderer = ImageRenderer(content:
            view.environmentObject(monitor)
                .environment(\.colorScheme, dark ? .dark : .light)
                .frame(width: size.width, height: size.height)
                .background(dark ? Color.black : Color(nsColor: .windowBackgroundColor)))
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            print("snapshot \(name): render failed")
            return
        }
        let path = (dir as NSString).appendingPathComponent("\(name).png")
        try? png.write(to: URL(fileURLWithPath: path))
        print("snapshot \(name): \(path) \(png.count) bytes")
    }

    let tabs: [(String, AnyView, CGSize)] = [
        ("overview", AnyView(OverviewView(embedded: true, densityOverride: "comfortable")), CGSize(width: 980, height: 980)),
        ("overview-compact", AnyView(OverviewView(embedded: true, densityOverride: "compact")), CGSize(width: 980, height: 760)),
        ("overview-compact-large", AnyView(OverviewView(embedded: true, densityOverride: "compact")), CGSize(width: 1280, height: 820)),
        ("overview-small", AnyView(OverviewView(embedded: true, densityOverride: "compact")), CGSize(width: 680, height: 1100)),
        ("cpu-small", AnyView(CPUView(embedded: true)), CGSize(width: 680, height: 1250)),
        ("cpu", AnyView(CPUView(embedded: true)), CGSize(width: 980, height: 1160)),
        ("memory", AnyView(MemoryView(embedded: true)), CGSize(width: 980, height: 1160)),
        ("gpu", AnyView(GPUView(embedded: true)), CGSize(width: 980, height: 960)),
        ("sensors", AnyView(SensorsView(embedded: true)), CGSize(width: 980, height: 1450)),
        ("fans", AnyView(FansView(embedded: true)), CGSize(width: 980, height: 1500)),
        ("storage", AnyView(StorageView(embedded: true)), CGSize(width: 980, height: 960)),
        ("network", AnyView(NetworkView(embedded: true)), CGSize(width: 980, height: 1160)),
        ("battery", AnyView(BatteryView(embedded: true)), CGSize(width: 980, height: 780)),
        ("processes", AnyView(ProcessesView(embedded: true)), CGSize(width: 980, height: 1060)),
        ("alerts", AnyView(AlertsView(embedded: true)), CGSize(width: 980, height: 1520)),
        ("system", AnyView(SystemView(embedded: true)), CGSize(width: 980, height: 1020)),
        ("settings", AnyView(SettingsView(embedded: true, monitor: monitor)), CGSize(width: 560, height: 860)),
        ("settings-dashboard", AnyView(SettingsView(embedded: true, monitor: monitor, initialTab: 2)), CGSize(width: 560, height: 900)),
        ("fancontrol", AnyView(FansView(embedded: true, initialManual: true)), CGSize(width: 980, height: 2050)),
        ("popover", AnyView(MenuPopoverView()), CGSize(width: 320, height: 560)),
    ]
    for (name, view, size) in tabs {
        render("\(name)-light", view, size: size, dark: false)
        render("\(name)-dark", view, size: size, dark: true)
    }
    exit(0)
}
