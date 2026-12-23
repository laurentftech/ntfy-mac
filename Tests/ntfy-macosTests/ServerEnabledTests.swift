// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import XCTest

@testable import ntfy_macos

final class ServerEnabledTests: XCTestCase {
    func testEnabledServerOmitsEnabledKey() {
        let server = EditableServer(url: "https://ntfy.sh", enabled: true, topics: [EditableTopic(name: "alerts")])
        XCTAssertNil(server.toServerConfig().enabled)
        XCTAssertTrue(server.toServerConfig().isEnabled)
    }

    func testDisabledServerWritesEnabledFalse() {
        let server = EditableServer(url: "https://ntfy.sh", enabled: false, topics: [EditableTopic(name: "alerts")])
        XCTAssertEqual(server.toServerConfig().enabled, false)
        XCTAssertFalse(server.toServerConfig().isEnabled)
    }

    func testUrlRestrictionsSurviveSave() {
        let server = EditableServer(
            url: "https://ntfy.sh",
            topics: [EditableTopic(name: "alerts")],
            allowedSchemes: ["https"],
            allowedDomains: ["example.com"]
        )
        let config = server.toServerConfig()
        XCTAssertEqual(config.allowedSchemes, ["https"])
        XCTAssertEqual(config.allowedDomains, ["example.com"])
    }

    @MainActor
    func testDisabledServerStatusIsDisabledEvenWhenConnected() {
        var status = StatusBarController.ServerConnectionStatus(
            url: "https://ntfy.sh",
            topics: ["alerts"],
            isConnected: true,
            hasEverConnected: true,
            isEnabled: false
        )
        XCTAssertEqual(status.state, .disabled)

        status.isEnabled = true
        XCTAssertEqual(status.state, .connected)
    }
}
