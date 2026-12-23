// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import XCTest

@testable import ntfy_macos

final class NotificationPayloadTests: XCTestCase {

    // MARK: - Helpers

    private func message(
        id: String = "msg1",
        topic: String = "alerts",
        body: String? = "Hello",
        title: String? = "Title",
        tags: [String]? = nil,
        click: String? = nil,
        actions: [NtfyMessage.NtfyAction]? = nil,
        contentType: String? = nil
    ) -> NtfyMessage {
        NtfyMessage(
            id: id, time: 1, event: "message", topic: topic, message: body, title: title,
            priority: nil, tags: tags, click: click, actions: actions, attachment: nil,
            contentType: contentType
        )
    }

    private func action(
        _ type: String, label: String = "Go", url: String? = nil,
        method: String? = nil, headers: [String: String]? = nil, body: String? = nil
    ) -> NtfyMessage.NtfyAction {
        NtfyMessage.NtfyAction(action: type, label: label, url: url, method: method, headers: headers, body: body, clear: nil)
    }

    private let server = ServerConfig(url: "https://ntfy.example.com", topics: [TopicConfig(name: "alerts")])

    // MARK: - Title and body

    func testTitleAndBodyFallBackToTopic() {
        let payload = NotificationPayload.make(
            message: message(body: nil, title: nil), topicConfig: TopicConfig(name: "alerts"), serverConfig: nil
        )
        XCTAssertEqual(payload.title, "alerts")
        XCTAssertEqual(payload.body, "alerts")
    }

    func testTitleGetsEmojiPrefixAndMarkdownIsStripped() {
        let payload = NotificationPayload.make(
            message: message(body: "**bold**", title: "Hi", tags: ["warning"], contentType: "text/markdown"),
            topicConfig: TopicConfig(name: "alerts"),
            serverConfig: nil
        )
        XCTAssertEqual(payload.title, "⚠️ Hi")
        XCTAssertEqual(payload.body, "bold")
        // The raw body is kept for scripts
        XCTAssertEqual(payload.userInfo["messageBody"] as? String, "**bold**")
    }

    func testBasicPayloadHasNoClickTargetOrActions() {
        let payload = NotificationPayload.basic(message: message(body: nil, title: nil, actions: [action("view", url: "https://x.com")]))
        XCTAssertEqual(payload.title, "ntfy-macos")
        XCTAssertEqual(payload.body, "")
        XCTAssertNil(payload.category.identifier)
        XCTAssertTrue(payload.userInfo.isEmpty)
    }

    // MARK: - Click target

    func testCustomClickUrlFromConfigWins() {
        let target = NotificationPayload.clickTarget(
            message: message(click: "https://from-message.com"),
            topicConfig: TopicConfig(name: "alerts", clickUrl: .custom("https://custom.com")),
            serverConfig: server
        )
        XCTAssertEqual(target.url, "https://custom.com")
        XCTAssertTrue(target.isCustom)
    }

    func testDisabledClickUrlIgnoresMessageClick() {
        let target = NotificationPayload.clickTarget(
            message: message(click: "https://from-message.com"),
            topicConfig: TopicConfig(name: "alerts", clickUrl: .disabled),
            serverConfig: server
        )
        XCTAssertEqual(target.url, "")
    }

    func testMessageClickBeatsServerUrl() {
        let target = NotificationPayload.clickTarget(
            message: message(click: "https://from-message.com"),
            topicConfig: TopicConfig(name: "alerts", clickUrl: .enabled),
            serverConfig: server
        )
        XCTAssertEqual(target.url, "https://from-message.com")
        XCTAssertTrue(target.isCustom)
    }

    func testServerUrlIsFallbackWhenMessageClickEmpty() {
        let target = NotificationPayload.clickTarget(
            message: message(click: ""), topicConfig: TopicConfig(name: "alerts"), serverConfig: server
        )
        XCTAssertEqual(target.url, "https://ntfy.example.com")
        XCTAssertFalse(target.isCustom)

        let noServer = NotificationPayload.clickTarget(message: message(), topicConfig: TopicConfig(name: "alerts"), serverConfig: nil)
        XCTAssertEqual(noServer.url, "")
    }

    // MARK: - Actions

    func testConfigActionsOverrideMessageActions() {
        let payload = NotificationPayload.make(
            message: message(actions: [action("view", url: "https://x.com")]),
            topicConfig: TopicConfig(name: "alerts", actions: [NotificationAction(title: "Run It", type: "script", path: "/tmp/a.sh")]),
            serverConfig: server
        )
        guard case .config(let id, let actions) = payload.category else {
            return XCTFail("expected config actions, got \(payload.category)")
        }
        XCTAssertEqual(id, "topic-alerts-actions")
        XCTAssertEqual(actions.map(\.title), ["Run It"])
        XCTAssertNil(payload.userInfo["actionUrls"], "message actions are not stored when config actions win")
    }

    func testMessageActionsAreStoredInUserInfo() throws {
        let payload = NotificationPayload.make(
            message: message(
                id: "m42",
                actions: [
                    action("view", label: "Open", url: "https://x.com"),
                    action("http", label: "Ack", url: "https://api.x.com/ack", headers: ["X-Key": "1"], body: "ok"),
                ]),
            topicConfig: TopicConfig(name: "alerts"),
            serverConfig: server
        )
        XCTAssertEqual(payload.category.identifier, "msg-m42-actions")

        let urls = try XCTUnwrap(payload.userInfo["actionUrls"] as? [String: String])
        XCTAssertEqual(urls, ["ntfy-action-0": "https://x.com", "ntfy-action-1": "https://api.x.com/ack"])
        let types = try XCTUnwrap(payload.userInfo["actionTypes"] as? [String: String])
        XCTAssertEqual(types, ["ntfy-action-0": "view", "ntfy-action-1": "http"])

        let json = try XCTUnwrap((payload.userInfo["actionDetailsJson"] as? [String: String])?["ntfy-action-1"])
        let details = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(details["method"] as? String, "POST")
        XCTAssertEqual(details["body"] as? String, "ok")
        XCTAssertEqual(details["headers"] as? [String: String], ["X-Key": "1"])
    }

    func testNoActionsMeansNoCategory() {
        let payload = NotificationPayload.make(message: message(), topicConfig: TopicConfig(name: "alerts"), serverConfig: server)
        XCTAssertNil(payload.category.identifier)
        XCTAssertEqual(payload.userInfo["serverUrl"] as? String, "https://ntfy.example.com")
        XCTAssertEqual(payload.userInfo["topic"] as? String, "alerts")
        XCTAssertEqual(payload.userInfo["messageId"] as? String, "msg1")
    }

    func testActionIdentifiers() {
        XCTAssertEqual(NotificationPayload.configActionIdentifier(forTitle: "Open Door Now"), "action-open-door-now")
        XCTAssertEqual(NotificationPayload.messageActionIdentifier(at: 2), "ntfy-action-2")
    }

    // MARK: - Round trip: payload -> response

    func testHttpMessageActionRoundTripsToRequest() throws {
        let payload = NotificationPayload.make(
            message: message(actions: [action("http", url: "https://api.x.com/ack", method: "put", headers: ["X-Key": "1"], body: "ok")]),
            topicConfig: TopicConfig(name: "alerts"),
            serverConfig: server
        )
        let response = NotificationResponseAction.forAction(identifier: "ntfy-action-0", userInfo: payload.userInfo, topicConfig: nil)
        guard case .http(let request) = response else { return XCTFail("expected http, got \(response)") }
        XCTAssertEqual(request.url?.absoluteString, "https://api.x.com/ack")
        XCTAssertEqual(request.httpMethod, "PUT")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Key"), "1")
        XCTAssertEqual(request.httpBody, Data("ok".utf8))
    }

    func testViewMessageActionRoundTripsToOpenURL() {
        let payload = NotificationPayload.make(
            message: message(actions: [action("view", url: "https://x.com/page")]),
            topicConfig: TopicConfig(name: "alerts"),
            serverConfig: server
        )
        let response = NotificationResponseAction.forAction(identifier: "ntfy-action-0", userInfo: payload.userInfo, topicConfig: nil)
        guard case .openURL(let url) = response else { return XCTFail("expected openURL, got \(response)") }
        XCTAssertEqual(url.absoluteString, "https://x.com/page")
    }
}

final class NotificationResponseActionTests: XCTestCase {

    // MARK: - Default action (click on the notification)

    func testDefaultActionAppendsTopicToServerUrl() {
        let action = NotificationResponseAction.forDefaultAction(userInfo: [
            "serverUrl": "https://ntfy.example.com", "topic": "alerts", "isCustomClickUrl": false,
        ])
        guard case .openURL(let url) = action else { return XCTFail("expected openURL, got \(action)") }
        XCTAssertEqual(url.absoluteString, "https://ntfy.example.com/alerts")
    }

    func testDefaultActionUsesCustomUrlAsIs() {
        let action = NotificationResponseAction.forDefaultAction(userInfo: [
            "serverUrl": "https://custom.com/page", "topic": "alerts", "isCustomClickUrl": true,
        ])
        guard case .openURL(let url) = action else { return XCTFail("expected openURL, got \(action)") }
        XCTAssertEqual(url.absoluteString, "https://custom.com/page")
    }

    func testDefaultActionDoesNothingWithoutUrl() {
        for userInfo: [AnyHashable: Any] in [[:], ["serverUrl": "", "topic": "alerts"], ["serverUrl": "https://x.com"]] {
            guard case .none = NotificationResponseAction.forDefaultAction(userInfo: userInfo) else {
                return XCTFail("expected none for \(userInfo)")
            }
        }
    }

    // MARK: - Message actions

    func testMessageActionWithoutStoredUrlDoesNothing() {
        guard case .none = NotificationResponseAction.forAction(identifier: "ntfy-action-3", userInfo: [:], topicConfig: nil) else {
            return XCTFail("expected none")
        }
    }

    func testHttpActionWithBrokenDetailsFallsBackToUrl() {
        let action = NotificationResponseAction.forAction(
            identifier: "ntfy-action-0",
            userInfo: [
                "actionTypes": ["ntfy-action-0": "http"],
                "actionDetailsJson": ["ntfy-action-0": "not json"],
                "actionUrls": ["ntfy-action-0": "https://x.com"],
            ],
            topicConfig: nil
        )
        guard case .openURL(let url) = action else { return XCTFail("expected openURL, got \(action)") }
        XCTAssertEqual(url.absoluteString, "https://x.com")
    }

    func testHttpRequestDefaultsToPost() {
        let request = NotificationResponseAction.httpRequest(url: URL(string: "https://x.com")!, details: [:])
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertNil(request.httpBody)
    }

    // MARK: - Config actions

    private func resolve(_ action: NotificationAction, identifier: String? = nil) -> NotificationResponseAction {
        NotificationResponseAction.forAction(
            identifier: identifier ?? NotificationPayload.configActionIdentifier(forTitle: action.title),
            userInfo: ["messageBody": "payload"],
            topicConfig: TopicConfig(name: "alerts", actions: [action])
        )
    }

    func testConfigScriptAction() {
        guard case .script(let path, let argument) = resolve(NotificationAction(title: "Run", type: "script", path: "/tmp/a.sh")) else {
            return XCTFail("expected script")
        }
        XCTAssertEqual(path, "/tmp/a.sh")
        XCTAssertEqual(argument, "payload")
    }

    func testConfigViewAction() {
        guard case .openURL(let url) = resolve(NotificationAction(title: "Open Site", type: "view", url: "https://x.com")) else {
            return XCTFail("expected openURL")
        }
        XCTAssertEqual(url.absoluteString, "https://x.com")
    }

    func testConfigShortcutAction() {
        guard case .shortcut(let name, let input) = resolve(NotificationAction(title: "SC", type: "shortcut", name: "Lights")) else {
            return XCTFail("expected shortcut")
        }
        XCTAssertEqual(name, "Lights")
        XCTAssertEqual(input, "payload")
    }

    func testConfigAppleScriptPrefersInlineSource() {
        guard
            case .appleScript(let source) = resolve(
                NotificationAction(title: "AS", type: "applescript", path: "/tmp/a.scpt", script: "beep"))
        else {
            return XCTFail("expected inline applescript")
        }
        XCTAssertEqual(source, "beep")

        guard case .appleScriptFile(let path) = resolve(NotificationAction(title: "AS", type: "applescript", path: "/tmp/a.scpt")) else {
            return XCTFail("expected applescript file")
        }
        XCTAssertEqual(path, "/tmp/a.scpt")
    }

    func testConfigActionMissingFieldsOrUnknownDoesNothing() {
        let cases = [
            NotificationAction(title: "A", type: "script"),
            NotificationAction(title: "A", type: "view"),
            NotificationAction(title: "A", type: "shortcut"),
            NotificationAction(title: "A", type: "applescript"),
            NotificationAction(title: "A", type: "teleport", path: "/tmp/x"),
        ]
        for action in cases {
            guard case .none = resolve(action) else { return XCTFail("expected none for \(action.type)") }
        }
        guard case .none = resolve(NotificationAction(title: "Run", type: "script", path: "/tmp/a.sh"), identifier: "action-other") else {
            return XCTFail("expected none for unknown identifier")
        }
    }
}

final class URLOpenPolicyTests: XCTestCase {
    private func url(_ string: String) -> URL { URL(string: string)! }

    func testWithoutServerOnlyHttpIsAllowed() {
        XCTAssertEqual(URLOpenPolicy.evaluate(url("https://anywhere.com"), serverConfig: nil), .allowed)
        XCTAssertEqual(URLOpenPolicy.evaluate(url("HTTP://anywhere.com"), serverConfig: nil), .allowed)
        XCTAssertEqual(URLOpenPolicy.evaluate(url("file:///etc/passwd"), serverConfig: nil), .schemeRefused(allowed: ["http", "https"]))
    }

    func testServerSchemesAndDomainsAreEnforced() {
        let server = ServerConfig(
            url: "https://ntfy.sh", topics: [TopicConfig(name: "a")],
            allowedSchemes: ["https", "shortcuts"], allowedDomains: ["example.com"]
        )
        XCTAssertEqual(URLOpenPolicy.evaluate(url("https://example.com/x"), serverConfig: server), .allowed)
        XCTAssertEqual(
            URLOpenPolicy.evaluate(url("http://example.com"), serverConfig: server), .schemeRefused(allowed: ["https", "shortcuts"]))
        XCTAssertEqual(URLOpenPolicy.evaluate(url("https://evil.com"), serverConfig: server), .domainRefused(allowed: ["example.com"]))
    }

    func testEmptyDomainListRefusesEverything() {
        let server = ServerConfig(url: "https://ntfy.sh", topics: [TopicConfig(name: "a")], allowedDomains: [])
        XCTAssertEqual(URLOpenPolicy.evaluate(url("https://example.com"), serverConfig: server), .domainRefused(allowed: []))
    }
}
