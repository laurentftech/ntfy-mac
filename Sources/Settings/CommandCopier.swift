// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit

/// Copies a command to the clipboard and remembers it for a moment, so its Copy button
/// can say "Copied!". A reference type rather than view state: the view only reads it.
@MainActor
final class CommandCopier: ObservableObject {
    @Published private(set) var copiedCommand: String?
    /// How long a command stays marked as copied; each copy uses the value it finds
    var resetDelay: TimeInterval
    private let writeToPasteboard: @MainActor (String) -> Void

    /// - Parameters:
    ///   - resetDelay: how long a command stays marked as copied
    ///   - writeToPasteboard: puts the command on the clipboard
    init(
        resetDelay: TimeInterval = 2,
        writeToPasteboard: @escaping @MainActor (String) -> Void = { CommandCopier.writeToGeneralPasteboard($0) }
    ) {
        self.resetDelay = resetDelay
        self.writeToPasteboard = writeToPasteboard
    }

    static func writeToGeneralPasteboard(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }

    func copy(_ command: String) {
        writeToPasteboard(command)
        copiedCommand = command

        let delay = UInt64(resetDelay * 1_000_000_000)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            // A later copy keeps its own mark
            guard let self, self.copiedCommand == command else { return }
            self.copiedCommand = nil
        }
    }
}
