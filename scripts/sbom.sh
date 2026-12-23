#!/bin/bash
# SPDX-FileCopyrightText: 2026 The ntfy-macos contributors
# SPDX-License-Identifier: MIT
#
# Prints an SPDX 2.3 SBOM of the app, from the versions pinned in Package.resolved.
#
#   scripts/sbom.sh <version> [archive]
#
# With an archive, its SHA-256 is recorded.
set -euo pipefail

VERSION="${1:?Usage: sbom.sh <version> [archive]}"
ARCHIVE="${2:-}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct)}"
SHA256=""
if [ -n "$ARCHIVE" ]; then
    SHA256="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
fi

# Every dependency needs its license here, so that a new one can't slip in unnoticed
jq --arg version "${VERSION#v}" --arg created "$(date -u -r "$EPOCH" +%Y-%m-%dT%H:%M:%SZ)" \
    --arg sha256 "$SHA256" --argjson licenses '{"yams": "MIT"}' '
  "https://github.com/laurentftech/ntfy-macos" as $home
  | [.pins[] | {
      SPDXID: "SPDXRef-Package-\(.identity)",
      name: .identity,
      versionInfo: .state.version,
      downloadLocation: "git+\(.location)@\(.state.revision)",
      filesAnalyzed: false,
      licenseConcluded: ($licenses[.identity] // error("no license recorded in sbom.sh for \(.identity)")),
      licenseDeclared: $licenses[.identity],
      copyrightText: "NOASSERTION",
      externalRefs: [{
        referenceCategory: "PACKAGE-MANAGER",
        referenceType: "purl",
        referenceLocator: "pkg:swift/\(.location | sub("^https://"; "") | sub("\\.git$"; ""))@\(.state.version)"
      }]
    }] as $dependencies
  | {
      spdxVersion: "SPDX-2.3",
      dataLicense: "CC0-1.0",
      SPDXID: "SPDXRef-DOCUMENT",
      name: "ntfy-macos-\($version)",
      documentNamespace: "\($home)/releases/download/v\($version)/ntfy-macos-v\($version).spdx.json",
      creationInfo: { created: $created, creators: ["Tool: ntfy-macos-sbom.sh"] },
      packages: ([{
        SPDXID: "SPDXRef-Package-ntfy-macos",
        name: "ntfy-macos",
        versionInfo: $version,
        primaryPackagePurpose: "APPLICATION",
        downloadLocation: "\($home)/releases/download/v\($version)/ntfy-macos-v\($version).tar.gz",
        filesAnalyzed: false,
        licenseConcluded: "NOASSERTION",
        licenseDeclared: "MIT",
        copyrightText: "NOASSERTION"
      } + (if $sha256 == "" then {} else {checksums: [{algorithm: "SHA256", checksumValue: $sha256}]} end)] + $dependencies),
      relationships: ([{
        spdxElementId: "SPDXRef-DOCUMENT",
        relationshipType: "DESCRIBES",
        relatedSpdxElement: "SPDXRef-Package-ntfy-macos"
      }] + [$dependencies[] | {
        spdxElementId: "SPDXRef-Package-ntfy-macos",
        relationshipType: "DEPENDS_ON",
        relatedSpdxElement: .SPDXID
      }])
    }' "$ROOT/Package.resolved"
