#!/usr/bin/env bash
# release.sh  -  cut a release: bump the version, tag it, push the tag.
#
#   ./release.sh v1.2.3              check, show the plan, ask, then do it
#   ./release.sh v1.3.0-rc.1         a pre-release
#   ./release.sh v1.2.3 --dry-run    check and show the plan, then stop
#   ./release.sh v1.2.3 -y           skip the prompt
#
# Pushing the tag is the entire trigger: .github/workflows/release.yml then
# bundles each folder under variants/ and creates the GitHub Release.
#
# The version is this repository's own. It does not pin the images, which have
# their own versions and default to `latest` in templates/.env.example.
#
# The checks rebuild variants/ (what ./build.sh does), --dry-run included.
set -euo pipefail
cd "$(dirname "$0")"

die() { printf 'release: %s\n' "$*" >&2; exit 1; }

USAGE="usage: ./release.sh vX.Y.Z[-pre] [-y] [--dry-run]"
VERSION=""; ASSUME_YES=0; DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    -h|--help) echo "$USAGE"; exit 0 ;;
    -y|--yes)  ASSUME_YES=1 ;;
    --dry-run) DRY_RUN=1 ;;
    -*)        die "unknown option: $arg" ;;
    *)         [ -z "$VERSION" ] || die "$USAGE"; VERSION="$arg" ;;
  esac
done
[ -n "$VERSION" ] || die "$USAGE"

# The same grammar the workflow enforces, refused here before a tag exists.
[[ "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]] \
  || die "version must look like v1.2.3 or v1.2.3-rc.1 (got '$VERSION')"
CORE="${VERSION#v}"; CORE="${CORE%%-*}"

command -v node >/dev/null 2>&1 || die "node not found - install Node.js (>=18)"
command -v npm  >/dev/null 2>&1 || die "npm not found - install Node.js (>=18)"

# --- the tag must point at a clean commit the remote has ---------------------
git fetch --quiet --tags origin

BRANCH="$(git rev-parse --abbrev-ref HEAD)"
[ "$BRANCH" != "HEAD" ] || die "detached HEAD - check out a branch first"
git diff --quiet && git diff --cached --quiet \
  || die "uncommitted changes to tracked files - commit or stash first"
UPSTREAM="$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null)" \
  || die "branch '$BRANCH' has no upstream - push it first"
[ "$(git rev-parse HEAD)" = "$(git rev-parse '@{u}')" ] \
  || die "HEAD differs from $UPSTREAM - push/pull first"

if git rev-parse -q --verify "refs/tags/$VERSION" >/dev/null; then
  die "tag $VERSION already exists locally"
fi
if [ -n "$(git ls-remote --tags origin "refs/tags/$VERSION")" ]; then
  die "tag $VERSION already exists on origin"
fi

# --- variants/ is generated and committed; a release must not ship it stale ---
echo "release: rebuilding variants/ to check it is current..."
./build.sh >/dev/null || die "build failed - run ./build.sh to see why"
# Only the folders the build writes: one left over from a renamed variant holds an
# operator's .env, not a release.
GENERATED=(templates/variants/*/)
DRIFT="$(git status --porcelain -- "${GENERATED[@]#templates/}")"
[ -z "$DRIFT" ] || die "variants/ did not match templates/ and has been rebuilt - review and commit:
$DRIFT"

# --- plan ----------------------------------------------------------------------
CURRENT="$(node -p "require('./package.json').version")"
PREVIOUS="$(git tag --list 'v*' --sort=-creatordate | head -1)"

printf '\n  release    %s%s\n  commit     %s  %s\n  branch     %s (in sync with %s)\n  version    package.json %s -> %s\n  previous   %s\n\n' \
  "$VERSION" "$([[ "$VERSION" != *-* ]] || printf '  (pre-release)')" \
  "$(git rev-parse --short HEAD)" "$(git log -1 --format=%s)" \
  "$BRANCH" "$UPSTREAM" "$CURRENT" "$CORE" "${PREVIOUS:-none, this is the first release}"
[ "$BRANCH" = main ] || printf "  WARNING: releasing from '%s', not from 'main'\n\n" "$BRANCH"

if [ "$DRY_RUN" -eq 1 ]; then
  echo "dry run - nothing tagged or pushed"
  exit 0
fi
if [ "$ASSUME_YES" -eq 0 ]; then
  [ -t 0 ] || die "no terminal to confirm on - pass -y"
  read -r -p "proceed? [y/N] " reply
  case "$reply" in y|Y|yes|YES) ;; *) die "aborted" ;; esac
fi

# --- bump, tag, push -------------------------------------------------------------
# A pre-release bumps to the core version, which is what the workflow compares.
if [ "$CURRENT" != "$CORE" ]; then
  npm version "$CORE" --no-git-tag-version --ignore-scripts >/dev/null
  git commit -q -m "chore(release): $VERSION" -- package.json package-lock.json
  echo "bumped package.json to $CORE"
fi

# Signed when a key is configured; a key that turns out unusable degrades to an
# annotated tag and says so.
if [ -n "$(git config user.signingkey || true)" ] && git tag -s "$VERSION" -m "Release $VERSION" 2>/dev/null; then
  echo "tagged $VERSION (signed)"
else
  git tag --no-sign -a "$VERSION" -m "Release $VERSION"
  echo "tagged $VERSION (annotated, not signed)"
fi

# One atomic push: the remote gets the bump and the tag together, or neither.
git push --atomic origin "$BRANCH" "refs/tags/$VERSION" \
  || die "push failed; the tag (and any version bump) exist only locally. Retry with:
  git push --atomic origin $BRANCH refs/tags/$VERSION"

REPO="$(git remote get-url origin | sed -E 's#^(git@github\.com:|https://github\.com/)##; s#\.git$##')"
printf '\npushed %s - the workflow is building the release:\n  actions  https://github.com/%s/actions/workflows/release.yml\n  release  https://github.com/%s/releases/tag/%s\n' \
  "$VERSION" "$REPO" "$REPO" "$VERSION"
