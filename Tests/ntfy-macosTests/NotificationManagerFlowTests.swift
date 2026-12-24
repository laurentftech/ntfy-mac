// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
@preconcurrency import UserNotifications
import XCTest

@testable import ntfy_macos

/// Records what NotificationManager asks of the notification center.
final class FakeNotificationCenter: NotificationCenterClient, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [UNNotificationRequest] = []
    private var _categories: Set<UNNotificationCategory> = []
    private(set) var badgeClears = 0
    var status: UNAuthorizationStatus = .authorized
    var grant = true
    var addError: Error?

    var requests: [UNNotificationRequest] {
        lock.lock()
        defer { lock.unlock() }
        return _requests
    }
    var categories: Set<UNNotificationCategory> {
        lock.lock()
        defer { lock.unlock() }
        return _categories
    }

    func add(_ request: UNNotificationRequest, completion: @escaping @Sendable (Error?) -> Void) {
        lock.lock()
        _requests.append(request)
        lock.unlock()
        completion(addError)
    }

    func notificationCategories(completion: @escaping @Sendable (Set<UNNotificationCategory>) -> Void) {
        completion(categories)
    }

    func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        lock.lock()
        _categories = categories
        lock.unlock()
    }

    func authorizationStatus(completion: @escaping @Sendable (UNAuthorizationStatus) -> Void) {
        completion(status)
    }

    func requestAuthorization(completion: @escaping @Sendable (Bool, Error?) -> Void) {
        completion(grant, nil)
    }

    func clearBadge() {
        lock.lock()
        badgeClears += 1
        lock.unlock()
    }
}

/// Records script runner calls instead of running anything.
final class RecordingScriptRunner: ScriptRunnerProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var calls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return _calls
    }
    private func record(_ call: String) {
        lock.lock()
        _calls.append(call)
        lock.unlock()
    }

    func runScript(at path: String, withArgument argument: String?, extraEnv: [String: String]?) {
        record("script \(path) \(argument ?? "")")
    }
    func validateScript(at path: String) -> Bool { true }
    func runShortcut(named shortcutName: String, withInput input: String?) { record("shortcut \(shortcutName) \(input ?? "")") }
    func runAppleScript(source: String) { record("applescript \(source)") }
    func runAppleScriptFile(at path: String) { record("applescript-file \(path)") }
}

/// Collects opened URLs.
final class OpenedURLs: @unchecked Sendable {
    private let lock = NSLock()
    private var _urls: [URL] = []
    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return _urls
    }
    func append(_ url: URL) {
        lock.lock()
        _urls.append(url)
        lock.unlock()
    }
}

final class NotificationManagerFlowTests: XCTestCase {
    private var center: FakeNotificationCenter!
    private var opened: OpenedURLs!
    private var runner: RecordingScriptRunner!
    private var manager: NotificationManager!
    private var configPath: String!

    override func setUpWithError() throws {
        center = FakeNotificationCenter()
        opened = OpenedURLs()
        runner = RecordingScriptRunner()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ReleaseStubURLProtocol.self]
        let opened = opened!
        manager = NotificationManager(center: center, openURL: { opened.append($0) }, urlSession: URLSession(configuration: configuration))
        manager.setScriptRunner(runner)
        configPath = FileManager.default.temporaryDirectory.appendingPathComponent("notif-flow-\(UUID().uuidString).yml").path
        try loadConfig()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: configPath)
    }

    private func loadConfig(sound: String = "glass", highSound: String = "critical") throws {
        try """
        notification_sound: \(sound)
        notification_sound_high: \(highSound)
        servers:
          - url: https://notif-flow.invalid
            allowed_domains: [example.com]
            topics:
              - name: alerts
                actions:
                  - title: Run Script
                    type: script
                    path: /tmp/run.sh
                  - title: Open Site
                    type: view
                    url: https://example.com/page
          - url: https://open.invalid
            topics:
              - name: news
        """.write(toFile: configPath, atomically: true, encoding: .utf8)
        try ConfigManager.shared.loadConfig(from: configPath)
    }

    private func message(topic: String = "alerts", priority: Int? = nil, click: String? = nil, actions: [NtfyMessage.NtfyAction]? = nil)
        -> NtfyMessage
    {
        NtfyMessage(
            id: "m1", time: 1, event: "message", topic: topic, message: "body", title: "Title",
            priority: priority, tags: nil, click: click, actions: actions, attachment: nil, contentType: nil)
    }

    // MARK: - Showing notifications

    func testConfiguredTopicPostsNotificationWithCategory() throws {
        manager.showNotification(for: message(priority: 5), topicConfig: ConfigManager.shared.topicConfig(for: "alerts"))

        let request = try XCTUnwrap(center.requests.first)
        XCTAssertEqual(request.content.title, "Title")
        XCTAssertEqual(request.content.body, "body")
        XCTAssertEqual(request.content.interruptionLevel, .critical)
        XCTAssertEqual(request.content.categoryIdentifier, "topic-alerts-actions")
        XCTAssertEqual(request.content.userInfo["serverUrl"] as? String, "https://notif-flow.invalid")

        let category = try XCTUnwrap(center.categories.first { $0.identifier == "topic-alerts-actions" })
        XCTAssertEqual(category.actions.map(\.identifier), ["action-run-script", "action-open-site"])
    }

    func testMessageActionsRegisterCategoryAndKeepOtherCategories() throws {
        center.setNotificationCategories([UNNotificationCategory(identifier: "existing", actions: [], intentIdentifiers: [])])
        let actions = (0..<6).map {
            NtfyMessage.NtfyAction(
                action: "view", label: "A\($0)", url: "https://example.com/\($0)", method: nil, headers: nil, body: nil, clear: nil)
        }
        manager.showNotification(for: message(topic: "news", actions: actions), topicConfig: ConfigManager.shared.topicConfig(for: "news"))

        let category = try XCTUnwrap(center.categories.first { $0.identifier == "msg-m1-actions" })
        XCTAssertEqual(category.actions.count, NotificationPayload.maxActions)
        XCTAssertTrue(center.categories.contains { $0.identifier == "existing" })
    }

    func testIconSymbolAndFileBecomeAttachments() throws {
        manager.showNotification(for: message(), topicConfig: TopicConfig(name: "alerts", iconSymbol: "bell.fill"))

        let iconFile = FileManager.default.temporaryDirectory.appendingPathComponent("icon-\(UUID().uuidString).png")
        let image = NSImage(size: NSSize(width: 4, height: 4))
        image.lockFocus()
        NSColor.blue.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        image.unlockFocus()
        let png = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!
        try png.write(to: iconFile)
        defer { try? FileManager.default.removeItem(at: iconFile) }
        manager.showNotification(for: message(), topicConfig: TopicConfig(name: "alerts", iconPath: iconFile.path))

        // Unknown symbol and missing file: no attachment, notification still posted
        manager.showNotification(
            for: message(), topicConfig: TopicConfig(name: "alerts", iconPath: "/nonexistent.png", iconSymbol: "not.a.symbol"))

        XCTAssertEqual(center.requests.map(\.content.attachments.count), [1, 1, 0])
    }

    func testSilentTopicPostsNothing() {
        manager.showNotification(for: message(), topicConfig: TopicConfig(name: "alerts", silent: true))
        XCTAssertTrue(center.requests.isEmpty)
    }

    func testUnconfiguredTopicPostsBasicNotification() throws {
        center.addError = NSError(domain: "test", code: 1)  // failures are logged, not thrown
        manager.showNotification(for: message(priority: 1), topicConfig: nil)
        let request = try XCTUnwrap(center.requests.first)
        XCTAssertEqual(request.content.title, "Title")
        XCTAssertEqual(request.content.interruptionLevel, .passive)
        XCTAssertNil(request.content.sound)
    }

    func testConfiguredSoundsAreApplied() throws {
        for (sound, high) in [("none", "default"), ("default", "none"), ("hero", "sosumi")] {
            try loadConfig(sound: sound, highSound: high)
            manager.showNotification(for: message(topic: "news"), topicConfig: nil)
            manager.showNotification(for: message(topic: "news", priority: 4), topicConfig: nil)
        }
        let sounds = center.requests.map { $0.content.sound }
        XCTAssertNil(sounds[0], "notification_sound: none")
        XCTAssertNotNil(sounds[1])
        XCTAssertNotNil(sounds[2])
        XCTAssertNil(sounds[3], "notification_sound_high: none")
        XCTAssertNotNil(sounds[4])
        XCTAssertNotNil(sounds[5])
    }

    func testUpdateAndTestNotifications() throws {
        manager.showUpdateNotification(version: "v9.0.0")
        manager.showTestNotification(topic: "alerts")
        XCTAssertEqual(center.requests.first?.identifier, "update-v9.0.0")
        XCTAssertEqual(center.requests.first?.content.userInfo["updateAvailable"] as? Bool, true)
        XCTAssertEqual(center.requests.last?.content.title, "Test Notification")
    }

    func testClearCategories() {
        center.setNotificationCategories([UNNotificationCategory(identifier: "x", actions: [], intentIdentifiers: [])])
        manager.clearCategories()
        XCTAssertTrue(center.categories.isEmpty)
    }

    // MARK: - Authorization

    func testAuthorization() {
        for (status, grant, expected) in [
            (UNAuthorizationStatus.authorized, false, true), (.denied, true, false), (.notDetermined, true, true),
            (.notDetermined, false, false),
        ] {
            center.status = status
            center.grant = grant
            let done = expectation(description: "\(status.rawValue)")
            manager.requestAuthorization { granted, _ in
                XCTAssertEqual(granted, expected, "status \(status.rawValue), grant \(grant)")
                done.fulfill()
            }
            wait(for: [done], timeout: 2)
        }

        center.status = .provisional
        let status = expectation(description: "status")
        manager.getAuthorizationStatus {
            XCTAssertEqual($0, .provisional)
            status.fulfill()
        }
        wait(for: [status], timeout: 2)
    }

    // MARK: - Responses

    private func waitForMainQueue() {
        let drained = expectation(description: "main queue")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }

    func testClickOpensServerTopicPageAndClearsBadge() {
        manager.handleResponse(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            userInfo: [
                "topic": "news", "serverUrl": "https://open.invalid", "isCustomClickUrl": false,
            ])
        XCTAssertEqual(opened.urls, [URL(string: "https://open.invalid/news")!])
        XCTAssertEqual(center.badgeClears, 1)
    }

    func testURLsRefusedByServerPolicyAreNotOpened() {
        // "alerts" only allows example.com
        manager.handleResponse(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            userInfo: [
                "topic": "alerts", "serverUrl": "https://evil.com", "isCustomClickUrl": true,
            ])
        manager.handleResponse(
            actionIdentifier: UNNotificationDefaultActionIdentifier,
            userInfo: [
                "topic": "alerts", "serverUrl": "file:///etc/passwd", "isCustomClickUrl": true,
            ])
        XCTAssertTrue(opened.urls.isEmpty)
    }

    func testDismissDoesNothingButClearsBadge() {
        manager.handleResponse(
            actionIdentifier: UNNotificationDismissActionIdentifier, userInfo: ["topic": "alerts", "serverUrl": "https://example.com"])
        XCTAssertTrue(opened.urls.isEmpty)
        XCTAssertEqual(center.badgeClears, 1)
    }

    func testClickOnUpdateNotificationShowsInstructionsOnMainActor() {
        // StatusBarController.shared has no update in tests, so showing the
        // instructions returns before opening an alert.
        manager.handleResponse(actionIdentifier: UNNotificationDefaultActionIdentifier, userInfo: ["updateAvailable": true])
        manager.handleResponse(actionIdentifier: UNNotificationDismissActionIdentifier, userInfo: ["updateAvailable": true])

        let ran = expectation(description: "Main actor work done")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { ran.fulfill() }
        wait(for: [ran], timeout: 2.0)

        XCTAssertTrue(opened.urls.isEmpty)
        XCTAssertTrue(runner.calls.isEmpty)
        XCTAssertEqual(center.badgeClears, 2)
    }

    func testURLsWithoutSchemeOrHostAreRefused() {
        // "news" allows http(s) on any domain; "alerts" only example.com
        manager.perform(.openURL(URL(string: "relative/page")!), topic: "news")
        manager.perform(.openURL(URL(string: "https:no-host")!), topic: "alerts")
        XCTAssertTrue(opened.urls.isEmpty)
    }

    func testResponseWithoutTopicStillClearsBadge() {
        manager.handleResponse(actionIdentifier: UNNotificationDismissActionIdentifier, userInfo: [:])
        XCTAssertTrue(opened.urls.isEmpty)
        XCTAssertEqual(center.badgeClears, 1)
    }

    func testConfigActionsRunThroughScriptRunnerOrOpenURL() {
        manager.handleResponse(actionIdentifier: "action-run-script", userInfo: ["topic": "alerts", "messageBody": "hello"])
        manager.handleResponse(actionIdentifier: "action-open-site", userInfo: ["topic": "alerts"])
        XCTAssertEqual(runner.calls, ["script /tmp/run.sh hello"])
        XCTAssertEqual(opened.urls, [URL(string: "https://example.com/page")!])
    }

    func testRunnerActionsAreDispatched() {
        let manager = self.manager!
        let topic = TopicConfig(
            name: "t",
            actions: [
                NotificationAction(title: "S", type: "shortcut", name: "Lights"),
                NotificationAction(title: "I", type: "applescript", script: "beep"),
                NotificationAction(title: "F", type: "applescript", path: "/tmp/a.scpt"),
            ])
        for title in ["S", "I", "F"] {
            let action = NotificationResponseAction.forAction(
                identifier: NotificationPayload.configActionIdentifier(forTitle: title),
                userInfo: ["messageBody": "in"],
                topicConfig: topic
            )
            manager.perform(action, topic: "t")
        }
        manager.perform(.none, topic: "t")
        XCTAssertEqual(runner.calls, ["shortcut Lights in", "applescript beep", "applescript-file /tmp/a.scpt"])
    }

    func testHttpMessageActionSendsRequest() {
        ReleaseStubURLProtocol.stub(status: 204, body: "")
        let details = #"{"method": "PUT", "url": "https://example.com/ack", "body": "ok"}"#
        manager.handleResponse(
            actionIdentifier: "ntfy-action-0",
            userInfo: [
                "topic": "alerts",
                "actionTypes": ["ntfy-action-0": "http"],
                "actionDetailsJson": ["ntfy-action-0": details],
            ])

        let deadline = Date().addingTimeInterval(5)
        while ReleaseStubURLProtocol.lastRequest == nil, Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertEqual(ReleaseStubURLProtocol.lastRequest?.httpMethod, "PUT")
        XCTAssertEqual(ReleaseStubURLProtocol.lastRequest?.url?.absoluteString, "https://example.com/ack")
        waitForMainQueue()
    }
}
