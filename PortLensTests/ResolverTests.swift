import XCTest
@testable import PortLens

private struct FakeInspector: ProcessInspecting {
    var cwds: [Int32: String] = [:]
    var commands: [Int32: String] = [:]
    var executables: [Int32: String] = [:]

    func cwd(pid: Int32) -> String? { cwds[pid] }
    func commandLine(pid: Int32) -> String? { commands[pid] }
    func executablePath(pid: Int32) -> String? { executables[pid] }
    func startTime(pid: Int32) -> TimeInterval? { nil }
    func ownerUID(pid: Int32) -> UInt32? { nil }
}

final class CommandRedactorTests: XCTestCase {
    func testFlagEqualsValueMasked() {
        let input = "java -jar a.jar --password=abc123 --server.port=8080"
        let output = CommandRedactor.redact(input)
        XCTAssertFalse(output.contains("abc123"))
        XCTAssertTrue(output.contains("--server.port=8080"))
        XCTAssertTrue(output.contains(CommandRedactor.mask))
    }

    func testFlagSpaceValueMasked() {
        let output = CommandRedactor.redact("app --token xyz-secret --port 9090")
        XCTAssertFalse(output.contains("xyz-secret"))
        XCTAssertTrue(output.contains("--port 9090"))
    }

    func testURLQueryPasswordMasked() {
        let output = CommandRedactor.redact("java -jar a.jar --url jdbc:mysql://h/db?password=s3cret&user=u")
        XCTAssertFalse(output.contains("s3cret"))
        XCTAssertTrue(output.contains("user=u"))
    }

    func testApiKeyMasked() {
        let output = CommandRedactor.redact("node srv.js --api-key=KEY123")
        XCTAssertFalse(output.contains("KEY123"))
    }

    func testBenignCommandUnchanged() {
        let input = "node node_modules/vite/bin/vite.js --port 5173"
        XCTAssertEqual(CommandRedactor.redact(input), input)
    }
}

final class ProjectResolverTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PortLensResolverTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        // Test-created scratch tree only.
        try? FileManager.default.removeItem(at: root)
        root = nil
    }

    private func write(_ relative: String, _ content: String) throws {
        let url = root.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try content.write(to: url, atomically: true, encoding: .utf8)
    }

    private func mkdir(_ relative: String) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(relative), withIntermediateDirectories: true)
    }

    private func summary(pid: Int32, rawName: String, category: ServiceCategory = .development) -> ProcessSummary {
        ProcessSummary(
            identity: ProcessIdentity(pid: pid, startTime: 1),
            rawName: rawName,
            category: category,
            projectKey: nil,
            displayName: rawName,
            confidence: .processName,
            listenerIDs: []
        )
    }

    func testMavenMultiModuleRootAndModule() async throws {
        try mkdir("proj/.git")
        try write("proj/pom.xml", "<project><artifactId>root-parent</artifactId></project>")
        try write("proj/module-a/pom.xml", "<project><parent><artifactId>root-parent</artifactId></parent><artifactId>module-a</artifactId></project>")
        try write("proj/module-a/target/app.jar", "jar")
        let jar = root.appendingPathComponent("proj/module-a/target/app.jar").path
        let inspector = FakeInspector(commands: [1: "java -jar \(jar)"])
        let resolver = ProjectResolver(inspector: inspector)
        let info = await resolver.resolve(summary(pid: 1, rawName: "java"))
        XCTAssertEqual(info.canonicalRoot, root.appendingPathComponent("proj").path)
        XCTAssertEqual(info.modulePath, root.appendingPathComponent("proj/module-a").path)
        XCTAssertEqual(info.displayName, "module-a")
        XCTAssertEqual(info.confidence, .buildMetadata)
        XCTAssertFalse(info.isGuess)
    }

    func testSiblingModulesShareRootButNotModulePath() async throws {
        try mkdir("proj/.git")
        try write("proj/pom.xml", "<project><artifactId>root</artifactId></project>")
        try write("proj/a/pom.xml", "<project><artifactId>a</artifactId></project>")
        try write("proj/b/pom.xml", "<project><artifactId>b</artifactId></project>")
        let inspector = FakeInspector(commands: [
            1: "java -jar \(root.appendingPathComponent("proj/a/target/a.jar").path)",
            2: "java -jar \(root.appendingPathComponent("proj/b/target/b.jar").path)",
        ])
        let resolver = ProjectResolver(inspector: inspector)
        let a = await resolver.resolve(summary(pid: 1, rawName: "java"))
        let b = await resolver.resolve(summary(pid: 2, rawName: "java"))
        XCTAssertEqual(a.canonicalRoot, b.canonicalRoot)
        XCTAssertNotEqual(a.modulePath, b.modulePath)
    }

    func testNodePackageJSONName() async throws {
        try write("web/package.json", "{\"name\":\"relunavo-web\"}")
        let inspector = FakeInspector(
            cwds: [1: root.appendingPathComponent("web").path],
            commands: [1: "node node_modules/vite/bin/vite.js"]
        )
        let resolver = ProjectResolver(inspector: inspector)
        let info = await resolver.resolve(summary(pid: 1, rawName: "node"))
        XCTAssertEqual(info.displayName, "relunavo-web")
        XCTAssertEqual(info.modulePath, root.appendingPathComponent("web").path)
        XCTAssertFalse(info.isGuess)
    }

    func testSameNameDifferentRootsDoNotMerge() async throws {
        try write("one/package.json", "{\"name\":\"dup\"}")
        try write("two/package.json", "{\"name\":\"dup\"}")
        let inspector = FakeInspector(cwds: [
            1: root.appendingPathComponent("one").path,
            2: root.appendingPathComponent("two").path,
        ], commands: [1: "node srv.js", 2: "node srv.js"])
        let resolver = ProjectResolver(inspector: inspector)
        let a = await resolver.resolve(summary(pid: 1, rawName: "node"))
        let b = await resolver.resolve(summary(pid: 2, rawName: "node"))
        XCTAssertEqual(a.displayName, b.displayName)
        XCTAssertNotEqual(a.canonicalRoot, b.canonicalRoot)
    }

    func testGitRootOnlyIsGuess() async throws {
        try mkdir("proj/.git")
        try mkdir("proj/src")
        let inspector = FakeInspector(cwds: [1: root.appendingPathComponent("proj/src").path], commands: [1: "python app.py"])
        let resolver = ProjectResolver(inspector: inspector)
        let info = await resolver.resolve(summary(pid: 1, rawName: "python3"))
        XCTAssertEqual(info.source, .gitRoot)
        XCTAssertEqual(info.confidence, .gitRoot)
        XCTAssertTrue(info.isGuess)
        XCTAssertEqual(info.displayName, "proj")
    }

    func testNoEvidenceFallsBackToProcessName() async throws {
        let resolver = ProjectResolver(inspector: FakeInspector())
        let info = await resolver.resolve(summary(pid: 1, rawName: "someserver"))
        XCTAssertEqual(info.source, .processName)
        XCTAssertEqual(info.displayName, "someserver")
        XCTAssertNil(info.canonicalRoot)
        XCTAssertFalse(info.isGuess)
    }

    func testSpringApplicationNameFromCommand() async throws {
        try write("svc/pom.xml", "<project><artifactId>svc-module</artifactId></project>")
        let jar = root.appendingPathComponent("svc/target/svc.jar").path
        let inspector = FakeInspector(commands: [1: "java -jar \(jar) --spring.application.name=oim-api"])
        let resolver = ProjectResolver(inspector: inspector)
        let info = await resolver.resolve(summary(pid: 1, rawName: "java"))
        XCTAssertEqual(info.displayName, "oim-api")
        XCTAssertFalse(info.isGuess)
    }

    func testInfrastructureHasNoProjectRoot() async throws {
        let resolver = ProjectResolver(inspector: FakeInspector(cwds: [1: "/opt/homebrew/var/mysql"]))
        let info = await resolver.resolve(summary(pid: 1, rawName: "mysqld", category: .infrastructure))
        XCTAssertNil(info.canonicalRoot)
        XCTAssertEqual(info.displayName, "mysqld")
    }

    func testCachePrunedWhenIdentityDisappears() async throws {
        try write("web/package.json", "{\"name\":\"w\"}")
        let inspector = FakeInspector(cwds: [1: root.appendingPathComponent("web").path], commands: [1: "node srv.js"])
        let resolver = ProjectResolver(inspector: inspector)
        _ = await resolver.resolve(summary(pid: 1, rawName: "node"))
        await resolver.prune(keeping: [])
        // After prune the resolver re-identifies; result must stay consistent.
        let again = await resolver.resolve(summary(pid: 1, rawName: "node"))
        XCTAssertEqual(again.displayName, "w")
    }
}

final class ProcessInspectorTests: XCTestCase {
    func testOwnProcessFacts() {
        let inspector = ProcessInspector()
        let pid = getpid()
        XCTAssertNotNil(inspector.cwd(pid: pid))
        XCTAssertNotNil(inspector.executablePath(pid: pid))
        XCTAssertNotNil(inspector.commandLine(pid: pid))
        XCTAssertEqual(inspector.bsdInfo(pid: pid).map { Int32($0.pbi_ppid) }, getppid())
        XCTAssertNotNil(inspector.startTime(pid: pid))
        XCTAssertNotNil(inspector.memoryBytes(pid: pid))
        XCTAssertNotNil(inspector.ownerName(uid: getuid()))
    }

    func testCPUSampleIsNonNegative() async {
        let sampled = await ProcessInspector().sampleCPU(pid: getpid(), interval: 0.2)
        XCTAssertNotNil(sampled)
        XCTAssertGreaterThanOrEqual(sampled?.percent ?? -1, 0)
        XCTAssertEqual(sampled?.interval, 0.2)
    }

    func testUnknownPIDReturnsNil() {
        let inspector = ProcessInspector()
        XCTAssertNil(inspector.cwd(pid: 999_999))
        XCTAssertNil(inspector.commandLine(pid: 999_999))
    }
}