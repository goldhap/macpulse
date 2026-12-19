import Foundation
import Observation
import MacPulseCore

// App-side client for the privileged fan helper (launchd daemon + XPC).
// Install/uninstall run a bundled script through the system admin dialog
// (osascript "with administrator privileges") — the password is typed by
// the user into macOS's own prompt, never into MacPulse or chat.
// SMJobBless/SMAppService.daemon need team-signed apps; MacPulse is ad-hoc
// signed, so a classic launchd daemon is used instead (docs/FAN-CONTROL.md).

enum FanHelperState: Equatable {
    case unknown
    case notInstalled
    case installed(manualActive: Bool, status: String)
    case error(String)
}

@MainActor
@Observable
final class FanControlClient {
    private(set) var state: FanHelperState = .unknown
    private(set) var busy = false
    private(set) var lastMessage: String? = nil

    @ObservationIgnored private var connection: NSXPCConnection?
    @ObservationIgnored private var heartbeatTimer: Timer?

    var manualActive: Bool {
        if case .installed(let manual, _) = state { return manual }
        return false
    }
    var isInstalled: Bool {
        if case .installed = state { return true }
        return false
    }
    /// Raw helper status for Advanced details / troubleshooting only.
    var rawStatus: String {
        switch state {
        case .unknown: return "state=unknown"
        case .notInstalled: return "state=notInstalled"
        case .installed(let manual, let status): return "state=installed manual=\(manual) \(status)"
        case .error(let message): return "state=error message=\(message)"
        }
    }
    var stateLabel: String {
        switch state {
        case .unknown: return "Checking"
        case .notInstalled: return "Not installed"
        case .installed: return "Installed and connected"
        case .error: return "Installed but not responding"
        }
    }
    /// One truthful status line used by every screen (Fans,
    /// System, Settings) so they can never disagree.
    var statusSummary: String {
        switch state {
        case .unknown:
            return "Fan helper: checking…"
        case .notInstalled:
            return "Fan helper: not installed — fans are automatic (macOS). Manual control is disabled until the helper is installed from the Fans tab."
        case .installed(let manual, _):
            return manual
                ? "Fan helper: installed and verified — MANUAL fan control is active. Return to Automatic in the Fans tab."
                : "Fan helper: installed and verified — fans are automatic (macOS). Manual control is available in the Fans tab after confirmation."
        case .error(let message):
            return "Fan helper: installed but not responding (\(message)) — manual control is disabled; fans stay automatic (macOS)."
        }
    }

    private func proxy() -> FanHelperProtocol? {
        if connection == nil {
            let conn = NSXPCConnection(machServiceName: FanHelperConstants.machServiceName,
                                       options: .privileged)
            conn.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
            conn.invalidationHandler = { [weak self] in
                Task { @MainActor in self?.connection = nil }
            }
            conn.resume()
            connection = conn
        }
        return connection?.remoteObjectProxyWithErrorHandler { [weak self] error in
            Task { @MainActor in
                self?.connection = nil
                self?.stopHeartbeat()
                // Distinguish "never installed" from "was installed and
                // stopped answering" — the UI wording differs.
                if self?.isInstalled == true {
                    self?.state = .error(error.localizedDescription)
                } else if self?.state != .notInstalled {
                    self?.state = .notInstalled
                }
            }
        } as? FanHelperProtocol
    }

    func refreshStatus() {
        guard let proxy = proxy() else { state = .notInstalled; return }
        // If the daemon isn't installed, the XPC error handler fires and
        // flips state to .notInstalled; a reply means it is installed.
        proxy.getStatus { [weak self] manual, status in
            Task { @MainActor in
                self?.state = .installed(manualActive: manual, status: status)
                if manual { self?.startHeartbeat() }
            }
        }
        // Give a missing daemon a moment to error out before assuming.
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if self?.state == .unknown { self?.state = .notInstalled }
        }
    }

    func setFan(index: Int, rpm: Double) {
        guard let proxy = proxy() else { lastMessage = "Helper not reachable"; return }
        busy = true
        proxy.setFan(index: index, rpm: rpm) { [weak self] ok, message in
            Task { @MainActor in
                self?.busy = false
                self?.lastMessage = message
                if ok { self?.startHeartbeat() }
                self?.refreshStatus()
            }
        }
    }

    /// Apply targets to several fans one after another (preset / Apply
    /// All). Stops at the first failure and reports it; fans already set
    /// stay manual until Return to Automatic, which the UI offers.
    func setFans(_ targets: [(index: Int, rpm: Double)]) {
        guard let proxy = proxy() else { lastMessage = "Helper not reachable"; return }
        guard !targets.isEmpty else { return }
        busy = true
        func next(_ i: Int) {
            guard i < targets.count else {
                busy = false
                lastMessage = "Manual fan control applied to \(targets.count) fan\(targets.count == 1 ? "" : "s")."
                startHeartbeat()
                refreshStatus()
                return
            }
            proxy.setFan(index: targets[i].index, rpm: targets[i].rpm) { [weak self] ok, message in
                Task { @MainActor in
                    guard let self else { return }
                    if ok {
                        next(i + 1)
                    } else {
                        self.busy = false
                        self.lastMessage = message
                        self.refreshStatus()
                    }
                }
            }
        }
        next(0)
    }

    func returnToAutomatic() {
        guard let proxy = proxy() else { lastMessage = "Helper not reachable"; return }
        busy = true
        proxy.returnToAutomatic { [weak self] _, message in
            Task { @MainActor in
                self?.busy = false
                self?.lastMessage = message
                self?.stopHeartbeat()
                self?.refreshStatus()
            }
        }
    }

    /// Called on app quit: best-effort synchronous-ish restore. The helper
    /// watchdog (heartbeat loss / disconnect) is the real guarantee.
    func restoreAutomaticOnQuit() {
        guard manualActive, let proxy = proxy() else { return }
        let semaphore = DispatchSemaphore(value: 0)
        proxy.returnToAutomatic { _, _ in semaphore.signal() }
        _ = semaphore.wait(timeout: .now() + 2)
    }

    private func startHeartbeat() {
        guard heartbeatTimer == nil else { return }
        heartbeatTimer = Timer.scheduledTimer(
            withTimeInterval: FanHelperConstants.heartbeatIntervalSeconds, repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.proxy()?.heartbeat { _ in }
            }
        }
    }

    private func stopHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    // MARK: - Install / uninstall (system admin dialog)

    func installHelper() { runAdminScript(named: "install-fan-helper.sh", passContents: true) }
    func uninstallHelper() {
        returnToAutomatic()
        runAdminScript(named: "uninstall-fan-helper.sh", passContents: false)
    }

    private func runAdminScript(named name: String, passContents: Bool) {
        guard let resourceURL = Bundle.main.resourceURL else {
            lastMessage = "App bundle resources not found — run the built MacPulse.app"
            return
        }
        let script = resourceURL.appendingPathComponent(name).path
        let contents = Bundle.main.bundleURL.appendingPathComponent("Contents").path
        let command = passContents
            ? "/bin/bash \(shellQuoted(script)) \(shellQuoted(contents))"
            : "/bin/bash \(shellQuoted(script))"
        let prompt = name.hasPrefix("install")
            ? "MacPulse wants to install its fan-control helper. It runs as a background daemon so MacPulse can set fan speeds safely."
            : "MacPulse wants to remove its fan-control helper daemon."
        let appleScript = "do shell script \(appleScriptQuoted(command)) with administrator privileges with prompt \(appleScriptQuoted(prompt))"
        busy = true
        lastMessage = "Waiting for admin approval in the system dialog…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", appleScript]
            let outPipe = Pipe(), errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            var result: String
            do {
                try process.run()
                process.waitUntilExit()
                let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(),
                                 encoding: .utf8) ?? ""
                let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(),
                                 encoding: .utf8) ?? ""
                if process.terminationStatus == 0 {
                    result = out.trimmingCharacters(in: .whitespacesAndNewlines)
                } else if err.contains("User canceled") || err.contains("-128") {
                    result = "Admin approval was cancelled — helper not changed."
                } else {
                    result = "Helper script failed: \(err.trimmingCharacters(in: .whitespacesAndNewlines))"
                }
            } catch {
                result = "Could not start admin dialog: \(error.localizedDescription)"
            }
            Task { @MainActor in
                self?.busy = false
                self?.lastMessage = result
                self?.connection = nil
                self?.state = .unknown
                self?.refreshStatus()
            }
        }
    }

    private func shellQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
    private func appleScriptQuoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}

// MARK: - CLI (verification without GUI clicking; same XPC path as the UI)

/// MacPulse --fan-helper-status | --fan-set <rpm> [fanIndex] | --fan-auto
///          --install-fan-helper | --uninstall-fan-helper
/// Returns true if a fan CLI flag was handled (caller should exit).
func handleFanCLIAndExitIfNeeded() {
    let args = CommandLine.arguments
    let fanFlags = ["--fan-helper-status", "--fan-set", "--fan-auto",
                    "--install-fan-helper", "--uninstall-fan-helper"]
    guard args.contains(where: fanFlags.contains) else { return }

    if args.contains("--install-fan-helper") || args.contains("--uninstall-fan-helper") {
        let install = args.contains("--install-fan-helper")
        // Reuse the exact admin-dialog path the UI button uses.
        let semaphore = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let client = FanControlClient()
            if install { client.installHelper() } else { client.uninstallHelper() }
            // Wait until busy clears (dialog answered) or 5 minutes pass.
            for _ in 0..<600 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !client.busy { break }
            }
            print(client.lastMessage ?? "no result")
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + 310)
        exit(0)
    }

    let conn = NSXPCConnection(machServiceName: FanHelperConstants.machServiceName,
                               options: .privileged)
    conn.remoteObjectInterface = NSXPCInterface(with: FanHelperProtocol.self)
    let semaphore = DispatchSemaphore(value: 0)
    var exitCode: Int32 = 0
    let proxy = conn.remoteObjectProxyWithErrorHandler { error in
        print("helper not reachable (not installed?): \(error.localizedDescription)")
        exitCode = 2
        semaphore.signal()
    } as? FanHelperProtocol
    conn.resume()
    guard let proxy else { print("no XPC proxy"); exit(2) }

    if args.contains("--fan-helper-status") {
        proxy.getStatus { manual, status in
            print("manualActive=\(manual) \(status)")
            semaphore.signal()
        }
    } else if args.contains("--fan-auto") {
        proxy.returnToAutomatic { ok, message in
            print("ok=\(ok) \(message)")
            if !ok { exitCode = 1 }
            semaphore.signal()
        }
    } else if let i = args.firstIndex(of: "--fan-set") {
        let rpm = i + 1 < args.count ? Double(args[i + 1]) ?? 0 : 0
        let index = i + 2 < args.count ? Int(args[i + 2]) ?? 0 : 0
        guard rpm > 0 else { print("usage: --fan-set <rpm> [fanIndex]"); exit(2) }
        proxy.setFan(index: index, rpm: rpm) { ok, message in
            print("ok=\(ok) \(message)")
            if !ok { exitCode = 1 }
            // Keep heartbeating while this process lives so verification
            // can observe RPM converging; Ctrl-C / exit restores automatic
            // via helper watchdog (heartbeat loss + disconnect).
            if ok {
                print("manual mode held by this process; exit to restore automatic")
                while true {
                    Thread.sleep(forTimeInterval: FanHelperConstants.heartbeatIntervalSeconds)
                    proxy.heartbeat { _ in }
                }
            }
            semaphore.signal()
        }
    }
    // --fan-set holds manual mode until this process exits (watchdog then
    // restores automatic), so it waits indefinitely; others time out.
    if args.contains("--fan-set") {
        _ = semaphore.wait(timeout: .distantFuture)
    } else {
        _ = semaphore.wait(timeout: .now() + 15)
    }
    exit(exitCode)
}
