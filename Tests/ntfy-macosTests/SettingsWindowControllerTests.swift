// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest

@testable import ntfy_macos

@MainActor
final class SettingsWindowControllerTests: XCTestCase {
    private var configPath: String!

    override func setUp() async throws {
        _ = NSApplication.shared
        // A server URL that can't match a real Keychain entry: loading Settings reads tokens from it
        configPath = FileManager.default.temporaryDirectory.appendingPathComponent("settings-window-\(UUID().uuidString).yml").path
        try """
        local_server_port: 9292
        servers:
          - url: https://settings-window-test.invalid
            enabled: false
            fetch_missed: true
            token: tk_test
            allowed_domains: [example.com]
            topics:
              - name: alerts
                fetch_missed: true
        """.write(toFile: configPath, atomically: true, encoding: .utf8)
        try ConfigManager.shared.loadConfig(from: configPath)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(atPath: configPath)
    }

    func testShowSettingsLoadsConfigAndReusesVisibleWindow() throws {
        let controller = SettingsWindowController()
        controller.showSettings()

        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(window.title, "ntfy-macos Settings")
        XCTAssertTrue(window.isVisible)

        let vm = try XCTUnwrap(controller.viewModel)
        XCTAssertEqual(vm.localServerPort, "9292")
        XCTAssertEqual(vm.configPath, configPath, "Settings save to the file the app loaded")
        let server = try XCTUnwrap(vm.servers.first)
        XCTAssertEqual(server.url, "https://settings-window-test.invalid")
        XCTAssertEqual(server.token, "tk_test")
        XCTAssertFalse(server.storeInKeychain)
        XCTAssertFalse(server.enabled)
        XCTAssertTrue(server.fetchMissed)
        XCTAssertEqual(server.allowedDomains, ["example.com"])
        XCTAssertEqual(server.topics.first?.fetchMissed, true)
        XCTAssertEqual(vm.selectedServerID, server.id)
        XCTAssertFalse(vm.hasUnsavedChanges)

        controller.showSettings()
        XCTAssertTrue(controller.window === window, "visible window is reused")
        XCTAssertTrue(controller.viewModel === vm)

        window.close()
        controller.showSettings()
        XCTAssertFalse(controller.window === window, "a closed window is rebuilt with fresh settings")
        controller.window?.close()
    }

    func testCancelReloadsSavedSettings() throws {
        let controller = SettingsWindowController()
        controller.showSettings()
        defer { controller.window?.close() }
        let vm = try XCTUnwrap(controller.viewModel)

        vm.isLocked = false
        vm.localServerPort = "1"
        vm.addServer()
        XCTAssertTrue(vm.hasUnsavedChanges)

        vm.cancel()
        XCTAssertEqual(vm.localServerPort, "9292")
        XCTAssertEqual(vm.servers.count, 1)
        XCTAssertTrue(vm.isLocked)
        XCTAssertFalse(vm.hasUnsavedChanges)
    }
}
