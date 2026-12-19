import AppKit
import XCTest
@testable import MacPulse

final class ProcessTableTests: XCTestCase {
    private func row(_ id: Int32, _ cpu: Double? = 1, start: Double = 100) -> ProcessInfoRow {
        ProcessInfoRow(pid: id, name: "Process \(id)", cpuPercent: cpu,
                       memoryBytes: 8192, threads: 2, startTime: start)
    }

    func testOrderAndValuesAreIndependent() {
        let prior = [row(1), row(2), row(3), row(4)]
        let latest = [row(3, 89), row(5, 75), row(2, 12), row(1, 2, start: 200)]
        let result = ProcessList.retainingOrder(prior, latest: latest)
        XCTAssertEqual(result, [latest[2], latest[0], latest[1], latest[3]])
    }

    func testDeterministicSortAndFilter() {
        let a = [row(22, nil), row(3, 1), row(2, 1)]
        XCTAssertEqual(ProcessList.sorted(a, search: "", byCPU: true).map(\.pid), [2, 3, 22])
        XCTAssertEqual(ProcessList.sorted(a, search: "PROCESS 2", byCPU: false).map(\.pid), [2, 22])
    }
}

extension ProcessTableTests {
    @MainActor
    private func fixture(_ initial: [ProcessInfoRow]) -> (ProcessTable.Coordinator, NSScrollView, NSTableView) {
        _ = NSApplication.shared
        let view = ProcessTable(rows: initial, selection: nil, sortRequest: 0,
                                onSelect: { _ in }, onQuit: { _ in }, onHold: { _ in })
        let coordinator = view.makeCoordinator()
        let scroll = view.makeScrollView(coordinator: coordinator)
        scroll.frame = NSRect(x: 0, y: 0, width: 930, height: 420)
        scroll.tile()
        scroll.layoutSubtreeIfNeeded()
        let table = scroll.documentView as! NSTableView
        table.layoutSubtreeIfNeeded()
        return (coordinator, scroll, table)
    }

    @MainActor
    func testMomentumCoalescesSamplesAndPreservesOffsetWhenEarlierProcessesExit() async throws {
        let initial = (1...500).map { row(Int32($0)) }
        let (coordinator, scroll, table) = fixture(initial)
        defer { coordinator.stopObserving() }
        let clip = scroll.contentView
        XCTAssertEqual(table.numberOfRows, 500)
        let start = table.rect(ofRow: 100).minY + 7
        let selected = initial[105].identity
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        clip.scroll(to: NSPoint(x: 0, y: start))
        coordinator.receive([row(999)], selection: selected, request: 0)
        try await Task.sleep(nanoseconds: 420_000_000)
        XCTAssertEqual(coordinator.rows, initial, "A live gesture must not time out")
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        var latest = Array(initial.dropFirst(8).reversed())
        latest[0].cpuPercent = 97
        coordinator.receive(latest, selection: selected, request: 0)
        clip.scroll(to: NSPoint(x: 0, y: start + 30))
        XCTAssertEqual(coordinator.rows, initial)
        try await Task.sleep(nanoseconds: 480_000_000)
        XCTAssertEqual(table.numberOfRows, 492)
        XCTAssertEqual(coordinator.rows.first?.pid, 9)
        XCTAssertEqual(coordinator.rows.last?.cpuPercent, 97)
        XCTAssertEqual(table.selectedRow, 97)
        XCTAssertEqual(clip.bounds.minY, table.rect(ofRow: 93).minY + 7, accuracy: 0.5)
        clip.scroll(to: NSPoint(x: 0, y: -clip.contentInsets.top))
        try await Task.sleep(nanoseconds: 480_000_000)
        XCTAssertEqual(coordinator.rows, latest)
        XCTAssertEqual(table.selectedRow, 394)
    }

    @MainActor
    func testSearchAndSortResetPositionAndNeverRetargetAReusedPID() async throws {
        let initial = (1...200).map { row(Int32($0)) }
        let (coordinator, scroll, table) = fixture(initial)
        defer { coordinator.stopObserving() }
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: 900))
        coordinator.receive([row(52, 30, start: 200)], selection: initial[51].identity, request: 1)
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertEqual(clip.bounds.minY, -clip.contentInsets.top, accuracy: 0.5)
        coordinator.receive([], selection: nil, request: 2)
        XCTAssertEqual(table.numberOfRows, 0)
        coordinator.receive(initial, selection: nil, request: 3)
        XCTAssertEqual(table.numberOfRows, 200)
    }

    @MainActor
    func testValueOnlyUpdateDoesNotReplaceExistingPIDCell() async throws {
        let initial = (1...100).map { row(Int32($0)) }
        let (coordinator, _, table) = fixture(initial)
        defer { coordinator.stopObserving() }
        let pidCell = try XCTUnwrap(table.view(atColumn: 1, row: 2, makeIfNecessary: true))
        let threads = try XCTUnwrap(table.view(atColumn: 4, row: 2, makeIfNecessary: true) as? NSTableCellView)
        var updated = initial
        updated[2].threads = 8
        coordinator.receive(updated, selection: nil, request: 0)
        XCTAssertTrue(table.view(atColumn: 1, row: 2, makeIfNecessary: true) === pidCell)
        XCTAssertEqual(threads.textField?.stringValue, "8")
    }
}

extension ProcessTableTests {
    @MainActor
    func testWheelScrollStaysAnchoredAcrossIdleSamplesAndAnchorExit() async throws {
        let sorted = (1...500).map { row(Int32($0)) }
        let (coordinator, scroll, table) = fixture(sorted)
        defer { coordinator.stopObserving() }
        var changes = [Bool]()
        coordinator.onHold = { changes.append($0) }
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: table.rect(ofRow: 105).minY + 9))
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(changes, [true])
        let neighbourY = table.rect(ofRow: 106).minY - clip.bounds.minY
        let neighbour = sorted[106].identity
        var sample = Array(sorted.reversed())
        sample.removeAll { $0.pid == 106 || $0.pid == 1 }
        for i in 0..<3 {
            sample[0].threads += 1
            sample.append(row(Int32(700 + i)))
            coordinator.receive(sample, selection: nil, request: 0)
            let position = try XCTUnwrap(coordinator.rows.firstIndex { $0.identity == neighbour })
            XCTAssertEqual(table.rect(ofRow: position).minY - clip.bounds.minY, neighbourY, accuracy: 0.5)
            XCTAssertEqual(coordinator.rows.first { $0.pid == 500 }?.threads, Int32(3 + i))
        }
        XCTAssertEqual(changes, [true], "Internal scroll corrections must not restart the timer")
        coordinator.receive(sample, selection: nil, request: 1)
        XCTAssertEqual(coordinator.rows, sample)
        XCTAssertEqual(clip.bounds.minY, -clip.contentInsets.top, accuracy: 0.5)
    }

    @MainActor
    func testSameCountReplacementUpdatesReusedNameAndPID() async throws {
        let initial = (1...40).map { row(Int32($0)) }
        let (coordinator, scroll, table) = fixture(initial)
        defer { coordinator.stopObserving(); withExtendedLifetime(scroll) {} }
        let pid = try XCTUnwrap(table.view(atColumn: 1, row: 1, makeIfNecessary: true) as? NSTableCellView)
        let name = try XCTUnwrap(table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSTableCellView)
        var next = initial
        next[1] = row(1234)
        coordinator.receive(next, selection: nil, request: 0)
        XCTAssertEqual(pid.textField?.stringValue, "1234")
        XCTAssertEqual(name.textField?.stringValue, "Process 1234")
    }
}
