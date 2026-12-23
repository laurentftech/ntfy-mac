// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import AppKit

/// Plays the sound the user hovers in a sound menu, stopping the one before.
@MainActor
final class SoundPreviewer {
    /// The sound playing, or last played
    private(set) var current: NSSound?
    private let beep: () -> Void
    private let soundNamed: (NSSound.Name) -> NSSound?

    /// - Parameters:
    ///   - beep: plays the system alert sound
    ///   - soundNamed: loads a system sound by name
    init(beep: @escaping () -> Void = NSSound.beep, soundNamed: @escaping (NSSound.Name) -> NSSound? = NSSound.init(named:)) {
        self.beep = beep
        self.soundNamed = soundNamed
    }

    func preview(_ setting: NotificationSoundSetting) {
        current?.stop()
        current = nil

        switch setting {
        case .systemDefault, .critical:
            // No public API plays the critical alert sound outside a notification; approximate with the beep
            beep()
        case .none:
            break
        default:
            guard let name = setting.systemSoundName, let sound = soundNamed(NSSound.Name(name)) else { return }
            current = sound
            sound.play()
        }
    }
}
