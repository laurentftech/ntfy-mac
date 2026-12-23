import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var copiedCommand: String?
    @State private var previewSound: NSSound?
    @State private var statusTimer: Timer?

    private var isLocalServerEnabled: Bool {
        !viewModel.localServerPort.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .frame(minWidth: 700, idealWidth: 800, minHeight: 500, idealHeight: 600)
        .onAppear {
            viewModel.refreshConnectionStates()
            startStatusTimer()
        }
        .onDisappear {
            stopStatusTimer()
        }
    }

    // MARK: - Status Refresh Timer

    private func startStatusTimer() {
        statusTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { _ in
            Task { @MainActor in
                viewModel.refreshConnectionStates()
            }
        }
    }

    private func stopStatusTimer() {
        statusTimer?.invalidate()
        statusTimer = nil
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $viewModel.selectedNavigationItem) {
            sectionNavigation
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 220, ideal: 280, max: 400)
        .safeAreaInset(edge: .bottom) {
            bottomBar
        }
    }

    private var sectionNavigation: some View {
        Group {
            Section("Settings") {
                Label("Notifications", systemImage: "bell.badge")
                    .tag(SettingsNavigationItem.notifications)
                Label("Local Server", systemImage: "network")
                    .tag(SettingsNavigationItem.localServer)
            }
            serversSection
        }
    }

    private var serversSection: some View {
        Section("Servers") {
            ForEach(viewModel.servers) { server in
                HStack {
                    Label(
                        server.url.isEmpty ? "New Server" : server.url
                            .replacingOccurrences(of: "https://", with: "")
                            .replacingOccurrences(of: "http://", with: ""),
                        systemImage: "server.rack"
                    )
                    .foregroundStyle(.secondary)

                    Spacer()

                    if !server.url.isEmpty, let state = viewModel.serverConnectionStates[server.url] {
                        Circle()
                            .fill(connectionColor(for: state))
                            .frame(width: 8, height: 8)
                            .help(connectionTooltip(for: state))
                    }
                }
                .tag(SettingsNavigationItem.server(server.id))
            }
            .onDelete { indexSet in
                guard !viewModel.isLocked else { return }
                for index in indexSet {
                    viewModel.removeServer(viewModel.servers[index])
                }
            }
        }
    }

    // MARK: - Connection State Helpers

    private func connectionColor(for state: StatusBarController.ConnectionState) -> Color {
        switch state {
        case .connected:
            return .green
        case .connecting:
            return .orange
        case .disconnected:
            return .red
        case .disabled:
            return .gray
        }
    }

    private func connectionTooltip(for state: StatusBarController.ConnectionState) -> String {
        switch state {
        case .connected:
            return "Connected"
        case .connecting:
            return "Connecting..."
        case .disconnected:
            return "Disconnected"
        case .disabled:
            return "Disabled"
        }
    }

    // MARK: - Local Server Section

    private var localServerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Port configuration
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Port")
                        .foregroundStyle(.secondary)

                    Spacer()

                    TextField("e.g. 9292", text: $viewModel.localServerPort)
                        .modifier(LockedTextFieldModifier(isLocked: viewModel.isLocked))
                        .frame(width: 100)
                        .multilineTextAlignment(.trailing)
                        .disabled(viewModel.isLocked)
                }

                Text("Port must be between 1024-65535")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            // Usage example (shown when port is configured)
            if isLocalServerEnabled {
                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("Test it:")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    // curl example with copy
                    commandRow(
                        label: "curl",
                        command: "curl -X POST http://127.0.0.1:\(viewModel.localServerPort)/notify -H \"Content-Type: application/json\" -d '{\"title\": \"Hello\", \"message\": \"Hello from ntfy-macos!\"}'"
                    )
                }
            }
        }
    }

    private func commandRow(label: String, command: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal.fill")
                .font(.caption)
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [.blue, .cyan],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )

            Text(label)
                .font(.caption)
                .fontWeight(.semibold)
                .foregroundStyle(.primary)

            Spacer()

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
                copiedCommand = command

                // Reset after 2 seconds
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    if copiedCommand == command {
                        copiedCommand = nil
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: copiedCommand == command ? "checkmark.circle.fill" : "doc.on.doc")
                        .font(.caption)
                    Text(copiedCommand == command ? "Copied!" : "Copy")
                        .font(.caption)
                        .fontWeight(.medium)
                }
                .foregroundStyle(copiedCommand == command ? .green : .white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(copiedCommand == command ? Color.green.opacity(0.2) : Color.accentColor)
                )
            }
            .buttonStyle(.plain)
            .help("Copy to clipboard")
            .accessibilityLabel("Copy \(label)")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.blue.opacity(0.08),
                            Color.cyan.opacity(0.04)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.blue.opacity(0.15), lineWidth: 1)
        )
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack {
            Button {
                viewModel.isLocked.toggle()
            } label: {
                Image(systemName: viewModel.isLocked ? "lock.fill" : "lock.open.fill")
            }
            .buttonStyle(.plain)
            .help(viewModel.isLocked ? "Unlock to edit" : "Lock editing")
            .accessibilityLabel(viewModel.isLocked ? "Unlock to edit" : "Lock editing")

            Divider()
                .frame(height: 16)

            Button(action: viewModel.addServer) {
                Image(systemName: "plus")
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isLocked)

            if let selectedID = viewModel.selectedServerID,
               let server = viewModel.servers.first(where: { $0.id == selectedID }) {
                Button(action: { viewModel.removeServer(server) }) {
                    Image(systemName: "minus")
                }
                .buttonStyle(.borderless)
                .disabled(viewModel.isLocked)
                .accessibilityLabel("Remove server")
            }

            Spacer()

            if viewModel.hasUnsavedChanges {
                Circle()
                    .fill(.orange)
                    .frame(width: 8, height: 8)
                    .help("Unsaved changes")
            }

            Button {
                let path = ConfigManager.defaultConfigPath
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            } label: {
                Image(systemName: "doc.text")
            }
            .buttonStyle(.borderless)
            .disabled(viewModel.isLocked)
            .help("Open config file in editor")
        }
        .padding(8)
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        Group {
            switch viewModel.selectedNavigationItem {
            case .notifications:
                VStack(alignment: .leading, spacing: 24) {
                    Text("Notifications")
                        .font(.title2.weight(.semibold))
                    compactNotificationSoundLayout
                    highPrioritySoundLayout
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .localServer:
                localServerDetailView
            case .server(let id):
                if let index = viewModel.servers.firstIndex(where: { $0.id == id }) {
                    ServerDetailView(
                        server: $viewModel.servers[index],
                        viewModel: viewModel
                    )
                    .id(viewModel.servers[index].id)
                } else {
                    emptySelection
                }
            case nil:
                emptySelection
            }
        }
        .safeAreaInset(edge: .bottom) {
            saveBar
        }
    }

    private var compactNotificationSoundLayout: some View {
        HStack(spacing: 24) {
            soundDescription
            Spacer(minLength: 20)
            soundMenu
        }
    }

    private var soundDescription: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Routine notification sound")
            Text("Used for default priority (3) messages. Priority 1–2 are silent.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var soundMenu: some View {
        Menu {
            ForEach(NotificationSoundSetting.allCases.filter { $0 != .critical }) { sound in
                Button {
                    viewModel.notificationSound = sound
                } label: {
                    if viewModel.notificationSound == sound {
                        Label(sound.displayName, systemImage: "checkmark")
                    } else {
                        Text(sound.displayName)
                    }
                }
                .onHover { isHovering in
                    if isHovering {
                        previewNotificationSound(sound)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(viewModel.notificationSound.displayName)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.borderlessButton)
        .disabled(viewModel.isLocked)
        .accessibilityLabel("Routine notification sound")
    }

    private var highPrioritySoundLayout: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                Text("High priority sound")
                Text("Used for priority 4–5 messages.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 20)
            highSoundMenu
        }
    }

    private var highSoundMenu: some View {
        Menu {
            ForEach(NotificationSoundSetting.allCases) { sound in
                Button {
                    viewModel.notificationSoundHigh = sound
                } label: {
                    if viewModel.notificationSoundHigh == sound {
                        Label(sound.displayName, systemImage: "checkmark")
                    } else {
                        Text(sound.displayName)
                    }
                }
                .onHover { isHovering in
                    if isHovering {
                        previewNotificationSound(sound)
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Text(viewModel.notificationSoundHigh.displayName)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 7))
        }
        .menuStyle(.borderlessButton)
        .disabled(viewModel.isLocked)
        .accessibilityLabel("High priority notification sound")
    }

    private func previewNotificationSound(_ sound: NotificationSoundSetting) {
        previewSound?.stop()

        // No public API plays the critical alert sound outside a notification; approximate with the beep
        if sound == .systemDefault || sound == .critical {
            previewSound = nil
            NSSound.beep()
            return
        }

        if sound == .none {
            previewSound = nil
            return
        }

        guard let name = sound.systemSoundName,
              let soundToPlay = NSSound(named: NSSound.Name(name)) else { return }
        previewSound = soundToPlay
        soundToPlay.play()
    }

    private var localServerDetailView: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Local Server")
                .font(.title2.weight(.semibold))
            localServerSection
                .frame(maxWidth: 520, alignment: .leading)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var emptySelection: some View {
        VStack(spacing: 16) {
            Image(systemName: "server.rack")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("Select a server or add one")
                .foregroundStyle(.secondary)
            Button("Add Server") {
                viewModel.isLocked = false
                viewModel.addServer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var saveBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack {
                if let error = viewModel.saveError {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(error)
                        .foregroundStyle(.red)
                        .font(.caption)
                        .lineLimit(1)
                }

                Spacer()

                if !viewModel.isLocked {
                    Button("Cancel") {
                        viewModel.cancel()
                    }
                    .keyboardShortcut(.escape, modifiers: [])

                    Button("Save") {
                        viewModel.save()
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(!viewModel.hasUnsavedChanges)
                    .buttonStyle(.borderedProminent)
                }
            }
            .padding(12)
        }
        .background(.bar)
    }
}
