#!/usr/bin/env python3
"""
Captures the friends, inbox and challenge routes from the local docker server as fixtures for
SquareOffNetTests. It signs in as the two local test accounts and touches only what lies
between those two: every list is filtered down to them before it is written, so no other
player's name or id lands in this (public) repo, and no other account is changed.

    <python with websockets> scripts/capture_social_fixtures.py \
        --api https://localhost:8002/api --password <the local test password>

Needs `websockets` for the live-room invite (the backend's venv has it). Each run rotates
friend_blue's add-me code and files one report about friend_red.
"""

import argparse
import asyncio
import json
import os
import ssl
import urllib.error
import urllib.request

import websockets

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "Packages/SquareOffKit/Tests/SquareOffNetTests/Fixtures/social")
USERS = ("friend_blue", "friend_red")
CTX = ssl.create_default_context()
CTX.check_hostname = False
CTX.verify_mode = ssl.CERT_NONE


class Client:
    def __init__(self, api, username, password):
        self.api = api
        self.username = username
        status, body = self.call("POST", "login?client=ios", {"email_or_username": username, "password": password}, auth=False)
        assert status == 200, (username, status, body)
        self.token = body["access_token"]
        self.id = self.call("GET", "profile")[1]["id"]

    def call(self, method, path, body=None, auth=True):
        request = urllib.request.Request(f"{self.api}/{path}", method=method)
        if auth:
            request.add_header("Authorization", f"Bearer {self.token}")
        data = None
        if body is not None:
            request.add_header("Content-Type", "application/json")
            data = json.dumps(body).encode()
        try:
            with urllib.request.urlopen(request, data=data, context=CTX, timeout=20) as response:
                raw = response.read()
                return response.status, json.loads(raw) if raw else None
        except urllib.error.HTTPError as error:
            raw = error.read()
            try:
                return error.code, json.loads(raw)
            except ValueError:
                return error.code, raw.decode()


def only_test_players(value, ids):
    """Drops every player card that is not one of the two test accounts; keeps everything else."""
    if isinstance(value, list):
        kept = []
        for item in value:
            if isinstance(item, dict):
                cards = [item] + [item[key] for key in ("from", "to", "opponent", "user") if isinstance(item.get(key), dict)]
                if any("user_id" in card and card["user_id"] not in ids for card in cards):
                    continue
            elif isinstance(item, str) and len(item) == 36 and item.count("-") == 4 and item not in ids:
                continue
            kept.append(only_test_players(item, ids))
        return kept
    if isinstance(value, dict):
        return {key: only_test_players(item, ids) for key, item in value.items()}
    return value


def save(name, payload, ids):
    payload = only_test_players(payload, ids)
    if isinstance(payload, dict) and "email" in payload:
        payload["email"] = f"{payload.get('username', 'player')}@example.org"
    with open(os.path.join(OUT, f"{name}.json"), "w") as out:
        json.dump(payload, out, indent=4)
        out.write("\n")
    print(f"  {name}.json")


def expect(result, status):
    assert result[0] == status, result
    return result[1]


def clean(blue, red):
    """Back to strangers: no block, no friendship, no request, no challenge between the two."""
    for me, other in ((blue, red), (red, blue)):
        me.call("DELETE", f"friends/blocks/{other.id}")
        me.call("DELETE", f"friends/{other.id}")
        lists = me.call("GET", "friends")[1]
        for request in lists["outgoing"]:
            if request["to"]["user_id"] == other.id:
                me.call("DELETE", f"friends/requests/{request['id']}")
        for request in lists["incoming"]:
            if request["from"]["user_id"] == other.id:
                me.call("POST", f"friends/requests/{request['id']}/decline")
        challenges = me.call("GET", "challenges")[1]
        for challenge in challenges["outgoing"]:
            if challenge["to"]["user_id"] == other.id:
                me.call("DELETE", f"challenges/{challenge['id']}")


async def host_room(ws_url, token, player_id):
    """Opens a live room as friend_blue and returns the socket (kept open) and the room code."""
    socket = await websockets.connect(ws_url, ssl=CTX, additional_headers={"Authorization": f"Bearer {token}"})
    await socket.send(json.dumps({
        "type": "CREATE_ROOM",
        "player": {"id": 1, "name": "friend_blue", "fillStyle": "#0583D2", "isCPU": False, "currentScore": 0,
                   "currentMultiplier": 1, "playerId": player_id},
        "gameState": {"boardSize": 6, "boardState": [[None] * 6 for _ in range(6)]},
        "timer": 0,
    }))
    for _ in range(10):
        message = json.loads(await asyncio.wait_for(socket.recv(), timeout=10))
        if message.get("type") == "ROOM_CREATED":
            return socket, message["roomCode"]
    raise RuntimeError("no ROOM_CREATED")


async def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--api", default="https://localhost:8002/api")
    parser.add_argument("--password", required=True)
    args = parser.parse_args()
    os.makedirs(OUT, exist_ok=True)

    blue = Client(args.api, USERS[0], args.password)
    red = Client(args.api, USERS[1], args.password)
    ids = {blue.id, red.id}
    clean(blue, red)

    print("profile and settings")
    save("profile", expect(blue.call("GET", "profile"), 200), ids)
    save("settings", expect(blue.call("GET", "account/settings"), 200), ids)
    save("settings_updated", expect(blue.call("PATCH", "account/settings", {"show_online": False, "push_reminders": False}), 200), ids)
    expect(blue.call("PATCH", "account/settings", {"show_online": True, "push_reminders": True}), 200)
    save("error_invalid_settings", expect(blue.call("PATCH", "account/settings", {}), 422), ids)
    save("profile_no_change", expect(blue.call("PATCH", "profile", {"username": "friend_blue"}), 200), ids)
    save("error_username_taken", expect(blue.call("PATCH", "profile", {"username": "friend_red"}), 409), ids)
    save("error_username_invalid", expect(blue.call("PATCH", "profile", {"username": "a b"}), 422), ids)
    save("error_display_name_invalid", expect(blue.call("PATCH", "profile", {"display_name": "x" * 60}), 422), ids)

    print("requests: refusals, pending, mutual accept")
    save("error_user_not_found", expect(blue.call("POST", "friends/requests", {"username": "no_such_player_zz"}), 404), ids)
    save("error_cannot_friend_self", expect(blue.call("POST", "friends/requests", {"username": "friend_blue"}), 409), ids)
    save("error_request_validation", expect(blue.call("POST", "friends/requests", {}), 422), ids)
    save("friend_request_pending", expect(blue.call("POST", "friends/requests", {"username": "friend_red"}), 200), ids)
    save("error_request_pending", expect(blue.call("POST", "friends/requests", {"username": "friend_red"}), 409), ids)
    save("friends_outgoing", expect(blue.call("GET", "friends"), 200), ids)
    save("friends_incoming", expect(red.call("GET", "friends"), 200), ids)
    save("inbox_friend_request", expect(red.call("GET", "inbox"), 200), ids)

    code = expect(blue.call("GET", "friends/code"), 200)
    save("friend_code", code, ids)
    save("friend_code_owner", expect(red.call("GET", f"friends/code/{code['code']}"), 200), ids)
    save("friend_code_self", expect(blue.call("GET", f"friends/code/{code['code']}"), 200), ids)
    save("error_code_not_found", expect(red.call("GET", "friends/code/ZZZZZZZZZZ"), 404), ids)
    # Red answers blue's pending request with one of its own, by code: the two become friends.
    save("friend_request_accepted", expect(red.call("POST", "friends/requests", {"code": code["code"]}), 200), ids)
    save("error_already_friends", expect(blue.call("POST", "friends/requests", {"username": "friend_red"}), 409), ids)

    print("friends, presence, inbox")
    red.call("GET", "inbox")   # the poll is the heartbeat: red is online now
    save("friends_list", expect(blue.call("GET", "friends"), 200), ids)
    save("inbox_friends_online", expect(blue.call("GET", "inbox"), 200), ids)
    save("friend_code_owner_friend", expect(red.call("GET", f"friends/code/{code['code']}"), 200), ids)
    save("friend_code_rotated", expect(blue.call("POST", "friends/code/rotate"), 200), ids)

    print("live invite")
    save("challenges_empty", expect(blue.call("GET", "challenges"), 200), ids)
    save("error_room_not_found", expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "live", "room_code": 999999}), 404), ids)
    save("error_invalid_challenge", expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "correspondence", "board_size": 5}), 422), ids)
    ws_url = args.api.replace("https://", "wss://").removesuffix("/api") + "/ws"
    socket, room = await host_room(ws_url, blue.token, blue.id)
    try:
        invite = expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "live", "room_code": room}), 201)
        save("challenge_live_created", invite, ids)
        save("error_challenge_pending", expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "live", "room_code": room}), 409), ids)
        save("error_not_room_host", expect(red.call("POST", "challenges", {"to_user_id": blue.id, "mode": "live", "room_code": room}), 403), ids)
        save("challenges_outgoing", expect(blue.call("GET", "challenges"), 200), ids)
        save("challenges_incoming", expect(red.call("GET", "challenges"), 200), ids)
        save("inbox_live_challenge", expect(red.call("GET", "inbox"), 200), ids)
        save("challenge_live_accepted", expect(red.call("POST", f"challenges/{invite['id']}/accept"), 200), ids)
        save("error_challenge_expired", expect(red.call("POST", f"challenges/{invite['id']}/accept"), 409), ids)
        second = expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "live", "room_code": room}), 201)
        assert red.call("POST", f"challenges/{second['id']}/decline")[0] == 204
        save("error_challenge_not_found", expect(red.call("POST", "challenges/999999999/decline"), 404), ids)
        third = expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "live", "room_code": room}), 201)
        assert blue.call("DELETE", f"challenges/{third['id']}")[0] == 204
    finally:
        await socket.close()

    print("unfriend, decline, block, report")
    assert blue.call("DELETE", f"friends/{red.id}")[0] == 204
    save("error_not_friends", expect(blue.call("DELETE", f"friends/{red.id}"), 404), ids)
    save("error_challenge_not_friends", expect(blue.call("POST", "challenges", {"to_user_id": red.id, "mode": "correspondence"}), 403), ids)
    expect(red.call("POST", "friends/requests", {"username": "friend_blue"}), 200)
    incoming = expect(blue.call("GET", "friends"), 200)["incoming"]
    request_id = next(r["id"] for r in incoming if r["from"]["user_id"] == red.id)
    save("friend_request_declined", expect(blue.call("POST", f"friends/requests/{request_id}/decline"), 200), ids)
    save("error_request_not_found", expect(blue.call("POST", "friends/requests/999999999/accept"), 404), ids)
    # For seven days the sender still sees a declined request as pending, and can cancel it.
    save("friends_outgoing_declined", expect(red.call("GET", "friends"), 200), ids)
    outgoing = expect(red.call("GET", "friends"), 200)["outgoing"]
    assert red.call("DELETE", f"friends/requests/{outgoing[0]['id']}")[0] == 204

    assert red.call("POST", "friends/blocks", {"user_id": blue.id})[0] == 204
    save("blocks", expect(red.call("GET", "friends/blocks"), 200), ids)
    save("error_user_blocked", expect(red.call("POST", "friends/requests", {"username": "friend_blue"}), 409), ids)
    # Blue is blocked and does not learn it: the request reads as pending.
    save("friend_request_to_blocker", expect(blue.call("POST", "friends/requests", {"username": "friend_red"}), 200), ids)
    save("inbox_blocked_sender", expect(red.call("GET", "inbox"), 200), ids)
    save("error_block_self", expect(red.call("POST", "friends/blocks", {"user_id": red.id}), 409), ids)
    assert red.call("DELETE", f"friends/blocks/{blue.id}")[0] == 204
    save("report_created", expect(blue.call("POST", "friends/reports", {"user_id": red.id, "reason": "other", "note": "Fixture capture; not a real report."}), 201), ids)
    save("error_report_validation", expect(blue.call("POST", "friends/reports", {"user_id": red.id, "reason": "rude"}), 422), ids)

    print("leave the two as friends")
    clean(blue, red)
    expect(blue.call("POST", "friends/requests", {"username": "friend_red"}), 200)
    incoming = expect(red.call("GET", "friends"), 200)["incoming"]
    request_id = next(r["id"] for r in incoming if r["from"]["user_id"] == blue.id)
    save("friend_request_accept", expect(red.call("POST", f"friends/requests/{request_id}/accept"), 200), ids)
    save("error_account_required", expect(Client.call(type("Anon", (), {"api": args.api, "token": ""})(), "GET", "friends", auth=False), 401), ids)
    print(f"done: {OUT}")


if __name__ == "__main__":
    asyncio.run(main())
