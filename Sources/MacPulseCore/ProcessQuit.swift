import Foundation
import Darwin

// MARK: - Safe process quit (unit-tested with disposable processes)
//
// Quitting by PID alone is racy: the process may exit and the PID be
// reused between listing and signalling. We therefore capture the
// process start time when listing, and re-verify it immediately before
// kill(). The kill() return value and errno are always checked and
// surfaced — a failed quit must never look like a successful one.

public enum ProcessQuit {
    public enum Failure: Error, Equatable, Sendable {
        case protectedProcess          // MacPulse itself or PID <= 1
        case alreadyExited             // gone before we signalled
        case identityChanged           // PID reused by a different process
        case permissionDenied
        case signalFailed(errno: Int32)

        public var message: String {
            switch self {
            case .protectedProcess:
                return "MacPulse will not quit itself or a critical system process."
            case .alreadyExited:
                return "That process already exited — nothing was signalled."
            case .identityChanged:
                return "That process exited and its PID was reused by another process, so MacPulse did not signal it."
            case .permissionDenied:
                return "macOS denied permission to quit that process (it is likely owned by another user or protected by SIP)."
            case .signalFailed(let code):
                return "Quit signal failed (errno \(code): \(String(cString: strerror(code))))."
            }
        }
    }

    /// Start time (seconds since epoch) of a process, via proc_pidinfo
    /// PROC_PIDTBSDINFO. nil if the process is gone or unreadable.
    public static func startTime(pid: Int32) -> Double? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else {
            return nil
        }
        return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    }

    /// Pure decision, separated for testing: may we signal this PID?
    public static func validate(pid: Int32, expectedStart: Double?,
                                currentStart: Double?, selfPID: Int32) -> Failure? {
        if pid <= 1 || pid == selfPID { return .protectedProcess }
        guard let currentStart else { return .alreadyExited }
        if let expectedStart, abs(currentStart - expectedStart) > 0.001 {
            return .identityChanged
        }
        return nil
    }

    /// Verify identity, then SIGTERM. Returns nil on success.
    @discardableResult
    public static func quit(pid: Int32, expectedStart: Double?,
                            selfPID: Int32 = ProcessInfo.processInfo.processIdentifier)
        -> Failure? {
        if let failure = validate(pid: pid, expectedStart: expectedStart,
                                  currentStart: startTime(pid: pid), selfPID: selfPID) {
            return failure
        }
        if kill(pid, SIGTERM) != 0 {
            let code = errno
            switch code {
            case EPERM: return .permissionDenied
            case ESRCH: return .alreadyExited
            default: return .signalFailed(errno: code)
            }
        }
        return nil
    }
}
