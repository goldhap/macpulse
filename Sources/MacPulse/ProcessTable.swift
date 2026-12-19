import AppKit
import SwiftUI
import MacPulseCore

/// Keep the process lifetime with selections and scroll anchors. A recycled
/// PID must not inherit the previous process's position or quit action.
struct ProcessIdentity: Hashable {
    let pid: Int32
    let startTime: Double?
}

extension ProcessInfoRow {
    var identity: ProcessIdentity { .init(pid: pid, startTime: startTime) }
}

enum ProcessList {
    static func sorted(_ rows: [ProcessInfoRow], search: String, byCPU: Bool) -> [ProcessInfoRow] {
        let filtered = search.isEmpty ? rows
            : rows.filter { $0.name.localizedCaseInsensitiveContains(search) }
        return filtered.sorted { lhs, rhs in
            if byCPU {
                let left = lhs.cpuPercent ?? -1, right = rhs.cpuPercent ?? -1
                return left == right ? lhs.pid < rhs.pid : left > right
            }
            return lhs.memoryBytes == rhs.memoryBytes ? lhs.pid < rhs.pid : lhs.memoryBytes > rhs.memoryBytes
        }
    }

    static func retainingOrder(_ current: [ProcessInfoRow], latest: [ProcessInfoRow]) -> [ProcessInfoRow] {
        var fresh = Dictionary(latest.map { ($0.identity, $0) }, uniquingKeysWith: { _, last in last })
        var result = current.compactMap { fresh.removeValue(forKey: $0.identity) }
        for row in latest {
            if let addition = fresh.removeValue(forKey: row.identity) { result.append(addition) }
        }
        return result
    }
}

/// The coordinator owns both the visible order and the scroll lifecycle.
/// Incoming snapshots can be coalesced without a SwiftUI update per frame.
struct ProcessTable: NSViewRepresentable {
    let rows: [ProcessInfoRow]
    let selection: ProcessIdentity?
    let sortRequest: Int
    let onSelect: (ProcessIdentity?) -> Void
    let onQuit: (ProcessInfoRow) -> Void
    let onHold: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        makeScrollView(coordinator: context.coordinator)
    }

    private func connect(_ coordinator: Coordinator) {
        coordinator.onSelect = onSelect
        coordinator.onQuit = onQuit
        coordinator.onHold = onHold
    }

    @MainActor
    func makeScrollView(coordinator: Coordinator) -> NSScrollView {
        connect(coordinator)
        let table = NSTableView()
        table.dataSource = coordinator
        table.delegate = coordinator
        table.usesAutomaticRowHeights = false
        table.rowHeight = 30
        table.autoresizingMask = [.width]
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.usesAlternatingRowBackgroundColors = true
        table.style = .inset
        table.allowsColumnResizing = true
        table.allowsColumnReordering = false
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.setAccessibilityLabel("Processes")

        func column(_ id: String, _ title: String,
                    min: CGFloat, ideal: CGFloat, max: CGFloat) {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            col.title = title
            col.minWidth = min
            col.width = ideal
            col.maxWidth = max
            col.resizingMask = id == "name" ? [.userResizingMask, .autoresizingMask] : .userResizingMask
            table.addTableColumn(col)
        }
        column("name", "Name", min: 220, ideal: 340, max: 720)
        column("pid", "PID", min: 56, ideal: 68, max: 110)
        column("cpu", "CPU", min: 130, ideal: 150, max: 220)
        column("memory", "Memory", min: 84, ideal: 104, max: 170)
        column("threads", "Threads", min: 64, ideal: 78, max: 130)
        column("quit", "", min: 36, ideal: 40, max: 56)

        let menu = NSMenu()
        menu.delegate = coordinator
        table.menu = menu

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = true
        scroll.backgroundColor = .windowBackgroundColor
        scroll.borderType = .noBorder
        coordinator.tableView = table
        coordinator.scrollView = scroll
        coordinator.receive(rows, selection: selection, request: sortRequest)
        coordinator.observeScrolling()
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        connect(context.coordinator)
        context.coordinator.receive(rows, selection: selection, request: sortRequest)
    }

    static func dismantleNSView(_ nsView: NSScrollView, coordinator: Coordinator) {
        coordinator.stopObserving()
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource,
                             NSTableViewDelegate, NSMenuDelegate {
        private(set) var rows: [ProcessInfoRow] = []
        private var latest: [ProcessInfoRow] = []
        private var selection: ProcessIdentity?
        private var sortRequest: Int?
        var onSelect: ((ProcessIdentity?) -> Void)?
        var onQuit: ((ProcessInfoRow) -> Void)?
        var onHold: ((Bool) -> Void)?
        weak var tableView: NSTableView?
        weak var scrollView: NSScrollView?
        private var updating = false
        private var scrolling = false
        private var liveGesture = false
        private var held = false
        private var pending = false
        private var lastY: CGFloat = 0
        private var settleTimer: Timer?
        private var prewarm: Task<Void, Never>?

        // MARK: Data source

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView,
                       viewFor tableColumn: NSTableColumn?,
                       row: Int) -> NSView? {
            guard rows.indices.contains(row), let columnID = tableColumn?.identifier.rawValue
            else { return nil }
            let process = rows[row]
            switch columnID {
            case "name":
                let cell = dequeue(tableView, "nameCell") { ProcessNameCell() }
                cell.configure(process)
                return cell
            case "cpu":
                let cell = dequeue(tableView, "cpuCell") { ProcessCPUCell() }
                cell.configure(process)
                return cell
            case "quit":
                let cell = dequeue(tableView, "quitCell") { ProcessQuitCell() }
                cell.configure(process, target: self,
                               action: #selector(quitClicked(_:)))
                return cell
            default:
                let cell = dequeue(tableView, "textCell-\(columnID)") {
                    ProcessTextCell()
                }
                switch columnID {
                case "pid":
                    cell.configure(String(process.pid), secondary: true)
                case "memory":
                    cell.configure(Format.bytes(process.memoryBytes),
                                   secondary: false)
                default:
                    cell.configure(String(process.threads), secondary: true)
                }
                return cell
            }
        }

        private func dequeue<T: NSView>(_ tableView: NSTableView,
                                        _ identifier: String,
                                        make: () -> T) -> T {
            let id = NSUserInterfaceItemIdentifier(identifier)
            if let reused = tableView.makeView(withIdentifier: id,
                                               owner: nil) as? T {
                return reused
            }
            let view = make()
            view.identifier = id
            return view
        }

        // MARK: Snapshot and selection

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let tableView else { return }
            let index = tableView.selectedRow
            selection = rows.indices.contains(index) ? rows[index].identity : nil
            onSelect?(selection)
        }

        private func syncSelection() {
            guard let tableView else { return }
            let target = selection.flatMap { id in rows.firstIndex { $0.identity == id } }
            guard tableView.selectedRow != (target ?? -1) else { return }
            if let target {
                tableView.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
            } else {
                tableView.deselectAll(nil)
            }
        }

        func receive(_ snapshot: [ProcessInfoRow], selection: ProcessIdentity?, request: Int) {
            let reset = request != sortRequest
            let changed = latest != snapshot
            let changedSelection = selection != self.selection
            self.selection = selection
            if changed { latest = snapshot }
            sortRequest = request
            if reset {
                // A deliberate search, sort, or resume goes to the new first row.
                held = false
                pending = false
                render(latest, reset: true)
            } else if changed && !scrolling {
                render(atTop ? latest : ProcessList.retainingOrder(rows, latest: latest))
            } else {
                if changed { pending = true }
                if changedSelection {
                    updating = true
                    syncSelection()
                    updating = false
                }
            }
        }

        /// Find the first surviving visible process and keep its exact
        /// vertical offset, including partially visible rows.
        private func anchorDelta(to next: [ProcessInfoRow], table: NSTableView) -> CGFloat {
            let visible = table.rows(in: table.visibleRect)
            guard visible.location != NSNotFound, visible.length > 0 else { return 0 }
            let positions = Dictionary(next.enumerated().map { ($0.element.identity, $0.offset) },
                                       uniquingKeysWith: { first, _ in first })
            for i in visible.location..<NSMaxRange(visible) where rows.indices.contains(i) {
                if let j = positions[rows[i].identity] {
                    return CGFloat(j - i) * (table.rowHeight + table.intercellSpacing.height)
                }
            }
            return 0
        }

        private func render(_ next: [ProcessInfoRow], reset: Bool = false) {
            guard let table = tableView, let scroll = scrollView else { return }
            let clip = scroll.contentView
            var target = clip.bounds
            if reset {
                target.origin = NSPoint(x: -clip.contentInsets.left, y: -clip.contentInsets.top)
            } else if !atTop {
                target.origin.y += anchorDelta(to: next, table: table)
            }
            updating = true
            defer {
                lastY = clip.bounds.minY
                updating = false
            }
            let previous = rows
            rows = next
            if previous.count != next.count { table.noteNumberOfRowsChanged() }
            // Existing cells are reusable even if another process moved into
            // that index. Offscreen rows use the new data source on demand.
            table.enumerateAvailableRowViews { [self] rowView, index in
                guard next.indices.contains(index) else { return }
                let old = previous.indices.contains(index) ? previous[index] : nil
                let new = next[index]
                guard old != new else { return }
                let different = old?.identity != new.identity || old?.name != new.name
                if different || old?.cpuPercent != new.cpuPercent {
                    (rowView.view(atColumn: 0) as? ProcessNameCell)?.configure(new)
                    (rowView.view(atColumn: 2) as? ProcessCPUCell)?.configure(new)
                }
                if different {
                    (rowView.view(atColumn: 1) as? ProcessTextCell)?.configure(String(new.pid), secondary: true)
                    (rowView.view(atColumn: 5) as? ProcessQuitCell)?.configure(
                        new, target: self, action: #selector(quitClicked(_:)))
                }
                if old?.memoryBytes != new.memoryBytes {
                    (rowView.view(atColumn: 3) as? ProcessTextCell)?.configure(Format.bytes(new.memoryBytes), secondary: false)
                }
                if old?.threads != new.threads {
                    (rowView.view(atColumn: 4) as? ProcessTextCell)?.configure(String(new.threads), secondary: true)
                }
            }
            syncSelection()
            let constrained = clip.constrainBoundsRect(target)
            if clip.bounds.origin != constrained.origin {
                clip.scroll(to: constrained.origin)
                scroll.reflectScrolledClipView(clip)
            }
            if !scrolling { warmIcons() }
        }

        private func warmIcons() {
            prewarm?.cancel()
            let snapshot = rows
            prewarm = Task(priority: .utility) { @MainActor in
                await ProcessIconCache.prewarm(snapshot)
            }
        }

        // MARK: Quit

        @objc func quitClicked(_ sender: NSButton) {
            guard let cell = sender.superview as? ProcessQuitCell,
                  let process = rows.first(where: { $0.identity == cell.identity })
            else { return }
            onQuit?(process)
        }

        func menuNeedsUpdate(_ menu: NSMenu) {
            menu.removeAllItems()
            guard let tableView, tableView.clickedRow >= 0,
                  tableView.clickedRow < rows.count else { return }
            let process = rows[tableView.clickedRow]
            let item = NSMenuItem(
                title: "Quit \(process.name) (PID \(process.pid))…",
                action: #selector(quitFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = process.identity
            item.isEnabled = process.pid > 1
                && process.pid != ProcessInfo.processInfo.processIdentifier
            menu.addItem(item)
        }

        @objc func quitFromMenu(_ sender: NSMenuItem) {
            guard let identity = sender.representedObject as? ProcessIdentity,
                  let process = rows.first(where: { $0.identity == identity })
            else { return }
            onQuit?(process)
        }

        // MARK: Native scroll lifecycle

        private var atTop: Bool {
            guard let clip = scrollView?.contentView else { return true }
            return clip.bounds.minY + clip.contentInsets.top <= 0.5
        }

        func observeScrolling() {
            guard let scrollView else { return }
            let clip = scrollView.contentView
            lastY = clip.bounds.minY
            clip.postsBoundsChangedNotifications = true
            let center = NotificationCenter.default
            center.addObserver(self, selector: #selector(startLiveScroll),
                               name: NSScrollView.willStartLiveScrollNotification, object: scrollView)
            center.addObserver(self, selector: #selector(endLiveScroll),
                               name: NSScrollView.didEndLiveScrollNotification, object: scrollView)
            center.addObserver(self, selector: #selector(boundsChanged),
                               name: NSView.boundsDidChangeNotification, object: clip)
        }

        func stopObserving() {
            NotificationCenter.default.removeObserver(self)
            settleTimer?.invalidate()
            settleTimer = nil
            prewarm?.cancel()
            tableView?.delegate = nil
            tableView?.dataSource = nil
        }

        private func beginScrolling() {
            guard !scrolling else { return }
            scrolling = true
            prewarm?.cancel()
        }

        @objc private func startLiveScroll() {
            liveGesture = true
            settleTimer?.invalidate()
            settleTimer = nil
            beginScrolling()
        }

        @objc private func endLiveScroll() {
            liveGesture = false
            scheduleSettle()
        }

        @objc private func boundsChanged() {
            guard !updating, let y = scrollView?.contentView.bounds.minY, y != lastY else { return }
            lastY = y
            beginScrolling()
            if !liveGesture { scheduleSettle() }
        }

        // Wheel, keyboard and scrollbar movements don't always produce
        // a gesture pair. Reuse one timer during the momentum tail.
        private func scheduleSettle() {
            let deadline = Date(timeIntervalSinceNow: 0.35)
            if let settleTimer {
                settleTimer.fireDate = deadline
            } else {
                let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.settle() }
                }
                settleTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }

        private func settle() {
            settleTimer = nil
            guard !liveGesture else { return }
            scrolling = false
            if pending || (atTop && held) {
                pending = false
                render(atTop ? latest : ProcessList.retainingOrder(rows, latest: latest))
            } else {
                warmIcons()
            }
            let shouldHold = !atTop
            if held != shouldHold {
                held = shouldHold
                onHold?(held)
            }
        }
    }
}

/// Name cell: app icon + load dot + name. Reused, no SwiftUI hosting.
private final class ProcessNameCell: NSTableCellView {
    private let dot = NSView()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyDown
        let label = NSTextField(labelWithString: "")
        label.lineBreakMode = .byTruncatingTail
        label.font = .systemFont(ofSize: 13)
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        imageView = icon
        textField = label
        addSubview(icon); addSubview(dot); addSubview(label)
        icon.translatesAutoresizingMaskIntoConstraints = false
        dot.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            dot.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 8),
            dot.heightAnchor.constraint(equalToConstant: 8),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ process: ProcessInfoRow) {
        imageView?.image = ProcessIconCache.icon(for: process)
        textField?.stringValue = process.name
        toolTip = "\(process.name) · PID \(process.pid)"
        setAccessibilityLabel("\(process.name), PID \(process.pid)")
        let color: NSColor
        if let cpu = process.cpuPercent {
            color = cpu >= 50 ? .systemRed
                : cpu >= 20 ? .systemOrange
                : cpu >= 5 ? .systemYellow : .systemGreen
        } else { color = .secondaryLabelColor }
        dot.layer?.backgroundColor = color.cgColor
    }
}

/// CPU cell: load bar (custom-drawn, no layer tree) + percent.
private final class ProcessCPUCell: NSTableCellView {
    private let bar = ProcessBarView()
    private let label = NSTextField(labelWithString: "")
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        addSubview(bar); addSubview(label)
        bar.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            bar.centerYAnchor.constraint(equalTo: centerYAnchor),
            bar.widthAnchor.constraint(equalToConstant: 56),
            bar.heightAnchor.constraint(equalToConstant: 6),
            label.leadingAnchor.constraint(equalTo: bar.trailingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ process: ProcessInfoRow) {
        bar.fraction = process.cpuPercent.map { min($0 / 100, 1) } ?? 0
        label.stringValue = process.cpuPercent
            .map { Format.percent1($0) } ?? "Unavailable"
    }
}

private final class ProcessBarView: NSView {
    var fraction: Double = 0 { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        let track = NSBezierPath(roundedRect: bounds, xRadius: 3, yRadius: 3)
        NSColor.quaternaryLabelColor.setFill()
        track.fill()
        guard fraction > 0 else { return }
        let width = max(bounds.width * CGFloat(fraction), 3)
        let fill = NSBezierPath(
            roundedRect: NSRect(x: 0, y: 0, width: width, height: bounds.height),
            xRadius: 3, yRadius: 3)
        NSColor.systemOrange.setFill()
        fill.fill()
    }
}

/// Plain numeric text cell.
private final class ProcessTextCell: NSTableCellView {
    private let label = NSTextField(labelWithString: "")
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.lineBreakMode = .byTruncatingTail
        textField = label
        addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ text: String, secondary: Bool) {
        label.stringValue = text
        label.textColor = secondary ? .secondaryLabelColor : .labelColor
    }
}

/// A reused cell always targets the displayed process lifetime.
private final class ProcessQuitCell: NSTableCellView {
    private(set) var identity: ProcessIdentity?
    private let button = NSButton()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        button.image = NSImage(systemSymbolName: "xmark.circle",
                               accessibilityDescription: "Quit process")
        button.isBordered = false
        button.imagePosition = .imageOnly
        addSubview(button)
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.centerXAnchor.constraint(equalTo: centerXAnchor),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
            button.widthAnchor.constraint(equalToConstant: 24),
            button.heightAnchor.constraint(equalToConstant: 24),
        ])
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func configure(_ process: ProcessInfoRow, target: AnyObject,
                   action: Selector) {
        identity = process.identity
        button.target = target
        button.action = action
        button.isEnabled = process.pid > 1
            && process.pid != ProcessInfo.processInfo.processIdentifier
        button.toolTip = "Quit \(process.name) (asks first)"
        button.setAccessibilityLabel("Quit \(process.name), PID \(process.pid)")
    }
}
