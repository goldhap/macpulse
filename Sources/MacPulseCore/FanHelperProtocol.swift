import Foundation

// Shared XPC contract between MacPulse and its privileged fan helper.
//
// The helper is a launchd daemon (label / Mach service below) installed to
// /Library/PrivilegedHelperTools + /Library/LaunchDaemons with the user's
// admin approval. SMJobBless / SMAppService.daemon were not used: both
// require a Developer ID / team-signed app, and MacPulse is ad-hoc signed
// for personal use (no Team ID). See docs/FAN-CONTROL.md.
//
// The helper enforces every safety rule itself (clamp to fan min/max,
// refuse manual mode at unknown/≥100 °C CPU temperature, watchdog restore
// to automatic). The app-side checks are UX only; nothing here trusts the
// client.

public enum FanHelperConstants {
    public static let machServiceName = "com.prem.macpulse.fanhelper"
    public static let helperLabel = "com.prem.macpulse.fanhelper"
    public static let appBundleIdentifier = "com.prem.macpulse"
    /// App must heartbeat at least this often while manual mode is active;
    /// the helper restores automatic control when heartbeats stop (app
    /// quit/crash/hang) — see FanWatchdogLogic.
    public static let heartbeatTimeoutSeconds: TimeInterval = 15
    public static let heartbeatIntervalSeconds: TimeInterval = 5
}

@objc public protocol FanHelperProtocol {
    /// Reply: (manualActive, human-readable status)
    func getStatus(reply: @escaping (Bool, String) -> Void)
    /// Set one fan to a manual target RPM. The helper clamps to the fan's
    /// reported [min, max], refuses at critical/unknown temperature, writes
    /// mode+target, and verifies by reading back before replying success.
    /// Reply: (success, message including verified mode/target)
    func setFan(index: Int, rpm: Double, reply: @escaping (Bool, String) -> Void)
    /// Restore automatic (macOS) control for all fans and verify.
    func returnToAutomatic(reply: @escaping (Bool, String) -> Void)
    /// Keep manual mode alive. No-op success when automatic.
    func heartbeat(reply: @escaping (Bool) -> Void)
}

// MARK: - Watchdog + peer logic (pure, unit-tested)

public enum FanWatchdogLogic {
    /// Restore automatic control when manual mode is active but the app has
    /// stopped heartbeating (quit, crash, hang, or connection loss).
    public static func shouldRestore(manualActive: Bool,
                                     lastHeartbeat: Date?,
                                     now: Date,
                                     timeout: TimeInterval = FanHelperConstants.heartbeatTimeoutSeconds) -> Bool {
        guard manualActive else { return false }
        guard let lastHeartbeat else { return true }
        return now.timeIntervalSince(lastHeartbeat) > timeout
    }
}

public enum FanHelperPeerLogic {
    /// Only the MacPulse app itself may command the helper. With ad-hoc
    /// signing there is no Team ID to pin, so the check is the code-signing
    /// identifier plus (in the helper) a valid signature. This stops other
    /// apps/users casually driving the fans; it is not a defence against a
    /// local attacker who can already run code as this user and re-sign a
    /// binary with the same identifier — documented honestly in
    /// docs/FAN-CONTROL.md. Root-level safety (clamp/temperature/watchdog)
    /// applies regardless of who asks.
    public static func isAllowedPeer(identifier: String?) -> Bool {
        identifier == FanHelperConstants.appBundleIdentifier
    }
}
