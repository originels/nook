#!/usr/bin/env bash
# Publishes the project as one new commit on the public repository.
# Usage: sync_public.sh ["commit message"]   (default: "Nook <version>")
# The history already there is kept: never force-push from here.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PUBLIC_REMOTE="${NOOK_PUBLIC_REMOTE:-https://github.com/originels/nook.git}"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$REPO_ROOT/apps/mac/Resources/Info.plist")"
MESSAGE="${1:-Nook $VERSION}"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

echo "→ Staging clean public Nook snapshot..."
mkdir -p "$STAGE/apps" "$STAGE/scripts" "$STAGE/docs" "$STAGE/.github"

cp "$REPO_ROOT/README.md" "$STAGE/"
cp "$REPO_ROOT/CONTRIBUTING.md" "$STAGE/"
cp "$REPO_ROOT/CLAUDE.md" "$STAGE/"
cp "$REPO_ROOT/LICENSE" "$STAGE/"
cp "$REPO_ROOT/THIRD_PARTY.md" "$STAGE/"
cp "$REPO_ROOT/.gitignore" "$STAGE/"
rsync -a --exclude 'build/' --exclude '.DS_Store' --exclude 'xcuserdata/' "$REPO_ROOT/apps/mac" "$STAGE/apps/"
rsync -a --exclude '.DS_Store' "$REPO_ROOT/docs/" "$STAGE/docs/"
rsync -a --exclude '.DS_Store' "$REPO_ROOT/scripts/" "$STAGE/scripts/"
rsync -a --exclude '.DS_Store' "$REPO_ROOT/.github/" "$STAGE/.github/"
chmod +x "$STAGE/scripts/"*.sh "$STAGE/docs/install.sh" 2>/dev/null || true

# Safety scan before pushing anything public
echo "→ Running pre-publish privacy & identifier audit..."
if rg -n -i "fr\.louisraille|louis-cfm|raillelouis|/Users/mark|/Users/louis|SAVE_DATA|256AUJ9555|kibo\." \
  "$STAGE/apps" "$STAGE/scripts/build_app.sh" "$STAGE/scripts/package_release.sh" "$STAGE/scripts/release.sh" "$STAGE/.github" "$STAGE/CLAUDE.md" "$STAGE/CONTRIBUTING.md"; then
  echo "error: sensitive or legacy identifier found in staged public files!" >&2
  exit 1
fi

# Take the public history, and put the staged files on top of it.
HISTORY="$(mktemp -d)"
trap 'rm -rf "$STAGE" "$HISTORY"' EXIT
git clone -q --no-tags --single-branch --branch main "$PUBLIC_REMOTE" "$HISTORY/nook"
mv "$HISTORY/nook/.git" "$STAGE/.git"

cd "$STAGE"
git config user.name "${GIT_PUBLIC_NAME:-originels}"
git config user.email "${GIT_PUBLIC_EMAIL:-originels@users.noreply.github.com}"
git add -A
if git diff --cached --quiet; then
  echo "✓ Nothing new to publish"
  exit 0
fi
git commit -q -m "$MESSAGE"
git push origin main

echo "✓ \"$MESSAGE\" pushed to $PUBLIC_REMOTE"
