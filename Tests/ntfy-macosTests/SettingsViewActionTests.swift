import XCTest
import SwiftUI
@testable import ntfy_macos

/// Shows a SwiftUI view in an offscreen window and presses its buttons through the
/// accessibility tree, as VoiceOver does, so button actions run under test.
@MainActor
final class HostedView<V: View> {
    let window: NSWindow
    let host: NSHostingView<V>

    init(_ view: V, size: NSSize = NSSize(width: 800, height: 550)) {
        _ = NSApplication.shared
        host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        settle()
    }

    /// Lets SwiftUI apply pending updates and run due timers
    func settle(for seconds: TimeInterval = 0.05) {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        host.layoutSubtreeIfNeeded()
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    /// Labels of every accessibility element in the window, for failure messages
    var labels: [String] {
        elements().compactMap(Self.label)
    }

    /// Presses the first element whose label is `label`; false when there is none
    @discardableResult
    func press(_ label: String, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        guard let element = elements().first(where: { Self.label(of: $0) == label }) else {
            XCTFail("No element labelled '\(label)'. Labels: \(labels)", file: file, line: line)
            return false
        }
        let pressed = element.accessibilityPerformPress()
        XCTAssertTrue(pressed, "'\(label)' did not accept the press", file: file, line: line)
        settle()
        return pressed
    }

    private static func label(of element: NSAccessibilityProtocol) -> String? {
        let label = element.accessibilityLabel() ?? element.accessibilityTitle() ?? ""
        return label.isEmpty ? nil : label
    }

    private func elements() -> [NSAccessibilityProtocol] {
        var found: [NSAccessibilityProtocol] = []
        func walk(_ element: Any, depth: Int) {
            guard depth < 60, let element = element as? NSAccessibilityProtocol else { return }
            found.append(element)
            for child in element.accessibilityChildren() ?? [] {
                walk(child, depth: depth + 1)
            }
        }
        walk(host, depth: 0)
        return found
    }
}

@MainActor
final class SettingsViewActionTests: XCTestCase {
    private var directory: URL!
    private let serverURL = "https://settings-actions-\(UUID().uuidString).invalid"

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-actions-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
        try? KeychainHelper.deleteToken(forServer: serverURL)
    }

    private func viewModel(locked: Bool) -> SettingsViewModel {
        let vm = SettingsViewModel()
        vm.servers = [EditableServer(url: serverURL, topics: [EditableTopic(name: "alerts"), EditableTopic(name: "backups")])]
        vm.selectedServerID = vm.servers[0].id
        vm.isLocked = locked
        vm.configPath = directory.appendingPathComponent("config.yml").path
        return vm
    }

    func testLockButtonTogglesEditing() {
        let vm = viewModel(locked: true)
        let view = HostedView(SettingsView(viewModel: vm))
        defer { view.close() }

        view.press("Unlock to edit")
        XCTAssertFalse(vm.isLocked)
        view.press("Lock editing")
        XCTAssertTrue(vm.isLocked)
    }

    func testRemoveServerButton() {
        let vm = viewModel(locked: false)
        let view = HostedView(SettingsView(viewModel: vm))
        defer { view.close() }

        view.press("Remove server")
        XCTAssertTrue(vm.servers.isEmpty)
    }

    func testAddServerFromEmptySelectionUnlocks() {
        let vm = SettingsViewModel()
        let view = HostedView(SettingsView(viewModel: vm))
        defer { view.close() }

        view.press("Add Server")
        XCTAssertEqual(vm.servers.count, 1)
        XCTAssertFalse(vm.isLocked)
    }

    func testSaveWritesTheConfigAndCancelRelocks() throws {
        let vm = viewModel(locked: false)
        vm.hasUnsavedChanges = true
        let view = HostedView(SettingsView(viewModel: vm))
        defer { view.close() }

        view.press("Save")
        XCTAssertNil(vm.saveError)
        let yaml = try String(contentsOfFile: try XCTUnwrap(vm.configPath), encoding: .utf8)
        XCTAssertTrue(yaml.contains(serverURL))
        XCTAssertTrue(vm.isLocked, "saving locks editing again")

        vm.isLocked = false
        view.settle()
        view.press("Cancel")
        XCTAssertTrue(vm.isLocked)
    }

    func testCopyButtonCopiesTheCommandAndShowsItForTwoSeconds() {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }

        let vm = viewModel(locked: false)
        vm.localServerPort = "9292"
        vm.selectedNavigationItem = .localServer
        let view = HostedView(SettingsView(viewModel: vm))
        defer { view.close() }

        view.press("Copy curl")
        XCTAssertEqual(pasteboard.string(forType: .string)?.hasPrefix("curl -X POST http://127.0.0.1:9292/notify"), true)
        XCTAssertTrue(view.labels.contains("Copied!"), "the button confirms the copy")

        view.settle(for: 2.2)
        XCTAssertFalse(view.labels.contains("Copied!"), "and goes back after two seconds")
    }

    func testConnectionStatesAreRefreshedWhileTheWindowIsOpen() {
        let vm = viewModel(locked: true)
        let view = HostedView(SettingsView(viewModel: vm))
        defer { view.close() }

        vm.serverConnectionStates = ["stale": .connected]
        view.settle(for: 3.3)
        XCTAssertNil(vm.serverConnectionStates["stale"], "the 3-second timer reloads the states")
    }

    // MARK: - Server detail

    func testServerDetailButtons() {
        // The server's page of the Settings window
        let vm = viewModel(locked: false)
        let view = HostedView(SettingsView(viewModel: vm))
        defer { view.close() }

        view.press("Add Topic")
        XCTAssertEqual(vm.servers[0].topics.count, 3)

        view.press("Remove topic")
        XCTAssertEqual(vm.servers[0].topics.map(\.name), ["backups", ""])

        view.press("Manage...")
        XCTAssertNotNil(view.window.attachedSheet, "the token sheet opens")
        if let sheet = view.window.attachedSheet {
            view.window.endSheet(sheet)
        }
    }

    func testTokenSheetRemoveAndCancel() {
        var server = EditableServer(url: serverURL, topics: [])
        server.token = "tk_secret"
        server.storeInKeychain = true
        let box = ServerBox(server)
        let binding = Binding(get: { box.server }, set: { box.server = $0 })
        let view = HostedView(TokenSheetView(server: binding), size: NSSize(width: 420, height: 280))
        defer { view.close() }

        view.press("Cancel")
        XCTAssertEqual(box.server.token, "tk_secret", "cancel changes nothing")

        view.press("Remove token")
        XCTAssertEqual(box.server.token, "")
        XCTAssertFalse(box.server.storeInKeychain)
    }
}

/// Holds a server for a hand-made binding
private final class ServerBox: @unchecked Sendable {
    var server: EditableServer
    init(_ server: EditableServer) { self.server = server }
}
