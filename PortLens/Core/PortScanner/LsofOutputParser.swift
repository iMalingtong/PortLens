import Foundation

/// One parsed lsof file record before identity enrichment and deduplication.
struct RawListener: Equatable, Sendable {
    let pid: Int32
    let command: String
    let uid: UInt32?
    let fd: String
    let addressFamily: AddressFamily
    let bindAddress: String
    let port: UInt16
}

/// Structured parser for `lsof -nP -iTCP -sTCP:LISTEN -F0pcuftnPT`.
///
/// Field layout verified on macOS 15.7 (Apple lsof): NUL-terminated fields;
/// sets end with NUL+LF, so the LF prefixes the next field.
/// Process sets: p<pid>, c<command>, u<uid>. File sets: f<fd>, t<IPv4|IPv6>,
/// P<protocol>, n<address:port>, TST=<state> (+ TQR/TQS ignored).
/// The `t` field is required because IPv4 and IPv6 wildcard listeners both
/// print `*:port` in the name field.
enum LsofOutputParser {
    struct Result: Sendable {
        let listeners: [RawListener]
        let issues: [String]
    }

    static func parse(_ data: Data) -> Result {
        var listeners: [RawListener] = []
        var issues: [String] = []

        var pid: Int32?
        var command = ""
        var uid: UInt32?

        var fd: String?
        var family: AddressFamily?
        var protocolName: String?
        var name: String?
        var state: String?

        func flushFile() {
            defer {
                fd = nil
                family = nil
                protocolName = nil
                name = nil
                state = nil
            }
            guard let fd, let currentPID = pid else {
                if fd != nil { issues.append("file record without process") }
                return
            }
            guard protocolName == "TCP" else { return }
            guard state == "LISTEN" else { return }
            guard let family, let name else {
                issues.append("incomplete socket record fd=\(fd)")
                return
            }
            guard let (address, port) = splitAddressPort(name) else {
                issues.append("unparseable address: \(name)")
                return
            }
            listeners.append(
                RawListener(
                    pid: currentPID,
                    command: command,
                    uid: uid,
                    fd: fd,
                    addressFamily: family,
                    bindAddress: address,
                    port: port
                )
            )
        }

        for var field in data.split(separator: 0, omittingEmptySubsequences: false) {
            // lsof -F0 terminates sets with NUL+LF; the LF lands at the start
            // of the next field. Treat it as a set boundary, then parse the rest.
            if field.first == UInt8(ascii: "\n") {
                flushFile()
                field = field.dropFirst()
            }
            guard let first = field.first else {
                // Empty field: set boundary.
                flushFile()
                continue
            }
            let value = String(decoding: field.dropFirst(), as: UTF8.self)
            switch first {
            case UInt8(ascii: "p"):
                flushFile()
                pid = Int32(value)
                command = ""
                uid = nil
                if pid == nil { issues.append("unparseable pid: \(value)") }
            case UInt8(ascii: "c"):
                command = value
            case UInt8(ascii: "u"):
                uid = UInt32(value)
            case UInt8(ascii: "f"):
                flushFile()
                fd = value
            case UInt8(ascii: "t"):
                switch value {
                case "IPv4": family = .ipv4
                case "IPv6": family = .ipv6
                default: issues.append("unknown address type: \(value)")
                }
            case UInt8(ascii: "P"):
                protocolName = value
            case UInt8(ascii: "n"):
                name = value
            case UInt8(ascii: "T"):
                if value.hasPrefix("ST=") {
                    state = String(value.dropFirst(3))
                }
            default:
                // Unrecognized field letters are ignored by design; lsof may
                // emit additional fields depending on version.
                break
            }
        }
        flushFile()
        return Result(listeners: listeners, issues: issues)
    }

    /// Splits `address:port`, handling bracketed IPv6 literals and wildcards.
    static func splitAddressPort(_ name: String) -> (String, UInt16)? {
        let addressPart: String
        let portPart: String
        if let bracketEnd = name.lastIndex(of: "]"), name.hasSuffix("]") == false {
            // [::1]:8080 or [fe80::1%en0]:8080
            guard name.indices.contains(bracketEnd), name[name.index(after: bracketEnd)...].first == ":" else {
                return nil
            }
            addressPart = String(name[...bracketEnd])
            portPart = String(name[name.index(bracketEnd, offsetBy: 2)...])
        } else if let colon = name.lastIndex(of: ":") {
            addressPart = String(name[..<colon])
            portPart = String(name[name.index(after: colon)...])
        } else {
            return nil
        }
        guard !addressPart.isEmpty, let port = UInt16(portPart), port > 0 else { return nil }
        return (addressPart, port)
    }
}