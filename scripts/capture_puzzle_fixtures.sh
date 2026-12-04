#!/bin/zsh
# Captures the puzzle routes from the local docker server as fixtures for SquareOffNetTests.
# Uses one fresh guest session and nothing else: no account is created or changed.
# The daily fixtures are rewritten at the end so no daily answer lands in this repo.
# Usage: scripts/capture_puzzle_fixtures.sh [https://localhost:8002/api]
set -euo pipefail
API=${1:-https://localhost:8002/api}
OUT=$(cd "$(dirname "$0")/.." && pwd)/Packages/SquareOffKit/Tests/SquareOffNetTests/Fixtures/puzzles
mkdir -p "$OUT"
C() { curl -sk -m 20 "$@"; }
save() { python3 -m json.tool > "$OUT/$1.json"; echo "  $1.json"; }
jsonkey() { python3 -c "import sys,json; print(json.load(sys.stdin)$1)"; }
post() { C -X POST "$API/$1" -H 'Content-Type: application/json' "${@:3}" -d "$2"; }

TODAY=$(date +%F)
NOW=$(date -u +%FT%TZ)

echo "catalogue, one puzzle, the daily without a session"
C "$API/puzzles/catalog" | save catalog
C "$API/puzzles/square-4x4-001" | save puzzle
DAILY=$(C "$API/puzzles/daily?date=$TODAY")
echo "$DAILY" | save daily_no_session
DAILY_ID=$(echo "$DAILY" | jsonkey '["puzzle"]["id"]')
DAILY_REV=$(echo "$DAILY" | jsonkey '["puzzle"]["revision"]')

echo "guest session"
GUEST_TOKEN=$(post create_guest '{"name":"Guest","color":"#0583D2"}' | jsonkey '["access_token"]')
G="Authorization: Bearer $GUEST_TOKEN"

echo "the daily before and after an attempt"
C "$API/puzzles/daily?date=$TODAY" -H "$G" | save daily_not_tried
post puzzles/attempts "{\"puzzle_id\":\"$DAILY_ID\",\"puzzle_revision\":$DAILY_REV,\"context\":\"daily\",\"puzzle_date\":\"$TODAY\",\"solved\":true,\"mistakes\":1,\"hints_used\":1,\"solution_shown\":false,\"duration_ms\":18250,\"first_move\":[3,4],\"client_time\":\"$NOW\",\"client_date\":\"$TODAY\"}" -H "$G" | save attempt_daily_response
C "$API/puzzles/daily?date=$TODAY" -H "$G" | save daily_solved

echo "a lesson attempt, a batch with one refusal, progress"
post puzzles/attempts "{\"puzzle_id\":\"square-4x4-001\",\"puzzle_revision\":1,\"context\":\"lesson\",\"solved\":true,\"mistakes\":0,\"hints_used\":0,\"solution_shown\":false,\"duration_ms\":4100,\"first_move\":[1,1],\"client_time\":\"$NOW\",\"client_date\":\"$TODAY\"}" -H "$G" | save attempt_lesson_response
post puzzles/attempts/batch "{\"attempts\":[{\"puzzle_id\":\"diamond-5x5-001\",\"puzzle_revision\":1,\"context\":\"lesson\",\"solved\":false,\"mistakes\":2,\"hints_used\":0,\"solution_shown\":true,\"duration_ms\":9000,\"first_move\":[0,0],\"client_time\":\"$NOW\"},{\"puzzle_id\":\"combo-5x5-001\",\"puzzle_revision\":7,\"context\":\"lesson\",\"solved\":true},{\"puzzle_id\":\"no-such-puzzle\",\"puzzle_revision\":1,\"context\":\"lesson\",\"solved\":true}],\"client_date\":\"$TODAY\"}" -H "$G" | save attempt_batch_response
C "$API/puzzles/progress?date=$TODAY" -H "$G" | save progress

echo "refusals"
C "$API/puzzles/no-such-puzzle" | save error_puzzle_not_found
C "$API/puzzles/daily?date=12/01/2026" | save error_invalid_date
C "$API/puzzles/daily?date=2020-01-01" | save error_daily_not_available
post puzzles/attempts '{"puzzle_id":"square-4x4-001","puzzle_revision":7,"context":"lesson","solved":true}' -H "$G" | save error_revision_mismatch
post puzzles/attempts "{\"puzzle_id\":\"square-4x4-001\",\"puzzle_revision\":1,\"context\":\"daily\",\"puzzle_date\":\"$TODAY\",\"solved\":true}" -H "$G" | save error_daily_mismatch
post puzzles/attempts "{\"puzzle_id\":\"square-4x4-001\",\"puzzle_revision\":1,\"context\":\"lesson\",\"puzzle_date\":\"$TODAY\",\"solved\":true}" -H "$G" | save error_invalid_attempt
post puzzles/attempts "{\"puzzle_id\":\"$DAILY_ID\",\"puzzle_revision\":$DAILY_REV,\"context\":\"daily\",\"solved\":true}" -H "$G" | save error_date_out_of_window
post puzzles/attempts '{"puzzle_id":"square-4x4-001","puzzle_revision":1,"context":"lesson","solved":true}' | save error_session_required_puzzles
post puzzles/attempts '{"puzzle_id":"square-4x4-001","puzzle_revision":1,"context":"lesson"}' -H "$G" | save error_validation
# This repo is public and the daily pool is not: keep the daily's envelope and identity, and put
# a lesson puzzle's position and answer in its place.
python3 - "$OUT" <<'PY'
import json, sys
out = sys.argv[1]
lesson = json.load(open(f"{out}/puzzle.json"))
for name in ("daily_no_session", "daily_not_tried", "daily_solved"):
    path = f"{out}/{name}.json"
    daily = json.load(open(path))
    daily["puzzle"] = {**lesson, "id": daily["puzzle"]["id"], "revision": daily["puzzle"]["revision"]}
    with open(path, "w") as f:
        json.dump(daily, f, indent=4)
        f.write("\n")
print("  daily fixtures: answer replaced with the lesson puzzle's")
PY
echo "done: $OUT"
