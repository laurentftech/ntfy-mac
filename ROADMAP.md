# Roadmap

What ntfy-macos intends to do, and not do, through December 2027. The app does
what it was written for, so the coming year is mostly maintenance. Dates are not
promised.

## Planned

- **Compatibility**: keep up with new macOS, Xcode and Swift releases, and with
  changes to the ntfy API.
- **Fixes**: bugs reported in the
  [issues](https://github.com/laurentftech/ntfy-macos/issues) come before new
  features.
- **Security**: fix vulnerabilities as described in [SECURITY.md](SECURITY.md),
  and keep dependencies up to date.
- **Quality**: keep test coverage above the CI minimums, and work towards the
  higher levels of the
  [OpenSSF Best Practices badge](https://www.bestpractices.dev/projects/18625).

Feature requests are welcome as issues. Small ones that fit the app's purpose,
receiving ntfy notifications on a Mac and acting on them, may be accepted.

## Not planned

- Versions for iOS, Windows or Linux: ntfy has its own mobile and web apps.
- An ntfy server: use [ntfy](https://ntfy.sh) itself.
- Telemetry or analytics of any kind.
- Letting a message choose the script to run: scripts only ever come from the
  local config.
