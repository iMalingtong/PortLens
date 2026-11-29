import Foundation

/// Read-only process facts needed by the resolver; injectable for tests.
protocol ProcessInspecting: Sendable {
    func cwd(pid: Int32) -> String?
    func commandLine(pid: Int32) -> String?
    func executablePath(pid: Int32) -> String?
    func startTime(pid: Int32) -> TimeInterval?
    func ownerUID(pid: Int32) -> UInt32?
}

/// Confidence-ordered project identification:
/// user alias (P5) → command + cwd evidence → build metadata → nearest
/// trusted Git root → process-name fallback. Directory names alone are never
/// treated as verified projects; guessed names are flagged.
actor ProjectResolver {
    private let inspector: ProcessInspecting
    private var cache: [ProcessIdentity: ProjectInfo] = [:]

    private static let metadataMarkers = [
        "pom.xml", "build.gradle", "build.gradle.kts", "package.json",
        "pyproject.toml", "setup.py", "go.mod", "Cargo.toml",
    ]
    private static let metadataSizeLimit: UInt64 = 64 * 1024
    private static let maxUpwardLevels = 8

    init(inspector: ProcessInspecting) {
        self.inspector = inspector
    }

    func resolve(_ summary: ProcessSummary) -> ProjectInfo {
        if let cached = cache[summary.identity] {
            return cached
        }
        let info = identify(summary)
        cache[summary.identity] = info
        return info
    }

    func prune(keeping identities: Set<ProcessIdentity>) {
        cache = cache.filter { identities.contains($0.key) }
    }

    // MARK: - Identification

    private func identify(_ summary: ProcessSummary) -> ProjectInfo {
        let pid = summary.identity.pid
        let command = inspector.commandLine(pid: pid)
        let cwd = inspector.cwd(pid: pid)
        let category = summary.category

        guard category == .development else {
            // Infrastructure / container / other: reliable executable name is
            // the identity; no project root is claimed.
            return ProjectInfo(
                canonicalRoot: nil,
                modulePath: nil,
                displayName: summary.rawName,
                source: .processName,
                confidence: .processName,
                isGuess: false
            )
        }

        let arguments = Self.tokenize(command ?? "")
        let language = Self.language(of: summary.rawName, arguments: arguments)
        let cwdURL = cwd.map { URL(fileURLWithPath: $0) }

        // Candidate module directory from structured command evidence.
        var moduleDir: URL?
        var commandName: String?
        switch language {
        case .java:
            if let jar = Self.flagValue(arguments, flag: "-jar") {
                moduleDir = Self.resolvePath(jar, against: cwdURL)?.deletingLastPathComponent()
            } else if let classes = arguments.first(where: {
                $0.contains("/target/classes") || $0.contains("/build/classes")
            }) {
                if let range = classes.range(of: "/target/classes") ?? classes.range(of: "/build/classes") {
                    moduleDir = Self.resolvePath(String(classes[..<range.lowerBound]), against: cwdURL)
                }
            }
            commandName = Self.flagValue(arguments, flag: "--spring.application.name")
        case .node:
            if let script = arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
                if script.contains("node_modules") {
                    moduleDir = cwdURL
                } else {
                    moduleDir = Self.resolvePath(script, against: cwdURL)?.deletingLastPathComponent()
                }
            } else {
                moduleDir = cwdURL
            }
        case .python:
            if let script = arguments.dropFirst().first(where: { !$0.hasPrefix("-") }) {
                moduleDir = Self.resolvePath(script, against: cwdURL)?.deletingLastPathComponent()
            } else {
                moduleDir = cwdURL
            }
        case .unknown:
            moduleDir = cwdURL
        }
        if moduleDir == nil {
            moduleDir = cwdURL
        }

        // Build metadata upward search from the candidate directory.
        if let start = moduleDir,
           let markerDir = Self.searchUpward(from: start, markers: Self.metadataMarkers) {
            let metadata = Self.readMetadata(in: markerDir)
            let gitRoot = Self.searchUpward(from: markerDir, markers: [".git"])
            let canonical = gitRoot ?? Self.topmostMarkerAncestor(from: markerDir) ?? markerDir
            let name = commandName ?? metadata.name ?? markerDir.lastPathComponent
            return ProjectInfo(
                canonicalRoot: canonical.path,
                modulePath: markerDir.path,
                displayName: name,
                source: .buildMetadata,
                confidence: .buildMetadata,
                isGuess: metadata.name == nil && commandName == nil
            )
        }

        // Nearest trusted Git root, only as a low-confidence guess.
        if let start = moduleDir,
           let gitRoot = Self.searchUpward(from: start, markers: [".git"]) {
            return ProjectInfo(
                canonicalRoot: gitRoot.path,
                modulePath: nil,
                displayName: commandName ?? gitRoot.lastPathComponent,
                source: .gitRoot,
                confidence: .gitRoot,
                isGuess: commandName == nil
            )
        }

        return ProjectInfo(
            canonicalRoot: nil,
            modulePath: nil,
            displayName: summary.rawName,
            source: .processName,
            confidence: .processName,
            isGuess: false
        )
    }

    // MARK: - Helpers

    private enum Language {
        case java, node, python, unknown
    }

    private static func language(of rawName: String, arguments: [String]) -> Language {
        let base = (rawName as NSString).lastPathComponent.lowercased()
        if base == "java" || arguments.contains("-jar") { return .java }
        if base == "node" || base == "npm" || base == "yarn" || base == "pnpm" || base == "bun" || base == "deno" { return .node }
        if base.hasPrefix("python") || base == "uvicorn" || base == "gunicorn" { return .python }
        return .unknown
    }

    private static func tokenize(_ command: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var inQuotes = false
        for character in command {
            if character == "\"" {
                inQuotes.toggle()
            } else if character == " " && !inQuotes {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(character)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func flagValue(_ arguments: [String], flag: String) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument == flag, index + 1 < arguments.count {
                return arguments[index + 1]
            }
            if argument.hasPrefix(flag + "=") {
                return String(argument.dropFirst(flag.count + 1))
            }
        }
        return nil
    }

    private static func resolvePath(_ path: String, against cwd: URL?) -> URL? {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        guard let cwd else { return nil }
        return cwd.appendingPathComponent(path)
    }

    private static func searchUpward(from start: URL, markers: [String]) -> URL? {
        var directory = start.standardizedFileURL
        for _ in 0..<maxUpwardLevels {
            for marker in markers {
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent(marker).path) {
                    return directory
                }
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { break }
            directory = parent
        }
        return nil
    }

    /// Topmost ancestor that still carries a build marker (Maven/Gradle
    /// multi-module root), bounded by the same upward limit.
    private static func topmostMarkerAncestor(from start: URL) -> URL? {
        var topmost: URL?
        var directory = start.standardizedFileURL
        for _ in 0..<maxUpwardLevels {
            if metadataMarkers.contains(where: {
                FileManager.default.fileExists(atPath: directory.appendingPathComponent($0).path)
            }) {
                topmost = directory
            }
            let parent = directory.deletingLastPathComponent()
            if parent.path == directory.path { break }
            directory = parent
        }
        return topmost
    }

    private struct Metadata {
        var name: String?
    }

    private static func readMetadata(in directory: URL) -> Metadata {
        var metadata = Metadata()
        let manager = FileManager.default
        func limitedData(_ file: String) -> Data? {
            let url = directory.appendingPathComponent(file)
            guard let attributes = try? manager.attributesOfItem(atPath: url.path),
                  let size = attributes[.size] as? UInt64,
                  size > 0, size <= metadataSizeLimit else { return nil }
            return try? Data(contentsOf: url)
        }
        if let data = limitedData("package.json"),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let name = object["name"] as? String, !name.isEmpty {
            metadata.name = name
            return metadata
        }
        if let data = limitedData("pom.xml") {
            metadata.name = PomArtifactIDParser.parse(data)
            if metadata.name != nil { return metadata }
        }
        if let data = limitedData("build.gradle") ?? limitedData("build.gradle.kts"),
           let text = String(data: data, encoding: .utf8) {
            let regex = try? NSRegularExpression(pattern: "rootProject\\.name\\s*=\\s*['\"]([^'\"]+)['\"]")
            let range = NSRange(text.startIndex..., in: text)
            if let match = regex?.firstMatch(in: text, range: range),
               let nameRange = Range(match.range(at: 1), in: text) {
                metadata.name = String(text[nameRange])
                return metadata
            }
        }
        if let data = limitedData("pyproject.toml"),
           let text = String(data: data, encoding: .utf8) {
            let regex = try? NSRegularExpression(pattern: "\\[project\\][\\s\\S]{0,400}?name\\s*=\\s*\"([^\"]+)\"")
            let range = NSRange(text.startIndex..., in: text)
            if let match = regex?.firstMatch(in: text, range: range),
               let nameRange = Range(match.range(at: 1), in: text) {
                metadata.name = String(text[nameRange])
            }
        }
        return metadata
    }
}

/// Extracts the project's own artifactId (depth 2 under <project>), skipping
/// the parent POM's artifactId at depth 3.
private final class PomArtifactIDParser: NSObject, XMLParserDelegate {
    private var depth = 0
    private var artifactID: String?
    private var capture = false
    private var buffer = ""

    static func parse(_ data: Data) -> String? {
        let delegate = PomArtifactIDParser()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.artifactID
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        depth += 1
        if elementName == "artifactId" && depth == 2 && artifactID == nil {
            capture = true
            buffer = ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capture { buffer += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if capture && elementName == "artifactId" {
            capture = false
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { artifactID = trimmed }
        }
        depth -= 1
    }
}