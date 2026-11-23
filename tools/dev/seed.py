#!/usr/bin/env python3
"""Seed the LOCAL Supabase stack with a two-person farm for screenshots and UI tests.

    tools/dev/seed.py            # creates keeper@mika.test and caretaker@mika.test (password: farmfarm)

Talks to the same REST endpoints the app uses, signed in as each person, so it
also exercises auth, PostgREST and row-level security end to end.
"""
import json
import subprocess
import sys
import urllib.error
import urllib.request
from datetime import datetime, timezone

status = dict(
    line.split("=", 1)
    for line in subprocess.run(
        ["supabase", "status", "-o", "env"], capture_output=True, text=True, check=True
    ).stdout.splitlines()
    if "=" in line
)
API = status["API_URL"].strip('"')
KEY = status["PUBLISHABLE_KEY"].strip('"')
if "127.0.0.1" not in API and "localhost" not in API:
    sys.exit("Refusing to seed anything but the local stack.")


def call(method, path, body=None, token=None, prefer=None):
    headers = {"apikey": KEY, "Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if prefer:
        headers["Prefer"] = prefer
    request = urllib.request.Request(
        API + path, method=method, headers=headers,
        data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(request) as response:
            raw = response.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as error:
        sys.exit(f"{method} {path}: {error.code} {error.read().decode()}")


def sign_up(email):
    return call("POST", "/auth/v1/signup", {"email": email, "password": "farmfarm"})["access_token"]


def rpc(name, token, **params):
    return call("POST", f"/rest/v1/rpc/{name}", params, token)


def insert(table, token, rows):
    return call("POST", f"/rest/v1/{table}", rows, token, prefer="return=representation")


mika = sign_up("keeper@mika.test")
lucas = sign_up("caretaker@mika.test")

household = rpc("create_household", mika, p_name="Our Farm", p_display_name="Mikaela",
                p_role="keeper", p_timezone="America/New_York")
code = call("GET", "/rest/v1/households?select=invite_code", token=mika)[0]["invite_code"]
rpc("join_household", lucas, p_code=code, p_display_name="Lucas")

chores = insert("chores", mika, [
    {"household_id": household, "title": "Do the dishes", "category": "fed", "points": 10},
    {"household_id": household, "title": "Make the bed", "category": "cozy", "points": 5},
    {"household_id": household, "title": "Tidy the living room", "category": "cozy", "points": 10},
    {"household_id": household, "title": "Take out the trash", "category": "fresh", "points": 5},
    {"household_id": household, "title": "Evening walk, phones away", "category": "together", "points": 25},
])
# The caretaker may add chores too; the keeper decides what they end up being worth.
insert("chores", lucas, [
    {"household_id": household, "title": "Water the plants", "category": "garden", "points": 5},
])
now = datetime.now(timezone.utc).isoformat()
today = datetime.now().strftime("%Y-%m-%d")
insert("tasks", mika, [
    {"household_id": household, "kind": "special", "title": "Fix the squeaky door",
     "category": "garden", "points": 40, "due_day": today, "due_at": now},
])
insert("rewards", mika, [
    {"household_id": household, "title": "Pick the movie", "cost": 10},
    {"household_id": household, "title": "Sleep-in Saturday", "cost": 150},
])
insert("rewards", lucas, [{"household_id": household, "title": "Guilt-free game night",
                           "suggested_by": call("GET", "/auth/v1/user", token=lucas)["id"]}])

tasks = call("GET", "/rest/v1/tasks?select=id,title,kind", token=lucas)
by_title = {task["title"]: task["id"] for task in tasks}
rpc("complete_task", lucas, p_task=by_title["Make the bed"])
rpc("react_to_task", mika, p_task=by_title["Make the bed"], p_reaction="heart",
    p_note="Hospital corners!", p_bonus=5)
rpc("log_surprise_act", lucas, p_title="Cleaned out the fridge", p_category="fed")
print(f"Seeded. Invite code {code}; {len(tasks)} tasks. Sign in with keeper@mika.test or caretaker@mika.test / farmfarm")
