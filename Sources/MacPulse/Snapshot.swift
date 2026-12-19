import SwiftUI
import AppKit

/// `--snapshot <dir>`: render key screens to PNG with ImageRenderer using
/// live sampled data, then exit. Lets us visually verify UI over SSH where
/// screencapture is blocked. Not part of normal use.
@MainActor
func snapshotAndExit(to dir: String) -> Never {
    let monitor = Monitor()
    monitor.start()
    // Let the timer tick a few times so histories have real points.
    RunLoop.main.run(until: Date().addingTimeInterval(5))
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

    render("overview-light", OverviewView(embedded: true), size: CGSize(width: 980, height: 980), dark: false)
    render("overview-dark", OverviewView(embedded: true), size: CGSize(width: 980, height: 980), dark: true)
    render("sensors-light", SensorsView(embedded: true), size: CGSize(width: 980, height: 980), dark: false)
    render("cpu-light", CPUView(embedded: true), size: CGSize(width: 980, height: 980), dark: false)
    render("popover-light", MenuPopoverView(), size: CGSize(width: 320, height: 560), dark: false)
    render("popover-dark", MenuPopoverView(), size: CGSize(width: 320, height: 560), dark: true)
    exit(0)
}
