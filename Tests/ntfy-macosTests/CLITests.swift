import XCTest
import AppKit
@testable import ntfy_macos

@MainActor
final class CLITests: XCTestCase {
    private var directory: URL!
    private var log: CallLog!
    private let server = "https://cli-test-\(UUID().uuidString).invalid"

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        log = CallLog()
    }

    override func tearDown() async throws {
        try? KeychainHelper.deleteToken(forServer: server)
        CLI.ntfyAppInstance?.stop()
        CLI.ntfyAppInstance = nil
        try? FileManager.default.removeItem(at: directory)
    }

    /// A CLI whose service never connects and whose permission prompt is scripted.
    private func cli(permission: Bool = true) -> CLI {
        let log = log!
        var cli = CLI()
        cli.dependencies.makeService = {
            var deps = NtfyMacOS.Dependencies()
            deps.watchConfig = false
            return NtfyMacOS(dependencies: deps)
        }
        cli.dependencies.scheduleStart = { _ in log.append("start scheduled") }
        cli.dependencies.requestPermission = { completion in completion(permission) }
        cli.dependencies.showTestNotification = { log.append("test notification \($0)") }
        cli.dependencies.terminate = { log.append("terminate") }
        return cli
    }

    private func run(_ args: String...) -> CLI.Outcome {
        cli().run(arguments: ["ntfy-macos"] + args)
    }

    private func waitUntil(_ condition: @autoclosure () -> Bool, timeout: TimeInterval = 3, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertTrue(condition(), "condition not met in time", file: file, line: line)
    }

    // MARK: - Commands

    func testHelpAndUnknownCommand() {
        for flag in ["help", "--help", "-h"] {
            XCTAssertEqual(run(flag), .exit(0))
        }
        XCTAssertEqual(run("frobnicate"), .exit(1))
    }

    func testServeStartsServiceWithConfig() throws {
        let path = directory.appendingPathComponent("config.yml").path
        try """
        servers:
          - url: https://cli-serve.invalid
            topics:
              - name: alerts
        """.write(toFile: path, atomically: true, encoding: .utf8)

        XCTAssertEqual(run("serve", "--config", path), .runLoop)
        XCTAssertEqual(log.entries, ["start scheduled"])
        XCTAssertEqual(CLI.ntfyAppInstance?.configPath, path)
    }

    func testServeFailsOnBadConfig() throws {
        let path = directory.appendingPathComponent("config.yml").path
        try "servers: [".write(toFile: path, atomically: true, encoding: .utf8)
        XCTAssertEqual(run("serve", "--config", path), .exit(1))
        XCTAssertTrue(log.entries.isEmpty)
    }

    func testInitCreatesSampleConfig() {
        let path = directory.appendingPathComponent("nested/config.yml").path
        XCTAssertEqual(run("init", "--path", path), .exit(0))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        let blocker = directory.appendingPathComponent("blocker")
        FileManager.default.createFile(atPath: blocker.path, contents: Data())
        XCTAssertEqual(run("init", "--path", blocker.appendingPathComponent("config.yml").path), .exit(1))
    }

    func testAuthAddListRemove() throws {
        XCTAssertEqual(run("auth", "add", server, "tk_cli"), .exit(0))
        XCTAssertEqual(try KeychainHelper.getToken(forServer: server), "tk_cli")
        XCTAssertEqual(run("auth", "list"), .exit(0))
        XCTAssertEqual(run("auth", "remove", server), .exit(0))
        XCTAssertThrowsError(try KeychainHelper.getToken(forServer: server))
    }

    func testAuthUsageErrors() {
        XCTAssertEqual(run("auth"), .exit(1))
        XCTAssertEqual(run("auth", "add", server), .exit(1))
        XCTAssertEqual(run("auth", "remove"), .exit(1))
        XCTAssertEqual(run("auth", "rotate"), .exit(1))
    }

    func testTestNotifySendsNotificationThenQuits() {
        XCTAssertEqual(run("test-notify"), .exit(1), "--topic is required")

        XCTAssertEqual(cli(permission: true).run(arguments: ["ntfy-macos", "test-notify", "--topic", "alerts"]), .runLoop)
        waitUntil(self.log.entries.contains("terminate"))
        XCTAssertEqual(log.entries, ["test notification alerts", "terminate"])
    }

    func testTestNotifyQuitsWhenPermissionRefused() {
        XCTAssertEqual(cli(permission: false).run(arguments: ["ntfy-macos", "test-notify", "--topic", "alerts"]), .runLoop)
        waitUntil(self.log.entries == ["terminate"])
    }

    func testGetFlag() {
        XCTAssertEqual(CLI.getFlag(arguments: ["x", "--config", "/a"], flag: "--config"), "/a")
        XCTAssertNil(CLI.getFlag(arguments: ["x", "--config"], flag: "--config"))
        XCTAssertNil(CLI.getFlag(arguments: ["x"], flag: "--config"))
    }
}

@MainActor
final class AppSetupTests: XCTestCase {
    func testStartMenuBarAppSetsUpStatusBarAndShowsWarnings() throws {
        _ = NSApplication.shared
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("app-setup-\(UUID().uuidString).yml").path
        defer { try? FileManager.default.removeItem(atPath: path) }
        try """
        mystery_key: 1
        servers:
          - url: https://app-setup.invalid
            topics:
              - name: alerts
        """.write(toFile: path, atomically: true, encoding: .utf8)
        try ConfigManager.shared.loadConfig(from: path)

        let statusBar = StatusBarController()
        AppSetup.startMenuBarApp(statusBar: statusBar)
        defer { statusBar.statusItem.map(NSStatusBar.system.removeStatusItem) }

        XCTAssertNotNil(statusBar.statusItem)
        XCTAssertNotNil(statusBar.onReloadConfig)
        XCTAssertEqual(statusBar.errorMenuItem?.isHidden, false, "unknown keys show a config warning")
        statusBar.onReloadConfig?()  // no service running: nothing to reload
    }
}

@MainActor
final class AppDelegateTests: XCTestCase {
    func testStateRestorationIsDisabled() {
        let delegate = AppDelegate()
        XCTAssertFalse(delegate.applicationShouldRestoreSecureUntitleableWindows(NSApplication.shared))
        XCTAssertFalse(delegate.applicationSupportsSecureRestorableState(NSApplication.shared))
    }

    func testTerminationBootsOutHomebrewService() {
        let delegate = AppDelegate()
        var launched: [String] = []
        delegate.runProcess = { launched = [$0.executableURL?.path ?? ""] + ($0.arguments ?? []) }
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertEqual(launched, ["/bin/launchctl", "bootout", "gui/\(getuid())/homebrew.mxcl.ntfy-macos"])
    }

    func testDefaultProcessRunnerRunsTheProcess() {
        // A harmless process: the real runner must launch and wait for it
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/true")
        AppDelegate().runProcess(process)
        XCTAssertFalse(process.isRunning)
        XCTAssertEqual(process.terminationStatus, 0)
    }
}

final class AppConstantsTests: XCTestCase {
    func testFallbacksOutsideAnAppBundle() {
        // The test runner has no ntfy-macos Info.plist
        XCTAssertEqual(AppConstants.effectiveVersion, Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")
        XCTAssertEqual(AppConstants.effectiveBundleIdentifier, Bundle.main.bundleIdentifier ?? AppConstants.bundleIdentifier)
        XCTAssertEqual(AppConstants.bundleIdentifier, "com.laurentftech.ntfy-macos")
    }
}
