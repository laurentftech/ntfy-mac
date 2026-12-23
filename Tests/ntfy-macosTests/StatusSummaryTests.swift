// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import XCTest

@testable import ntfy_macos

final class StatusSummaryTests: XCTestCase {
    private typealias Status = StatusBarController.ServerConnectionStatus

    private func status(
        _ state: StatusBarController.ConnectionState,
        topics: [String] = ["a"],
        enabled: Bool = true
    ) -> Status {
        Status(
            url: "https://\(UUID().uuidString).example.com",
            topics: topics,
            isConnected: state == .connected,
            hasEverConnected: state == .disconnected,
            isEnabled: enabled
        )
    }

    func testNoServers() {
        XCTAssertEqual(StatusSummary.make(from: []), StatusSummary(indicator: .none, text: "No servers configured", hasDisconnected: false))
    }

    func testAllServersDisabled() {
        let summary = StatusSummary.make(from: [status(.connected, enabled: false)])
        XCTAssertEqual(summary, StatusSummary(indicator: .none, text: "All servers disabled", hasDisconnected: false))
    }

    func testAllConnectedCountsTopicsAndServers() {
        XCTAssertEqual(StatusSummary.make(from: [status(.connected)]).text, "1 topic on 1 server")
        let summary = StatusSummary.make(from: [status(.connected, topics: ["a", "b"]), status(.connected)])
        XCTAssertEqual(summary, StatusSummary(indicator: .green, text: "3 topics on 2 servers", hasDisconnected: false))
    }

    func testDisabledServersAreIgnored() {
        let summary = StatusSummary.make(from: [status(.connected), status(.connecting, topics: ["x", "y"], enabled: false)])
        XCTAssertEqual(summary, StatusSummary(indicator: .green, text: "1 topic on 1 server", hasDisconnected: false))
    }

    func testAllConnecting() {
        let summary = StatusSummary.make(from: [status(.connecting), status(.connecting)])
        XCTAssertEqual(summary, StatusSummary(indicator: .orangeFlashing, text: "Connecting...", hasDisconnected: false))
    }

    func testSomeConnectedSomeConnecting() {
        let summary = StatusSummary.make(from: [status(.connected), status(.connecting)])
        XCTAssertEqual(summary, StatusSummary(indicator: .orangeFlashing, text: "1/2 servers connected", hasDisconnected: false))
    }

    func testAnyDisconnectedIsRed() {
        let summary = StatusSummary.make(from: [status(.connected), status(.connecting), status(.disconnected)])
        XCTAssertEqual(summary, StatusSummary(indicator: .red, text: "1/3 servers connected", hasDisconnected: true))
    }

    func testFailedFirstAttemptCountsAsDisconnected() {
        var failed = status(.connecting)
        failed.hasFailedAttempt = true
        XCTAssertEqual(StatusSummary.make(from: [failed]).indicator, .red)
    }
}
