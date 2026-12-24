# Contributing to ntfy-macos

Thanks for helping! Bug reports, feature ideas and pull requests are all welcome.

Everyone taking part follows the [code of conduct](CODE_OF_CONDUCT.md).
[GOVERNANCE.md](GOVERNANCE.md) says who decides, and [ROADMAP.md](ROADMAP.md) what
is planned.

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
5. Sign off your commits with `git commit -s` (see [Sign-off](#sign-off)).
6. Open a pull request against `main` that explains what changes and why, and
   links the issue it addresses.

A pull request is merged once its checks are green and the maintainer has reviewed
the change (see [Code review](#code-review)). The branch must be up to date with `main`.

## Requirements for contributions

- **Swift 6 language mode.** Code must compile without warnings, strict
  concurrency checks included. Don't silence them with `@unchecked Sendable` or
  `nonisolated(unsafe)` without a comment explaining why it's safe.
- **macOS 13 or later.** Code that needs a newer macOS uses `#available` checks.
- **Follow the style guide.** Swift code follows the
  [Swift API Design Guidelines](https://www.swift.org/documentation/api-design-guidelines/)
  and the format set in [`.swift-format`](.swift-format). Run `make format` before
  you commit; `make lint` checks what CI checks. Add doc comments to types and
  non-obvious functions.
- **License header.** Every source file and script starts with the two SPDX lines
  the others have; `make lint` checks them too.
- **No new dependencies** without discussing them in an issue first.
- **Security-sensitive code** (running scripts, opening URLs, the local
  notification server, tokens) needs a note in the pull request on why the change
  is safe.
- Contributions are released under the project's [MIT License](LICENSE).

## Sign-off

Every commit needs a `Signed-off-by` line with your name and email. It certifies
that you have the right to submit the change under the project's license, as
stated in the [Developer Certificate of Origin](https://developercertificate.org/).

`git commit -s` adds the line. For commits you have already made:

```bash
git rebase --signoff origin/main
```

The **DCO** check fails if a commit has no such line. Only merge commits and
Dependabot's pull requests are exempt.

## Code review

The maintainer reviews every pull request from other people before merging it, on
GitHub. A review checks that:

- the change does what the pull request says, and fits the [roadmap](ROADMAP.md);
- its tests would fail without the change;
- the code is readable, and follows the requirements above;
- a new input, action, URL or script path respects the boundaries in the
  [assurance case](docs/ASSURANCE_CASE.md), which is updated if they change;
- the README and [ARCHITECTURE.md](ARCHITECTURE.md) are still right.

To be accepted, a change needs green checks, every review comment resolved, and
the maintainer's approval. The maintainer's own changes go through a pull request
and the same checks, but have no second reviewer while there is only one
maintainer.

## Tests

**Every new feature and every bug fix comes with tests** that cover it: a bug fix
with a test that fails without the fix.

- Tests use XCTest and live in `Tests/ntfy-macosTests/`.
- Run them with `make test` or `swift test`.
- `make coverage` runs the tests with coverage and prints a per-file report.

CI enforces minimum coverage: overall, 90% of lines and 85% of branches and
functions, and for **every file** at least 80% of lines, branches and
functions. Each run keeps the llvm-cov export as its `coverage-data`
artifact, to see which regions the tests miss. A pull request that adds untested
code fails the build. Keep tests deterministic: wait for conditions rather than
for fixed delays, and inject clocks, file paths or system services when needed.

## Building

```bash
swift build            # debug build
make build             # same, through the Makefile
./build-app.sh         # app bundle in .build/release/ntfy-macos.app
```

The release build is reproducible: built twice from the same commit, at the same
path, with the same macOS and Xcode, it gives the same archive byte for byte.
`scripts/check-reproducible.sh` checks it, and CI runs it on `main`.

You need macOS 13 or later and Xcode 16 or later (Swift 6). See
[ARCHITECTURE.md](ARCHITECTURE.md) for an overview of the code.
