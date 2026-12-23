// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit
import Foundation
import UserNotifications

/// Shows a window that walks the user through granting notification permission.
/// macOS only shows the permission dialog for an app with a visible window.
@MainActor
final class PermissionHelper: NSObject {
    static let shared = PermissionHelper()

    private(set) var window: NSWindow?
    private(set) var label: NSTextField?
    private(set) var button: NSButton?
    private var completion: ((Bool) -> Void)?

    private let makeCenter: () -> NotificationCenterClient
    private lazy var center: NotificationCenterClient = makeCenter()
    private let openURL: (URL) -> Void
    /// How long result messages stay visible before the window closes
    private let resultDelay: TimeInterval

    /// - Parameters:
    ///   - center: notification center to query; created on first use
    ///   - openURL: opens System Settings
    ///   - resultDelay: seconds the result message stays visible before the window closes
    init(
        center: @escaping () -> NotificationCenterClient = { SystemNotificationCenter() },
        openURL: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) },
        resultDelay: TimeInterval = 3
    ) {
        self.makeCenter = center
        self.openURL = openURL
        self.resultDelay = resultDelay
        super.init()
    }

    func requestPermissionsWithWindow(completion: @escaping @Sendable (Bool) -> Void) {
        // First check if already authorized - if so, skip the window entirely
        center.authorizationStatus { status in
            DispatchQueue.main.async {
                if status == .authorized {
                    completion(true)
                    return
                }
                // Not authorized yet, show the window
                self.showPermissionWindow(completion: completion)
            }
        }
    }

    private func showPermissionWindow(completion: @escaping @Sendable (Bool) -> Void) {
        self.completion = completion

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 250),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        self.window = window

        window.title = "ntfy-macos - Notification Setup"
        window.center()

        let contentView = NSView(frame: window.contentView!.bounds)
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor

        let label = NSTextField(wrappingLabelWithString: "Checking notification permissions...")
        label.frame = NSRect(x: 30, y: 120, width: 440, height: 80)
        label.alignment = .center
        label.font = NSFont.systemFont(ofSize: 14)
        self.label = label
        contentView.addSubview(label)

        let button = NSButton(frame: NSRect(x: 175, y: 40, width: 150, height: 40))
        button.title = "Request Permission"
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(requestPermissionClicked)
        button.isEnabled = false
        self.button = button
        contentView.addSubview(button)

        window.contentView = contentView
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Check current status after a brief delay to let the window appear
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            self.checkAndUpdateUI(button: button)
        }
    }

    private func checkAndUpdateUI(button: NSButton) {
        center.authorizationStatus { status in
            DispatchQueue.main.async {
                switch status {
                case .notDetermined:
                    self.label?.stringValue =
                        "ntfy-macos needs permission to send notifications.\n\nClick the button below to request permission."
                    button.isEnabled = true

                case .authorized:
                    // This shouldn't happen since we check before showing the window
                    self.finish(granted: true)

                case .denied:
                    self.label?.stringValue = "⚠️ Notifications are denied.\n\nPlease enable in System Settings → Notifications → ntfy-macos"
                    button.title = "Open System Settings"
                    button.isEnabled = true
                    button.action = #selector(self.openSettingsClicked)

                default:
                    self.label?.stringValue = "⚠️ Notification status: \(status.rawValue)"
                    button.isHidden = true
                    self.finish(granted: false, after: self.resultDelay)
                }
            }
        }
    }

    @objc func requestPermissionClicked() {
        requestPermission()
    }

    @objc func openSettingsClicked() {
        openSystemSettings()
    }

    func requestPermission() {
        label?.stringValue = "Requesting permission..."

        center.requestAuthorization { granted, error in
            DispatchQueue.main.async {
                if let error = error {
                    print("Permission error: \(error)")
                    self.label?.stringValue = "Error: \(error.localizedDescription)"
                    self.finish(granted: false, after: self.resultDelay)
                } else if granted {
                    print("✅ Permission granted!")
                    self.label?.stringValue = "✅ Permission granted!\n\nNotifications are now enabled."
                    self.finish(granted: true, after: self.resultDelay * 2 / 3)
                } else {
                    print("❌ Permission denied")
                    self.label?.stringValue = "❌ Permission denied.\n\nYou can enable notifications in System Settings."
                    self.finish(granted: false, after: self.resultDelay)
                }
            }
        }
    }

    func openSystemSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.notifications") {
            openURL(url)
        }
        finish(granted: false, after: resultDelay / 3)
    }

    private func finish(granted: Bool, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            self.finish(granted: granted)
        }
    }

    func finish(granted: Bool) {
        let callback = completion
        completion = nil
        window?.close()
        window = nil
        label = nil
        button = nil
        // Re-apply accessory policy to prevent Dock icon from lingering
        NSApp.setActivationPolicy(.accessory)
        callback?(granted)
    }
}
