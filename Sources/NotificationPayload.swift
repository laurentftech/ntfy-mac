// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import Foundation

/// What a notification shows and carries, built from an ntfy message before it is handed to
/// `UNUserNotificationCenter`. Pure logic, so the click-URL and action rules can be tested
/// without posting real notifications.
struct NotificationPayload {
    /// Which actions (if any) the notification offers, and the category that holds them.
    enum Category {
        case none
        /// Actions from the topic config; they override the message's own actions.
        case config(id: String, actions: [NotificationAction])
        /// Actions sent with the ntfy message.
        case message(id: String, actions: [NtfyMessage.NtfyAction])

        var identifier: String? {
            switch self {
            case .none: return nil
            case .config(let id, _), .message(let id, _): return id
            }
        }
    }

    /// Notifications show at most this many actions.
    static let maxActions = 4

    let title: String
    let body: String
    let category: Category
    let userInfo: [String: Any]

    /// Builds the payload for a message on a configured topic.
    /// - Parameter serverConfig: the server the topic belongs to, used as the default click target.
    static func make(message: NtfyMessage, topicConfig: TopicConfig, serverConfig: ServerConfig?) -> NotificationPayload {
        let emojiPrefix = EmojiTags.emojiPrefix(for: message.tags)
        // Use plain text versions to strip markdown syntax (macOS notifications don't render markdown)
        let title = emojiPrefix + (message.plainTextTitle ?? message.title ?? message.topic)
        let body = message.plainTextMessage ?? message.message ?? message.topic

        let click = clickTarget(message: message, topicConfig: topicConfig, serverConfig: serverConfig)

        var userInfo: [String: Any] = [
            "messageBody": message.message ?? "",
            "topic": message.topic,
            "serverUrl": click.url,
            "isCustomClickUrl": click.isCustom,
            "messageId": message.id,
        ]

        let category: Category
        if let actions = topicConfig.actions, !actions.isEmpty {
            category = .config(id: "topic-\(message.topic)-actions", actions: actions)
        } else if let messageActions = message.actions, !messageActions.isEmpty {
            category = .message(id: "msg-\(message.id)-actions", actions: messageActions)
            userInfo.merge(messageActionUserInfo(messageActions)) { _, new in new }
        } else {
            category = .none
        }

        return NotificationPayload(title: title, body: body, category: category, userInfo: userInfo)
    }

    /// Builds the payload for a message on a topic with no config: no click target, no actions.
    static func basic(message: NtfyMessage) -> NotificationPayload {
        let emojiPrefix = EmojiTags.emojiPrefix(for: message.tags)
        return NotificationPayload(
            title: emojiPrefix + (message.plainTextTitle ?? message.title ?? "ntfy-macos"),
            body: message.plainTextMessage ?? message.message ?? "",
            category: .none,
            userInfo: [:]
        )
    }

    /// Determines where a click on the notification goes. Priority order:
    /// 1. `click_url` from topic config (`false` disables, a string is a custom URL)
    /// 2. `click` URL from the message itself
    /// 3. The server URL (the topic is appended when opening)
    static func clickTarget(message: NtfyMessage, topicConfig: TopicConfig, serverConfig: ServerConfig?) -> (url: String, isCustom: Bool) {
        switch topicConfig.clickUrl {
        case .custom(let customUrl):
            return (customUrl, true)
        case .disabled:
            return ("", false)
        case .enabled, .none:
            if let messageClickUrl = message.click, !messageClickUrl.isEmpty {
                return (messageClickUrl, true)
            }
            return (serverConfig?.url ?? "", false)
        }
    }

    /// Identifier of the notification action for a config action, derived from its title.
    static func configActionIdentifier(forTitle title: String) -> String {
        "action-\(title.lowercased().replacingOccurrences(of: " ", with: "-"))"
    }

    /// Identifier of the notification action for the message action at `index`.
    static func messageActionIdentifier(at index: Int) -> String {
        "ntfy-action-\(index)"
    }

    /// Action URLs, types and HTTP details keyed by action identifier, so a response can be
    /// handled after the app restarts. HTTP details are a JSON string for plist compatibility.
    private static func messageActionUserInfo(_ actions: [NtfyMessage.NtfyAction]) -> [String: Any] {
        var actionUrls: [String: String] = [:]
        var actionTypes: [String: String] = [:]
        var actionDetailsJson: [String: String] = [:]
        for (index, action) in actions.enumerated() {
            let key = messageActionIdentifier(at: index)
            if let url = action.url {
                actionUrls[key] = url
            }
            actionTypes[key] = action.action
            if action.action == "http" {
                var details: [String: Any] = [:]
                details["method"] = action.method ?? "POST"
                details["url"] = action.url ?? ""
                if let body = action.body {
                    details["body"] = body
                }
                if let headers = action.headers {
                    details["headers"] = headers
                }
                if let data = try? JSONSerialization.data(withJSONObject: details),
                    let json = String(data: data, encoding: .utf8)
                {
                    actionDetailsJson[key] = json
                }
            }
        }
        return [
            "actionUrls": actionUrls,
            "actionTypes": actionTypes,
            "actionDetailsJson": actionDetailsJson,
        ]
    }
}

/// What to do when the user clicks a notification or one of its actions.
enum NotificationResponseAction {
    case openURL(URL)
    case http(URLRequest)
    case script(path: String, argument: String)
    case shortcut(name: String, input: String)
    case appleScript(source: String)
    case appleScriptFile(path: String)
    case none

    /// Resolves a click on the notification body (not an action button).
    static func forDefaultAction(userInfo: [AnyHashable: Any]) -> NotificationResponseAction {
        guard let serverUrl = userInfo["serverUrl"] as? String, !serverUrl.isEmpty,
            let topic = userInfo["topic"] as? String
        else {
            return .none
        }
        let isCustomClickUrl = userInfo["isCustomClickUrl"] as? Bool ?? false
        // A custom URL is used as is; the server URL gets the topic appended
        let webUrlString = isCustomClickUrl ? serverUrl : "\(serverUrl)/\(topic)"
        guard let url = URL(string: webUrlString) else { return .none }
        return .openURL(url)
    }

    /// Resolves a click on an action button.
    /// - Parameter topicConfig: config of the notification's topic, for config-defined actions.
    static func forAction(identifier: String, userInfo: [AnyHashable: Any], topicConfig: TopicConfig?) -> NotificationResponseAction {
        let messageBody = userInfo["messageBody"] as? String ?? ""

        // Actions sent with the ntfy message
        if identifier.hasPrefix("ntfy-action-") {
            let actionTypes = userInfo["actionTypes"] as? [String: String] ?? [:]
            let actionType = actionTypes[identifier] ?? "view"

            if actionType == "http",
                let actionDetailsJson = userInfo["actionDetailsJson"] as? [String: String],
                let jsonString = actionDetailsJson[identifier],
                let jsonData = jsonString.data(using: .utf8),
                let details = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any],
                let urlString = details["url"] as? String,
                let url = URL(string: urlString)
            {
                return .http(httpRequest(url: url, details: details))
            } else if let actionUrls = userInfo["actionUrls"] as? [String: String],
                let urlString = actionUrls[identifier],
                let url = URL(string: urlString)
            {
                return .openURL(url)
            }
            return .none
        }

        // Actions defined in the topic config
        guard
            let action = topicConfig?.actions?.first(where: {
                NotificationPayload.configActionIdentifier(forTitle: $0.title) == identifier
            })
        else {
            return .none
        }

        switch action.type {
        case "script":
            if let path = action.path { return .script(path: path, argument: messageBody) }
        case "view":
            if let urlString = action.url, let url = URL(string: urlString) { return .openURL(url) }
        case "shortcut":
            if let name = action.name { return .shortcut(name: name, input: messageBody) }
        case "applescript":
            if let source = action.script { return .appleScript(source: source) }
            if let path = action.path { return .appleScriptFile(path: path) }
        default:
            break
        }
        return .none
    }

    /// Builds the request for an ntfy `http` action. Method defaults to POST.
    static func httpRequest(url: URL, details: [String: Any]) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = (details["method"] as? String)?.uppercased() ?? "POST"
        if let headers = details["headers"] as? [String: String] {
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
        }
        if let body = details["body"] as? String {
            request.httpBody = body.data(using: .utf8)
        }
        return request
    }
}

/// Decides whether a URL from a notification may be opened, from the server's
/// `allowed_schemes` and `allowed_domains`.
enum URLOpenPolicy {
    enum Decision: Equatable {
        case allowed
        case schemeRefused(allowed: [String])
        case domainRefused(allowed: [String])
    }

    /// - Parameter serverConfig: the topic's server; without one, only http(s) is allowed, on any domain.
    static func evaluate(_ url: URL, serverConfig: ServerConfig?) -> Decision {
        let isSchemeAllowed =
            serverConfig?.isSchemeAllowed(url)
            ?? ["http", "https"].contains(url.scheme?.lowercased() ?? "")
        guard isSchemeAllowed else {
            return .schemeRefused(allowed: serverConfig?.effectiveAllowedSchemes ?? ["http", "https"])
        }
        guard serverConfig?.isDomainAllowed(url) ?? true else {
            return .domainRefused(allowed: serverConfig?.allowedDomains ?? [])
        }
        return .allowed
    }
}
