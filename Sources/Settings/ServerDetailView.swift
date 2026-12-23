// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import SwiftUI

// MARK: - TextField Style Modifier

struct LockedTextFieldModifier: ViewModifier {
    let isLocked: Bool

    func body(content: Content) -> some View {
        if isLocked {
            content.textFieldStyle(.plain)
        } else {
            content.textFieldStyle(.roundedBorder)
        }
    }
}

struct ServerDetailView: View {
    @Binding var server: EditableServer
    @ObservedObject var viewModel: SettingsViewModel

    private var isLocked: Bool { viewModel.isLocked }

    var body: some View {
        Form {
            Section("Server") {
                HStack {
                    Text("URL")
                        .foregroundStyle(.secondary)
                    TextField("", text: $server.url)
                        .modifier(LockedTextFieldModifier(isLocked: isLocked))
                        .disabled(isLocked)
                }

                Toggle("Enabled", isOn: $server.enabled)
                    .disabled(isLocked)

                HStack {
                    if server.token.isEmpty {
                        Text("Token: not configured")
                            .foregroundStyle(.secondary)
                    } else if server.storeInKeychain {
                        Label("Token stored in Keychain", systemImage: "key.fill")
                            .foregroundStyle(.secondary)
                    } else {
                        Label("Token stored in config file", systemImage: "doc.text")
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button("Manage...", action: viewModel.showTokenSheet)
                        .disabled(isLocked)
                }

                Toggle("Fetch missed messages on reconnect", isOn: $server.fetchMissed)
                    .foregroundStyle(.secondary)
                    .disabled(isLocked)
            }

            Section {
                ForEach($server.topics) { $topic in
                    TopicRowView(topic: $topic, isLocked: isLocked) {
                        server.topics.removeAll { $0.id == topic.id }
                    }
                }

                if !isLocked {
                    Button {
                        viewModel.addTopic(to: server.id)
                    } label: {
                        Label("Add Topic", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                }
            } header: {
                HStack {
                    Text("Topics")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Fetch")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $viewModel.isTokenSheetShown) {
            TokenSheetView(server: $server)
        }
    }
}

// MARK: - Token Management Sheet

struct TokenSheetView: View {
    @Binding var server: EditableServer
    @Environment(\.dismiss) private var dismiss

    @State private var tokenText: String = ""
    @State private var storageChoice: TokenStorage

    init(server: Binding<EditableServer>) {
        _server = server
        _storageChoice = State(initialValue: server.wrappedValue.storeInKeychain ? .keychain : .configFile)
    }

    enum TokenStorage: String, CaseIterable {
        case keychain = "Keychain (recommended)"
        case configFile = "Config file"
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    if !server.token.isEmpty {
                        HStack {
                            Label(
                                server.storeInKeychain ? "Currently in Keychain" : "Currently in config file",
                                systemImage: server.storeInKeychain ? "key.fill" : "doc.text"
                            )
                            Spacer()
                            Button(action: removeToken) {
                                Image(systemName: "trash")
                                    .foregroundStyle(.red)
                            }
                            .buttonStyle(.borderless)
                            .help("Remove token")
                            .accessibilityLabel("Remove token")
                        }
                    }
                } header: {
                    Text("Current Status")
                }

                Section {
                    SecureField("Enter token", text: $tokenText)

                    Picker("Store in", selection: $storageChoice) {
                        ForEach(TokenStorage.allCases, id: \.self) { storage in
                            Text(storage.rawValue).tag(storage)
                        }
                    }
                } header: {
                    Text(server.token.isEmpty ? "Add Token" : "Replace Token")
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.escape, modifiers: [])

                Button("Save Token", action: saveToken)
                    .disabled(tokenText.trimmingCharacters(in: .whitespaces).isEmpty)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(12)
        }
        .frame(width: 420, height: 280)
    }

    // Internal for testing

    func removeToken() {
        server.token = ""
        server.storeInKeychain = false
        dismiss()
    }

    func cancel() {
        dismiss()
    }

    func saveToken() {
        server.token = tokenText
        server.storeInKeychain = (storageChoice == .keychain)
        dismiss()
    }
}
