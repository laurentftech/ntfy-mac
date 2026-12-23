# Contributing to ntfy-macos

Thanks for helping! Bug reports, feature ideas and pull requests are all welcome.

## Reporting bugs and requesting features

Open an [issue](https://github.com/laurentftech/ntfy-macos/issues). For a bug,
include your macOS and ntfy-macos versions (shown in the menu bar), what you did,
what you expected, and what happened, with the relevant part of the log
(`~/.local/share/ntfy-macos/logs/ntfy-macos.log`) if you can.

**Security vulnerabilities** must not go in a public issue: follow
[SECURITY.md](SECURITY.md) instead.

## Proposing a change

1. For anything larger than a small fix, open an issue first so we can agree on
   the approach.
2. Fork the repository and create a branch from `main`.
3. Make your change, with tests (see below).
4. Run `make test` (or `swift test`) and make sure the build has no warnings:
   CI builds with `-warnings-as-errors`, so any warning fails it.
5. Open a pull request against `main` that explains what changes and why, and
   links the issue it addresses.

A pull request is merged once the **Build & Test** workflow is green and the
maintainer has reviewed the change. The branch must be up to date with `main`.

## Requirements for contributions

- **Swift 6 language mode.** Code must compile without warnings, strict
  concurrency checks included. Don't silence them with `@unchecked Sendable` or
  `nonisolated(unsafe)` without a comment explaining why it's safe.
- **macOS 13 or later.** Code that needs a newer macOS uses `#available` checks.
- **Follow the existing style.** Match the surrounding code: naming, file layout,
  and doc comments on types and non-obvious functions.
- **No new dependencies** without discussing them in an issue first.
- **Security-sensitive code** (running scripts, opening URLs, the local
  notification server, tokens) needs a note in the pull request on why the change
  is safe.
- Contributions are released under the project's [MIT License](LICENSE).

## Tests

**Every new feature and every bug fix comes with tests** that cover it: a bug fix
with a test that fails without the fix.

- Tests use XCTest and live in `Tests/ntfy-macosTests/`.
- Run them with `make test` or `swift test`.
- `make coverage` runs the tests with coverage and prints a per-file report.

CI enforces minimum coverage: 85% of lines overall, and for **every file** at
least 75% of lines, branches and functions. A pull request that adds untested
code fails the build. Keep tests deterministic: wait for conditions rather than
for fixed delays, and inject clocks, file paths or system services when needed.

## Building

```bash
swift build            # debug build
make build             # same, through the Makefile
./build-app.sh         # app bundle in .build/release/ntfy-macos.app
```

You need macOS 13 or later and Xcode 16 or later (Swift 6). See
[ARCHITECTURE.md](ARCHITECTURE.md) for an overview of the code.
