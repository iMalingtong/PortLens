import Darwin
import Foundation

enum ScanError: Error, Equatable, Sendable {
    case toolMissing
    case timeout
    case outputLimit
    case failed(String)
}

/// Runs the system lsof at its absolute path and produces a ScanSnapshot.
/// Read-only: never signals or modifies any process.
struct LsofRunner: PortScanning {
    static let toolPath = "/usr/sbin/lsof"
    static let arguments = ["-nP", "-iTCP", "-sTCP:LISTEN", "-F0pcuftnPT"]
    static let timeoutSeconds: Double = 5
    static let outputLimit = 8 * 1024 * 1024

    func scan() async throws -> ScanSnapshot {
        guard FileManager.default.isExecutableFile(atPath: Self.toolPath) else {
            throw ScanError.toolMissing
        }
        let (stdout, stderr, status) = try await run()
        let parsed = LsofOutputParser.parse(stdout)

        if status != 0 {
            if stdout.isEmpty && stderr.isEmpty {
                // lsof exits 1 with no output when nothing matches.
                return snapshot(listeners: [], issues: [], coverage: .userVisible)
            }
            if stdout.isEmpty {
                throw ScanError.failed(stderrText(stderr))
            }
        }

        let now = Date()
        var seen = Set<String>()
        var listeners: [Listener] = []
        var summariesByIdentity: [ProcessIdentity: (rawName: String, uid: UInt32?, listenerIDs: [UUID])] = [:]

        for raw in parsed.listeners {
            let identity = ProcessIdentity(
                pid: raw.pid,
                startTime: Self.startTime(pid: raw.pid),
                ownerUID: raw.uid,
                executablePath: nil
            )
            let key = "\(identity.pid)|\(identity.startTime ?? -1)|\(raw.addressFamily.rawValue)|\(raw.bindAddress)|\(raw.port)"
            guard seen.insert(key).inserted else { continue }
            let listener = Listener(
                identity: identity,
                addressFamily: raw.addressFamily,
                bindAddress: raw.bindAddress,
                port: raw.port,
                scanTime: now
            )
            listeners.append(listener)
            let rawName = raw.command.isEmpty ? "PID \(raw.pid)" : raw.command
            var entry = summariesByIdentity[identity] ?? (rawName: rawName, uid: raw.uid, listenerIDs: [])
            entry.listenerIDs.append(listener.id)
            summariesByIdentity[identity] = entry
        }

        let summaries = summariesByIdentity.map { identity, entry in
            ProcessSummary(
                identity: identity,
                rawName: entry.rawName,
                category: NameClassifier.category(forCommand: entry.rawName),
                projectKey: nil,
                displayName: entry.rawName,
                confidence: .processName,
                listenerIDs: entry.listenerIDs
            )
        }
        .sorted { $0.identity.pid < $1.identity.pid }

        let warnings = stderrText(stderr)
        let coverage: ScanCoverage = (status != 0 || !warnings.isEmpty || !parsed.issues.isEmpty) ? .partial : .userVisible
        var issues = parsed.issues
        if !warnings.isEmpty { issues.append(warnings) }
        return ScanSnapshot(
            timestamp: now,
            listeners: listeners.sorted { ($0.port, $0.bindAddress) < ($1.port, $1.bindAddress) },
            summaries: summaries,
            coverage: coverage,
            errors: issues,
            lastSuccessfulTime: now
        )
    }

    // MARK: - Process execution

    private func run() async throws -> (Data, Data, Int32) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: Self.toolPath)
        process.arguments = Self.arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let state = RunState()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                do {
                    try process.run()
                } catch {
                    state.finish { continuation.resume(throwing: error) }
                    return
                }
                state.process = process
                state.timeoutTask = Task {
                    try? await Task.sleep(nanoseconds: UInt64(Self.timeoutSeconds * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    if process.isRunning {
                        process.terminate()
                        state.finish { continuation.resume(throwing: ScanError.timeout) }
                    }
                }
                // Drain stdout incrementally so large output cannot deadlock
                // the pipe, and enforce the output cap.
                Task {
                    let handle = outPipe.fileHandleForReading
                    while true {
                        let chunk: Data? = try? handle.read(upToCount: 64 * 1024)
                        guard let chunk, !chunk.isEmpty else { break }
                        let total = state.appendOutput(chunk)
                        if total > Self.outputLimit {
                            if process.isRunning { process.terminate() }
                            state.finish { continuation.resume(throwing: ScanError.outputLimit) }
                            return
                        }
                    }
                    state.finish {
                        // EOF on the pipe implies exit; wait for the reaped
                        // status so coverage is not mislabeled by a race.
                        process.waitUntilExit()
                        let out = state.output + ((try? outPipe.fileHandleForReading.readToEnd()) ?? Data())
                        let err = (try? errPipe.fileHandleForReading.readToEnd()) ?? Data()
                        continuation.resume(returning: (out, err, process.terminationStatus))
                    }
                }
            }
        } onCancel: {
            state.process?.terminate()
        }
    }

    private func stderrText(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func snapshot(listeners: [Listener], issues: [String], coverage: ScanCoverage) -> ScanSnapshot {
        ScanSnapshot(
            timestamp: Date(),
            listeners: listeners,
            summaries: [],
            coverage: coverage,
            errors: issues,
            lastSuccessfulTime: Date()
        )
    }

    /// Verifiable process start time via libproc; nil when unavailable.
    static func startTime(pid: Int32) -> TimeInterval? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let result = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
        guard result == size else { return nil }
        return TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000
    }
}

/// Guards single resume of the run continuation across termination, timeout
/// and output-limit paths, and accumulates drained stdout.
private final class RunState: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private(set) var output = Data()
    var timeoutTask: Task<Void, Never>?
    var process: Process?

    func appendOutput(_ chunk: Data) -> Int {
        lock.lock()
        defer { lock.unlock() }
        output.append(chunk)
        return output.count
    }

    func finish(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        timeoutTask?.cancel()
        body()
    }
}