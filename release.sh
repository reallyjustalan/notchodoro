#!/usr/bin/env bash
# Publishes a new Notchodoro version end to end:
#   bump Info.plist → build universal zip → commit + tag + push → GitHub Release → update Homebrew cask → verify.
#
#   ./release.sh 1.1                      # release v1.1 with auto-generated notes
#   ./release.sh 1.1 --notes "Fixed X"    # custom release notes
#   ./release.sh 1.1 --dry-run            # check + build only; changes nothing (Info.plist is restored)
#
# Needs: gh (logged in, push access to reallyjustalan/notchodoro + reallyjustalan/homebrew-tap), brew, Xcode CLT.
# Safe to re-run after a failure: finished steps are detected and skipped.
set -euo pipefail
cd "$(dirname "$0")"

REPO="reallyjustalan/notchodoro"
TAP_REPO="reallyjustalan/homebrew-tap"
CASK="Casks/notchodoro.rb"
PLIST="Resources/Info.plist"

die() { echo "error: $*" >&2; exit 1; }
step() { echo; echo "==> $*"; }

# --- args ---
VERSION="${1:-}"; shift || true
NOTES=""; DRY=0
while [[ $# -gt 0 ]]; do
    case "$1" in
    --notes) NOTES="${2:?--notes needs text}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    *) die "unknown option: $1" ;;
    esac
done
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+){1,2}$ ]] || die "usage: ./release.sh <version like 1.1 or 1.1.0> [--notes \"...\"] [--dry-run]"
TAG="v$VERSION"
ZIP="build/Notchodoro-$VERSION.zip"
pb() { /usr/libexec/PlistBuddy -c "$1" "$PLIST"; }

# --- preflight ---
step "Preflight"
command -v gh >/dev/null || die "gh not installed"
command -v brew >/dev/null || die "brew not installed"
gh auth status >/dev/null 2>&1 || die "gh not logged in (run: gh auth login)"
[[ "$(git branch --show-current)" == "main" ]] || die "not on main"
git fetch -q origin
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || die "main is not in sync with origin/main (pull/push first)"

CURRENT="$(pb 'Print :CFBundleShortVersionString')"
BUILD_NUM="$(pb 'Print :CFBundleVersion')"
RESUME=0
if [[ "$CURRENT" == "$VERSION" ]] && git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    # Bumped + tagged by an earlier run. Only resume if that run didn't finish (cask not updated yet);
    # never rebuild/re-upload a version users can already install.
    CASK_VERSION="$(gh api "repos/$TAP_REPO/contents/$CASK" -H "Accept: application/vnd.github.raw" \
        | sed -nE 's/^  version "(.*)"/\1/p')"
    [[ -n "$CASK_VERSION" ]] || die "couldn't read the cask version from $TAP_REPO"
    [[ "$CASK_VERSION" != "$VERSION" ]] || die "$VERSION is already released (cask is at $VERSION); pick a newer version"
    RESUME=1
    echo "Resuming: $TAG already committed and tagged; cask still at $CASK_VERSION."
else
    [[ -z "$(git status --porcelain)" ]] || die "working tree not clean; commit or stash first"
    newest="$(printf '%s\n%s\n' "$CURRENT" "$VERSION" | sort -V | tail -1)"
    [[ "$VERSION" != "$CURRENT" && "$newest" == "$VERSION" ]] || die "version $VERSION must be greater than current $CURRENT"
    git rev-parse -q --verify "refs/tags/$TAG" >/dev/null && die "tag $TAG already exists"
fi
echo "Current: $CURRENT (build $BUILD_NUM) → releasing $VERSION"

# --- bump + build ---
if [[ $RESUME == 0 ]]; then
    step "Bump $PLIST"
    pb "Set :CFBundleShortVersionString $VERSION"
    pb "Set :CFBundleVersion $((BUILD_NUM + 1))"
fi
step "Build"
if ! ./build.sh --release; then
    [[ $RESUME == 0 ]] && git checkout -- "$PLIST"
    die "build failed (Info.plist restored)"
fi
[[ -f "$ZIP" ]] || die "expected $ZIP"
SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"

if [[ $DRY == 1 ]]; then
    git checkout -- "$PLIST"
    step "Dry run OK — built $ZIP (sha256 $SHA). Nothing committed or published; Info.plist restored."
    exit 0
fi

# --- commit + tag ---
if [[ $RESUME == 0 ]]; then
    step "Commit + tag $TAG"
    git commit -qm "Release $TAG" -- "$PLIST"
    git tag -a "$TAG" -m "Notchodoro $VERSION"
fi
git push -q origin main
git push -q origin "$TAG"

# --- GitHub release ---
step "GitHub release"
if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
    # Re-run: make sure the uploaded zip is the one we just built.
    gh release upload "$TAG" "$ZIP" -R "$REPO" --clobber
else
    args=(--title "Notchodoro $VERSION")
    if [[ -n "$NOTES" ]]; then args+=(--notes "$NOTES"); else args+=(--generate-notes); fi
    gh release create "$TAG" "$ZIP" -R "$REPO" "${args[@]}"
fi

# Verify the published asset matches what we built.
URL="https://github.com/$REPO/releases/download/$TAG/Notchodoro-$VERSION.zip"
REMOTE_SHA="$(curl -fsSL "$URL" | shasum -a 256 | cut -d' ' -f1)"
[[ "$REMOTE_SHA" == "$SHA" ]] || die "uploaded zip sha256 $REMOTE_SHA != built $SHA"
echo "Asset verified: $URL"

# --- Homebrew cask ---
step "Update $TAP_REPO/$CASK"
TAP_DIR="$(mktemp -d)/homebrew-tap"
gh repo clone "$TAP_REPO" "$TAP_DIR" -- -q
sed -i '' -E "s/^  version \".*\"/  version \"$VERSION\"/; s/^  sha256 \".*\"/  sha256 \"$SHA\"/" "$TAP_DIR/$CASK"
grep -q "version \"$VERSION\"" "$TAP_DIR/$CASK" && grep -q "sha256 \"$SHA\"" "$TAP_DIR/$CASK" || die "failed to update $CASK"
if [[ -n "$(git -C "$TAP_DIR" status --porcelain)" ]]; then
    git -C "$TAP_DIR" -c user.name="$(git config user.name)" -c user.email="$(git config user.email)" \
        commit -qam "notchodoro $VERSION"
    git -C "$TAP_DIR" push -q
    echo "Cask updated."
else
    echo "Cask already at $VERSION."
fi

# --- verify via brew ---
step "Verify with brew"
brew trust --tap "${TAP_REPO/homebrew-/}" >/dev/null 2>&1 || true
# GitHub can take a little while to serve the pushed cask; retry before giving up.
INFO=""
for attempt in 1 2 3 4 5 6; do
    brew update >/dev/null 2>&1 || true
    INFO="$(brew info --cask "${TAP_REPO/homebrew-/}/notchodoro" 2>/dev/null | grep -v '^Warning' | head -1)"
    [[ "$INFO" == *"$VERSION"* ]] && break
    echo "brew still sees an old version (attempt $attempt); waiting…"
    sleep 10
done
echo "$INFO"
[[ "$INFO" == *"$VERSION"* ]] || die "brew still reports an old version after a minute: $INFO (the release is published; re-run to verify)"
brew audit --cask --online "${TAP_REPO/homebrew-/}/notchodoro"

step "Released Notchodoro $VERSION"
echo "Users update with: brew upgrade --cask notchodoro"
