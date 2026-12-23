# Security assurance case

Why we believe ntfy-macos meets its security requirements, and where it stops.
Based on a review of the source code in December 2026. Update this page when a
change adds an input, an action or a boundary.

## What the app must guarantee

1. A message can't make the Mac run a program, script, Shortcut or AppleScript
   that the user didn't configure.
2. A message can't open a URL that the user's rules don't allow.
3. Server tokens aren't disclosed to other users, other servers or the project.
4. Another machine or a web page can't use the local server.
5. A malformed message, config file or request doesn't corrupt memory.
6. Users can check that a release was built from this repository.

Out of scope: a Mac on which the attacker already runs code as the user. They
can edit the config and the scripts directly.

## Actors and trust boundaries

| Boundary | Untrusted side | Trusted side |
|----------|----------------|--------------|
| ntfy server → app | Whoever can publish to a topic, and the server's operator. On a public server, anyone who knows the topic name | `NtfyClient`, which decodes messages |
| Message → script | The message's text | The user's script, run as the user |
| Message → browser and other apps | URLs in the message | `URLOpenPolicy` |
| Loopback → local server | Any local process, and web pages open in a browser | `LocalNotificationServer` |
| Config file → app | Other accounts on the Mac | `ConfigManager` |
| GitHub API → update check | The network | `UpdateChecker` |
| Pull request → release | Contributors, dependencies, actions | The release workflow |

[ARCHITECTURE.md](../ARCHITECTURE.md) shows the components and the message flow.

## Threats and answers

| Threat | Likelihood × impact | Answer |
|--------|--------------------|--------|
| A message names a program to run | High × high | Scripts, Shortcuts and AppleScript come only from the local config (`NotificationResponseAction.forAction`, `TopicConfig`). An action in a message can only be a URL or an HTTP request |
| Shell injection through the message's text | High × high | The text is passed as one single-quoted argument, with quotes escaped (`ScriptRunner.buildShellCommand`), and in environment variables. Shortcuts get it in a private temporary file |
| A message opens a dangerous URL (`file:`, another app's scheme) | High × medium | `URLOpenPolicy` runs before any URL is opened: `http` and `https` only by default, and optional allowed domains. Nothing opens without a click |
| Token stolen from disk | Medium × high | Tokens are stored in the Keychain |
| Token or message read on the network | Medium × high | HTTPS through URLSession, with certificate checks. The app has no exception to App Transport Security |
| A web page posts to the local server (cross-site request, DNS rebinding) | Medium × low | Requests with an `Origin` header or a `Host` other than loopback are refused |
| Another machine reaches the local server | Low × low | It binds to 127.0.0.1, and is off by default |
| Another account changes the config | Low × high | A world-writable config file is refused |
| A fake update | Low × high | The app never downloads or installs anything: it shows a Homebrew command, and only links to this repository's release pages |
| Malicious code in a dependency, an action or a release | Low × high | One dependency, pinned by commit; actions pinned by commit; dependency review; releases built by CI only, with signed provenance |

## Secure design principles

- **Least privilege**: the app runs as the user, without a privileged helper.
  Workflow tokens are read-only, except in the jobs that need more.
- **Fail-safe defaults**: no script, no local server and no URL scheme other than
  `http` and `https` unless the user configures them.
- **Complete mediation**: every URL goes through one function
  (`NotificationManager.openUrlSecurely`) before it is opened.
- **Economy of mechanism**: one executable, one dependency, no plugin system.
- **Open design**: the protections don't rely on secrecy of the code.
- **Input validation**: server URLs, config keys, message JSON and local requests
  are checked where they enter. Unknown events are ignored.

## Common implementation weaknesses

| Weakness | Answer |
|----------|--------|
| Memory errors (CWE-119, 416, 476) | Swift checks bounds, optionals and integer overflow, in release builds too. Tests run under Address Sanitizer in CI. YAML is parsed by Yams, which wraps the C library libyaml: this is the only C code, and its input is the user's own config |
| Data races (CWE-362) | Swift 6 strict concurrency, and tests under Thread Sanitizer in CI. Classes marked `@unchecked Sendable` protect their state with a queue or a lock |
| Command injection (CWE-78) | See the table above; covered by `ScriptRunnerTests` |
| Cross-site request forgery (CWE-352) | See the table above; covered by `LocalNotificationServerTests` |
| Unlimited resources (CWE-770) | Request bodies are limited to 4 KB, reconnections back off, remembered message IDs are limited to 500, logs rotate |
| Cryptographic mistakes (CWE-327) | The app has no cryptography of its own |
| Hard-coded secrets (CWE-798) | None; GitHub's secret scanning covers the repository |

CodeQL checks the Swift code and the workflows on every pull request.

## Known limits

These are accepted, and users should know them:

- **A script that mishandles its input is still vulnerable.** The app quotes the
  message, but a script that passes it to `eval` undoes that. The README says how
  to write scripts safely, and advises against `auto_run_script` on public topics.
- **HTTP actions aren't filtered by `allowed_schemes` and `allowed_domains`.** An
  `http` action sent in a message makes a request to the URL, with the method,
  headers and body it names, when the user clicks its button. It can reach the
  local network. No token of the user is added to it.
- **Any process of the user can post to the local server.** It has no
  authentication; it can only show notifications.
- **A server can make the app use a lot of memory** by sending an endless line: the
  size of a line from the message stream isn't limited. Only subscribe to servers
  you trust.
- **Messages are written to the logs**, in the user's home folder: the text passed
  to scripts, and local notifications.
- **A `token:` in the config file is readable by whoever can read the file.** Use
  the Keychain, or `chmod 600`.
- **The app isn't notarized** and has no hardened runtime. Provenance is checked
  with `gh attestation verify` (see [SECURITY.md](../SECURITY.md#verifying-a-release)).
- **One maintainer** writes and merges most changes, without a second reviewer.
