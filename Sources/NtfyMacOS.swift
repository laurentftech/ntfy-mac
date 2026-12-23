// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import UserNotifications

/// The notification service: loads the config, connects one ntfy client per server and
/// fetch_missed group, and turns incoming messages into notifications and scripts.
final class NtfyMacOS: NtfyClientDelegate, @unchecked Sendable {
    /// What the service needs from the rest of the app; tests replace these.
    struct Dependencies: @unchecked Sendable {
        var notificationManager: () -> NotificationManager = { NotificationManager.shared }
        var scriptRunner: any ScriptRunnerProtocol = ScriptRunner()
        var makeClient: (_ serverURL: String, _ topics: [String], _ authToken: String?, _ fetchMissed: Bool) -> NtfyClient = {
            NtfyClient(serverURL: $0, topics: $1, authToken: $2, fetchMissed: $3)
        }
        var requestPermission: @MainActor (_ completion: @escaping @Sendable (Bool) -> Void) -> Void = {
            PermissionHelper.shared.requestPermissionsWithWindow(completion: $0)
        }
        var startUpdateChecks: @MainActor () -> Void = { UpdateChecker.shared.start() }
        var watchConfig: Bool = true
        /// Called when the service can't go on (notification permission refused)
        var terminate: (Int32) -> Void = { exit($0) }
    }

    /// Why `serve` couldn't start. The CLI prints the description and exits with status 1.
    enum ServeError: Error, Equatable, CustomStringConvertible {
        case sampleConfigCreated(path: String)
        case sampleConfigFailed(String)
        case loadFailed(String)
        case noTopics

        var description: String {
            switch self {
            case .sampleConfigCreated(let path):
                return """
                    Configuration file not found.
                    Creating sample configuration at \(path)
                    Sample configuration created. Please edit it and restart the service.
                    """
            case .sampleConfigFailed(let error):
                return "Configuration file not found.\nFailed to create sample configuration: \(error)"
            case .loadFailed(let error):
                return "Failed to load configuration: \(error)"
            case .noTopics:
                return "No topics configured"
            }
        }
    }

    /// One ntfy connection to open: a server and the topics sharing a fetch_missed setting.
    struct ClientPlan: Equatable {
        let serverURL: String
        let topics: [String]
        let fetchMissed: Bool
    }

    private(set) var clients: [NtfyClient] = []
    private var clientToServer: [ObjectIdentifier: String] = [:]  // Maps client to server URL
    private var notificationManager: NotificationManager?
    private let dependencies: Dependencies
    private var configWatcher: ConfigWatcher?
    private(set) var localServer: LocalNotificationServer?
    /// Config file given to `serve`; reloads read the same file
    private(set) var configPath: String?

    init(dependencies: Dependencies = Dependencies()) {
        // Don't initialize notificationManager here - wait until it's needed
        self.dependencies = dependencies
    }

    private var scriptRunner: any ScriptRunnerProtocol { dependencies.scriptRunner }

    private func ensureNotificationManager() -> NotificationManager {
        if notificationManager == nil {
            notificationManager = dependencies.notificationManager()
            notificationManager?.setScriptRunner(scriptRunner)
        }
        return notificationManager!
    }

    func serve(configPath: String? = nil) throws {
        Log.info("Starting ntfy-macos service...")
        self.configPath = configPath

        do {
            try ConfigManager.shared.loadConfig(from: configPath)
        } catch ConfigError.fileNotFound {
            let samplePath = configPath ?? ConfigManager.defaultConfigPath
            do {
                try ConfigManager.createSampleConfig(at: samplePath)
                throw ServeError.sampleConfigCreated(path: samplePath)
            } catch let error as ServeError {
                throw error
            } catch {
                throw ServeError.sampleConfigFailed("\(error)")
            }
        } catch {
            throw ServeError.loadFailed("\(error)")
        }

        guard let config = ConfigManager.shared.config, !config.allTopics.isEmpty else {
            throw ServeError.noTopics
        }

        Log.info("ntfy-macos v\(AppConstants.effectiveVersion) starting...")
        logServers(config)

        // Start watching config file for changes
        if dependencies.watchConfig {
            configWatcher = ConfigWatcher(configPath: configPath)
            configWatcher?.startWatching { [weak self] in
                self?.reloadConfig()
            }
        }
    }

    private func logServers(_ config: AppConfig) {
        Log.info("Configured servers: \(config.servers.count)")
        for server in config.servers {
            let topics = server.topics.map { $0.name }.joined(separator: ", ")
            Log.info("  - \(server.url): \(topics)")
        }
    }

    func startService() {
        guard ConfigManager.shared.config != nil else {
            print("Configuration is invalid")
            fflush(stdout)
            return
        }

        let notificationManager = ensureNotificationManager()

        // Check authorization status before starting the service
        notificationManager.getAuthorizationStatus { [weak self] status in
            guard let self = self else { return }

            Log.info("Authorization status: \(Self.describe(status))")

            if status == .authorized {
                self.connectClients()
            } else {
                // Request permission automatically on first launch
                Log.info("Requesting notification permission...")
                let dependencies = self.dependencies
                Task { @MainActor in
                    dependencies.requestPermission { granted in
                        if granted {
                            Log.success("Permission granted!")
                            self.connectClients()
                        } else {
                            Log.error("Notification permission not granted")
                            Log.info("   Please enable notifications in System Settings → Notifications → ntfy-macos")
                            dependencies.terminate(1)
                        }
                    }
                }
            }
        }
    }

    static func describe(_ status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "not determined"
        case .denied: return "denied"
        case .authorized: return "authorized"
        case .provisional: return "provisional"
        case .ephemeral: return "ephemeral"
        @unknown default: return "unknown"
        }
    }

    /// The ntfy connections to open: one per enabled server and fetch_missed setting
    /// (a topic's own setting overrides its server's).
    static func clientPlans(for config: AppConfig) -> [ClientPlan] {
        config.servers.filter { $0.isEnabled }.flatMap { server -> [ClientPlan] in
            let fetching = server.topics.filter { $0.fetchMissed ?? server.shouldFetchMissed }.map(\.name)
            let others = server.topics.filter { !($0.fetchMissed ?? server.shouldFetchMissed) }.map(\.name)
            return [
                ClientPlan(serverURL: server.url, topics: fetching, fetchMissed: true),
                ClientPlan(serverURL: server.url, topics: others, fetchMissed: false),
            ].filter { !$0.topics.isEmpty }
        }
    }

    private func connectClients() {
        guard let config = ConfigManager.shared.config else { return }

        // Start local notification server if configured
        if let port = config.localServerPort {
            localServer?.stop()
            localServer = LocalNotificationServer(port: port)
            do {
                try localServer?.start()
            } catch {
                Log.error("Failed to start local notification server on port \(port): \(error)")
            }
        } else {
            localServer?.stop()
            localServer = nil
        }

        // Initialize status bar with server info
        let serverInfos = config.servers.map { server in
            (url: server.url, topics: server.topics.map { $0.name }, enabled: server.isEnabled)
        }
        let startUpdateChecks = dependencies.startUpdateChecks
        Task { @MainActor in
            StatusBarController.shared.initializeServers(servers: serverInfos)
            // Started here so the update notification can only fire once permission is granted
            startUpdateChecks()
        }

        for plan in Self.clientPlans(for: config) {
            let authToken = ConfigManager.shared.getAuthToken(forServer: plan.serverURL)
            Log.info(
                "Creating client for \(plan.serverURL) (fetch_missed: \(plan.fetchMissed), topics: \(plan.topics.joined(separator: ", ")))..."
            )
            let client = dependencies.makeClient(plan.serverURL, plan.topics, authToken, plan.fetchMissed)
            client.delegate = self
            clients.append(client)
            clientToServer[ObjectIdentifier(client)] = plan.serverURL
            client.connect()
        }
    }

    /// Disconnects every client and stops the local server.
    func stop() {
        localServer?.stop()
        localServer = nil
        for client in clients {
            client.disconnect()
        }
        clients.removeAll()
        clientToServer.removeAll()
        configWatcher?.stopWatching()
        configWatcher = nil
    }

    func reloadConfig() {
        Log.info("Reloading configuration...")

        // Stop local server and disconnect all clients
        localServer?.stop()
        localServer = nil
        for client in clients {
            client.disconnect()
        }
        clients.removeAll()
        clientToServer.removeAll()

        // Reload the same config file the service was started with
        do {
            try ConfigManager.shared.loadConfig(from: configPath)
            DispatchQueue.main.async {
                // Check for config warnings (unknown keys, etc.)
                if let warning = ConfigManager.shared.configWarning {
                    Log.info("Configuration warning: \(warning)")
                    StatusBarController.shared.showConfigWarning(warning)
                } else {
                    StatusBarController.shared.clearConfigError()
                }
            }
        } catch {
            Log.error("Failed to reload configuration: \(error)")
            let errorMessage = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            DispatchQueue.main.async {
                StatusBarController.shared.showConfigError(errorMessage)
            }
            return
        }

        guard let config = ConfigManager.shared.config else {
            Log.error("Configuration is invalid")
            return
        }

        Log.info("Reloaded servers: \(config.servers.count)")
        for server in config.servers {
            let topics = server.topics.map { $0.name }.joined(separator: ", ")
            Log.info("  - \(server.url): \(topics)")
        }

        // Reconnect with new config
        startService()
    }

    /// Environment passed to auto-run scripts, describing the message.
    static func scriptEnvironment(for message: NtfyMessage) -> [String: String] {
        var env: [String: String] = [
            "NTFY_ID": message.id,
            "NTFY_TOPIC": message.topic,
            "NTFY_TIME": String(message.time),
            "NTFY_EVENT": message.event,
        ]
        if let title = message.title { env["NTFY_TITLE"] = title }
        if let msg = message.message { env["NTFY_MESSAGE"] = msg }
        if let priority = message.priority { env["NTFY_PRIORITY"] = String(priority) }
        if let tags = message.tags { env["NTFY_TAGS"] = tags.joined(separator: ",") }
        if let click = message.click { env["NTFY_CLICK"] = click }
        return env
    }

    func ntfyClient(_ client: NtfyClient, didReceiveMessage message: NtfyMessage) {
        Log.info("📩 Received message on topic '\(message.topic)': \(message.message ?? "")")

        let topicConfig = ConfigManager.shared.topicConfig(for: message.topic)

        // Handle auto-run scripts
        if let autoRunScript = topicConfig?.autoRunScript, scriptRunner.validateScript(at: autoRunScript) {
            Log.info("Auto-running script: \(autoRunScript)")
            // Pass message context as environment variables
            scriptRunner.runScript(at: autoRunScript, withArgument: message.message, extraEnv: Self.scriptEnvironment(for: message))
        }

        // Show notification (respects silent flag)
        ensureNotificationManager().showNotification(for: message, topicConfig: topicConfig)
    }

    func ntfyClient(_ client: NtfyClient, didEncounterError error: Error) {
        Log.error("Error: \(error.localizedDescription)")
    }

    func ntfyClientDidConnect(_ client: NtfyClient) {
        if let serverUrl = clientToServer[ObjectIdentifier(client)] {
            Log.success("Connected to \(serverUrl)")
            Task { @MainActor in
                StatusBarController.shared.setServerConnected(serverUrl, connected: true)
            }
        } else {
            Log.success("Connected to ntfy server")
        }
    }

    func ntfyClientDidDisconnect(_ client: NtfyClient) {
        if let serverUrl = clientToServer[ObjectIdentifier(client)] {
            Log.info("Disconnected from \(serverUrl)")
            Task { @MainActor in
                StatusBarController.shared.setServerConnected(serverUrl, connected: false)
            }
        } else {
            Log.info("Disconnected from ntfy server")
        }
    }
}
