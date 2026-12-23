# Governance

ntfy-macos is a small project with a single maintainer. This page says who
decides what, and who can access what.

## Roles

| Role | Who | Responsibilities |
|------|-----|------------------|
| Maintainer | [@laurentftech](https://github.com/laurentftech) | Triages issues, reviews and merges pull requests, publishes releases, maintains the [Homebrew tap](https://github.com/laurentftech/homebrew-ntfy-macos), answers vulnerability and code of conduct reports, keeps the [roadmap](ROADMAP.md) |
| Contributor | Anyone who opens an issue or a pull request | Follows [CONTRIBUTING.md](CONTRIBUTING.md) and the [code of conduct](CODE_OF_CONDUCT.md) |

## Decisions

Changes are discussed in public, in GitHub issues and pull requests. The
maintainer makes the final decision and explains it there, in particular when
declining a proposal. Security reports are the exception: they stay private
until a fix is released (see [SECURITY.md](SECURITY.md)).

## Access to sensitive resources

| Resource | Who has access |
|----------|----------------|
| Administration of the `ntfy-macos` and `homebrew-ntfy-macos` repositories | @laurentftech |
| GitHub Actions secrets (listed in [SECURITY.md](SECURITY.md#secrets-and-credentials)) | @laurentftech, and the release workflow |
| Private vulnerability reports | @laurentftech |

This table is updated in the same week as any change of access.

## Granting access

Nobody gets write access by default: contributors work from forks. Before
giving someone write access, or any access listed above, the maintainer:

1. reviews their history of contributions to the project, and checks that the
   GitHub account is the one that made them;
2. checks that they agree to this page, the code of conduct and the security
   policy;
3. grants the lowest permission that covers the need;
4. records the change in the table above.

Access is removed when it is no longer needed.

## Changing this page

Through a pull request, like any other change.
