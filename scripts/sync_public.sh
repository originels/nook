#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PUBLIC_REMOTE="${1:-https://github.com/originels/nook.git}"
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

cd "$STAGE"
git init -q -b main
git config user.name "${GIT_PUBLIC_NAME:-originels}"
git config user.email "${GIT_PUBLIC_EMAIL:-originels@users.noreply.github.com}"
git add -A
git commit -q -m "Nook public release snapshot"
git remote add origin "$PUBLIC_REMOTE"
git push -u origin main --force

echo "✓ Clean public snapshot pushed to $PUBLIC_REMOTE"
