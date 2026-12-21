import AppKit

@MainActor
class StatusBarController: NSObject {
    private var statusItem: NSStatusItem?
    private var menu: NSMenu?
    private var statusMenuItem: NSMenuItem?
    private var serversSubmenu: NSMenu?
    private var errorMenuItem: NSMenuItem?
    private var updateMenuItem: NSMenuItem?
    private var availableUpdate: (version: String, releaseURL: String)?
    private var aboutWindow: NSWindow?
    var onReloadConfig: (() -> Void)?

    // Connection tracking
    private var serverStatuses: [String: ServerConnectionStatus] = [:]
    private var connectingAnimationTimer: Timer?
    private var connectingAnimationVisible: Bool = true
    private var currentMenuBarSymbol: String?
    private var currentConfigError: String?

    enum ConnectionState {
        case connecting    // Never connected yet (orange, flashing)
        case connected     // Currently connected (green)
        case disconnected  // Was connected, now lost (red)
        case disabled      // Turned off in config (gray, never connects)
    }

    struct ServerConnectionStatus {
        let url: String
        let topics: [String]
        var isConnected: Bool
        var hasEverConnected: Bool  // Track if we've ever successfully connected
        var hasFailedAttempt: Bool = false  // Track if at least one attempt ended in failure
        var isEnabled: Bool = true

        var state: ConnectionState {
            if !isEnabled {
                return .disabled
            } else if isConnected {
                return .connected
            } else if hasEverConnected || hasFailedAttempt {
                return .disconnected
            } else {
                return .connecting
            }
        }
    }

    static let shared = StatusBarController()

    private override init() {
        super.init()
    }

    func setup() {
        let mainMenu = NSApp.mainMenu ?? NSMenu()
        Self.installStandardMenus(in: mainMenu)
        NSApp.mainMenu = mainMenu
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)

        if let button = statusItem?.button {
            // Use SF Symbol for menu bar icon
            if let image = NSImage(systemSymbolName: "bell.fill", accessibilityDescription: "ntfy") {
                image.isTemplate = true // Makes it adapt to light/dark mode
                button.image = image
                currentMenuBarSymbol = "bell.fill"
            }
            // No toolTip on the status button: AppKit can orphan the tooltip window
            // mid-screen (issue #13). Expose the name to VoiceOver instead.
            button.setAccessibilityTitle("ntfy-macos")
        }

        setupMenu()
    }

    /// Accessory apps never show a menu bar, but AppKit still routes key equivalents
    /// through `NSApp.mainMenu`. Installing the standard menus here gives every window
    /// (Settings, About) the usual editing and window shortcuts.
    static func installStandardMenus(in mainMenu: NSMenu) {
        installEditMenu(in: mainMenu)
        installWindowMenu(in: mainMenu)
    }

    /// Command-W closes the key window (Settings, About) while the menu-bar app keeps running.
    static func installWindowMenu(in mainMenu: NSMenu) {
        let identifier = NSUserInterfaceItemIdentifier("ntfy.windowMenu")
        guard !mainMenu.items.contains(where: { $0.identifier == identifier }) else { return }

        let windowItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        windowItem.identifier = identifier
        let windowMenu = NSMenu(title: "Window")
        let closeItem = NSMenuItem(
            title: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        closeItem.keyEquivalentModifierMask = .command
        windowMenu.addItem(closeItem)
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)
    }

    /// Accessory apps need an Edit menu for AppKit text controls to receive the standard
    /// Command-Z/X/C/V/A actions through the responder chain.
    static func installEditMenu(in mainMenu: NSMenu) {
        let identifier = NSUserInterfaceItemIdentifier("ntfy.editMenu")
        guard !mainMenu.items.contains(where: { $0.identifier == identifier }) else { return }
        let editMenuItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editMenuItem.identifier = identifier
        let editMenu = NSMenu(title: "Edit")

        // Undo/redo are dispatched to the first responder, which forwards them to its UndoManager.
        let undoItem = NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        undoItem.keyEquivalentModifierMask = .command
        editMenu.addItem(undoItem)
        let redoItem = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(.separator())

        for (title, action, key) in [
            ("Cut", #selector(NSText.cut(_:)), "x"),
            ("Copy", #selector(NSText.copy(_:)), "c"),
            ("Paste", #selector(NSText.paste(_:)), "v")
        ] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = .command
            editMenu.addItem(item)
        }

        editMenu.addItem(.separator())
        let selectAllItem = NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        selectAllItem.keyEquivalentModifierMask = .command
        editMenu.addItem(selectAllItem)

        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)
    }

    private func setupMenu() {
        menu = NSMenu()
        menu?.autoenablesItems = false

        statusMenuItem = NSMenuItem(title: "Connecting...", action: nil, keyEquivalent: "")
        statusMenuItem?.isEnabled = false
        menu?.addItem(statusMenuItem!)

        // Error menu item (hidden by default)
        errorMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        errorMenuItem?.isEnabled = false
        errorMenuItem?.isHidden = true
        menu?.addItem(errorMenuItem!)

        // Update available menu item (hidden until UpdateChecker finds a newer release)
        updateMenuItem = NSMenuItem(title: "", action: #selector(showUpdateInstructions), keyEquivalent: "")
        updateMenuItem?.target = self
        updateMenuItem?.isEnabled = true
        updateMenuItem?.isHidden = true
        menu?.addItem(updateMenuItem!)

        // Servers submenu showing individual server statuses
        let serversItem = NSMenuItem(title: "Servers", action: nil, keyEquivalent: "")
        serversSubmenu = NSMenu()
        serversItem.submenu = serversSubmenu
        menu?.addItem(serversItem)

        menu?.addItem(NSMenuItem.separator())

        let settingsItem = NSMenuItem(title: "Settings...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.isEnabled = true
        menu?.addItem(settingsItem)

        let showConfigItem = NSMenuItem(title: "Show Config in Finder", action: #selector(showConfigInFinder), keyEquivalent: "")
        showConfigItem.target = self
        showConfigItem.isEnabled = true
        menu?.addItem(showConfigItem)

        let reloadConfigItem = NSMenuItem(title: "Reload Config", action: #selector(reloadConfig), keyEquivalent: "r")
        reloadConfigItem.target = self
        reloadConfigItem.isEnabled = true
        menu?.addItem(reloadConfigItem)

        menu?.addItem(NSMenuItem.separator())

        let viewLogsItem = NSMenuItem(title: "View Logs...", action: #selector(viewLogs), keyEquivalent: "l")
        viewLogsItem.target = self
        viewLogsItem.isEnabled = true
        menu?.addItem(viewLogsItem)

        menu?.addItem(NSMenuItem.separator())

        let aboutItem = NSMenuItem(title: "About ntfy-macos", action: #selector(showAbout), keyEquivalent: "")
        aboutItem.target = self
        aboutItem.isEnabled = true
        menu?.addItem(aboutItem)

        let quitItem = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quitItem.isEnabled = true
        menu?.addItem(quitItem)

        statusItem?.menu = menu
    }

    @objc func openSettings() {
        SettingsWindowController.shared.showSettings()
    }

    @objc func showConfigInFinder() {
        let configPath = NSString(string: "~/.config/ntfy-macos").expandingTildeInPath
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: configPath)
    }

    @objc func reloadConfig() {
        onReloadConfig?()
    }

    @objc func viewLogs() {
        // All logs now go to the same location with rotation
        if FileManager.default.fileExists(atPath: Log.logFilePath) {
            NSWorkspace.shared.selectFile(Log.logFilePath, inFileViewerRootedAtPath: Log.logDirectory)
            return
        }

        // No logs found
        let alert = NSAlert()
        alert.messageText = "Logs Not Found"
        alert.informativeText = "No log files found yet. Logs will be created in \(Log.logDirectory)"
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        alert.runModal()
        // Re-apply accessory policy to prevent Dock icon from lingering
        NSApp.setActivationPolicy(.accessory)
    }

    @objc func openServerURL(_ sender: NSMenuItem) {
        guard let urlString = sender.representedObject as? String,
              let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc func showAbout() {
        // Reuse existing window if already open
        if let existingWindow = aboutWindow, existingWindow.isVisible {
            existingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "About ntfy-macos"
        window.center()
        window.isReleasedWhenClosed = false  // Keep window object alive after closing

        let contentView = NSView(frame: window.contentView!.bounds)

        // Title
        let titleLabel = NSTextField(labelWithString: "ntfy-macos")
        titleLabel.font = NSFont.boldSystemFont(ofSize: 18)
        titleLabel.frame = NSRect(x: 20, y: 155, width: 300, height: 25)
        contentView.addSubview(titleLabel)

        // Version
        let versionLabel = NSTextField(labelWithString: "Version \(AppConstants.effectiveVersion)")
        versionLabel.font = NSFont.systemFont(ofSize: 12)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.frame = NSRect(x: 20, y: 135, width: 300, height: 18)
        contentView.addSubview(versionLabel)

        // Description with clickable links
        let textView = NSTextView(frame: NSRect(x: 17, y: 45, width: 306, height: 85))
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false

        let attributedString = NSMutableAttributedString()
        let normalAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.labelColor
        ]
        let linkAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]

        attributedString.append(NSAttributedString(string: "Native macOS client for ntfy.sh\n\n", attributes: normalAttrs))
        attributedString.append(NSAttributedString(string: "Created by ", attributes: normalAttrs))

        let authorLink = NSMutableAttributedString(string: "Laurent FRANCOISE", attributes: linkAttrs)
        authorLink.addAttribute(.link, value: "https://laurentftech.github.io", range: NSRange(location: 0, length: authorLink.length))
        attributedString.append(authorLink)

        attributedString.append(NSAttributedString(string: "\n", attributes: normalAttrs))

        let githubLink = NSMutableAttributedString(string: "ntfy-macos on GitHub", attributes: linkAttrs)
        githubLink.addAttribute(.link, value: "https://github.com/laurentftech/ntfy-macos", range: NSRange(location: 0, length: githubLink.length))
        attributedString.append(githubLink)

        attributedString.append(NSAttributedString(string: "\n\nPowered by ", attributes: normalAttrs))

        let ntfyLink = NSMutableAttributedString(string: "ntfy", attributes: linkAttrs)
        ntfyLink.addAttribute(.link, value: "https://ntfy.sh", range: NSRange(location: 0, length: ntfyLink.length))
        attributedString.append(ntfyLink)

        attributedString.append(NSAttributedString(string: " by Philipp C. Heckel", attributes: normalAttrs))

        textView.textStorage?.setAttributedString(attributedString)
        contentView.addSubview(textView)

        // License
        let licenseLabel = NSTextField(labelWithString: "Licensed under MIT")
        licenseLabel.font = NSFont.systemFont(ofSize: 11)
        licenseLabel.textColor = .tertiaryLabelColor
        licenseLabel.frame = NSRect(x: 20, y: 15, width: 300, height: 16)
        contentView.addSubview(licenseLabel)

        window.contentView = contentView
        aboutWindow = window  // Store reference to prevent deallocation
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Ensure we revert to accessory mode when the About window is closed
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                _ = NSApp.setActivationPolicy(.accessory)
            }
        }
    }

    func updateStatus(_ status: String) {
        statusMenuItem?.title = status
    }

    /// Shows a configuration error in the menu (in red)
    func showConfigError(_ error: String) {
        currentConfigError = error
        errorMenuItem?.isHidden = false

        // Create attributed string with red color
        let attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.systemRed,
            .font: NSFont.systemFont(ofSize: 13)
        ]
        let attributedTitle = NSAttributedString(string: "⚠️ Config Error", attributes: attributes)
        errorMenuItem?.attributedTitle = attributedTitle
        errorMenuItem?.toolTip = error
    }

    /// Shows a configuration warning in the menu (in orange)
    func showConfigWarning(_ warning: String) {
        currentConfigError = warning
        errorMenuItem?.isHidden = false

        // Create attributed string with orange color
        let attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.systemOrange,
            .font: NSFont.systemFont(ofSize: 13)
        ]
        let attributedTitle = NSAttributedString(string: "⚠️ Config Warning", attributes: attributes)
        errorMenuItem?.attributedTitle = attributedTitle
        errorMenuItem?.toolTip = warning
    }

    /// Clears any config error/warning from the menu
    func clearConfigError() {
        currentConfigError = nil
        errorMenuItem?.isHidden = true
        errorMenuItem?.attributedTitle = nil
        errorMenuItem?.toolTip = nil
    }

    // MARK: - Updates

    /// Shows an "Update Available" item in the menu (in blue)
    func showUpdateAvailable(version: String, releaseURL: String) {
        availableUpdate = (version, releaseURL)
        updateMenuItem?.isHidden = false

        let attributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: NSColor.systemBlue,
            .font: NSFont.systemFont(ofSize: 13)
        ]
        updateMenuItem?.attributedTitle = NSAttributedString(string: "⬆️ Update Available: \(version)", attributes: attributes)
        updateMenuItem?.toolTip = "You have \(AppConstants.effectiveVersion)"
    }

    @objc func showUpdateInstructions() {
        guard let update = availableUpdate else { return }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "ntfy-macos \(update.version) is available"
        alert.informativeText = "You have \(AppConstants.effectiveVersion). To update with Homebrew, run:"
        alert.alertStyle = .informational
        alert.accessoryView = makeUpgradeCommandView()
        alert.addButton(withTitle: "Close")
        alert.runModal()
        // Re-apply accessory policy to prevent Dock icon from lingering
        NSApp.setActivationPolicy(.accessory)
    }

    /// Selectable command plus Copy / Release Notes buttons that keep the alert open
    private func makeUpgradeCommandView() -> NSView {
        let width: CGFloat = 260

        // One command per line for readability; Copy still puts the single-line form on the pasteboard
        let displayedCommand = UpdateChecker.upgradeCommand.replacingOccurrences(of: " && ", with: " &&\n")
        let commandField = NSTextField(wrappingLabelWithString: displayedCommand)
        commandField.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        commandField.alignment = .center
        commandField.isSelectable = true
        commandField.preferredMaxLayoutWidth = width

        let copyButton = NSButton(title: "Copy", target: self, action: #selector(copyUpgradeCommand(_:)))
        copyButton.bezelStyle = .rounded

        let releaseNotesButton = NSButton(title: "Release Notes", target: self, action: #selector(openReleaseNotes))
        releaseNotesButton.bezelStyle = .rounded

        let buttons = NSStackView(views: [copyButton, releaseNotesButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        let stack = NSStackView(views: [commandField, buttons])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10

        // NSAlert shrinks a bare stack view to its fitting width and pins it left;
        // a fixed-width container keeps it centered under the alert text
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: stack.fittingSize.height))
        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }

    @objc private func openReleaseNotes() {
        guard let urlString = availableUpdate?.releaseURL, let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func copyUpgradeCommand(_ sender: NSButton) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(UpdateChecker.upgradeCommand, forType: .string)

        sender.title = "Copied ✓"
        // Main queue still drains while the alert's modal loop runs
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            sender.title = "Copy"
        }
    }

    /// Initialize server tracking from config
    func initializeServers(servers: [(url: String, topics: [String], enabled: Bool)]) {
        stopConnectingAnimation()
        serverStatuses.removeAll()
        for server in servers {
            serverStatuses[server.url] = ServerConnectionStatus(
                url: server.url,
                topics: server.topics,
                isConnected: false,
                hasEverConnected: false,
                isEnabled: server.enabled
            )
        }
        refreshServersSubmenu()
        refreshMainStatus()
        startConnectingAnimationIfNeeded()
    }

    /// Update connection status for a specific server
    func setServerConnected(_ serverUrl: String, connected: Bool) {
        if var status = serverStatuses[serverUrl] {
            status.isConnected = connected
            if connected {
                status.hasEverConnected = true
            } else {
                status.hasFailedAttempt = true
            }
            serverStatuses[serverUrl] = status
            refreshServersSubmenu()
            refreshMainStatus()
            updateConnectingAnimation()
        }
    }

    /// Get all server connection statuses (for Settings view)
    func getServerStatuses() -> [String: ServerConnectionStatus] {
        return serverStatuses
    }

    // MARK: - Connecting Animation

    private func startConnectingAnimationIfNeeded() {
        let hasConnectingServers = serverStatuses.values.contains { $0.state == .connecting }
        if hasConnectingServers && connectingAnimationTimer == nil {
            connectingAnimationVisible = true
            connectingAnimationTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.toggleConnectingAnimation()
                }
            }
        }
    }

    private func stopConnectingAnimation() {
        connectingAnimationTimer?.invalidate()
        connectingAnimationTimer = nil
        connectingAnimationVisible = true
    }

    private func updateConnectingAnimation() {
        let hasConnectingServers = serverStatuses.values.contains { $0.state == .connecting }
        if hasConnectingServers {
            startConnectingAnimationIfNeeded()
        } else {
            stopConnectingAnimation()
        }
    }

    private func toggleConnectingAnimation() {
        connectingAnimationVisible.toggle()
        refreshMainStatus()
        refreshServersSubmenu()
    }

    private func updateMenuBarIcon(hasDisconnected: Bool) {
        let symbolName = hasDisconnected ? "bell" : "bell.fill"
        // Avoid reassigning the image on every animation tick (every 0.6s while connecting).
        guard symbolName != currentMenuBarSymbol else { return }
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "ntfy") {
            image.isTemplate = true
            statusItem?.button?.image = image
            currentMenuBarSymbol = symbolName
        }
    }

    private func refreshMainStatus() {
        // Disabled servers are listed in the submenu but don't count toward the overall status
        let activeStatuses = serverStatuses.values.filter { $0.isEnabled }
        let totalServers = activeStatuses.count
        let connectedServers = activeStatuses.filter { $0.state == .connected }.count
        let connectingServers = activeStatuses.filter { $0.state == .connecting }.count
        let disconnectedServers = activeStatuses.filter { $0.state == .disconnected }.count
        let totalTopics = activeStatuses.flatMap { $0.topics }.count

        updateMenuBarIcon(hasDisconnected: disconnectedServers > 0)

        let attributedTitle = NSMutableAttributedString()
        let textAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13)
        ]

        if totalServers == 0 {
            statusMenuItem?.attributedTitle = NSAttributedString(
                string: serverStatuses.isEmpty ? "No servers configured" : "All servers disabled",
                attributes: textAttrs
            )
        } else if connectedServers == totalServers {
            // Green indicator for all connected
            let statusAttrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: NSColor.systemGreen,
                .font: NSFont.systemFont(ofSize: 13)
            ]
            attributedTitle.append(NSAttributedString(string: "● ", attributes: statusAttrs))

            let topicText = totalTopics == 1 ? "topic" : "topics"
            let serverText = totalServers == 1 ? "server" : "servers"
            attributedTitle.append(NSAttributedString(
                string: "\(totalTopics) \(topicText) on \(totalServers) \(serverText)",
                attributes: textAttrs
            ))
            statusMenuItem?.attributedTitle = attributedTitle
        } else if connectingServers > 0 && disconnectedServers == 0 && connectedServers == 0 {
            // All servers are still connecting (flashing orange)
            let statusAttrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: connectingAnimationVisible ? NSColor.systemOrange : NSColor.clear,
                .font: NSFont.systemFont(ofSize: 13)
            ]
            attributedTitle.append(NSAttributedString(string: "● ", attributes: statusAttrs))
            attributedTitle.append(NSAttributedString(string: "Connecting...", attributes: textAttrs))
            statusMenuItem?.attributedTitle = attributedTitle
        } else if disconnectedServers > 0 {
            // Some servers disconnected (red indicator)
            let statusAttrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: NSColor.systemRed,
                .font: NSFont.systemFont(ofSize: 13)
            ]
            attributedTitle.append(NSAttributedString(string: "● ", attributes: statusAttrs))
            attributedTitle.append(NSAttributedString(
                string: "\(connectedServers)/\(totalServers) servers connected",
                attributes: textAttrs
            ))
            statusMenuItem?.attributedTitle = attributedTitle
        } else {
            // Mixed state: some connected, some connecting (orange)
            let statusAttrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: connectingAnimationVisible ? NSColor.systemOrange : NSColor.clear,
                .font: NSFont.systemFont(ofSize: 13)
            ]
            attributedTitle.append(NSAttributedString(string: "● ", attributes: statusAttrs))
            attributedTitle.append(NSAttributedString(
                string: "\(connectedServers)/\(totalServers) servers connected",
                attributes: textAttrs
            ))
            statusMenuItem?.attributedTitle = attributedTitle
        }
    }

    private func refreshServersSubmenu() {
        serversSubmenu?.removeAllItems()

        if serverStatuses.isEmpty {
            let noServersItem = NSMenuItem(title: "No servers configured", action: nil, keyEquivalent: "")
            noServersItem.isEnabled = false
            serversSubmenu?.addItem(noServersItem)
            return
        }

        for (_, status) in serverStatuses.sorted(by: { $0.key < $1.key }) {
            let topicsText = status.topics.joined(separator: ", ")

            // Create attributed string with colored status indicator
            let serverItem = NSMenuItem(title: "", action: #selector(openServerURL(_:)), keyEquivalent: "")
            serverItem.target = self
            serverItem.representedObject = status.url

            let attributedTitle = NSMutableAttributedString()

            // Status indicator with color based on connection state
            let statusIcon: String
            let statusColor: NSColor

            switch status.state {
            case .connected:
                statusIcon = "●"
                statusColor = NSColor.systemGreen
            case .disconnected:
                statusIcon = "●"
                statusColor = NSColor.systemRed
            case .connecting:
                statusIcon = "●"
                // Flashing effect for connecting
                statusColor = connectingAnimationVisible ? NSColor.systemOrange : NSColor.clear
            case .disabled:
                statusIcon = "○"
                statusColor = NSColor.secondaryLabelColor
            }

            let statusAttrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: statusColor,
                .font: NSFont.systemFont(ofSize: 13)
            ]
            attributedTitle.append(NSAttributedString(string: "\(statusIcon) ", attributes: statusAttrs))

            // Server URL in normal color
            let urlAttrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: status.isEnabled ? NSColor.labelColor : NSColor.secondaryLabelColor,
                .font: NSFont.systemFont(ofSize: 13)
            ]
            attributedTitle.append(NSAttributedString(string: status.url, attributes: urlAttrs))
            if !status.isEnabled {
                attributedTitle.append(NSAttributedString(string: " (disabled)", attributes: urlAttrs))
            }

            serverItem.attributedTitle = attributedTitle

            // Add tooltip with topics and state
            let stateText: String
            switch status.state {
            case .connected: stateText = "Connected"
            case .disconnected: stateText = "Disconnected"
            case .connecting: stateText = "Connecting..."
            case .disabled: stateText = "Disabled"
            }
            serverItem.toolTip = "\(stateText)\nTopics: \(topicsText)"

            serversSubmenu?.addItem(serverItem)

            // Add topics as indented subitems
            for topic in status.topics {
                let topicItem = NSMenuItem(title: "    \(topic)", action: nil, keyEquivalent: "")
                topicItem.isEnabled = false
                topicItem.indentationLevel = 1
                serversSubmenu?.addItem(topicItem)
            }
        }
    }
}
