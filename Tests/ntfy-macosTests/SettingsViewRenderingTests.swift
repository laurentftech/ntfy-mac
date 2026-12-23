// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import XCTest

@testable import ntfy_macos

/// Renders SwiftUI views in an offscreen window so their `body` runs under test.
/// Catches crashes and broken layouts in every state the Settings window can be in.
@MainActor
enum ViewRenderer {
    @discardableResult
    static func render<V: View>(_ view: V, size: NSSize = NSSize(width: 800, height: 550)) -> NSHostingView<V> {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        // Let SwiftUI run onAppear and any deferred updates
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        host.layoutSubtreeIfNeeded()
        window.contentView = nil
        return host
    }
}

@MainActor
final class SettingsViewRenderingTests: XCTestCase {

    private func makeViewModel(locked: Bool = true) -> SettingsViewModel {
        let vm = SettingsViewModel()
        var keychain = EditableServer(
            url: "https://ntfy.sh",
            topics: [
                EditableTopic(name: "alerts"),
                EditableTopic(name: "backups", fetchMissed: true, iconSymbol: "bell"),
            ])
        keychain.token = "tk_secret"
        keychain.storeInKeychain = true
        var inFile = EditableServer(
            url: "https://self.example.com", enabled: false, fetchMissed: true, topics: [EditableTopic(name: "home")])
        inFile.token = "tk_file"
        let noToken = EditableServer(url: "https://public.example.com", topics: [EditableTopic(name: "news")])
        let empty = EditableServer(url: "", topics: [])
        vm.servers = [keychain, inFile, noToken, empty]
        vm.serverConnectionStates = [
            "https://ntfy.sh": .connected,
            "https://self.example.com": .disabled,
            "https://public.example.com": .disconnected,
        ]
        vm.isLocked = locked
        return vm
    }

    func testRendersEveryNavigationItemLockedAndUnlocked() {
        for locked in [true, false] {
            let vm = makeViewModel(locked: locked)
            var items: [SettingsNavigationItem?] = [nil, .notifications, .localServer, .server(UUID())]
            items += vm.servers.map { .server($0.id) }
            for item in items {
                vm.selectedNavigationItem = item
                ViewRenderer.render(SettingsView(viewModel: vm))
            }
        }
    }

    func testRendersConnectingStateAndUnsavedChangesWithError() {
        let vm = makeViewModel(locked: false)
        vm.serverConnectionStates["https://ntfy.sh"] = .connecting
        vm.hasUnsavedChanges = true
        vm.saveError = "Invalid port number"
        vm.selectedServerID = vm.servers[0].id
        ViewRenderer.render(SettingsView(viewModel: vm))
    }

    func testRendersLocalServerEnabledAndSoundChoices() {
        let vm = makeViewModel(locked: false)
        vm.localServerPort = "9292"
        vm.selectedNavigationItem = .localServer
        ViewRenderer.render(SettingsView(viewModel: vm))

        vm.selectedNavigationItem = .notifications
        for (routine, high) in [
            (NotificationSoundSetting.none, NotificationSoundSetting.none), (.hero, .sosumi), (.systemDefault, .critical),
        ] {
            vm.notificationSound = routine
            vm.notificationSoundHigh = high
            ViewRenderer.render(SettingsView(viewModel: vm))
        }
    }

    func testRendersCompactWidth() {
        let vm = makeViewModel()
        vm.selectedNavigationItem = .notifications
        ViewRenderer.render(SettingsView(viewModel: vm), size: NSSize(width: 650, height: 450))
    }

    func testRendersEmptySettings() {
        let vm = SettingsViewModel()
        ViewRenderer.render(SettingsView(viewModel: vm))
    }

    // MARK: - Server detail

    func testRendersServerDetailForEachTokenState() {
        let vm = makeViewModel(locked: false)
        for index in vm.servers.indices {
            for locked in [true, false] {
                vm.isLocked = locked
                ViewRenderer.render(ServerDetailView(server: .constant(vm.servers[index]), viewModel: vm))
            }
        }
    }

    func testRendersTokenSheet() {
        let vm = makeViewModel()
        for server in vm.servers.prefix(3) {
            ViewRenderer.render(TokenSheetView(server: .constant(server)), size: NSSize(width: 420, height: 280))
        }
    }

    func testTopicRowFetchToggleLeavesTheKeyUnsetWhenOff() {
        let box = TopicBox(EditableTopic(name: "alerts"))
        let row = TopicRowView(topic: Binding(get: { box.topic }, set: { box.topic = $0 }), isLocked: false, onDelete: nil)

        XCTAssertFalse(row.fetchMissed.wrappedValue)
        row.fetchMissed.wrappedValue = true
        XCTAssertEqual(box.topic.fetchMissed, true)
        XCTAssertTrue(row.fetchMissed.wrappedValue)
        row.fetchMissed.wrappedValue = false
        XCTAssertNil(box.topic.fetchMissed, "off is the default, so the key is left out")
    }

    func testRendersTopicRowLockedAndUnlocked() {
        let topic = EditableTopic(name: "alerts", fetchMissed: true)
        ViewRenderer.render(TopicRowView(topic: .constant(topic), isLocked: true, onDelete: nil), size: NSSize(width: 400, height: 40))
        ViewRenderer.render(TopicRowView(topic: .constant(topic), isLocked: false, onDelete: {}), size: NSSize(width: 400, height: 40))
    }
}

/// Holds a topic for a hand-made binding
private final class TopicBox: @unchecked Sendable {
    var topic: EditableTopic
    init(_ topic: EditableTopic) { self.topic = topic }
}
