// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import SwiftUI

struct TopicRowView: View {
    @Binding var topic: EditableTopic
    var isLocked: Bool
    var onDelete: (() -> Void)?

    var body: some View {
        HStack {
            if !isLocked, let onDelete {
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
                .help("Remove topic")
                .accessibilityLabel("Remove topic")
            }

            Image(systemName: "number")
                .foregroundStyle(.secondary)
                .font(.caption)
            TextField("", text: $topic.name, prompt: Text("topic"))
                .modifier(LockedTextFieldModifier(isLocked: isLocked))
                .disabled(isLocked)

            Spacer()

            Toggle("Fetch", isOn: fetchMissed)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(isLocked)
        }
    }

    /// On when the topic fetches missed messages; off leaves the key unset rather than false,
    /// so the saved config only says what differs from the default. Internal for testing.
    var fetchMissed: Binding<Bool> {
        Binding(
            get: { topic.fetchMissed ?? false },
            set: { topic.fetchMissed = $0 ? true : nil }
        )
    }
}
