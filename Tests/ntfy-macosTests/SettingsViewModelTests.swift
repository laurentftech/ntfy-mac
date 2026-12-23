// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import XCTest
import Yams

@testable import ntfy_macos

@MainActor
final class SettingsViewModelTests: XCTestCase {

    private func viewModel(servers: [EditableServer], port: String = "") -> SettingsViewModel {
        let vm = SettingsViewModel()
        vm.servers = servers
        vm.localServerPort = port
        return vm
    }

    private func server(url: String = "https://ntfy.sh", topics: [String] = ["alerts"]) -> EditableServer {
        EditableServer(url: url, topics: topics.map { EditableTopic(name: $0) })
    }

    private func assertValidationError(_ vm: SettingsViewModel, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try vm.buildConfig(), file: file, line: line) { error in
            XCTAssertEqual(error as? SettingsViewModel.ValidationError, .init(message: message), file: file, line: line)
        }
    }

    // MARK: - buildConfig validation

    func testEmptyServerUrlIsRejected() {
        assertValidationError(viewModel(servers: [server(url: "  ")]), "Server URL cannot be empty")
    }

    func testEmptyTopicNameIsRejected() {
        assertValidationError(viewModel(servers: [server(topics: ["ok", " "])]), "Topic name cannot be empty")
    }

    func testDuplicateTopicNamesAreRejected() {
        assertValidationError(viewModel(servers: [server(topics: ["a", "a"])]), "Duplicate topic names in server https://ntfy.sh")
    }

    func testTopicNamesDifferingOnlyByWhitespaceAreDuplicates() {
        assertValidationError(
            viewModel(servers: [server(topics: ["alerts", " alerts "])]), "Duplicate topic names in server https://ntfy.sh")
    }

    func testInvalidPortIsRejected() {
        for port in ["abc", "70000", "-1"] {
            assertValidationError(viewModel(servers: [server()], port: port), "Invalid port number")
        }
    }

    func testValidSettingsBuildConfig() throws {
        let vm = viewModel(servers: [server(topics: ["a", "b"]), server(url: "https://other.example.com")], port: "9292")
        vm.notificationSound = .hero
        vm.notificationSoundHigh = .sosumi

        let config = try vm.buildConfig()
        XCTAssertEqual(config.servers.map(\.url), ["https://ntfy.sh", "https://other.example.com"])
        XCTAssertEqual(config.servers[0].topics.map(\.name), ["a", "b"])
        XCTAssertEqual(config.localServerPort, 9292)
        XCTAssertEqual(config.effectiveNotificationSound, .hero)
        XCTAssertEqual(config.effectiveNotificationSoundHigh, .sosumi)
    }

    func testEmptyPortMeansNoLocalServer() throws {
        XCTAssertNil(try viewModel(servers: [server()], port: " ").buildConfig().localServerPort)
    }

    // MARK: - Token storage

    func testKeychainTokenIsNotWrittenToConfig() {
        var keychain = server()
        keychain.token = "secret"
        keychain.storeInKeychain = true
        XCTAssertNil(keychain.toServerConfig().token)

        var inFile = server()
        inFile.token = "secret"
        XCTAssertEqual(inFile.toServerConfig().token, "secret")

        XCTAssertNil(server().toServerConfig().token, "empty token is omitted")
    }

    // MARK: - CRUD

    func testAddServerSelectsIt() {
        let vm = viewModel(servers: [])
        vm.addServer()
        XCTAssertEqual(vm.servers.count, 1)
        XCTAssertEqual(vm.selectedServerID, vm.servers[0].id)
        XCTAssertEqual(vm.selectedServer?.url, "https://")
        XCTAssertEqual(vm.selectedServerIndex(), 0)
    }

    func testRemoveSelectedServerSelectsFirstRemaining() {
        let first = server(url: "https://one.example.com")
        let second = server(url: "https://two.example.com")
        let vm = viewModel(servers: [first, second])
        vm.selectedServerID = second.id

        vm.removeServer(second)
        XCTAssertEqual(vm.servers.map(\.url), ["https://one.example.com"])
        XCTAssertEqual(vm.selectedServerID, first.id)

        vm.removeServer(first)
        XCTAssertNil(vm.selectedServerID)
        XCTAssertNil(vm.selectedServer)
        XCTAssertNil(vm.selectedServerIndex())
    }

    func testAddAndRemoveTopic() throws {
        let target = server(topics: ["a"])
        let vm = viewModel(servers: [target])

        vm.addTopic(to: target.id)
        XCTAssertEqual(vm.servers[0].topics.map(\.name), ["a", ""])

        let added = try XCTUnwrap(vm.servers[0].topics.last)
        vm.removeTopic(added.id, from: target.id)
        XCTAssertEqual(vm.servers[0].topics.map(\.name), ["a"])

        // Unknown server IDs are ignored
        vm.addTopic(to: UUID())
        vm.removeTopic(added.id, from: UUID())
        XCTAssertEqual(vm.servers[0].topics.count, 1)
        XCTAssertNotNil(vm.serverBinding(for: target.id))
    }

    func testEditsMarkUnsavedChanges() {
        let vm = SettingsViewModel()
        XCTAssertFalse(vm.hasUnsavedChanges)
        vm.localServerPort = "1234"
        XCTAssertTrue(vm.hasUnsavedChanges)

        let other = SettingsViewModel()
        other.addServer()
        XCTAssertTrue(other.hasUnsavedChanges)
    }
}

final class ConfigSerializerTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("ntfy-serializer-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    func testSaveCreatesDirectoryAndRoundTrips() throws {
        let path = directory.appendingPathComponent("nested/config.yml").path
        let config = AppConfig(
            servers: [
                ServerConfig(
                    url: "https://ntfy.sh",
                    topics: [TopicConfig(name: "alerts", silent: true)],
                    allowedDomains: ["example.com"],
                    enabled: false
                )
            ],
            localServerPort: 9292
        )

        try ConfigManager.saveConfig(config, to: path)

        let yaml = try String(contentsOfFile: path, encoding: .utf8)
        XCTAssertTrue(yaml.hasPrefix("# ntfy-macos configuration\n"))

        let decoded = try YAMLDecoder().decode(AppConfig.self, from: yaml)
        XCTAssertEqual(decoded.localServerPort, 9292)
        let server = try XCTUnwrap(decoded.servers.first)
        XCTAssertEqual(server.url, "https://ntfy.sh")
        XCTAssertEqual(server.topics.first?.name, "alerts")
        XCTAssertEqual(server.topics.first?.silent, true)
        XCTAssertEqual(server.allowedDomains, ["example.com"])
        XCTAssertFalse(server.isEnabled)
    }

    func testSaveOmitsUnsetOptionalKeys() throws {
        let path = directory.appendingPathComponent("config.yml").path
        try ConfigManager.saveConfig(AppConfig(servers: [ServerConfig(url: "https://ntfy.sh", topics: [TopicConfig(name: "a")])]), to: path)

        let yaml = try String(contentsOfFile: path, encoding: .utf8)
        for key in ["enabled", "token", "allowed_domains", "fetch_missed"] {
            XCTAssertFalse(yaml.contains(key), "\(key) should not be written when unset")
        }
    }
}

@MainActor
final class SettingsViewModelSaveTests: XCTestCase {
    private var directory: URL!
    private var configPath: String { directory.appendingPathComponent("config.yml").path }
    /// Unique per run so tests never touch a real Keychain entry
    private let keychainURL = "https://settings-save-\(UUID().uuidString).invalid"
    private let renamedURL = "https://settings-save-renamed-\(UUID().uuidString).invalid"

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("settings-save-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? KeychainHelper.deleteToken(forServer: keychainURL)
        try? KeychainHelper.deleteToken(forServer: renamedURL)
        try? FileManager.default.removeItem(at: directory)
    }

    private func viewModel(_ servers: [EditableServer]) -> SettingsViewModel {
        let vm = SettingsViewModel()
        vm.configPath = configPath
        vm.servers = servers
        vm.isLocked = false
        return vm
    }

    func testSaveWritesConfigAndResetsState() throws {
        var server = EditableServer(url: "https://plain.invalid", topics: [EditableTopic(name: "alerts")])
        server.token = "tk_in_file"
        let vm = viewModel([server])
        vm.localServerPort = "9292"

        vm.save()

        XCTAssertNil(vm.saveError)
        XCTAssertFalse(vm.hasUnsavedChanges)
        XCTAssertTrue(vm.isLocked)
        XCTAssertEqual(vm.servers[0].originalUrl, "https://plain.invalid")

        let yaml = try String(contentsOfFile: configPath, encoding: .utf8)
        XCTAssertTrue(yaml.contains("https://plain.invalid"))
        XCTAssertTrue(yaml.contains("tk_in_file"))
        XCTAssertTrue(yaml.contains("9292"))
    }

    func testSaveStoresTokenInKeychainAndMovesItOnRename() throws {
        var server = EditableServer(url: keychainURL, topics: [EditableTopic(name: "alerts")])
        server.token = "tk_keychain"
        server.storeInKeychain = true
        let vm = viewModel([server])

        vm.save()
        XCTAssertNil(vm.saveError)
        XCTAssertEqual(try KeychainHelper.getToken(forServer: keychainURL), "tk_keychain")
        XCTAssertFalse(
            try String(contentsOfFile: configPath, encoding: .utf8).contains("tk_keychain"), "Keychain tokens stay out of the YAML")

        // Renaming the server moves the token to the new URL
        vm.servers[0].url = renamedURL
        vm.save()
        XCTAssertEqual(try KeychainHelper.getToken(forServer: renamedURL), "tk_keychain")
        XCTAssertThrowsError(try KeychainHelper.getToken(forServer: keychainURL))

        // Unchecking Keychain storage removes the entry
        vm.servers[0].storeInKeychain = false
        vm.save()
        XCTAssertThrowsError(try KeychainHelper.getToken(forServer: renamedURL))
        XCTAssertTrue(try String(contentsOfFile: configPath, encoding: .utf8).contains("tk_keychain"))
    }

    func testSaveReportsValidationErrorWithoutWriting() {
        let vm = viewModel([EditableServer(url: "", topics: [])])
        vm.save()
        XCTAssertEqual(vm.saveError, "Server URL cannot be empty")
        XCTAssertFalse(FileManager.default.fileExists(atPath: configPath))
        XCTAssertFalse(vm.isLocked)
    }

    func testSaveReportsWriteFailure() throws {
        // A file where the config directory should be makes the write fail
        try FileManager.default.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: directory)
        let vm = viewModel([EditableServer(url: "https://plain.invalid", topics: [EditableTopic(name: "a")])])

        vm.save()
        XCTAssertTrue(vm.saveError?.hasPrefix("Failed to save:") ?? false, vm.saveError ?? "no error")
    }

    func testRefreshConnectionStatesReadsStatusBar() {
        let vm = SettingsViewModel()
        vm.refreshConnectionStates()
        XCTAssertEqual(vm.serverConnectionStates.count, StatusBarController.shared.getServerStatuses().count)
    }
}
