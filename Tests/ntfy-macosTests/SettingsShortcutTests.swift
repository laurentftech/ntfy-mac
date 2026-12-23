// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest

@testable import ntfy_macos

final class SettingsShortcutTests: XCTestCase {
    @MainActor
    func testCloseShortcutPreservesExistingMenuAndIsAddedOnce() async throws {
        let mainMenu = NSMenu()
        let existing = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        mainMenu.addItem(existing)

        StatusBarController.installWindowMenu(in: mainMenu)
        StatusBarController.installWindowMenu(in: mainMenu)

        XCTAssertEqual(mainMenu.items.count, 2)
        XCTAssertTrue(mainMenu.items[0] === existing)
        let windowMenu = try XCTUnwrap(mainMenu.items[1].submenu)
        let close = try XCTUnwrap(windowMenu.item(withTitle: "Close Window"))
        XCTAssertEqual(close.action, #selector(NSWindow.performClose(_:)))
        XCTAssertEqual(close.keyEquivalent, "w")
        XCTAssertEqual(close.keyEquivalentModifierMask, .command)
        XCTAssertNil(close.target)
    }
}

final class MainMenuTests: XCTestCase {
    @MainActor
    func testInstallStandardMenusAddsEditAndWindowMenusOnce() {
        let mainMenu = NSMenu()

        StatusBarController.installStandardMenus(in: mainMenu)
        StatusBarController.installStandardMenus(in: mainMenu)

        let titles = mainMenu.items.map(\.title)
        XCTAssertEqual(titles, ["Edit", "Window"])
    }
}
