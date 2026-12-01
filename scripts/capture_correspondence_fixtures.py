#!/usr/bin/env python3
"""
Captures the turn-based (correspondence) game routes and the device-token routes from the local
docker server as fixtures for SquareOffNetTests. Like `capture_social_fixtures.py` it signs in
as the two local test accounts, plays only between those two, and filters every list down to
them before writing it.

    python3 scripts/capture_correspondence_fixtures.py --api https://localhost:8002/api \
        --password <the local test password>

Each run plays three short games between friend_blue and friend_red (one resigned, one played
to the last tile, one aborted) and leaves no game in progress.
"""

import argparse
import json
import os
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from capture_social_fixtures import Client, expect, only_test_players  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Packages/SquareOffKit/Tests/SquareOffNetTests/Fixtures/correspondence")


def save(name, payload, ids):
    with open(os.path.join(OUT, f"{name}.json"), "w") as out:
        json.dump(only_test_players(payload, ids), out, indent=4)
        out.write("\n")
    print(f"  {name}.json")


def games_between(me, other, status):
    listed = expect(me.call("GET", f"correspondence?status={status}&limit=100"), 200)["games"]
    return [game for game in listed if game["opponent"]["user_id"] == other.id]


def tidy(blue, red):
    """Friends, with no challenge waiting and no game in progress between the two."""
    for me, other in ((blue, red), (red, blue)):
        me.call("DELETE", f"friends/blocks/{other.id}")
        for challenge in me.call("GET", "challenges")[1]["outgoing"]:
            if challenge["to"]["user_id"] == other.id:
                me.call("DELETE", f"challenges/{challenge['id']}")
        for game in games_between(me, other, "active"):
            me.call("POST", f"correspondence/{game['game_id']}/resign")
    if not any(f["user_id"] == red.id for f in blue.call("GET", "friends")[1]["friends"]):
        blue.call("POST", "friends/requests", {"username": "friend_red"})
        for request in red.call("GET", "friends")[1]["incoming"]:
            if request["from"]["user_id"] == blue.id:
                red.call("POST", f"friends/requests/{request['id']}/accept")


def start(challenger, challengee, body):
    challenge = expect(challenger.call("POST", "challenges", {"to_user_id": challengee.id, "mode": "correspondence", **body}), 201)
    accepted = expect(challengee.call("POST", f"challenges/{challenge['id']}/accept"), 200)
    return challenge, accepted


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--api", default="https://localhost:8002/api")
    parser.add_argument("--password", required=True)
    args = parser.parse_args()
    os.makedirs(OUT, exist_ok=True)

    blue = Client(args.api, "friend_blue", args.password)
    red = Client(args.api, "friend_red", args.password)
    ids = {blue.id, red.id}
    tidy(blue, red)

    print("challenge and accept")
    challenge = expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "correspondence", "board_size": 6,
                                                        "seconds_per_move": 86400, "first_mover": "challenger"}), 201)
    save("challenge_created", challenge, ids)
    save("challenges_outgoing", expect(blue.call("GET", "challenges"), 200), ids)
    save("inbox_challenge", expect(red.call("GET", "inbox"), 200), ids)
    accepted = expect(red.call("POST", f"challenges/{challenge['id']}/accept"), 200)
    save("challenge_accepted", accepted, ids)
    game_id = accepted["game_id"]

    print("the game object, lists, polling")
    save("game_start", expect(blue.call("GET", f"correspondence/{game_id}"), 200), ids)
    save("game_start_opponent", expect(red.call("GET", f"correspondence/{game_id}"), 200), ids)
    unchanged = blue.call("GET", f"correspondence/{game_id}?since_ply=0")
    assert unchanged[0] == 204, unchanged
    save("games_active", {**expect(blue.call("GET", "correspondence?status=active"), 200),
                          "games": games_between(blue, red, "active")}, ids)
    save("inbox_your_move", expect(blue.call("GET", "inbox"), 200), ids)

    print("moves and refusals")
    move = lambda who, row, col, ply: who.call("POST", f"correspondence/{game_id}/moves", {"row": row, "col": col, "ply": ply})
    save("move_response", expect(move(blue, 0, 0, 0), 200), ids)
    save("move_retry", expect(move(blue, 0, 0, 0), 200), ids)                  # the same move again: answered, not replayed
    save("error_stale_ply", expect(move(blue, 3, 3, 0), 409), ids)
    save("error_not_your_turn", expect(move(blue, 3, 3, 1), 409), ids)
    save("error_tile_occupied", expect(move(red, 0, 0, 1), 409), ids)
    save("error_invalid_move", expect(move(red, 9, 9, 1), 422), ids)
    save("error_move_validation", expect(red.call("POST", f"correspondence/{game_id}/moves", {"row": 1}), 422), ids)
    # Blue builds a 2x2 square in the corner while red plays the far side.
    for index, (who, row, col) in enumerate([(red, 5, 5), (blue, 0, 1), (red, 5, 3), (blue, 1, 0), (red, 3, 5)]):
        expect(move(who, row, col, index + 1), 200)
    save("move_scoring", expect(move(blue, 1, 1, 6), 200), ids)
    save("game_midway", expect(red.call("GET", f"correspondence/{game_id}"), 200), ids)
    save("error_game_not_found", expect(blue.call("GET", "correspondence/999999999"), 404), ids)

    print("resignation")
    save("game_resigned", expect(red.call("POST", f"correspondence/{game_id}/resign"), 200), ids)
    save("error_game_over", expect(move(red, 4, 4, 7), 409), ids)
    save("error_resign_game_over", expect(red.call("POST", f"correspondence/{game_id}/resign"), 409), ids)

    print("rematch, played to the last tile")
    rematch = expect(blue.call("POST", "challenges", {"mode": "correspondence", "rematch_of_game_id": game_id}), 201)
    save("challenge_rematch", rematch, ids)
    second = expect(red.call("POST", f"challenges/{rematch['id']}/accept"), 200)["game_id"]
    state = expect(blue.call("GET", f"correspondence/{second}"), 200)
    save("game_rematch_start", state, ids)
    seats = {state["your_participant_id"]: blue}
    cells = [(row, col) for row in range(6) for col in range(6)]
    for ply, (row, col) in enumerate(cells):
        mover = seats.get(state["to_move_participant_id"], red)
        state = expect(mover.call("POST", f"correspondence/{second}/moves", {"row": row, "col": col, "ply": ply}), 200)
    save("game_finished", expect(blue.call("GET", f"correspondence/{second}"), 200), ids)
    save("move_final", state, ids)

    print("a game given up before both have moved is aborted")
    _, third = start(red, blue, {"board_size": 8, "seconds_per_move": 604800, "first_mover": "challengee"})
    save("game_aborted", expect(blue.call("POST", f"correspondence/{third['game_id']}/resign"), 200), ids)
    save("games_finished", {**expect(blue.call("GET", "correspondence?status=finished&limit=10"), 200),
                            "games": games_between(blue, red, "finished")[:3]}, ids)
    save("error_invalid_pace", expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "correspondence",
                                                                      "seconds_per_move": 3600}), 422), ids)

    print("device tokens")
    token = "ab" * 32
    assert blue.call("PUT", "devices", {"platform": "ios", "token": token, "environment": "sandbox"})[0] == 204
    save("error_invalid_device", expect(blue.call("PUT", "devices", {"platform": "ios", "token": "z" * 64, "environment": "sandbox"}), 422), ids)
    assert blue.call("DELETE", f"devices/{token}")[0] == 204
    assert blue.call("DELETE", f"devices/{token}")[0] == 204   # deleting twice is fine

    tidy(blue, red)
    print(f"done: {OUT}")


if __name__ == "__main__":
    main()
