// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import SwiftUI
import XCTest

@testable import ntfy_macos

/// Keeps a SwiftUI view in an offscreen window, so its timers and updates run under test.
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
}

@MainActor
final class SettingsViewActionTests: XCTestCase {
    private let serverURL = "https://settings-actions-\(UUID().uuidString).invalid"

    private func viewModel(servers: Int = 1, locked: Bool) -> SettingsViewModel {
        let vm = SettingsViewModel()
        vm.servers = (0..<servers).map { EditableServer(url: "\(serverURL)/\($0)", topics: [EditableTopic(name: "alerts")]) }
        vm.selectedServerID = vm.servers.first?.id
        vm.isLocked = locked
        return vm
    }

    func testConnectionStatesAreRefreshedWhileTheWindowIsOpen() {
        let vm = viewModel(locked: true)
        let view = HostedView(SettingsView(viewModel: vm))
        defer { view.close() }

        vm.serverConnectionStates = ["stale": .connected]
        view.settle(for: 3.3)
        XCTAssertNil(vm.serverConnectionStates["stale"], "the 3-second timer reloads the states")
    }

    // MARK: - Bottom bar and empty window

    func testToggleLock() {
        let vm = viewModel(locked: true)
        vm.toggleLock()
        XCTAssertFalse(vm.isLocked)
        vm.toggleLock()
        XCTAssertTrue(vm.isLocked)
    }

    func testSelectedServer() {
        let vm = viewModel(servers: 2, locked: false)
        XCTAssertEqual(vm.selectedServer?.id, vm.servers[0].id)
        vm.selectedServerID = vm.servers[1].id
        XCTAssertEqual(vm.selectedServer?.id, vm.servers[1].id)
        vm.selectedNavigationItem = .notifications
        XCTAssertNil(vm.selectedServer)
        vm.selectedServerID = UUID()
        XCTAssertNil(vm.selectedServer, "an id no server has selects nothing")
    }

    func testRemoveSelectedServerSelectsTheNextOne() {
        let vm = viewModel(servers: 2, locked: false)
        let second = vm.servers[1].id
        vm.removeSelectedServer()
        XCTAssertEqual(vm.servers.map(\.id), [second])
        XCTAssertEqual(vm.selectedServerID, second)

        vm.selectedNavigationItem = .notifications
        vm.removeSelectedServer()
        XCTAssertEqual(vm.servers.count, 1, "nothing is removed without a selected server")
    }

    func testUnlockAndAddServer() {
        let vm = SettingsViewModel()
        vm.unlockAndAddServer()
        XCTAssertFalse(vm.isLocked)
        XCTAssertEqual(vm.servers.count, 1)
        XCTAssertEqual(vm.selectedServerID, vm.servers.first?.id)
    }

    func testSwipeToDeleteRemovesServersOnlyWhenUnlocked() {
        let vm = viewModel(servers: 3, locked: true)
        vm.removeServers(at: [0, 2])
        XCTAssertEqual(vm.servers.count, 3, "locked editing keeps every server")

        let middle = vm.servers[1].id
        vm.isLocked = false
        vm.removeServers(at: [0, 2])
        XCTAssertEqual(vm.servers.map(\.id), [middle])
    }

    // MARK: - Copy button

    func testCopyMarksTheCommandUntilTheDelayEnds() async {
        var written: [String] = []
        let copier = CommandCopier(resetDelay: 0.05, writeToPasteboard: { written.append($0) })

        copier.copy("first")
        XCTAssertEqual(written, ["first"])
        XCTAssertEqual(copier.copiedCommand, "first")

        await waitUntil { copier.copiedCommand == nil }
        XCTAssertNil(copier.copiedCommand)
    }

    func testLaterCopyKeepsItsMark() async throws {
        // Both copies happen before either reset can run, whatever the machine's load:
        // the first reset is due long before the second
        let copier = CommandCopier(resetDelay: 0.05, writeToPasteboard: { _ in })
        copier.copy("first")
        copier.resetDelay = 60
        copier.copy("second")

        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(copier.copiedCommand, "second", "the first copy's reset leaves the second alone")
    }

    func testCopyWritesToTheClipboard() {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let saved { pasteboard.setString(saved, forType: .string) }
        }

        CommandCopier.writeToGeneralPasteboard("curl example")
        XCTAssertEqual(pasteboard.string(forType: .string), "curl example")
    }

    func testLocalServerShowsTheCopiedState() {
        let vm = viewModel(locked: false)
        vm.localServerPort = "9292"
        vm.selectedNavigationItem = .localServer
        XCTAssertTrue(vm.localServerCurlCommand.hasPrefix("curl -X POST http://127.0.0.1:9292/notify "))

        let copier = CommandCopier(resetDelay: 60, writeToPasteboard: { _ in })
        ViewRenderer.render(SettingsView(viewModel: vm, copier: copier))
        copier.copy(vm.localServerCurlCommand)
        ViewRenderer.render(SettingsView(viewModel: vm, copier: copier))
    }

    private func waitUntil(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    // MARK: - Token sheet

    func testTokenSheetActions() {
        var server = EditableServer(url: serverURL, topics: [])
        server.token = "tk_secret"
        server.storeInKeychain = true
        let box = ServerBox(server)
        let sheet = TokenSheetView(server: Binding(get: { box.server }, set: { box.server = $0 }))

        sheet.cancel()
        XCTAssertEqual(box.server.token, "tk_secret", "cancel changes nothing")

        sheet.removeToken()
        XCTAssertEqual(box.server.token, "")
        XCTAssertFalse(box.server.storeInKeychain)

        // Outside a window the sheet's fields keep their initial values: no token, and the
        // storage the server had when the sheet opened (Keychain)
        sheet.saveToken()
        XCTAssertEqual(box.server.token, "")
        XCTAssertTrue(box.server.storeInKeychain)
    }

    func testTokenSheetStartsWithTheServersStorage() {
        let box = ServerBox(EditableServer(url: serverURL, token: "tk_file", storeInKeychain: false))
        let sheet = TokenSheetView(server: Binding(get: { box.server }, set: { box.server = $0 }))
        sheet.saveToken()
        XCTAssertFalse(box.server.storeInKeychain, "a token kept in the config file stays there")
    }

    func testManageShowsTheTokenSheet() {
        let vm = viewModel(locked: false)
        XCTAssertFalse(vm.isTokenSheetShown)
        vm.showTokenSheet()
        XCTAssertTrue(vm.isTokenSheetShown)

        // The server's page presents the sheet from that flag
        let view = HostedView(SettingsView(viewModel: vm))
        view.close()
    }

    func testConnectionStateRefreshStartsAndStops() async {
        let vm = viewModel(locked: true)
        vm.serverConnectionStates = ["stale": .connected]
        vm.startRefreshingConnectionStates(every: 0.05)
        await waitUntil { vm.serverConnectionStates["stale"] == nil }
        XCTAssertNil(vm.serverConnectionStates["stale"])

        vm.stopRefreshingConnectionStates()
        vm.serverConnectionStates = ["stale": .connected]
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(vm.serverConnectionStates["stale"], .connected, "no refresh once stopped")
    }

    func testRefreshAlreadyQueuedDoesNotRunOnceStopped() async {
        let vm = viewModel(locked: true)
        vm.startRefreshingConnectionStates(every: 0.01)
        // The timer fires while this test holds the main actor, so its refreshes stay queued
        spinRunLoop(for: 0.1)
        vm.stopRefreshingConnectionStates()
        vm.serverConnectionStates = ["stale": .connected]
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(vm.serverConnectionStates["stale"], .connected)
    }

    private func spinRunLoop(for duration: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(duration))
    }

    // MARK: - Sound preview

    func testSoundPreviewPlaysOneSoundAtATime() throws {
        var beeps = 0
        var loaded: [String] = []
        let previewer = SoundPreviewer(
            beep: { beeps += 1 },
            soundNamed: { name in
                loaded.append(name)
                return NSSound(data: Self.silentWAV)
            })

        previewer.preview(.hero)
        XCTAssertEqual(loaded, ["Hero"])
        let hero = try XCTUnwrap(previewer.current)

        previewer.preview(.sosumi)
        XCTAssertEqual(loaded, ["Hero", "Sosumi"])
        XCTAssertFalse(hero.isPlaying, "the previous sound is stopped")
        XCTAssertFalse(previewer.current === hero)

        previewer.preview(.critical)
        previewer.preview(.systemDefault)
        XCTAssertEqual(beeps, 2, "the default and critical sounds are approximated with the beep")
        XCTAssertNil(previewer.current)

        previewer.preview(.none)
        XCTAssertEqual(beeps, 2)
        XCTAssertNil(previewer.current)
    }

    func testSoundPreviewLoadsTheSystemSounds() {
        let previewer = SoundPreviewer()
        previewer.preview(.glass)
        let glass = previewer.current
        XCTAssertNotNil(glass, "macOS ships the Glass sound")

        // Stopped at once, so the test stays (nearly) silent
        previewer.preview(.none)
        XCTAssertNil(previewer.current)
        XCTAssertFalse(glass?.isPlaying ?? false)
    }

    func testSoundPreviewBeepsWithTheSystemAlertSound() {
        // The default beep is NSSound.beep: one short alert sound when run locally
        let previewer = SoundPreviewer()
        previewer.preview(.systemDefault)
        XCTAssertNil(previewer.current, "The beep is not an NSSound to stop")
    }

    func testSoundPreviewSkipsSoundsThatDoNotLoad() {
        let previewer = SoundPreviewer(beep: {}, soundNamed: { _ in nil })
        previewer.preview(.glass)
        XCTAssertNil(previewer.current)
    }

    /// 0.1 s of 8 kHz, 8-bit mono silence
    private static let silentWAV: Data = {
        let samples = 800
        var data = Data()
        func append(_ string: String) { data.append(contentsOf: Array(string.utf8)) }
        func append32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append("RIFF")
        append32(UInt32(36 + samples))
        append("WAVE")
        append("fmt ")
        append32(16)
        append16(1)
        append16(1)
        append32(8000)
        append32(8000)
        append16(1)
        append16(8)
        append("data")
        append32(UInt32(samples))
        data.append(contentsOf: [UInt8](repeating: 128, count: samples))
        return data
    }()
}

/// Holds a server for a hand-made binding
private final class ServerBox: @unchecked Sendable {
    var server: EditableServer
    init(_ server: EditableServer) { self.server = server }
}
