# Security Policy

## Supported versions

Only the latest release receives security fixes. Update with
`brew upgrade ntfy-macos`, or download the latest release from
[GitHub](https://github.com/laurentftech/ntfy-macos/releases/latest).

## Reporting a vulnerability

Please report vulnerabilities privately, through
[GitHub's private vulnerability reporting](https://github.com/laurentftech/ntfy-macos/security/advisories/new),
not in a public issue.

Include what you found, the steps to reproduce it, the version of ntfy-macos
and of macOS, and the impact you expect. You should get an answer within a
week. Once a fix is released, the advisory is published with credit to you,
unless you prefer otherwise.

The threat model, the trust boundaries and the known limits are described in
the [assurance case](docs/ASSURANCE_CASE.md).

## Verifying a release

Releases after v1.6.1 are signed. The release workflow signs a build provenance
attestation with [Sigstore](https://www.sigstore.dev), for the archive, its
SBOM and the license. There is no key to download: the signing certificate is
issued to the workflow for that one run, and the signature is recorded in a
public log.

With the [GitHub CLI](https://cli.github.com), check that a file was built from
this repository, by its release workflow, from the tag of that version:

```bash
VERSION=vX.Y.Z   # the release you downloaded
gh attestation verify "ntfy-macos-$VERSION.tar.gz" \
  --repo laurentftech/ntfy-macos \
  --signer-workflow laurentftech/ntfy-macos/.github/workflows/release.yml \
  --source-ref "refs/tags/$VERSION"
```

The command fails if the file was changed after the build, or if anything other
than that workflow produced it. The author of a release is therefore the
workflow, never a person's computer; only the maintainer can push the tag that
starts it (see [GOVERNANCE.md](GOVERNANCE.md)).

To verify offline, add `--bundle ntfy-macos-$VERSION.tar.gz.sigstore.json`, with
the bundle attached to the release.

Homebrew checks the archive against the SHA-256 in the formula. The app itself is
signed ad hoc, not with an Apple Developer ID, so `codesign` and Gatekeeper
can't tell you who built it: use the command above. The formula signs the app
again after adding the Mac's own alert sounds, so verify the archive, not the
installed app.

## Dependencies

- **Selection**: the app depends on one package,
  [Yams](https://github.com/jpsim/Yams), to read YAML. A new dependency must be
  discussed in an issue first; it needs an active upstream, a license compatible
  with MIT, and a purpose the system frameworks don't cover.
- **Obtaining**: Swift Package Manager downloads dependencies over HTTPS from
  their own repositories. `Package.resolved` pins the exact commit. GitHub
  Actions are pinned by commit too.
- **Tracking**: Dependabot opens weekly update pull requests and alerts on known
  vulnerabilities. Every release comes with an SBOM
  (`ntfy-macos-vX.Y.Z.spdx.json`).

### Vulnerabilities and licenses in dependencies

- Pull requests are checked by GitHub's dependency review. A change that adds a
  dependency with a known vulnerability of **moderate severity or higher**, or
  with a license outside the allowed list in
  [`dependency-review.yml`](.github/workflows/dependency-review.yml), fails. Socket
  and SafeDep also look for malicious packages.
- An open alert of **high or critical** severity is fixed within 14 days, others
  within 60 days.
- No release is published with an open alert of moderate severity or higher, or
  with a dependency under a license that isn't allowed.
- A vulnerability that doesn't affect ntfy-macos may be dismissed. The reason is
  recorded in the alert, and published as a VEX statement with the next release.

### Findings in our own code

CodeQL analyzes the code on every pull request, and the compiler's warnings are
errors.

- A pull request that adds a finding of **medium** security severity or higher,
  or a finding of level **error**, isn't merged.
- A finding already on `main` is fixed within 14 days if it is high or critical,
  60 days otherwise, and before the next release if it is medium or higher.
- A false positive is dismissed with its reason, in the alert.

## Secrets and credentials

**Users' tokens** are kept in the macOS Keychain (`ntfy-macos auth add` or the
Settings window). They can also be written in the config file, which is less
safe.

**The project's secrets** are GitHub Actions secrets of the repository:

| Secret | Used for |
|--------|----------|
| `TAP_GITHUB_TOKEN` | Pushing the new formula to the Homebrew tap at each release |
| `NTFY_RELEASE_TOPIC` | The private topic told about each release |

- **Storing**: only in GitHub Actions secrets, never in the repository, in a log or
  in an issue.
- **Access**: only the release workflow reads them, and it only runs for tags on
  `main`. Pull requests from forks get none. Everything else uses the
  short-lived `GITHUB_TOKEN`, read-only by default, and Sigstore's keyless signing.
- **Scope**: `TAP_GITHUB_TOKEN` must be a fine-grained token that can only write the
  contents of the tap repository.
- **Rotating**: at least once a year, and at once if a secret may have leaked or
  someone with access leaves. The old one is revoked at the same time.
