// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest

@testable import ntfy_macos

@MainActor
final class StatusBarControllerTests: XCTestCase {
    private var controller: StatusBarController!

    override func setUp() async throws {
        _ = NSApplication.shared
        controller = StatusBarController()
        controller.setup()
    }

    override func tearDown() async throws {
        if let item = controller.statusItem {
            NSStatusBar.system.removeStatusItem(item)
        }
        controller.aboutWindow?.close()
        controller.initializeServers(servers: [])  // stops the connecting animation timer
        controller = nil
    }

    private var statusTitle: String { controller.statusMenuItem?.attributedTitle?.string ?? controller.statusMenuItem?.title ?? "" }
    private var submenuTitles: [String] { controller.serversSubmenu?.items.map { $0.attributedTitle?.string ?? $0.title } ?? [] }

    // MARK: - Setup

    func testSetupBuildsStatusItemAndMenu() throws {
        XCTAssertNotNil(controller.statusItem?.button?.image)
        let titles = try XCTUnwrap(controller.menu).items.map(\.title)
        for expected in ["Servers", "Settings...", "Reload Config", "About ntfy-macos", "Quit"] {
            XCTAssertTrue(titles.contains(expected), "missing \(expected) in \(titles)")
        }
        XCTAssertEqual(controller.errorMenuItem?.isHidden, true)
        XCTAssertEqual(controller.updateMenuItem?.isHidden, true)
    }

    // MARK: - Servers

    func testNoServers() {
        controller.initializeServers(servers: [])
        XCTAssertEqual(statusTitle, "No servers configured")
        XCTAssertEqual(submenuTitles, ["No servers configured"])
    }

    func testServerLifecycleUpdatesStatusAndSubmenu() {
        controller.initializeServers(servers: [
            (url: "https://a.example.com", topics: ["alerts", "news"], enabled: true),
            (url: "https://b.example.com", topics: ["home"], enabled: true),
            (url: "https://off.example.com", topics: ["old"], enabled: false),
        ])
        XCTAssertTrue(statusTitle.hasSuffix("Connecting..."))
        XCTAssertNotNil(controller.connectingAnimationTimer, "connecting servers flash")
        XCTAssertTrue(submenuTitles.contains("○ https://off.example.com (disabled)"))
        XCTAssertTrue(submenuTitles.contains("    alerts"))

        // Let the flashing animation tick at least once
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))

        controller.setServerConnected("https://a.example.com", connected: true)
        XCTAssertTrue(statusTitle.hasSuffix("1/2 servers connected"))

        controller.setServerConnected("https://b.example.com", connected: true)
        XCTAssertTrue(statusTitle.hasSuffix("3 topics on 2 servers"))
        XCTAssertNil(controller.connectingAnimationTimer, "animation stops once nothing is connecting")

        controller.setServerConnected("https://b.example.com", connected: false)
        XCTAssertTrue(statusTitle.hasSuffix("1/2 servers connected"))
        XCTAssertEqual(controller.getServerStatuses()["https://b.example.com"]?.state, .disconnected)

        let tooltips = controller.serversSubmenu?.items.compactMap(\.toolTip) ?? []
        XCTAssertTrue(tooltips.contains { $0.hasPrefix("Connected") })
        XCTAssertTrue(tooltips.contains { $0.hasPrefix("Disconnected") })
        XCTAssertTrue(tooltips.contains { $0.hasPrefix("Disabled") })

        // Unknown servers are ignored
        controller.setServerConnected("https://unknown.example.com", connected: true)
        XCTAssertNil(controller.getServerStatuses()["https://unknown.example.com"])
    }

    func testAllServersDisabled() {
        controller.initializeServers(servers: [(url: "https://off.example.com", topics: ["a"], enabled: false)])
        XCTAssertEqual(statusTitle, "All servers disabled")
        XCTAssertNil(controller.connectingAnimationTimer)
    }

    // MARK: - Status messages

    func testConfigErrorWarningAndClear() {
        controller.showConfigError("bad yaml")
        XCTAssertEqual(controller.errorMenuItem?.isHidden, false)
        XCTAssertEqual(controller.errorMenuItem?.attributedTitle?.string, "⚠️ Config Error")
        XCTAssertEqual(controller.errorMenuItem?.toolTip, "bad yaml")

        controller.showConfigWarning("unknown key")
        XCTAssertEqual(controller.errorMenuItem?.attributedTitle?.string, "⚠️ Config Warning")
        XCTAssertEqual(controller.errorMenuItem?.toolTip, "unknown key")

        controller.clearConfigError()
        XCTAssertEqual(controller.errorMenuItem?.isHidden, true)
        XCTAssertNil(controller.errorMenuItem?.toolTip)

        controller.updateStatus("Paused")
        XCTAssertEqual(controller.statusMenuItem?.title, "Paused")
    }

    func testUpdateAvailableShowsMenuItemAndCommandView() throws {
        controller.showUpdateAvailable(version: "v9.9.9", releaseURL: UpdateChecker.releasePagePrefix + "latest")
        XCTAssertEqual(controller.updateMenuItem?.isHidden, false)
        XCTAssertEqual(controller.updateMenuItem?.attributedTitle?.string, "⬆️ Update Available: v9.9.9")

        let view = controller.makeUpgradeCommandView()
        XCTAssertEqual(view.frame.width, 260)
        let buttons = view.subviews.flatMap { ($0 as? NSStackView)?.arrangedSubviews ?? [] }
            .flatMap { ($0 as? NSStackView)?.arrangedSubviews ?? [] }
            .compactMap { ($0 as? NSButton)?.title }
        XCTAssertEqual(buttons, ["Copy", "Release Notes"])
    }

    // MARK: - Actions

    func testReloadConfigCallsHandler() {
        var reloads = 0
        controller.onReloadConfig = { reloads += 1 }
        controller.reloadConfig()
        XCTAssertEqual(reloads, 1)
    }

    func testAboutWindowIsCreatedOnceAndReused() throws {
        controller.showAbout()
        let window = try XCTUnwrap(controller.aboutWindow)
        XCTAssertEqual(window.title, "About ntfy-macos")
        XCTAssertTrue(window.isVisible)

        controller.showAbout()
        XCTAssertTrue(controller.aboutWindow === window, "visible About window is reused")

        window.close()
        controller.showAbout()
        XCTAssertFalse(controller.aboutWindow === window, "a closed About window is rebuilt")
    }
}
