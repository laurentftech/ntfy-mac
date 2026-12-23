// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import Foundation
import Yams

struct NotificationAction: Codable {
    let title: String
    let type: String  // "script", "view", "shortcut", or "applescript"
    let path: String?  // for scripts and applescript files
    let url: String?  // for view actions
    let name: String?  // for shortcuts (the shortcut name)
    let script: String?  // for inline applescript

    init(title: String, type: String, path: String? = nil, url: String? = nil, name: String? = nil, script: String? = nil) {
        self.title = title
        self.type = type
        self.path = path
        self.url = url
        self.name = name
        self.script = script
    }
}

struct TopicConfig: Codable {
    let name: String
    let iconPath: String?
    let iconSymbol: String?
    let autoRunScript: String?
    let silent: Bool?
    let clickUrl: ClickUrlConfig?  // Control click behavior: true/false/custom URL
    let actions: [NotificationAction]?
    let fetchMissed: Bool?

    init(
        name: String, iconPath: String? = nil, iconSymbol: String? = nil, autoRunScript: String? = nil, silent: Bool? = nil,
        clickUrl: ClickUrlConfig? = nil, actions: [NotificationAction]? = nil, fetchMissed: Bool? = nil
    ) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.iconPath = iconPath
        self.iconSymbol = iconSymbol
        self.autoRunScript = autoRunScript
        self.silent = silent
        self.clickUrl = clickUrl
        self.actions = actions
        self.fetchMissed = fetchMissed
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            name: try container.decode(String.self, forKey: .name),
            iconPath: try container.decodeIfPresent(String.self, forKey: .iconPath),
            iconSymbol: try container.decodeIfPresent(String.self, forKey: .iconSymbol),
            autoRunScript: try container.decodeIfPresent(String.self, forKey: .autoRunScript),
            silent: try container.decodeIfPresent(Bool.self, forKey: .silent),
            clickUrl: try container.decodeIfPresent(ClickUrlConfig.self, forKey: .clickUrl),
            actions: try container.decodeIfPresent([NotificationAction].self, forKey: .actions),
            fetchMissed: try container.decodeIfPresent(Bool.self, forKey: .fetchMissed)
        )
    }

    enum CodingKeys: String, CodingKey {
        case name
        case iconPath = "icon_path"
        case iconSymbol = "icon_symbol"
        case autoRunScript = "auto_run_script"
        case silent
        case clickUrl = "click_url"
        case actions
        case fetchMissed = "fetch_missed"
    }

    /// Whether to fetch missed messages for this topic (default: false)
    var shouldFetchMissed: Bool {
        fetchMissed ?? false
    }
}

/// Represents click_url config: can be a URL string, true (use default), or false (disabled)
enum ClickUrlConfig: Codable {
    case enabled  // true or not specified: use webUrl or url
    case disabled  // false: don't open anything on click
    case custom(String)  // custom URL

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let boolValue = try? container.decode(Bool.self) {
            self = boolValue ? .enabled : .disabled
        } else if let stringValue = try? container.decode(String.self) {
            self = .custom(stringValue)
        } else {
            self = .enabled
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .enabled:
            try container.encode(true)
        case .disabled:
            try container.encode(false)
        case .custom(let url):
            try container.encode(url)
        }
    }
}

struct ServerConfig: Codable {
    let url: String
    let token: String?
    let topics: [TopicConfig]
    let allowedSchemes: [String]?
    let allowedDomains: [String]?
    let fetchMissed: Bool?
    let enabled: Bool?

    init(
        url: String, token: String? = nil, topics: [TopicConfig], allowedSchemes: [String]? = nil, allowedDomains: [String]? = nil,
        fetchMissed: Bool? = nil, enabled: Bool? = nil
    ) {
        self.url = url
        self.token = token
        self.topics = topics
        self.allowedSchemes = allowedSchemes
        self.allowedDomains = allowedDomains
        self.fetchMissed = fetchMissed
        self.enabled = enabled
    }

    enum CodingKeys: String, CodingKey {
        case url
        case token
        case topics
        case allowedSchemes = "allowed_schemes"
        case allowedDomains = "allowed_domains"
        case fetchMissed = "fetch_missed"
        case enabled
    }

    /// Whether this server is enabled (default: true)
    var isEnabled: Bool {
        enabled ?? true
    }

    /// Whether to fetch missed messages on reconnect (default: false)
    var shouldFetchMissed: Bool {
        fetchMissed ?? false
    }

    /// Returns the list of allowed URL schemes, defaulting to ["http", "https"]
    var effectiveAllowedSchemes: [String] {
        allowedSchemes ?? ["http", "https"]
    }

    /// Validates if a URL's scheme is allowed for this server
    func isSchemeAllowed(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return effectiveAllowedSchemes.map { $0.lowercased() }.contains(scheme)
    }

    /// Validates if a URL's domain is allowed for this server (nil means all domains allowed, empty array means none allowed)
    func isDomainAllowed(_ url: URL) -> Bool {
        guard let allowedDomains = allowedDomains else {
            return true  // No restriction if not configured (nil)
        }
        guard !allowedDomains.isEmpty else {
            return false  // Empty array means no domains allowed
        }
        guard let host = url.host?.lowercased() else { return false }
        return allowedDomains.map { $0.lowercased() }.contains { allowedDomain in
            // Support wildcard subdomains: "*.example.com" matches "sub.example.com"
            if allowedDomain.hasPrefix("*.") {
                let baseDomain = String(allowedDomain.dropFirst(2))
                return host == baseDomain || host.hasSuffix("." + baseDomain)
            }
            return host == allowedDomain
        }
    }

    /// Validates if a URL is allowed (both scheme and domain)
    func isUrlAllowed(_ url: URL) -> Bool {
        return isSchemeAllowed(url) && isDomainAllowed(url)
    }
}

struct AppConfig: Codable {
    let servers: [ServerConfig]
    let localServerPort: UInt16?
    let checkForUpdates: Bool?
    let notificationSound: NotificationSoundSetting?
    let notificationSoundHigh: NotificationSoundSetting?

    init(
        servers: [ServerConfig], localServerPort: UInt16? = nil, checkForUpdates: Bool? = nil,
        notificationSound: NotificationSoundSetting? = nil, notificationSoundHigh: NotificationSoundSetting? = nil
    ) {
        self.servers = servers
        self.localServerPort = localServerPort
        self.checkForUpdates = checkForUpdates
        self.notificationSound = notificationSound
        self.notificationSoundHigh = notificationSoundHigh
    }

    enum CodingKeys: String, CodingKey {
        case servers
        case localServerPort = "local_server_port"
        case checkForUpdates = "check_for_updates"
        case notificationSound = "notification_sound"
        case notificationSoundHigh = "notification_sound_high"
    }

    /// Whether to check GitHub for new releases (default: true)
    var shouldCheckForUpdates: Bool {
        checkForUpdates ?? true
    }

    /// Sound used for routine notifications. Missing values preserve the original Glass sound.
    var effectiveNotificationSound: NotificationSoundSetting {
        notificationSound ?? .glass
    }

    /// Sound used for priority 4-5 notifications. Defaults to the macOS critical alert sound.
    var effectiveNotificationSoundHigh: NotificationSoundSetting {
        notificationSoundHigh ?? .critical
    }

    // Convenience: all topics across all servers
    var allTopics: [TopicConfig] {
        servers.flatMap { $0.topics }
    }

    /// Finds the server config that contains a given topic.
    /// When several servers declare the same topic, an enabled server wins over a disabled one,
    /// since messages can only come from servers we are connected to.
    func serverConfig(forTopic topicName: String) -> ServerConfig? {
        let matches = servers.filter { server in
            server.topics.contains { $0.name == topicName }
        }
        return matches.first(where: \.isEnabled) ?? matches.first
    }
}

enum NotificationSoundSetting: String, Codable, CaseIterable, Identifiable {
    case glass
    case basso
    case blow
    case bottle
    case frog
    case funk
    case hero
    case morse
    case ping
    case pop
    case purr
    case sosumi
    case submarine
    case tink
    case systemDefault = "default"
    case critical
    case none

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .glass: "Glass"
        case .basso: "Basso"
        case .blow: "Blow"
        case .bottle: "Bottle"
        case .frog: "Frog"
        case .funk: "Funk"
        case .hero: "Hero"
        case .morse: "Morse"
        case .ping: "Ping"
        case .pop: "Pop"
        case .purr: "Purr"
        case .sosumi: "Sosumi"
        case .submarine: "Submarine"
        case .tink: "Tink"
        case .systemDefault: "System Default"
        case .critical: "Critical"
        case .none: "None"
        }
    }

    var systemSoundName: String? {
        switch self {
        case .glass: "Glass"
        case .basso: "Basso"
        case .blow: "Blow"
        case .bottle: "Bottle"
        case .frog: "Frog"
        case .funk: "Funk"
        case .hero: "Hero"
        case .morse: "Morse"
        case .ping: "Ping"
        case .pop: "Pop"
        case .purr: "Purr"
        case .sosumi: "Sosumi"
        case .submarine: "Submarine"
        case .tink: "Tink"
        case .systemDefault, .critical, .none: nil
        }
    }
}

enum ConfigError: Error, LocalizedError {
    case fileNotFound
    case invalidYAML(Error)
    case decodingError(Error)
    case insecureFilePermissions(String)
    case unknownKeys(String)

    var errorDescription: String? {
        switch self {
        case .fileNotFound:
            return "Configuration file not found"
        case .invalidYAML(let error):
            return "Invalid YAML: \(error.localizedDescription)"
        case .decodingError(let error):
            return "Configuration error: \(error.localizedDescription)"
        case .insecureFilePermissions(let message):
            return message
        case .unknownKeys(let details):
            return "Unknown configuration keys:\n\(details)"
        }
    }
}

/// Validates configuration before use
struct ConfigValidator {

    /// Validates the entire config
    static func validate(_ config: AppConfig) throws {
        // Validate servers
        for server in config.servers {
            try validateServerURL(server.url)

            // Validate topics
            guard !server.topics.isEmpty else {
                throw ConfigError.decodingError(
                    NSError(
                        domain: "ConfigValidator",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Server \(server.url) has no topics configured"]
                    ))
            }

            guard !server.topics.contains(where: { $0.name.isEmpty }) else {
                throw ConfigError.decodingError(
                    NSError(
                        domain: "ConfigValidator",
                        code: 6,
                        userInfo: [NSLocalizedDescriptionKey: "Server \(server.url) has an empty topic name"]
                    ))
            }

            // Validate unique topic names per server
            let topicNames = server.topics.map { $0.name }
            if topicNames.count != Set(topicNames).count {
                throw ConfigError.decodingError(
                    NSError(
                        domain: "ConfigValidator",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "Duplicate topic names in server \(server.url)"]
                    ))
            }
        }
    }

    /// Validates a server URL
    static func validateServerURL(_ urlString: String) throws {
        guard let url = URL(string: urlString) else {
            throw ConfigError.decodingError(
                NSError(
                    domain: "ConfigValidator",
                    code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "Invalid URL format: \(urlString)"]
                ))
        }

        guard let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https"
        else {
            throw ConfigError.decodingError(
                NSError(
                    domain: "ConfigValidator",
                    code: 4,
                    userInfo: [NSLocalizedDescriptionKey: "URL must use http or https scheme: \(urlString)"]
                ))
        }

        guard url.host != nil && !url.host!.isEmpty else {
            throw ConfigError.decodingError(
                NSError(
                    domain: "ConfigValidator",
                    code: 5,
                    userInfo: [NSLocalizedDescriptionKey: "URL must have a valid host: \(urlString)"]
                ))
        }
    }
}

final class ConfigManager: @unchecked Sendable {
    static let shared = ConfigManager()
    private let lock = NSLock()
    private var _config: AppConfig?

    var config: AppConfig? {
        lock.lock()
        defer { lock.unlock() }
        return _config
    }

    private init() {}

    /// Default configuration path: ~/.config/ntfy-macos/config.yml
    static var defaultConfigPath: String {
        let homeDir = FileManager.default.homeDirectoryForCurrentUser
        return homeDir.appendingPathComponent(".config/ntfy-macos/config.yml").path
    }

    /// Loads configuration from the specified path or default location
    func loadConfig(from path: String? = nil) throws {
        let configPath = path ?? ConfigManager.defaultConfigPath
        let url = URL(fileURLWithPath: configPath)

        guard FileManager.default.fileExists(atPath: configPath) else {
            throw ConfigError.fileNotFound
        }

        // Validate file permissions - should not be world-writable
        try validateFilePermissions(at: configPath)

        let yamlString: String
        do {
            yamlString = try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw ConfigError.fileNotFound
        }

        // Validate for unknown keys before decoding (warnings only, doesn't block loading)
        let unknownKeysWarning = checkForUnknownKeys(in: yamlString)

        let decoder = YAMLDecoder()
        do {
            let decodedConfig = try decoder.decode(AppConfig.self, from: yamlString)
            lock.lock()
            defer { lock.unlock() }
            self._config = decodedConfig
            self._configWarning = unknownKeysWarning
            self._loadedConfigPath = configPath
        } catch {
            throw ConfigError.decodingError(error)
        }
    }

    /// Path of the config file last loaded successfully (the one `serve --config` points at)
    private var _loadedConfigPath: String?
    var loadedConfigPath: String? {
        lock.lock()
        defer { lock.unlock() }
        return _loadedConfigPath
    }

    /// Warning message for unknown keys (doesn't prevent loading)
    private var _configWarning: String?
    var configWarning: String? {
        lock.lock()
        defer { lock.unlock() }
        return _configWarning
    }

    /// Known keys at each level of the config
    private static let knownRootKeys: Set<String> = [
        "servers", "local_server_port", "check_for_updates", "notification_sound", "notification_sound_high",
    ]
    private static let knownServerKeys: Set<String> = [
        "url", "token", "topics", "allowed_schemes", "allowed_domains", "fetch_missed", "enabled",
    ]
    private static let knownTopicKeys: Set<String> = [
        "name", "icon_path", "icon_symbol", "auto_run_script", "silent", "click_url", "actions", "fetch_missed",
    ]
    private static let knownActionKeys: Set<String> = ["title", "type", "path", "url", "name", "script"]

    /// Checks YAML for unknown keys that would be silently ignored
    /// Returns warning message if unknown keys found, nil otherwise
    private func checkForUnknownKeys(in yamlString: String) -> String? {
        guard let yaml = try? Yams.load(yaml: yamlString) as? [String: Any] else {
            return nil  // Let the decoder handle invalid YAML
        }

        var warnings: [String] = []

        // Check root level
        for key in yaml.keys {
            if !Self.knownRootKeys.contains(key) {
                warnings.append("Unknown key '\(key)' at root level")
            }
        }

        // Check servers
        if let servers = yaml["servers"] as? [[String: Any]] {
            for (serverIndex, server) in servers.enumerated() {
                let serverUrl = server["url"] as? String ?? "server[\(serverIndex)]"
                for key in server.keys {
                    if !Self.knownServerKeys.contains(key) {
                        warnings.append("Unknown key '\(key)' in server '\(serverUrl)'")
                    }
                }

                // Check topics
                if let topics = server["topics"] as? [[String: Any]] {
                    for (topicIndex, topic) in topics.enumerated() {
                        let topicName = topic["name"] as? String ?? "topic[\(topicIndex)]"
                        for key in topic.keys {
                            if !Self.knownTopicKeys.contains(key) {
                                warnings.append("Unknown key '\(key)' in topic '\(topicName)' (server: \(serverUrl))")
                            }
                        }

                        // Check actions
                        if let actions = topic["actions"] as? [[String: Any]] {
                            for (actionIndex, action) in actions.enumerated() {
                                let actionTitle = action["title"] as? String ?? "action[\(actionIndex)]"
                                for key in action.keys {
                                    if !Self.knownActionKeys.contains(key) {
                                        warnings.append("Unknown key '\(key)' in action '\(actionTitle)' (topic: \(topicName))")
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        if warnings.isEmpty {
            return nil
        }
        return warnings.joined(separator: "\n")
    }

    /// Validates that the config file has secure permissions (not world-writable)
    private func validateFilePermissions(at path: String) throws {
        let fileManager = FileManager.default
        let attributes = try fileManager.attributesOfItem(atPath: path)

        guard let posixPermissions = attributes[.posixPermissions] as? Int else {
            return  // Can't determine permissions, allow
        }

        // Check if world-writable (others have write permission: ----w--w-)
        // POSIX permission bits: owner (rwx), group (rwx), others (rwx)
        // World-writable means the last octet has write bit (0o002)
        let worldWritable = (posixPermissions & 0o002) != 0

        if worldWritable {
            throw ConfigError.insecureFilePermissions(
                "Config file at \(path) is world-writable (permissions: \(String(posixPermissions, radix: 8))). "
                    + "Please run: chmod o-w \"\(path)\""
            )
        }
    }

    /// Creates a sample configuration file at the specified path
    static func createSampleConfig(at path: String? = nil) throws {
        let configPath = path ?? defaultConfigPath
        let url = URL(fileURLWithPath: configPath)
        let directory = url.deletingLastPathComponent()

        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        let sampleYAML = """
            # ntfy-macos configuration file
            # local_server_port: 9292  # optional: enable local HTTP server for script-triggered notifications
            # check_for_updates: false  # optional: disable the daily check for new releases on GitHub
            # notification_sound: glass  # optional: glass, basso, blow, bottle, frog, funk, hero, morse, ping, pop, purr, sosumi, submarine, tink, default, or none
            # notification_sound_high: critical  # optional: sound for priority 4-5 messages: critical (default) or any notification_sound value; priority 1-2 are always silent
            servers:
              - url: https://ntfy.sh
                # token: your_token_here  # optional, or use 'ntfy-macos auth add'
                # allowed_schemes:  # optional, defaults to [http, https]
                #   - https
                #   - myapp
                # allowed_domains:  # optional, restrict URLs to specific domains
                #   - example.com
                #   - "*.trusted.org"
                topics:
                  - name: alerts
                    icon_symbol: bell.fill
                    # click_url: false  # disable opening browser on click
                    actions:
                      - title: Acknowledge
                        type: script
                        path: /usr/local/bin/ack-alert.sh

                  - name: releases
                    icon_symbol: arrow.down.circle.fill
                    click_url: https://github.com/org/repo/releases  # custom URL on click

              - url: https://your-private-server.com
                token: your_private_token
                topics:
                  - name: deployments
                    icon_path: /Users/you/icons/deploy.png
                    auto_run_script: /usr/local/bin/deploy-handler.sh

                  - name: monitoring
                    icon_symbol: server.rack
                    silent: true
            """

        try sampleYAML.write(to: url, atomically: true, encoding: .utf8)
    }

    /// Retrieves the authentication token for a specific server
    func getAuthToken(forServer serverURL: String) -> String? {
        guard let config = config else { return nil }

        // Find the server config
        guard let serverConfig = config.servers.first(where: { $0.url == serverURL }) else {
            return nil
        }

        // Try Keychain first
        if let keychainToken = try? KeychainHelper.getToken(forServer: serverURL) {
            return keychainToken
        }

        // Fallback to config token
        return serverConfig.token
    }

    /// Finds a topic configuration by name (searches all servers)
    func topicConfig(for topicName: String) -> TopicConfig? {
        return config?.serverConfig(forTopic: topicName)?.topics.first { $0.name == topicName }
    }
}
