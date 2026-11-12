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
        for (title, key, action) in [
            ("Cut", "x", #selector(NSText.cut(_:))),
            ("Copy", "c", #selector(NSText.copy(_:))),
            ("Paste", "v", #selector(NSText.paste(_:))),
            ("Select All", "a", #selector(NSText.selectAll(_:)))
        ] {
            let item = try XCTUnwrap(menu.item(withTitle: title))
            XCTAssertEqual(item.keyEquivalent, key)
            XCTAssertEqual(item.keyEquivalentModifierMask, .command)
            XCTAssertEqual(item.action, action)
            XCTAssertNil(item.target)
        }
    }
}
