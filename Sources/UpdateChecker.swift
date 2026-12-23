// SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
// SPDX-License-Identifier: MIT

import Foundation

/// Periodically checks GitHub for a newer release and surfaces it in the menu bar
@MainActor
final class UpdateChecker {
    static let shared = UpdateChecker()

    static let latestReleaseURL = URL(string: "https://api.github.com/repos/laurentftech/ntfy-macos/releases/latest")!
    nonisolated static let releasePagePrefix = "https://github.com/laurentftech/ntfy-macos/releases/"
    static let upgradeCommand = "brew update && brew upgrade ntfy-macos && brew services restart ntfy-macos"

    private static let initialDelay: TimeInterval = 30
    private static let checkInterval: TimeInterval = 24 * 60 * 60
    private static let lastNotifiedVersionKey = "lastNotifiedUpdateVersion"

    struct Release: Decodable {
        let tagName: String
        let htmlUrl: String

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlUrl = "html_url"
        }
    }

    private(set) var timer: Timer?
    /// Fires once, `initialDelay` after `start()`
    private(set) var initialTimer: Timer?
    private let session: URLSession
    private let defaults: UserDefaults
    private let currentVersion: String
    private let showUpdateAvailable: @MainActor (_ version: String, _ releaseURL: String) -> Void
    private let notifyUpdate: @MainActor (_ version: String) -> Void

    /// - Parameters:
    ///   - currentVersion: version of the running app
    ///   - showUpdateAvailable: shows the update in the menu bar
    ///   - notifyUpdate: posts the update notification (once per version)
    init(
        session: URLSession = .shared,
        defaults: UserDefaults = .standard,
        currentVersion: String = AppConstants.effectiveVersion,
        showUpdateAvailable: @escaping @MainActor (String, String) -> Void = { version, url in
            StatusBarController.shared.showUpdateAvailable(version: version, releaseURL: url)
        },
        notifyUpdate: @escaping @MainActor (String) -> Void = { version in
            NotificationManager.shared.showUpdateNotification(version: version)
        }
    ) {
        self.session = session
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.showUpdateAvailable = showUpdateAvailable
        self.notifyUpdate = notifyUpdate
    }

    /// Starts periodic checks (no-op if already started or running a dev build)
    func start() {
        guard timer == nil else { return }
        guard Self.parseVersion(currentVersion) != nil else {
            Log.info("Update check skipped for development build")
            return
        }

        // Delay the first check so it doesn't compete with server connections at launch
        initialTimer = Timer.scheduledTimer(withTimeInterval: Self.initialDelay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                await self?.checkNow()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.checkNow()
            }
        }
    }

    func checkNow() async {
        // Re-read config each time so reloads can turn the check on or off
        guard ConfigManager.shared.config?.shouldCheckForUpdates ?? true else { return }

        let release: Release
        do {
            release = try await fetchLatestRelease()
        } catch {
            Log.info("Update check failed: \(error.localizedDescription)")
            return
        }

        guard Self.isVersion(release.tagName, newerThan: currentVersion) else { return }

        let releaseURL = Self.safeReleaseURL(release.htmlUrl)

        Log.info("Update available: \(release.tagName) (current: \(currentVersion))")
        showUpdateAvailable(release.tagName, releaseURL)

        // Notify once per version; the menu item stays visible regardless
        if defaults.string(forKey: Self.lastNotifiedVersionKey) != release.tagName {
            defaults.set(release.tagName, forKey: Self.lastNotifiedVersionKey)
            notifyUpdate(release.tagName)
        }
    }

    /// Fetches the latest release from GitHub. Internal for testing.
    func fetchLatestRelease() async throws -> Release {
        var request = URLRequest(url: Self.latestReleaseURL)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("ntfy-macos/\(currentVersion)", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    /// Only link to this repository's release pages; anything else falls back to the latest release page.
    nonisolated static func safeReleaseURL(_ htmlUrl: String) -> String {
        htmlUrl.hasPrefix(releasePagePrefix) ? htmlUrl : releasePagePrefix + "latest"
    }

    // MARK: - Version Comparison

    /// Parses "1.2.6" or "v1.2.6" into numeric components; returns nil for anything else (e.g. "dev", "1.3.0-beta")
    nonisolated static func parseVersion(_ string: String) -> [Int]? {
        let trimmed = string.hasPrefix("v") ? String(string.dropFirst()) : string
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.allSatisfy({ $0 != nil && $0! >= 0 }) else { return nil }
        return parts.compactMap { $0 }
    }

    nonisolated static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        guard let lhs = parseVersion(candidate), let rhs = parseVersion(current) else { return false }
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            if left != right {
                return left > right
            }
        }
        return false
    }
}
