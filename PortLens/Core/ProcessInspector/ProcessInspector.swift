import Darwin
import Foundation

/// Reads verifiable process facts via libproc/sysctl. Read-only, on demand,
/// size-limited; never reads environment variables or project scripts.
struct ProcessInspector: ProcessInspecting {
    static let commandLimit = 256 * 1024

    func identity(for pid: Int32) -> ProcessIdentity {
        ProcessIdentity(
            pid: pid,
            startTime: startTime(pid: pid),
            ownerUID: ownerUID(pid: pid),
            executablePath: executablePath(pid: pid)
        )
    }

    func detail(for identity: ProcessIdentity, includeCPU: Bool = true) async -> ProcessDetail {
        let pid = identity.pid
        let bsd = bsdInfo(pid: pid)
        let owner = bsd.map { ownerName(uid: $0.pbi_uid) } ?? nil
        let start = identity.startTime ?? bsd.map {
            TimeInterval($0.pbi_start_tvsec) + TimeInterval($0.pbi_start_tvusec) / 1_000_000
        } ?? nil
        var cpu: Double?
        var interval: TimeInterval?
        if includeCPU {
            let sampled = await sampleCPU(pid: pid)
            cpu = sampled?.percent
            interval = sampled?.interval
        }
        return ProcessDetail(
            identity: identity,
            cwd: cwd(pid: pid),
            executablePath: identity.executablePath ?? executablePath(pid: pid),
            redactedCommand: commandLine(pid: pid).map(CommandRedactor.redact),
            parentPID: bsd.map { Int32($0.pbi_ppid) },
            startTime: start,
            ownerName: owner,
            cpuPercent: cpu,
            cpuSampleInterval: interval,
            coreCount: ProcessInfo.processInfo.activeProcessorCount,
            memoryBytes: memoryBytes(pid: pid)
        )
    }

    // MARK: - libproc facts

    func startTime(pid: Int32) -> TimeInterval? {
        guard let info = bsdInfo(pid: pid) else { return nil }
        return TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
    }

    func ownerUID(pid: Int32) -> UInt32? {
        bsdInfo(pid: pid).map { $0.pbi_uid }
    }

    func bsdInfo(pid: Int32) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }

    func executablePath(pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    func cwd(pid: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { raw in
            String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
        }
        return path.isEmpty ? nil : path
    }

    func memoryBytes(pid: Int32) -> UInt64? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        guard result == 0 else { return nil }
        return usage.ri_phys_footprint
    }

    /// CPU percent of one core over a short sampling interval; nil on failure.
    func sampleCPU(pid: Int32, interval: TimeInterval = 0.5) async -> (percent: Double, interval: TimeInterval)? {
        func cpuTime() -> UInt64? {
            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) { pointer in
                pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                    proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
                }
            }
            guard result == 0 else { return nil }
            return usage.ri_user_time + usage.ri_system_time
        }
        guard let first = cpuTime() else { return nil }
        try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
        guard let second = cpuTime() else { return nil }
        let delta = Double(second &- first) / 1_000_000_000
        return (delta / interval * 100, interval)
    }

    func ownerName(uid: UInt32) -> String? {
        guard let entry = getpwuid(uid) else { return nil }
        return String(cString: entry.pointee.pw_name)
    }

    // MARK: - Command line (argv only, never envp)

    func commandLine(pid: Int32) -> String? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0, size <= Self.commandLimit else {
            return nil
        }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        buffer.removeLast(buffer.count - size)
        guard buffer.count >= MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        guard argc > 0, argc < 4096 else { return nil }
        var index = MemoryLayout<Int32>.size
        // exec path, NUL-terminated
        guard let execEnd = buffer[index...].firstIndex(of: 0) else { return nil }
        index = execEnd + 1
        // padding NULs
        while index < buffer.count, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        while index < buffer.count, arguments.count < argc {
            guard let end = buffer[index...].firstIndex(of: 0) else { break }
            let arg = String(decoding: buffer[index..<end], as: UTF8.self)
            arguments.append(arg)
            index = end + 1
        }
        guard !arguments.isEmpty else { return nil }
        return arguments.joined(separator: " ")
    }
}