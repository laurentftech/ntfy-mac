// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation

/// Command-line entry: parses the arguments and runs the matching command.
/// Commands return what the process should do next instead of exiting, so they can be tested.
@MainActor
struct CLI {
    /// What the entry point does after a command ran.
    enum Outcome: Equatable {
        /// Keep the app running (service or pending notification)
        case runLoop
        /// Quit right away with this status
        case exit(Int32)
    }

    /// What the commands need from the rest of the app; tests replace these.
    struct Dependencies: @unchecked Sendable {
        var makeService: @MainActor () -> NtfyMacOS = { NtfyMacOS() }
        /// Starts the service once the run loop is running
        var scheduleStart: @MainActor (NtfyMacOS) -> Void = { service in
            Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { _ in
                service.startService()
            }
        }
        var requestPermission: @MainActor (_ completion: @escaping @Sendable (Bool) -> Void) -> Void = {
            PermissionHelper.shared.requestPermissionsWithWindow(completion: $0)
        }
        var showTestNotification: @MainActor (_ topic: String) -> Void = {
            NotificationManager.shared.showTestNotification(topic: $0)
        }
        var terminate: @MainActor () -> Void = { NSApp.terminate(nil) }
    }

    // Keep a strong reference to prevent deallocation
    static var ntfyAppInstance: NtfyMacOS?

    var dependencies = Dependencies()

    /// Runs the command in `CommandLine.arguments` with the app's real dependencies.
    static func main() -> Outcome {
        CLI().run(arguments: CommandLine.arguments)
    }

    func run(arguments: [String]) -> Outcome {
        // When launched without arguments (e.g., via double-click or `open`),
        // start serve mode directly
        guard arguments.count >= 2 else {
            print("🚀 Starting ntfy-macos service...")
            return startService(configPath: nil) ? .runLoop : .exit(1)
        }

        let command = arguments[1]

        switch command {
        case "serve":
            return startService(configPath: Self.getFlag(arguments: arguments, flag: "--config")) ? .runLoop : .exit(1)

        case "auth":
            return .exit(handleAuth(arguments: arguments))

        case "test-notify":
            return handleTestNotify(arguments: arguments)

        case "init":
            return .exit(Self.handleInit(arguments: arguments))

        case "help", "--help", "-h":
            Self.printUsage()
            return .exit(0)

        default:
            print("Unknown command: \(command)")
            Self.printUsage()
            return .exit(1)
        }
    }

    /// Loads the config and schedules the service; false (after printing why) if it can't start.
    private func startService(configPath: String?) -> Bool {
        let service = dependencies.makeService()
        do {
            try service.serve(configPath: configPath)
        } catch {
            print(error)
            return false
        }
        Self.ntfyAppInstance = service
        // Schedule the actual service start for after RunLoop begins
        dependencies.scheduleStart(service)
        return true
    }

    func handleAuth(arguments: [String]) -> Int32 {
        // Check for subcommand: add, list, remove
        guard arguments.count >= 3 else {
            Self.printAuthUsage()
            return 1
        }

        let subcommand = arguments[2]

        switch subcommand {
        case "add":
            // ntfy-macos auth add <server-url> <token>
            guard arguments.count >= 5 else {
                print("Usage: ntfy-macos auth add <server-url> <token>")
                return 1
            }
            let server = arguments[3]
            let token = arguments[4]

            do {
                try KeychainHelper.saveToken(token, forServer: server)
                print("✅ Token saved for server: \(server)")
            } catch {
                print("❌ Failed to save token: \(error)")
                return 1
            }

        case "list":
            // ntfy-macos auth list
            do {
                let servers = try KeychainHelper.listServers()
                if servers.isEmpty {
                    print("No tokens stored in Keychain.")
                } else {
                    print("Stored tokens for servers:")
                    for server in servers {
                        print("  • \(server)")
                    }
                }
            } catch {
                print("❌ Failed to list servers: \(error)")
                return 1
            }

        case "remove":
            // ntfy-macos auth remove <server-url>
            guard arguments.count >= 4 else {
                print("Usage: ntfy-macos auth remove <server-url>")
                return 1
            }
            let server = arguments[3]

            do {
                try KeychainHelper.deleteToken(forServer: server)
                print("✅ Token removed for server: \(server)")
            } catch {
                print("❌ Failed to remove token: \(error)")
                return 1
            }

        default:
            print("Unknown auth subcommand: \(subcommand)")
            Self.printAuthUsage()
            return 1
        }
        return 0
    }

    static func printAuthUsage() {
        print(
            """
            Usage: ntfy-macos auth <subcommand>

            Subcommands:
                add <server-url> <token>    Store a token in Keychain
                list                        List all servers with stored tokens
                remove <server-url>         Remove a token from Keychain

            Examples:
                ntfy-macos auth add https://ntfy.sh tk_mytoken
                ntfy-macos auth list
                ntfy-macos auth remove https://ntfy.sh
            """)
    }

    func handleTestNotify(arguments: [String]) -> Outcome {
        guard let topic = Self.getFlag(arguments: arguments, flag: "--topic") else {
            print("Usage: ntfy-macos test-notify --topic <NAME>")
            return .exit(1)
        }

        print("🚀 Requesting notification permissions with GUI window...")

        let dependencies = self.dependencies
        dependencies.requestPermission { granted in
            Task { @MainActor in
                if granted {
                    dependencies.showTestNotification(topic)
                    print("✅ Test notification sent for topic: \(topic)")
                    // Give time for notification to be delivered, then exit cleanly
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                        dependencies.terminate()
                    }
                } else {
                    print("❌ Notification permission denied")
                    print("")
                    print("💡 The app should now appear in System Settings → Notifications")
                    print("   Please enable notifications there and try again.")
                    dependencies.terminate()
                }
            }
        }

        // The entry point keeps the run loop going until the notification is sent
        return .runLoop
    }

    static func handleInit(arguments: [String]) -> Int32 {
        let configPath = getFlag(arguments: arguments, flag: "--path") ?? ConfigManager.defaultConfigPath

        do {
            try ConfigManager.createSampleConfig(at: configPath)
            print("Sample configuration created at: \(configPath)")
            print("Please edit the configuration file and run 'ntfy-macos serve' to start the service.")
            return 0
        } catch {
            print("Failed to create configuration: \(error)")
            return 1
        }
    }

    static func getFlag(arguments: [String], flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag),
            index + 1 < arguments.count
        else {
            return nil
        }
        return arguments[index + 1]
    }

    static func printUsage() {
        print(
            """
            ntfy-macos - Native macOS CLI Notifier & Automation Agent

            USAGE:
                ntfy-macos <COMMAND> [OPTIONS]

            COMMANDS:
                serve                    Start the notification service
                    --config <PATH>      Optional: Custom configuration file path

                auth <subcommand>        Manage authentication tokens in Keychain
                    add <url> <token>    Store a token for a server
                    list                 List all servers with stored tokens
                    remove <url>         Remove a token for a server

                test-notify              Send a test notification
                    --topic <NAME>       Topic name to test

                init                     Create a sample configuration file
                    --path <PATH>        Optional: Custom path for config file

                help                     Show this help message

            EXAMPLES:
                # Create configuration
                ntfy-macos init

                # Store authentication token in Keychain
                ntfy-macos auth add https://ntfy.sh tk_mytoken

                # List stored tokens
                ntfy-macos auth list

                # Remove a token
                ntfy-macos auth remove https://ntfy.sh

                # Start the service
                ntfy-macos serve

                # Test notifications
                ntfy-macos test-notify --topic alerts

            CONFIGURATION:
                Default config location: ~/.config/ntfy-macos/config.yml

                Tokens can be stored either:
                - In the config file (token: field under each server)
                - In the Keychain (using 'auth add' command) - more secure

            For more information, visit: https://github.com/laurentftech/ntfy-macos
            """)
    }
}
