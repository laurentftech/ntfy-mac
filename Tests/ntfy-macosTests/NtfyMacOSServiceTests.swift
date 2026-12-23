// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

@preconcurrency import UserNotifications
import XCTest

@testable import ntfy_macos

/// Collects calls made from @Sendable callbacks.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var _entries: [String] = []
    var entries: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _entries
    }
    func append(_ entry: String) {
        lock.lock()
        _entries.append(entry)
        lock.unlock()
    }
}

final class NtfyMacOSServiceTests: XCTestCase {
    private var directory: URL!
    private var configPath: String { directory.appendingPathComponent("config.yml").path }
    private var center: FakeNotificationCenter!
    private var runner: RecordingScriptRunner!
    private var log: CallLog!
    private var service: NtfyMacOS?

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ntfy-service-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        center = FakeNotificationCenter()
        runner = RecordingScriptRunner()
        log = CallLog()
        HoldingURLProtocol.reset()
    }

    override func tearDownWithError() throws {
        service?.stop()
        service = nil
        try? FileManager.default.removeItem(at: directory)
    }

    private func writeConfig(_ yaml: String) throws {
        try yaml.write(toFile: configPath, atomically: true, encoding: .utf8)
    }

    private let twoServers = """
        servers:
          - url: https://one.invalid
            fetch_missed: true
            topics:
              - name: alerts
                auto_run_script: /tmp/on-alert.sh
              - name: quiet
                fetch_missed: false
          - url: https://two.invalid
            topics:
              - name: news
          - url: https://off.invalid
            enabled: false
            topics:
              - name: old
        """

    /// A service whose clients never reach the network and whose permission prompt is scripted.
    private func makeService(permission: Bool = true) -> NtfyMacOS {
        let center = center!
        let runner = runner!
        let log = log!
        var deps = NtfyMacOS.Dependencies()
        deps.notificationManager = { NotificationManager(center: center, openURL: { _ in }) }
        deps.scriptRunner = runner
        deps.makeClient = { url, topics, token, fetchMissed in
            log.append("client \(url) \(topics.joined(separator: ",")) fetch=\(fetchMissed) token=\(token ?? "-")")
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [HoldingURLProtocol.self]
            return NtfyClient(
                serverURL: url, topics: topics, authToken: token, fetchMissed: fetchMissed, urlSessionConfiguration: configuration)
        }
        deps.requestPermission = { completion in
            log.append("permission requested")
            completion(permission)
        }
        deps.startUpdateChecks = { log.append("update checks") }
        deps.watchConfig = false
        deps.terminate = { log.append("terminate \($0)") }
        let service = NtfyMacOS(dependencies: deps)
        self.service = service
        return service
    }

    private func waitUntil(
        _ condition: @autoclosure () -> Bool, timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(condition(), "condition not met in time", file: file, line: line)
    }

    private func message(topic: String) -> NtfyMessage {
        NtfyMessage(
            id: "id1", time: 42, event: "message", topic: topic, message: "hello", title: "T",
            priority: 4, tags: ["a", "b"], click: "https://x.invalid", actions: nil, attachment: nil, contentType: nil)
    }

    // MARK: - Pure helpers

    func testClientPlansGroupTopicsByFetchMissedAndSkipDisabledServers() throws {
        try writeConfig(twoServers)
        try ConfigManager.shared.loadConfig(from: configPath)
        let plans = NtfyMacOS.clientPlans(for: try XCTUnwrap(ConfigManager.shared.config))
        XCTAssertEqual(
            plans,
            [
                .init(serverURL: "https://one.invalid", topics: ["alerts"], fetchMissed: true),
                .init(serverURL: "https://one.invalid", topics: ["quiet"], fetchMissed: false),
                .init(serverURL: "https://two.invalid", topics: ["news"], fetchMissed: false),
            ])
    }

    func testScriptEnvironmentDescribesMessage() {
        XCTAssertEqual(
            NtfyMacOS.scriptEnvironment(for: message(topic: "alerts")),
            [
                "NTFY_ID": "id1", "NTFY_TOPIC": "alerts", "NTFY_TIME": "42", "NTFY_EVENT": "message",
                "NTFY_TITLE": "T", "NTFY_MESSAGE": "hello", "NTFY_PRIORITY": "4", "NTFY_TAGS": "a,b",
                "NTFY_CLICK": "https://x.invalid",
            ])
        let bare = NtfyMessage(
            id: "i", time: 1, event: "message", topic: "t", message: nil, title: nil,
            priority: nil, tags: nil, click: nil, actions: nil, attachment: nil, contentType: nil)
        XCTAssertEqual(NtfyMacOS.scriptEnvironment(for: bare).keys.sorted(), ["NTFY_EVENT", "NTFY_ID", "NTFY_TIME", "NTFY_TOPIC"])
    }

    func testDescribeAuthorizationStatus() {
        XCTAssertEqual(
            [UNAuthorizationStatus.notDetermined, .denied, .authorized, .provisional].map(NtfyMacOS.describe),
            ["not determined", "denied", "authorized", "provisional"]
        )
    }

    // MARK: - serve

    func testServeLoadsConfig() throws {
        try writeConfig(twoServers)
        let service = makeService()
        try service.serve(configPath: configPath)
        XCTAssertEqual(service.configPath, configPath)
        XCTAssertEqual(ConfigManager.shared.config?.servers.count, 3)
    }

    func testServeCreatesSampleConfigWhenMissing() throws {
        XCTAssertThrowsError(try makeService().serve(configPath: configPath)) { error in
            XCTAssertEqual(error as? NtfyMacOS.ServeError, .sampleConfigCreated(path: configPath))
            XCTAssertTrue((error as? NtfyMacOS.ServeError)?.description.contains("Sample configuration created") ?? false)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: configPath))
    }

    func testServeReportsSampleConfigFailure() throws {
        // The config's parent is a file, so the sample can't be written
        let blocker = directory.appendingPathComponent("blocker")
        try Data().write(to: blocker)
        let path = blocker.appendingPathComponent("config.yml").path
        XCTAssertThrowsError(try makeService().serve(configPath: path)) { error in
            guard case .sampleConfigFailed = error as? NtfyMacOS.ServeError else { return XCTFail("got \(error)") }
            XCTAssertTrue("\(error)".hasPrefix("Configuration file not found."))
        }
    }

    func testServeReportsInvalidConfig() throws {
        try writeConfig("servers: [this is: not valid")
        XCTAssertThrowsError(try makeService().serve(configPath: configPath)) { error in
            guard case .loadFailed = error as? NtfyMacOS.ServeError else { return XCTFail("got \(error)") }
            XCTAssertTrue("\(error)".hasPrefix("Failed to load configuration:"))
        }
    }

    func testServeRejectsConfigWithoutTopics() throws {
        try writeConfig("servers: []")
        XCTAssertThrowsError(try makeService().serve(configPath: configPath)) { error in
            XCTAssertEqual(error as? NtfyMacOS.ServeError, .noTopics)
            XCTAssertEqual("\(error)", "No topics configured")
        }
    }

    func testServeWatchesConfigWhenEnabled() throws {
        try writeConfig(twoServers)
        var deps = NtfyMacOS.Dependencies()
        deps.watchConfig = true
        let service = NtfyMacOS(dependencies: deps)
        self.service = service
        try service.serve(configPath: configPath)
        service.stop()
    }

    // MARK: - startService

    func testAuthorizedServiceConnectsOneClientPerPlan() throws {
        try writeConfig("local_server_port: \(Int.random(in: 40000...50000))\n" + twoServers)
        let service = makeService()
        try service.serve(configPath: configPath)

        service.startService()
        waitUntil(service.clients.count == 3)
        waitUntil(self.log.entries.contains("update checks"))
        XCTAssertNotNil(service.localServer)
        XCTAssertTrue(log.entries.contains("client https://one.invalid alerts fetch=true token=-"))
        XCTAssertTrue(log.entries.contains("client https://two.invalid news fetch=false token=-"))
        XCTAssertFalse(log.entries.contains("permission requested"))
    }

    func testUnauthorizedServiceAsksPermissionThenConnects() throws {
        try writeConfig(twoServers)
        center.status = .notDetermined
        let service = makeService(permission: true)
        try service.serve(configPath: configPath)

        service.startService()
        waitUntil(service.clients.count == 3)
        XCTAssertTrue(log.entries.contains("permission requested"))
        XCTAssertNil(service.localServer, "no local server without local_server_port")
    }

    func testRefusedPermissionTerminates() throws {
        try writeConfig(twoServers)
        center.status = .denied
        let service = makeService(permission: false)
        try service.serve(configPath: configPath)

        service.startService()
        waitUntil(self.log.entries.contains("terminate 1"))
        XCTAssertTrue(service.clients.isEmpty)
    }

    // MARK: - reloadConfig

    func testReloadReadsTheServedConfigAgain() throws {
        try writeConfig(twoServers)
        let service = makeService()
        try service.serve(configPath: configPath)
        service.startService()
        waitUntil(service.clients.count == 3)

        try writeConfig(
            """
            servers:
              - url: https://three.invalid
                topics:
                  - name: solo
            """)
        service.reloadConfig()
        waitUntil(service.clients.count == 1)
        XCTAssertEqual(ConfigManager.shared.config?.servers.first?.url, "https://three.invalid")
        XCTAssertTrue(log.entries.contains("client https://three.invalid solo fetch=false token=-"))
    }

    func testReloadWithBrokenConfigDisconnectsAndKeepsRunning() throws {
        try writeConfig(twoServers)
        let service = makeService()
        try service.serve(configPath: configPath)
        service.startService()
        waitUntil(service.clients.count == 3)

        try writeConfig("servers: [broken")
        service.reloadConfig()
        XCTAssertTrue(service.clients.isEmpty)
        // Let the status bar update scheduled on the main queue run
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testReloadShowsConfigWarnings() throws {
        try writeConfig(twoServers)
        let service = makeService()
        try service.serve(configPath: configPath)

        try writeConfig(twoServers + "\nunknown_key: 1\n")
        service.reloadConfig()
        XCTAssertNotNil(ConfigManager.shared.configWarning)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    // MARK: - Client delegate

    func testReceivedMessageRunsAutoScriptAndPostsNotification() throws {
        try writeConfig(twoServers)
        let service = makeService()
        try service.serve(configPath: configPath)
        let client = NtfyClient(serverURL: "https://one.invalid", topics: ["alerts"])

        service.ntfyClient(client, didReceiveMessage: message(topic: "alerts"))
        XCTAssertEqual(runner.calls, ["script /tmp/on-alert.sh hello"])
        XCTAssertEqual(center.requests.count, 1)

        service.ntfyClient(client, didReceiveMessage: message(topic: "news"))
        XCTAssertEqual(runner.calls.count, 1, "news has no auto-run script")
        XCTAssertEqual(center.requests.count, 2)
    }

    func testConnectionEventsAreForwarded() throws {
        try writeConfig(twoServers)
        let service = makeService()
        try service.serve(configPath: configPath)
        service.startService()
        waitUntil(service.clients.count == 3)

        let client = service.clients[0]
        service.ntfyClientDidConnect(client)
        service.ntfyClientDidDisconnect(client)
        service.ntfyClient(client, didEncounterError: URLError(.timedOut))

        // Clients the service didn't create are only logged
        let stranger = NtfyClient(serverURL: "https://stranger.invalid", topics: ["x"])
        service.ntfyClientDidConnect(stranger)
        service.ntfyClientDidDisconnect(stranger)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
}
