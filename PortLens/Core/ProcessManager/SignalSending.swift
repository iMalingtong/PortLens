import Darwin
import Foundation

enum SignalError: Error, Equatable, Sendable {
    case permissionDenied
    case noSuchProcess
    case invalidTarget
    case other(Int32)
}

/// Domain contract for signal delivery; replaceable with a fake in tests.
protocol SignalSending: Sendable {
    func send(_ signal: Int32, to identity: ProcessIdentity) throws
}

/// Real sender: Darwin.kill only, single positive PID, never shell or
/// process groups. Verification happens in StopManager before calling.
struct DarwinSignalSender: SignalSending {
    func send(_ signal: Int32, to identity: ProcessIdentity) throws {
        guard identity.pid > 1 else { throw SignalError.invalidTarget }
        if Darwin.kill(identity.pid, signal) != 0 {
            switch errno {
            case EPERM: throw SignalError.permissionDenied
            case ESRCH: throw SignalError.noSuchProcess
            case EINVAL: throw SignalError.invalidTarget
            default: throw SignalError.other(errno)
            }
        }
    }
}