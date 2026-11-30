#!/bin/zsh
# Copies the lesson puzzle packs and the engine golden fixtures from the web repo at a pinned
# commit. Reads from git objects, so the web checkout's working tree does not matter.
#
#   scripts/sync-puzzles.sh <web repo> <commit>
#
# The daily pool and the daily schedule are never bundled: the daily puzzle comes from the
# server, and shipping the pool would ship every future answer.
set -euo pipefail

WEB_REPO="${1:?usage: scripts/sync-puzzles.sh <web repo> <commit>}"
COMMIT="${2:?usage: scripts/sync-puzzles.sh <web repo> <commit>}"
ROOT="${0:A:h:h}"

PACKS_SRC="square-off-app/server/src/puzzles/packs"
GOLDEN_SRC="square-off-app/server/tests/fixtures/engine_golden"
PACKS_DST="$ROOT/Packages/SquareOffKit/Sources/SquareOffCore/Resources/Puzzles"
GOLDEN_DST="$ROOT/Packages/SquareOffKit/Tests/SquareOffCoreTests/Fixtures/engine_golden"

SHA=$(git -C "$WEB_REPO" rev-parse --short=7 "$COMMIT^{commit}")

mkdir -p "$PACKS_DST" "$GOLDEN_DST"
rm -f "$PACKS_DST"/*.json(N) "$GOLDEN_DST"/*.json(N)

packs=()
for file in $(git -C "$WEB_REPO" ls-tree --name-only "$SHA" "$PACKS_SRC/" | sort); do
  name="${file:t}"
  kind=$(git -C "$WEB_REPO" show "$SHA:$file" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("kind", ""))')
  if [[ "$kind" != "lesson" ]]; then
    echo "skip  $name (not a lesson pack)"
    continue
  fi
  git -C "$WEB_REPO" show "$SHA:$file" > "$PACKS_DST/$name"
  packs+=("$name")
  echo "pack  $name"
done

for file in $(git -C "$WEB_REPO" ls-tree --name-only "$SHA" "$GOLDEN_SRC/" | sort); do
  git -C "$WEB_REPO" show "$SHA:$file" > "$GOLDEN_DST/${file:t}"
  echo "gold  ${file:t}"
done

python3 - "$PACKS_DST/manifest.json" "$SHA" "${packs[@]}" <<'PY'
import json, sys
path, sha, *packs = sys.argv[1:]
with open(path, "w") as out:
    json.dump({"source_commit": sha, "packs": packs}, out, indent=2)
    out.write("\n")
PY

echo "pinned to $SHA: ${#packs[@]} packs"
