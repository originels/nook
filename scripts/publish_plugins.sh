#!/usr/bin/env bash
# Builds the signed list of plugin versions for GitHub.
#
#   bash scripts/publish_plugins.sh              builds dist/plugins/ and checks the signature
#   bash scripts/publish_plugins.sh --release    then publishes it as a GitHub release "plugins-<date>"
#
# One folder per plugin version in plugins/<id>/:
#   plugin.json   {"version": "1.1", "minNook": "0.25.0", "notes": {"fr": "…", "en": "…"}}
#   files/        optional: what this version brings (data, sounds, models…), zipped as <id>-<version>.zip
#
# plugins.json lists every version with its zip's SHA-256, and plugins.json.sig is its signature,
# made with Nook's update key from the macOS Keychain (scripts/update_key.swift): the private key is
# never printed, written to disk or put in git. Nook installs nothing whose signature doesn't match.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/plugins"
OUT="$ROOT/dist/plugins"
REPO="originels/nook"

[ -d "$SRC" ] || { echo "error: no plugins/ folder" >&2; exit 1; }
rm -rf "$OUT"
mkdir -p "$OUT"

entries=()
for dir in "$SRC"/*/; do
  id="$(basename "$dir")"
  meta="$dir/plugin.json"
  [ -f "$meta" ] || continue
  version="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["version"])' "$meta")"
  archive="" sha="" size=""
  if [ -d "$dir/files" ]; then
    archive="$id-$version.zip"
    ditto -c -k --norsrc --noextattr "$dir/files" "$OUT/$archive"
    sha="$(shasum -a 256 "$OUT/$archive" | cut -d' ' -f1)"
    size="$(( $(stat -f%z "$OUT/$archive") / 1024 ))"
  fi
  entries+=("$(python3 - "$meta" "$id" "$archive" "$sha" "$size" <<'PY'
import json, sys
meta, pid, archive, sha, size = sys.argv[1:6]
m = json.load(open(meta))
e = {"id": pid, "version": m["version"]}
for k in ("minNook", "notes"):
    if k in m: e[k] = m[k]
if archive:
    e.update(archive=archive, sha256=sha, sizeKB=int(size))
print(json.dumps(e, ensure_ascii=False))
PY
)")
  echo "· $id $version${archive:+ ($archive)}"
done

[ ${#entries[@]} -gt 0 ] || { echo "error: no plugin.json in plugins/*/" >&2; exit 1; }

DATE="$(date -u +%Y-%m-%d)"
printf '%s\n' "${entries[@]}" | python3 -c '
import json, sys
plugins = [json.loads(l) for l in sys.stdin if l.strip()]
json.dump({"format": 1, "published": sys.argv[1], "plugins": plugins}, open(sys.argv[2], "w"), ensure_ascii=False, indent=1)
' "$DATE" "$OUT/plugins.json"

swift "$ROOT/scripts/update_key.swift" sign "$OUT/plugins.json" > "$OUT/plugins.json.sig"
swift "$ROOT/scripts/update_key.swift" verify "$OUT/plugins.json" "$OUT/plugins.json.sig" >/dev/null
echo "✓ Signed: $OUT/plugins.json (${#entries[@]} plugins)"

if [ "${1:-}" = "--release" ]; then
  TAG="plugins-$DATE"
  # --latest=false: the "Latest" release stays Nook itself (install.sh and the site link to it).
  gh release create "$TAG" "$OUT"/* --repo "$REPO" --title "Plugins $DATE" --latest=false \
    --notes "Plugin versions for Nook, signed with Nook's update key."
  echo "✓ Published: $TAG"
else
  echo "To publish: bash scripts/publish_plugins.sh --release"
fi
