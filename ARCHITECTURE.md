# Architecture

How ntfy-macos is put together: what runs, how a message travels from an ntfy
server to a notification or a script, and where to make common changes. For
what the app does and how to configure it, see the [README](README.md); for how
to contribute, see [CONTRIBUTING.md](CONTRIBUTING.md).

## Overview

ntfy-macos is a single Swift Package Manager executable (`Sources/`), built as
a menu bar app (`ntfy-macos.app`). It has no Dock icon and no main window.
Homebrew runs it as a per-user LaunchAgent (`brew services start ntfy-macos`),
which runs `ntfy-macos serve`.

The one-shot commands (`auth`, `test-notify`, `init`, `help`) run in the same
binary, then exit.

```mermaid
flowchart LR
    S[(ntfy servers)] -- "HTTP stream<br>/topic1,topic2/json" --> C[NtfyClient<br>one per server<br>and fetch_missed group]
    C -- NtfyMessage --> N[NtfyMacOS<br>service]
    N -- auto_run_script --> R[ScriptRunner]
    N -- message + topic config --> M[NotificationManager]
    M --> U[UNUserNotificationCenter]
    U -- click / action --> M
    M -- view URL --> P{URLOpenPolicy}
    M -- script / shortcut / AppleScript --> R
    L[LocalNotificationServer<br>127.0.0.1:port] -- POST /notify --> M
    F[(config.yml)] --> CM[ConfigManager]
    CM --> N
    W[ConfigWatcher] -- file changed --> N
    SB[StatusBarController<br>menu bar] -. connection states .- N
    SW[Settings window] -- writes --> F
```

## Startup

1. `main.swift` creates `NSApplication`, then runs `CLI.main()` once the run loop
   has started, so AppKit is ready.
2. `CLI` parses the arguments:
   - The one-shot commands return `.exit(status)`, and `main.swift` calls `exit()`.
     It doesn't call `NSApp.terminate`, which would run `AppDelegate`'s
     `launchctl bootout` and stop a running Homebrew service.
   - `serve` (or no command) calls `NtfyMacOS.serve(configPath:)`, which:
     1. loads the config. If the file is missing, it writes a sample config and
        exits with an error that tells the user to edit it;
     2. refuses a config without topics;
     3. starts `ConfigWatcher`.
3. `AppSetup.startMenuBarApp()` switches to accessory mode (no Dock icon), sets up
   `StatusBarController`, and shows any config warning.
4. `NtfyMacOS.startService()` checks the notification permission:
   - If notifications aren't authorized yet, `PermissionHelper` shows a window
     first. macOS only shows the permission prompt to an app with a visible window.
   - Once authorized, `connectClients()`:
     1. starts the local server (if `local_server_port` is set);
     2. sets up the server list in the menu bar;
     3. starts `UpdateChecker`;
     4. creates the `NtfyClient`s.
   - If permission is refused, the process exits.

## Components

| File | Responsibility |
|------|----------------|
| `main.swift`, `AppDelegate.swift`, `AppSetup.swift` | Entry point, app lifecycle, menu bar app setup. `main.swift` holds no logic. |
| `CLI.swift` | Parses the arguments and runs commands. Commands return an `Outcome` instead of exiting, so they can be tested. |
| `NtfyMacOS.swift` | The service. It owns the clients, the local server and the config watcher, plans one client per server and `fetch_missed` group, routes each message to scripts and notifications, and reloads everything when the config changes. |
| `NtfyClient.swift` | One streaming connection to an ntfy server (see [Connections](#connections)). Also defines `NtfyMessage`. |
| `Config.swift` | The config model (`AppConfig`, `ServerConfig`, `TopicConfig`, …), `ConfigManager` (load, validation, token lookup) and `ConfigValidator`. |
| `ConfigSerializer.swift` | Writes an `AppConfig` back to YAML, for the Settings window. |
| `ConfigWatcher.swift` | Watches the config file with a `DispatchSource` and re-arms itself when editors replace the file (delete and rename). |
| `NotificationPayload.swift` | Pure logic that turns a message and its topic config into what the notification shows and carries: text, click target, actions. Also `URLOpenPolicy`, which decides whether a URL may be opened. |
| `NotificationManager.swift` | Posts notifications through `NotificationCenterClient`: priority styles and sounds, icons, action categories. It also handles clicks and action buttons (open a URL, run a script, Shortcut or AppleScript, send an HTTP action). |
| `NotificationActionResolver.swift` | Not used by the app, only by its own tests. `NotificationResponseAction`, in `NotificationPayload.swift`, resolves clicks. |
| `SystemNotificationCenter.swift` | The real `UNUserNotificationCenter` behind `NotificationCenterClient`. It works only inside the app bundle, so it is excluded from coverage. |
| `ScriptRunner.swift` | Runs shell scripts, Shortcuts (`/usr/bin/shortcuts`) and AppleScript (`/usr/bin/osascript`) in the background. |
| `LocalNotificationServer.swift` | Optional HTTP server on 127.0.0.1 that accepts `POST /notify` and `GET /health`, so local scripts can post notifications without an ntfy server. |
| `StatusBarController.swift` | The menu bar item and its menu: per-server connection state, the connecting animation, config errors, update offer. `StatusSummary` is its pure, tested core. |
| `UpdateChecker.swift` | Checks the GitHub releases API once a day and offers the update in the menu and through a notification. |
| `PermissionHelper.swift` | The notification permission window. |
| `KeychainHelper.swift` | Stores, reads and deletes server tokens in the Keychain. |
| `Logger.swift` | `Log`: timestamped logs in `~/.local/share/ntfy-macos/logs/`, with rotation. |
| `NtfyError.swift` | The app's error type and its user-facing descriptions. |
| `MarkdownStripper.swift`, `EmojiTags.swift` | Turn markdown messages into plain text, and ntfy tags into emoji. |
| `AppConstants.swift` | Bundle constants (version, identifier). |
| `Settings/` | The SwiftUI Settings window (see [Settings window](#settings-window)). |

## Message flow

1. `NtfyClient` receives a line of JSON from the stream and decodes it into an
   `NtfyMessage`. It keeps only `message` events (keepalives and open events
   only reset the watchdog), skips IDs it has already seen, then calls its
   delegate.
2. `NtfyMacOS.ntfyClient(_:didReceiveMessage:)` looks up the topic's
   `TopicConfig`, then:
   - if the topic has an `auto_run_script`, runs it with the message as its
     argument and the `NTFY_*` environment variables;
   - asks `NotificationManager` to show the notification, unless the topic is
     `silent`.
3. `NotificationManager` builds a `NotificationPayload`, then:
   - picks the interruption level and sound from the priority: 1–2 silent, 3 the
     routine sound, 4–5 the high-priority sound;
   - attaches the topic icon (a file or an SF Symbol);
   - registers a category for the action buttons;
   - posts the notification.
4. When the user clicks the notification or a button, `NotificationManager.handleResponse`
   turns the response into a `NotificationResponseAction`:
   - a URL is opened only if `URLOpenPolicy` allows it, under the server's
     `allowed_schemes` and `allowed_domains`;
   - scripts, Shortcuts and AppleScript go to `ScriptRunner`;
   - an HTTP action sends its request.

## Connections

Each `NtfyClient` keeps one long-lived HTTP request to
`<server>/<topic1>,<topic2>/json` and parses the response line by line, as ntfy
streams it.

- **Grouping**: topics of the same server share a client, unless their
  `fetch_missed` settings differ (a topic's setting overrides its server's).
- **Missed messages**: with `fetch_missed`, the client asks for `since=all` the
  first time, then `since=<last message id>`. The last message ID and time are
  kept in `UserDefaults` per server and topic set, so missed messages are
  fetched across restarts. A server that no longer knows the ID returns its whole
  cache, so the client drops messages older than the last one it saw.
- **Duplicates**: the last 500 message IDs are remembered, so a message replayed
  after a reconnect isn't shown twice.
- **Reconnects**: exponential backoff from 2 s up to 5 minutes, with ±10% jitter.
  - On HTTP 429, the client honours `Retry-After`.
  - After 10 failed attempts, it keeps retrying every 5 minutes.
  - Only one reconnect is ever pending.
- **Watchdog**: if no data, keepalives included, arrives for 120 s, the client
  reconnects. This catches connections that die silently, for example after the
  Mac sleeps.
- **Network changes**: an `NWPathMonitor` reconnects as soon as the network
  comes back.
- The client reports connect and disconnect events to the menu bar through
  `NtfyMacOS`.

## Configuration

- The config lives in `~/.config/ntfy-macos/config.yml`, or at `serve --config <path>`.
  `ConfigManager.shared` loads it with Yams:
  - it refuses a world-writable file;
  - it validates server URLs;
  - it reports unknown keys as a warning, shown in the menu bar, without
    blocking the load.
- **Tokens**: the Keychain (`ntfy-macos auth add`, or the Settings window) wins
  over a `token:` in the config file.
- **Reloads**: when the file changes, `ConfigWatcher` calls `NtfyMacOS.reloadConfig()`:
  1. disconnects every client and stops the local server;
  2. reloads the file;
  3. starts the service again.

  An invalid file leaves the menu bar showing the error, and the service stays
  disconnected until the file is fixed.
- **New option**: add it to the model in `Config.swift` (with its default in an
  `effective…` or `should…` property), to `ConfigSerializer` and the Settings
  view model if it can be edited there, to the list of known keys, and to the
  README.

## Settings window

`SettingsWindowController` hosts `SettingsView` (SwiftUI) in an `NSWindow`.

- `SettingsViewModel` loads the config into editable copies (`EditableServer`,
  `EditableTopic`) and holds every action the buttons trigger.
- **Saving**: tokens go to the Keychain, then the config is written through
  `ConfigSerializer`. The service picks up the change through `ConfigWatcher`, like
  a manual edit.
- **Views hold no logic and assign no `@State` outside their initializers**:
  - logic lives in the view model or in small objects (`CommandCopier`,
    `SoundPreviewer`) that tests call directly;
  - this also keeps the code building with the Command Line Tools-only Swift
    compiler.

## Concurrency

The package builds in **Swift 6 language mode** with strict concurrency checking.

- AppKit and SwiftUI code (the menu bar, the Settings window, the permission
  window) runs on the main actor.
- Classes shared across threads are `@unchecked Sendable` and protect their
  state themselves:
  - `NtfyClient` does all its work on its own serial queue;
  - `ConfigManager` and `NotificationManager` guard their mutable state with a
    lock;
  - the local server runs on its own queue.

  Each such class documents how it does this; new ones should do the same.
- Scripts run on a background queue, through the `runInBackground` closure that
  tests replace.

## Security boundaries

The [assurance case](docs/ASSURANCE_CASE.md) gives the threat model and the known
limits.

- **Scripts** only come from the local config: `auto_run_script` and topic
  actions. A message never names what runs, but its body is passed to the
  script.
  - The script runs through `/bin/sh -c`. The message body is appended as a
    single-quoted argument, with embedded quotes escaped, and also passed in
    `NTFY_MESSAGE`.
  - Scripts must treat both as untrusted input.
- **URLs** from messages (click URLs, `view` actions) are opened only if
  `URLOpenPolicy` allows their scheme (by default `http` and `https`) and, if
  `allowed_domains` is set, their domain.
- **The local server** has three defences:
  - it listens on 127.0.0.1 only;
  - it refuses requests that look like they come from a browser (an `Origin`
    header, or a `Host` other than loopback), against DNS rebinding and
    cross-site posts;
  - it caps request bodies at 4 KB.
- **Secrets**: tokens are kept in the Keychain, and the config file is refused if
  it is world-writable.

## Testing

Tests are XCTest, in `Tests/ntfy-macosTests/`, run with `swift test` or
`make test`. CI enforces coverage: overall, 90% of lines and 85% of branches
and functions, and at least 80% of each in every file
(`scripts/coverage-report.sh`). The llvm-cov export behind the report is kept
as the `coverage-data` artifact of each run.

The code is built to be tested without real servers, notifications or
processes:

- `NtfyMacOS.Dependencies` lets tests replace the notification manager, the
  script runner, the client factory, the permission request and process exit.
- `NotificationCenterClient` stands in for `UNUserNotificationCenter`.
- `ScriptRunnerProtocol` stands in for script execution. `ScriptRunner` itself
  takes the paths of `shortcuts` and `osascript`, and the background runner, so
  tests can use fake tools.
- `NtfyClient` takes a `URLSessionConfiguration`, so tests serve canned streams
  through a `URLProtocol` stub.
- Pure logic (`NotificationPayload`, `URLOpenPolicy`, `StatusSummary`,
  `NotificationStyle`, `ConfigValidator`) is kept apart from the code that talks
  to the system.

## Build and release

| Workflow | What it does |
|----------|--------------|
| `build.yml` | On every push and pull request: release build, tests with coverage, coverage report. On `main`, it also publishes the coverage badge to `gh-pages`. |
| `release.yml` | On a `v*` tag on `main`, once Build & Test is green on that commit, it: <ol><li>builds the universal app bundle (`UNIVERSAL=1 WITHOUT_SOUNDS=1 build-app.sh`, Apple Silicon and Intel);</li><li>packs the archive (`scripts/package-release.sh`) and writes its SBOM (`scripts/sbom.sh`);</li><li>attests their provenance with Sigstore;</li><li>creates the GitHub release with the archive, the SBOM, the license and the attestation bundle;</li><li>updates the formula in [homebrew-ntfy-macos](https://github.com/laurentftech/homebrew-ntfy-macos).</li></ol> |
| `lint.yml` | Checks the format of the Swift code (`.swift-format`) and the license headers. |
| `sanitizers.yml` | Runs the tests under Address Sanitizer and Thread Sanitizer. |
| `reproducible.yml` | On `main`, builds the release archive twice and checks that both are identical. |
| `dependency-review.yml` | Refuses pull requests that add a vulnerable dependency or a license that isn't allowed. |
| `dco.yml` | Checks that every commit of a pull request is signed off. |
| `retry-no-runner.yml` | Re-runs Build & Test or Release when no macOS runner picked up the job (at most twice). |
| `scorecard.yml` | Runs the OpenSSF Scorecard analysis every week and on pushes to `main`. |

The Homebrew formula installs the prebuilt app from the release, so users need
neither Xcode nor a Swift toolchain. The archive leaves out the macOS alert sounds,
which are Apple's: the formula copies them from `/System/Library/Sounds` into the
bundle, then signs it again.

## Where to change what

| To… | Look at |
|-----|---------|
| Add a CLI command | `CLI.run(arguments:)`, the help text, `CLITests` |
| Add a config option | `Config.swift`, `ConfigSerializer.swift`, `SettingsViewModel`, README |
| Change how a notification looks | `NotificationPayload` (content), `NotificationManager` (posting, style, sound) |
| Add a notification action type | `NotificationAction` in `Config.swift`, `NotificationPayload`, `NotificationManager.perform`, `ScriptRunner` |
| Change reconnect behaviour | `NtfyClient` (backoff, watchdog, path monitor), `NtfyClientTests` |
| Change the menu bar | `StatusBarController`, `StatusSummary` |
| Change the Settings window | `Settings/`: the view model for behaviour, the views for layout only |
