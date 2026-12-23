// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
import XCTest

@testable import ntfy_macos

final class EditShortcutTests: XCTestCase {
    @MainActor
    func testEditShortcutsPreserveExistingMenuAndAreAddedOnce() async throws {
        let mainMenu = NSMenu()
        let existing = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        mainMenu.addItem(existing)

        StatusBarController.installEditMenu(in: mainMenu)
        StatusBarController.installEditMenu(in: mainMenu)

        XCTAssertEqual(mainMenu.items.count, 2)
        XCTAssertTrue(mainMenu.items[0] === existing)
        let menu = try XCTUnwrap(mainMenu.items[1].submenu)
        for (title, key, modifiers, action) in [
            ("Undo", "z", NSEvent.ModifierFlags.command, Selector(("undo:"))),
            ("Redo", "z", [.command, .shift], Selector(("redo:"))),
            ("Cut", "x", .command, #selector(NSText.cut(_:))),
            ("Copy", "c", .command, #selector(NSText.copy(_:))),
            ("Paste", "v", .command, #selector(NSText.paste(_:))),
            ("Select All", "a", .command, #selector(NSText.selectAll(_:))),
        ] {
            let item = try XCTUnwrap(menu.item(withTitle: title))
            XCTAssertEqual(item.keyEquivalent, key)
            XCTAssertEqual(item.keyEquivalentModifierMask, modifiers)
            XCTAssertEqual(item.action, action)
            XCTAssertNil(item.target)
        }
    }
}
