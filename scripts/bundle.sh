#!/usr/bin/env bash
# bundle.sh  -  package every folder under variants/ as a standalone download.
#
#   scripts/bundle.sh v1.2.3 [outdir]      (outdir defaults to ./dist)
#
# Writes semantius-<variant>-<version>.tar.gz and .zip, each unpacking to
# <variant>/. Run by .github/workflows/release.yml.
#
# Packages what is COMMITTED at HEAD, never the working folder: a variant folder
# on an operator's machine also holds their .env, with their passwords.
set -euo pipefail
cd "$(dirname "$0")/.."

die() { printf 'bundle: %s\n' "$*" >&2; exit 1; }

VERSION="${1:-}"
[ -n "$VERSION" ] || die "usage: scripts/bundle.sh vX.Y.Z [outdir]"
command -v zip >/dev/null 2>&1 || die "zip not found"

mkdir -p "${2:-dist}"
OUT="$(cd "${2:-dist}" && pwd)"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# Archived from the repository root, not as HEAD:variants/<name>, so the root
# .gitattributes applies and the .cmd files keep the CRLF that cmd.exe wants.
git archive HEAD variants LICENSE | tar -x -C "$STAGE"

for dir in "$STAGE"/variants/*/; do
  name="$(basename "$dir")"
  cp "$STAGE/LICENSE" "$dir"

  # ../../docs/… exists in a clone but not in a bundle: link to the same file on
  # GitHub, at the version this bundle was cut from.
  sed -i "s#](\.\./\.\./#](https://github.com/semantius/semantius-self-hosted/blob/$VERSION/#g" "$dir/README.md"

  base="semantius-$name-$VERSION"
  rm -f "$OUT/$base.tar.gz" "$OUT/$base.zip"
  tar -C "$STAGE/variants" --owner=0 --group=0 --numeric-owner -czf "$OUT/$base.tar.gz" "$name"
  (cd "$STAGE/variants" && zip -qr "$OUT/$base.zip" "$name")
  echo "$base.tar.gz  $base.zip"
done
