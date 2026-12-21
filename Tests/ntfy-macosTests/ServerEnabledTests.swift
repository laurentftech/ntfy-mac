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
