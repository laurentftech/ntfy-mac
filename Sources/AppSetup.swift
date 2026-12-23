// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit

/// Turns the process into a menu bar app once a long-running command has started.
@MainActor
enum AppSetup {
    static func startMenuBarApp(statusBar: StatusBarController = .shared, app: NSApplication = .shared) {
        // Accessory mode: menu bar only, no Dock icon
        app.setActivationPolicy(.accessory)
        statusBar.setup()
        statusBar.onReloadConfig = {
            CLI.ntfyAppInstance?.reloadConfig()
        }

        // Show any initial config warnings
        if let warning = ConfigManager.shared.configWarning {
            Log.info("Configuration warning: \(warning)")
            statusBar.showConfigWarning(warning)
        }
    }
}
