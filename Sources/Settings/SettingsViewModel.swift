// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import Combine
import Foundation

struct EditableServer: Identifiable {
    let id: UUID
    var url: String
    var token: String
    var storeInKeychain: Bool
    var enabled: Bool
    var fetchMissed: Bool
    var topics: [EditableTopic]

    // Not editable in Settings; carried over so saving doesn't drop them from the YAML
    var allowedSchemes: [String]?
    var allowedDomains: [String]?

    // Track original URL for Keychain cleanup on rename
    var originalUrl: String?

    init(
        id: UUID = UUID(), url: String = "", token: String = "", storeInKeychain: Bool = false, enabled: Bool = true,
        fetchMissed: Bool = false, topics: [EditableTopic] = [], allowedSchemes: [String]? = nil, allowedDomains: [String]? = nil,
        originalUrl: String? = nil
    ) {
        self.id = id
        self.url = url
        self.token = token
        self.storeInKeychain = storeInKeychain
        self.enabled = enabled
        self.fetchMissed = fetchMissed
        self.topics = topics
        self.allowedSchemes = allowedSchemes
        self.allowedDomains = allowedDomains
        self.originalUrl = originalUrl
    }
}

struct EditableTopic: Identifiable {
    let id: UUID
    var name: String
    var fetchMissed: Bool?

    // Phase 2 fields (preserved during round-trip but not editable yet)
    var iconPath: String?
    var iconSymbol: String?
    var autoRunScript: String?
    var silent: Bool?
    var clickUrl: ClickUrlConfig?
    var actions: [NotificationAction]?

    init(
        id: UUID = UUID(), name: String = "", fetchMissed: Bool? = nil, iconPath: String? = nil, iconSymbol: String? = nil,
        autoRunScript: String? = nil, silent: Bool? = nil, clickUrl: ClickUrlConfig? = nil, actions: [NotificationAction]? = nil
    ) {
        self.id = id
        self.name = name
        self.fetchMissed = fetchMissed
        self.iconPath = iconPath
        self.iconSymbol = iconSymbol
        self.autoRunScript = autoRunScript
        self.silent = silent
        self.clickUrl = clickUrl
        self.actions = actions
    }
}

enum SettingsNavigationItem: Hashable {
    case notifications
    case localServer
    case server(UUID)
}

@MainActor
class SettingsViewModel: ObservableObject {
    @Published var servers: [EditableServer] = []
    @Published var localServerPort: String = ""
    @Published var selectedNavigationItem: SettingsNavigationItem?
    var selectedServerID: UUID? {
        get {
            guard case .server(let id) = selectedNavigationItem else { return nil }
            return id
        }
        set {
            selectedNavigationItem = newValue.map(SettingsNavigationItem.server)
        }
    }
    @Published var notificationSound: NotificationSoundSetting = .glass
    @Published var notificationSoundHigh: NotificationSoundSetting = .critical
    @Published var hasUnsavedChanges: Bool = false
    @Published var isLocked: Bool = true
    @Published var saveError: String?
    /// Where `save()` writes the config: the file the app loaded, so saves reach the running
    /// service when it was started with `serve --config`. nil means the default config path.
    var configPath: String?
    @Published var serverConnectionStates: [String: StatusBarController.ConnectionState] = [:]

    /// Whether the token sheet of the selected server is shown
    @Published var isTokenSheetShown = false

    private var refreshTimer: Timer?

    /// Refreshes the connection states every `interval` seconds while the window is open
    func startRefreshingConnectionStates(every interval: TimeInterval = 3) {
        stopRefreshingConnectionStates()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                // A tick queued before the timer was stopped must not refresh afterwards
                guard let self, self.refreshTimer != nil else { return }
                self.refreshConnectionStates()
            }
        }
    }

    func stopRefreshingConnectionStates() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    func showTokenSheet() {
        isTokenSheetShown = true
    }

    func refreshConnectionStates() {
        let statuses = StatusBarController.shared.getServerStatuses()
        var states: [String: StatusBarController.ConnectionState] = [:]
        for (url, status) in statuses {
            states[url] = status.state
        }
        serverConnectionStates = states
    }

    private var cancellables = Set<AnyCancellable>()

    init() {
        // Track changes to mark unsaved state
        $servers
            .dropFirst()
            .sink { [weak self] _ in self?.hasUnsavedChanges = true }
            .store(in: &cancellables)
        $localServerPort
            .dropFirst()
            .sink { [weak self] _ in self?.hasUnsavedChanges = true }
            .store(in: &cancellables)
        $notificationSound
            .dropFirst()
            .sink { [weak self] _ in self?.hasUnsavedChanges = true }
            .store(in: &cancellables)
        $notificationSoundHigh
            .dropFirst()
            .sink { [weak self] _ in self?.hasUnsavedChanges = true }
            .store(in: &cancellables)
    }

    func loadFromConfig() {
        let config = ConfigManager.shared.config
        configPath = ConfigManager.shared.loadedConfigPath

        if let port = config?.localServerPort {
            localServerPort = String(port)
        } else {
            localServerPort = ""
        }
        notificationSound = config?.effectiveNotificationSound ?? .glass
        notificationSoundHigh = config?.effectiveNotificationSoundHigh ?? .critical

        servers = (config?.servers ?? []).map { server in
            // Check if token is stored in Keychain
            let keychainToken = try? KeychainHelper.getToken(forServer: server.url)
            let hasKeychainToken = keychainToken != nil
            let tokenValue = keychainToken ?? server.token ?? ""

            return EditableServer(
                url: server.url,
                token: tokenValue,
                storeInKeychain: hasKeychainToken,
                enabled: server.isEnabled,
                fetchMissed: server.fetchMissed ?? false,
                topics: server.topics.map { topic in
                    EditableTopic(
                        name: topic.name,
                        fetchMissed: topic.fetchMissed,
                        iconPath: topic.iconPath,
                        iconSymbol: topic.iconSymbol,
                        autoRunScript: topic.autoRunScript,
                        silent: topic.silent,
                        clickUrl: topic.clickUrl,
                        actions: topic.actions
                    )
                },
                allowedSchemes: server.allowedSchemes,
                allowedDomains: server.allowedDomains,
                originalUrl: server.url
            )
        }

        // Auto-select first server
        selectedServerID = servers.first?.id ?? nil

        hasUnsavedChanges = false
        saveError = nil
    }

    /// A reason the edited settings can't be saved, shown to the user as is.
    struct ValidationError: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    /// Validates the edited settings and builds the config to save. No side effects.
    func buildConfig() throws -> AppConfig {
        for server in servers {
            if server.url.trimmingCharacters(in: .whitespaces).isEmpty {
                throw ValidationError(message: "Server URL cannot be empty")
            }
            for topic in server.topics {
                if topic.name.trimmingCharacters(in: .whitespaces).isEmpty {
                    throw ValidationError(message: "Topic name cannot be empty")
                }
            }
            // Check for duplicate topic names within a server. Names are trimmed when saved,
            // so " alerts" and "alerts" are the same topic.
            let topicNames = server.topics.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
            if Set(topicNames).count != topicNames.count {
                throw ValidationError(message: "Duplicate topic names in server \(server.url)")
            }
        }

        let port: UInt16?
        if localServerPort.trimmingCharacters(in: .whitespaces).isEmpty {
            port = nil
        } else if let p = UInt16(localServerPort) {
            port = p
        } else {
            throw ValidationError(message: "Invalid port number")
        }

        // check_for_updates isn't editable in Settings; carry it over so saving doesn't drop it
        return AppConfig(
            servers: servers.map { $0.toServerConfig() },
            localServerPort: port,
            checkForUpdates: ConfigManager.shared.config?.checkForUpdates,
            notificationSound: notificationSound,
            notificationSoundHigh: notificationSoundHigh
        )
    }

    func save() {
        saveError = nil

        let appConfig: AppConfig
        do {
            appConfig = try buildConfig()
        } catch {
            saveError = error.localizedDescription
            return
        }

        // Handle Keychain operations
        for server in servers {
            let token = server.token.trimmingCharacters(in: .whitespaces)

            if server.storeInKeychain && !token.isEmpty {
                try? KeychainHelper.saveToken(token, forServer: server.url)

                // If URL changed, clean up old Keychain entry
                if let oldUrl = server.originalUrl, oldUrl != server.url {
                    try? KeychainHelper.deleteToken(forServer: oldUrl)
                }
            } else if !server.storeInKeychain {
                // Remove from Keychain if user unchecked the option
                if let oldUrl = server.originalUrl {
                    try? KeychainHelper.deleteToken(forServer: oldUrl)
                }
                try? KeychainHelper.deleteToken(forServer: server.url)
            }
        }

        // Write YAML
        do {
            try ConfigManager.saveConfig(appConfig, to: configPath ?? ConfigManager.defaultConfigPath)
            hasUnsavedChanges = false

            // Update originalUrl for all servers after successful save
            for i in servers.indices {
                servers[i].originalUrl = servers[i].url
            }
            // Reset unsaved flag (the assignment above triggers Combine)
            hasUnsavedChanges = false
            isLocked = true
        } catch {
            saveError = "Failed to save: \(error.localizedDescription)"
        }
    }

    func cancel() {
        loadFromConfig()
        isLocked = true
    }

    // MARK: - Server CRUD

    func addServer() {
        let server = EditableServer(
            url: "https://",
            topics: [EditableTopic(name: "")]
        )
        servers.append(server)
        selectedServerID = server.id
    }

    /// A curl command that posts a test notification to the local server
    var localServerCurlCommand: String {
        "curl -X POST http://127.0.0.1:\(localServerPort)/notify -H \"Content-Type: application/json\" -d '{\"title\": \"Hello\", \"message\": \"Hello from ntfy-macos!\"}'"
    }

    func toggleLock() {
        isLocked.toggle()
    }

    /// Unlocks editing and adds an empty server, from the empty Settings window
    func unlockAndAddServer() {
        isLocked = false
        addServer()
    }

    func removeSelectedServer() {
        if let selectedServer {
            removeServer(selectedServer)
        }
    }

    /// Removes the servers at these sidebar positions, unless editing is locked
    func removeServers(at offsets: IndexSet) {
        guard !isLocked else { return }
        for server in offsets.map({ servers[$0] }) {
            removeServer(server)
        }
    }

    func removeServer(_ server: EditableServer) {
        servers.removeAll { $0.id == server.id }
        if selectedServerID == server.id {
            selectedServerID = servers.first?.id
        }
    }

    // MARK: - Topic CRUD

    func addTopic(to serverID: UUID) {
        guard let index = servers.firstIndex(where: { $0.id == serverID }) else { return }
        servers[index].topics.append(EditableTopic(name: ""))
    }

    func removeTopic(_ topicID: UUID, from serverID: UUID) {
        guard let serverIndex = servers.firstIndex(where: { $0.id == serverID }) else { return }
        servers[serverIndex].topics.removeAll { $0.id == topicID }
    }

    // MARK: - Binding helpers

    func serverBinding(for id: UUID) -> EditableServer? {
        servers.first { $0.id == id }
    }

    var selectedServer: EditableServer? {
        guard let id = selectedServerID else { return nil }
        return servers.first { $0.id == id }
    }

    func selectedServerIndex() -> Int? {
        guard let id = selectedServerID else { return nil }
        return servers.firstIndex { $0.id == id }
    }
}

extension EditableServer {
    /// Converts the edited server back to its config form. Defaults are written as `nil`
    /// so they don't appear in the YAML (e.g. `enabled` is only written when `false`).
    func toServerConfig() -> ServerConfig {
        let topicConfigs = topics.map { topic in
            TopicConfig(
                name: topic.name,
                iconPath: topic.iconPath,
                iconSymbol: topic.iconSymbol,
                autoRunScript: topic.autoRunScript,
                silent: topic.silent,
                clickUrl: topic.clickUrl,
                actions: topic.actions,
                fetchMissed: topic.fetchMissed
            )
        }

        // If storing in Keychain, don't write token to YAML
        let yamlToken: String? = storeInKeychain ? nil : (token.isEmpty ? nil : token)

        return ServerConfig(
            url: url,
            token: yamlToken,
            topics: topicConfigs,
            allowedSchemes: allowedSchemes,
            allowedDomains: allowedDomains,
            fetchMissed: fetchMissed ? true : nil,
            enabled: enabled ? nil : false
        )
    }
}
