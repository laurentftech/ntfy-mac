// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit

// Entry point - Initialize NSApplication for proper macOS app behavior.
// Kept to the bare minimum: everything it calls lives in other files and is tested there.
let app = NSApplication.shared
let appDelegate = AppDelegate()
app.delegate = appDelegate

// Schedule CLI execution after the run loop starts to ensure AppKit is fully initialized
// This fixes the frozen window issue where events weren't being processed
DispatchQueue.main.async {
    switch CLI.main() {
    case .exit(let status):
        // One-shot commands quit right away. exit() rather than NSApp.terminate: terminating
        // runs AppDelegate's launchctl bootout, which would stop a running Homebrew service.
        exit(status)
    case .runLoop:
        AppSetup.startMenuBarApp()
    }
}

// Start the run loop - this properly initializes AppKit and processes events
app.run()
