import Foundation
import IOKit
import IOKit.pwr_mgt
import Security
import MacPulseCore

// MacPulseFanHelper — privileged launchd daemon (root), XPC only.
//
// Installed to /Library/PrivilegedHelperTools/com.prem.macpulse.fanhelper
// with a launchd plist in /Library/LaunchDaemons, only after the user's
// admin approval in the system dialog. It does exactly three things:
// set a fan to a clamped manual target, return fans to automatic, and
// report status. Every safety rule is enforced here, not trusted to the
// client: clamp to the fan's reported [min, max], refuse manual mode at
// unknown/≥100 °C CPU temperature, verify every write by reading back,
// restore automatic on heartbeat loss / client disconnect / sleep /
// SIGTERM. See docs/FAN-CONTROL.md.

func log(_ message: String) {
    NSLog("MacPulseFanHelper: %@", message)
}

// MARK: - SMC read/write (undocumented AppleSMC user client, selector 2)

final class SMC {
    private var connection: io_connect_t = 0
    private(set) var available = false

    init() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        available = IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS
    }
    deinit { if connection != 0 { IOServiceClose(connection) } }

    private func call(_ buffer: [UInt8]) -> [UInt8]? {
        guard available else { return nil }
        var input = buffer
        var output = [UInt8](repeating: 0, count: 80)
        var outputSize = 80
        let kr = IOConnectCallStructMethod(connection, 2, &input, 80, &output, &outputSize)
        return kr == KERN_SUCCESS ? output : nil
    }

    private func keyInfo(_ key: String) -> (size: Int, type: String, info: [UInt8])? {
        let chars = Array(key.utf8)
        guard chars.count == 4 else { return nil }
        var query = [UInt8](repeating: 0, count: 80)
        query[0] = chars[3]; query[1] = chars[2]; query[2] = chars[1]; query[3] = chars[0]
        query[42] = 9 // SMC_CMD_READ_KEYINFO
        guard let info = call(query), info[40] == 0 else { return nil }
        let size = Int(info[28]) | Int(info[29]) << 8 | Int(info[30]) << 16 | Int(info[31]) << 24
        guard size > 0, size <= 32 else { return nil }
        let type = String(bytes: [info[35], info[34], info[33], info[32]], encoding: .ascii) ?? "????"
        return (size, type, info)
    }

    func read(_ key: String) -> (type: String, bytes: [UInt8])? {
        guard let (size, type, info) = keyInfo(key) else { return nil }
        var request = [UInt8](repeating: 0, count: 80)
        let chars = Array(key.utf8)
        request[0] = chars[3]; request[1] = chars[2]; request[2] = chars[1]; request[3] = chars[0]
        request[42] = 5 // SMC_CMD_READ_BYTES
        for i in 28...36 { request[i] = info[i] }
        guard let out = call(request), out[40] == 0 else { return nil }
        return (type, Array(out[48..<(48 + size)]))
    }

    func double(_ key: String) -> Double? {
        guard let (type, bytes) = read(key) else { return nil }
        return Self.decode(type: type, bytes: bytes)
    }

    /// Write a numeric value, encoded in the key's own reported type.
    /// Returns true only if the SMC accepted the write (result byte 0).
    @discardableResult
    func write(_ key: String, value: Double) -> Bool {
        guard let (size, type, info) = keyInfo(key),
              let bytes = Self.encode(type: type, size: size, value: value) else { return false }
        var request = [UInt8](repeating: 0, count: 80)
        let chars = Array(key.utf8)
        request[0] = chars[3]; request[1] = chars[2]; request[2] = chars[1]; request[3] = chars[0]
        request[42] = 6 // SMC_CMD_WRITE_BYTES
        for i in 28...36 { request[i] = info[i] }
        for (i, b) in bytes.enumerated() { request[48 + i] = b }
        guard let out = call(request) else {
            log("SMC write \(key)=\(value) type=\(type) size=\(size): IOConnectCall failed")
            return false
        }
        log("SMC write \(key)=\(value) type=\(type) size=\(size) bytes=\(bytes.map { String(format: "%02x", $0) }.joined()) result=\(out[40]) status=\(out[41]) data8=\(out[42])")
        return out[40] == 0
    }

    static func decode(type: String, bytes: [UInt8]) -> Double? {
        switch type {
        case "flt ":
            guard bytes.count >= 4 else { return nil }
            let bits = UInt32(bytes[0]) | UInt32(bytes[1]) << 8
                | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24
            let v = Double(Float(bitPattern: bits))
            return v.isFinite ? v : nil
        case "fpe2":
            guard bytes.count >= 2 else { return nil }
            return Double(Int(bytes[0]) << 8 | Int(bytes[1])) / 4.0
        case "sp78":
            guard bytes.count >= 2 else { return nil }
            return Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256.0
        case "ui8 ":
            return bytes.first.map { Double($0) }
        case "ui16":
            guard bytes.count >= 2 else { return nil }
            return Double(Int(bytes[0]) << 8 | Int(bytes[1]))
        case "ui32":
            guard bytes.count >= 4 else { return nil }
            return Double(UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16
                          | UInt32(bytes[2]) << 8 | UInt32(bytes[3]))
        default:
            return nil
        }
    }

    static func encode(type: String, size: Int, value: Double) -> [UInt8]? {
        switch type {
        case "flt ":
            let bits = Float(value).bitPattern
            return [UInt8(bits & 0xff), UInt8((bits >> 8) & 0xff),
                    UInt8((bits >> 16) & 0xff), UInt8((bits >> 24) & 0xff)]
        case "fpe2":
            let raw = UInt16(max(0, min(65535, (value * 4).rounded())))
            return [UInt8(raw >> 8), UInt8(raw & 0xff)]
        case "ui8 ":
            return [UInt8(max(0, min(255, value.rounded())))]
        case "ui16":
            let raw = UInt16(max(0, min(65535, value.rounded())))
            return [UInt8(raw >> 8), UInt8(raw & 0xff)]
        case "ui32":
            let raw = UInt32(max(0, min(4_294_967_295, value.rounded())))
            return [UInt8(raw >> 24), UInt8((raw >> 16) & 0xff),
                    UInt8((raw >> 8) & 0xff), UInt8(raw & 0xff)]
        default:
            return nil
        }
    }
}

// MARK: - Fan controller (all safety enforcement lives here)

/// All mutable state is guarded by `lock`; SMC calls happen under it
/// (except read-only status helpers). Safe to share across the XPC,
/// watchdog, power-notification and signal contexts.
final class FanController: @unchecked Sendable {
    private let smc = SMC()
    private let lock = NSLock()
    private(set) var manualFans: Set<Int> = []
    private var manualTargets: [Int: Double] = [:]
    private var lastHeartbeat: Date?
    weak var ownerConnection: NSXPCConnection?

    var manualActive: Bool { lock.lock(); defer { lock.unlock() }; return !manualFans.isEmpty }

    func fanCount() -> Int {
        min(max(smc.double("FNum").map { Int($0) } ?? 0, 0), 8)
    }

    /// Hottest plausible CPU temperature, or nil if unknown.
    func cpuTemperature() -> Double? {
        ["TC0P", "TC0E", "TC0F", "TCMX"]
            .compactMap { SensorLogic.plausibleTemperature(smc.double($0)) }
            .max()
    }

    func statusText() -> String {
        guard smc.available else { return "SMC unavailable" }
        var parts: [String] = []
        for i in 0..<fanCount() {
            let rpm = smc.double("F\(i)Ac").map { "\(Int($0))" } ?? "?"
            let mode = smc.double("F\(i)Md").map { Int($0) }
            let target = smc.double("F\(i)Tg").map { "\(Int($0))" } ?? "?"
            parts.append("fan\(i) rpm=\(rpm) mode=\(mode.map(String.init) ?? "?") target=\(target)")
        }
        let temp = cpuTemperature().map { String(format: "%.1f", $0) } ?? "?"
        return parts.joined(separator: " ") + " cpuTempC=\(temp) manual=\(manualActive)"
    }

    func setFan(index: Int, rpm: Double) -> (Bool, String) {
        lock.lock(); defer { lock.unlock() }
        guard smc.available else { return (false, "SMC unavailable") }
        guard index >= 0, index < fanCount() else { return (false, "No fan \(index + 1) on this Mac") }
        guard let minRPM = SensorLogic.plausibleRPM(smc.double("F\(index)Mn")),
              let maxRPM = SensorLogic.plausibleRPM(smc.double("F\(index)Mx")),
              let clamped = FanControlLogic.clampedRPM(requested: rpm, minRPM: minRPM, maxRPM: maxRPM)
        else { return (false, "Fan \(index + 1) min/max unavailable — refusing manual control") }
        let temp = cpuTemperature()
        guard FanControlLogic.mayEnableManual(cpuTempCelsius: temp) else {
            return (false, "Refused: CPU temperature \(temp.map { "\(Int($0))°C" } ?? "unknown") — automatic thermal protection stays in charge")
        }
        // T2 Macs (e.g. MacBookPro16,1) silently ignore a lone manual-mode
        // write: Macs Fan Control's working sequence writes the target
        // first, then manual mode, and re-asserts mode repeatedly. Do the
        // same, verifying by read-back after each attempt.
        var modeBack: Int?
        var targetBack: Double?
        for attempt in 1...6 {
            _ = smc.write("F\(index)Tg", value: clamped)
            _ = smc.write("F\(index)Md", value: 1)
            Thread.sleep(forTimeInterval: 0.5)
            modeBack = smc.double("F\(index)Md").map { Int($0) }
            targetBack = smc.double("F\(index)Tg")
            log("fan \(index) attempt \(attempt): mode=\(modeBack.map(String.init) ?? "?") target=\(targetBack.map { "\(Int($0))" } ?? "?")")
            if modeBack == 1, let targetBack, abs(targetBack - clamped) < 1 { break }
            Thread.sleep(forTimeInterval: 0.5)
        }
        guard modeBack == 1, let targetBack, abs(targetBack - clamped) < 1 else {
            _ = smc.write("F\(index)Md", value: 0)
            return (false, "Verification failed for fan \(index + 1) (mode=\(modeBack.map(String.init) ?? "?"), target=\(targetBack.map { "\(Int($0))" } ?? "?")); restored automatic")
        }
        manualFans.insert(index)
        manualTargets[index] = clamped
        lastHeartbeat = Date()
        log("fan \(index) manual target \(Int(clamped)) RPM verified (requested \(Int(rpm)), range \(Int(minRPM))-\(Int(maxRPM)), cpuTemp \(temp.map { "\(Int($0))" } ?? "?")C)")
        return (true, "Fan \(index + 1) manual at \(Int(clamped)) RPM (verified mode=1 target=\(Int(targetBack)))")
    }

    @discardableResult
    func returnToAutomatic(reason: String) -> (Bool, String) {
        lock.lock(); defer { lock.unlock() }
        guard smc.available else { return (false, "SMC unavailable") }
        var ok = true
        for i in 0..<fanCount() {
            // T2 SMC mode changes land asynchronously: a single write +
            // immediate read-back can still show mode=1 (observed live
            // 2026-12-19, disconnect restore ok=false). Re-assert and
            // re-read, mirroring the setFan sequence.
            var restored = false
            for _ in 0..<6 {
                if smc.double("F\(i)Md").map({ Int($0) }) == 0 { restored = true; break }
                _ = smc.write("F\(i)Md", value: 0)
                Thread.sleep(forTimeInterval: 0.5)
            }
            if !restored && smc.double("F\(i)Md").map({ Int($0) }) == 0 { restored = true }
            if !restored { ok = false }
        }
        manualFans.removeAll()
        manualTargets.removeAll()
        lastHeartbeat = nil
        ownerConnection = nil
        log("returned to automatic (\(reason)) ok=\(ok) \(statusTextLocked())")
        return (ok, ok ? "Automatic fan control restored (verified mode=0)"
                       : "Could not verify automatic mode — check fan status")
    }

    private func statusTextLocked() -> String {
        // statusText() without re-taking the lock (manualActive would deadlock).
        var parts: [String] = []
        for i in 0..<fanCount() {
            let mode = smc.double("F\(i)Md").map { Int($0) }
            parts.append("fan\(i) mode=\(mode.map(String.init) ?? "?")")
        }
        return parts.joined(separator: " ")
    }

    func heartbeat() {
        lock.lock(); defer { lock.unlock() }
        lastHeartbeat = Date()
        // thermalmonitord may reclaim manual mode; re-assert while the
        // client is alive, unless temperature says stop.
        guard !manualTargets.isEmpty else { return }
        guard FanControlLogic.mayEnableManual(cpuTempCelsius: cpuTemperature()) else {
            log("heartbeat: temperature critical/unknown, restoring automatic")
            // Inline restore (lock already held).
            for i in 0..<fanCount() { _ = smc.write("F\(i)Md", value: 0) }
            manualFans.removeAll(); manualTargets.removeAll(); lastHeartbeat = nil
            return
        }
        for (index, target) in manualTargets {
            if smc.double("F\(index)Md").map({ Int($0) }) != 1 {
                _ = smc.write("F\(index)Tg", value: target)
                _ = smc.write("F\(index)Md", value: 1)
                log("heartbeat: re-asserted fan \(index) manual target \(Int(target))")
            }
        }
    }

    /// Called by the watchdog timer and on client disconnect.
    func watchdogCheck(reason: String) {
        let should: Bool
        lock.lock()
        should = FanWatchdogLogic.shouldRestore(manualActive: !manualFans.isEmpty,
                                                lastHeartbeat: lastHeartbeat, now: Date())
        lock.unlock()
        if should { returnToAutomatic(reason: reason) }
    }

    func clientDisconnected(_ connection: NSXPCConnection) {
        lock.lock()
        let isOwner = ownerConnection === connection
        lock.unlock()
        if isOwner && manualActive {
            returnToAutomatic(reason: "app disconnected (quit/crash)")
        }
    }
}

// MARK: - XPC service

final class HelperService: NSObject, FanHelperProtocol {
    let controller: FanController
    init(controller: FanController) { self.controller = controller }

    func getStatus(reply: @escaping (Bool, String) -> Void) {
        reply(controller.manualActive, controller.statusText())
    }
    func setFan(index: Int, rpm: Double, reply: @escaping (Bool, String) -> Void) {
        if let connection = NSXPCConnection.current() {
            controller.ownerConnection = connection
        }
        let (ok, message) = controller.setFan(index: index, rpm: rpm)
        reply(ok, message)
    }
    func returnToAutomatic(reply: @escaping (Bool, String) -> Void) {
        let (ok, message) = controller.returnToAutomatic(reason: "user requested")
        reply(ok, message)
    }
    func heartbeat(reply: @escaping (Bool) -> Void) {
        controller.heartbeat()
        reply(true)
    }
}

final class ListenerDelegate: NSObject, NSXPCListenerDelegate {
    let controller: FanController
    init(controller: FanController) { self.controller = controller }

    /// Only the MacPulse app may command the helper: valid signature with
    /// identifier com.prem.macpulse (ad-hoc signing has no Team ID to pin —
    /// see FanHelperPeerLogic for the honest limits of this check).
    private func isAllowedPeer(_ connection: NSXPCConnection) -> Bool {
        var code: SecCode?
        let attrs = [kSecGuestAttributePid: NSNumber(value: connection.processIdentifier)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attrs, [], &code) == errSecSuccess,
              let code else { return false }
        var requirement: SecRequirement?
        let reqText = "identifier \"\(FanHelperConstants.appBundleIdentifier)\"" as CFString
        guard SecRequirementCreateWithString(reqText, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    func listener(_ listener: NSXPCListener,
                  shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard isAllowedPeer(connection) else {
            log("rejected XPC peer pid=\(connection.processIdentifier) (not MacPulse)")
            return false
        }
        connection.exportedInterface = NSXPCInterface(with: FanHelperProtocol.self)
        connection.exportedObject = HelperService(controller: controller)
        connection.invalidationHandler = { [weak controller] in
            controller?.clientDisconnected(connection)
        }
        connection.interruptionHandler = { [weak controller] in
            controller?.clientDisconnected(connection)
        }
        connection.resume()
        return true
    }
}

// MARK: - Sleep/wake + signals + watchdog

// Top-level globals are main-actor isolated in Swift 6; these are
// deliberately nonisolated because the C power/signal callbacks and
// the watchdog timer must reach them. FanController is lock-guarded;
// the ports are set once at startup before any callback can fire.
let controller = FanController()
nonisolated(unsafe) var powerPort: io_connect_t = 0
nonisolated(unsafe) var notificationPort: IONotificationPortRef?
nonisolated(unsafe) var powerNotifier: io_object_t = 0

nonisolated(unsafe) let powerCallback: IOServiceInterestCallback = { _, _, messageType, messageArgument in
    // kIOMessageSystemWillSleep = 0xe0000280, kIOMessageSystemHasPoweredOn = 0xe0000300
    if messageType == 0xe0000280 {
        if controller.manualActive {
            controller.returnToAutomatic(reason: "system going to sleep")
        }
        IOAllowPowerChange(powerPort, Int(bitPattern: messageArgument))
    } else if messageType == 0xe0000270 { // kIOMessageCanSystemSleep
        IOAllowPowerChange(powerPort, Int(bitPattern: messageArgument))
    }
    // After wake we deliberately stay automatic; the user re-enables manual
    // explicitly if they still want it.
}

func installPowerNotifications() {
    powerPort = IORegisterForSystemPower(nil, &notificationPort, powerCallback, &powerNotifier)
    let runLoopSource = notificationPort.map { IONotificationPortGetRunLoopSource($0) }
    if let runLoopSource = runLoopSource ?? nil {
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource.takeUnretainedValue(), .commonModes)
    } else {
        log("WARNING: could not register for sleep notifications")
    }
}

signal(SIGTERM) { _ in
    controller.returnToAutomatic(reason: "helper SIGTERM")
    exit(0)
}
signal(SIGINT) { _ in
    controller.returnToAutomatic(reason: "helper SIGINT")
    exit(0)
}

installPowerNotifications()

let watchdog = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    controller.watchdogCheck(reason: "heartbeat lost (app quit/crash/hang)")
}
RunLoop.current.add(watchdog, forMode: .common)

let delegate = ListenerDelegate(controller: controller)
let listener = NSXPCListener(machServiceName: FanHelperConstants.machServiceName)
listener.delegate = delegate
listener.resume()
log("started uid=\(getuid()) \(controller.statusText())")
RunLoop.current.run()
