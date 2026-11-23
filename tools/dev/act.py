#!/usr/bin/env python3
"""Do one thing on the LOCAL farm as one of the seeded people, from outside the app.
Handy for watching the other phone update live.

    tools/dev/act.py caretaker complete "Tidy the living room"
    tools/dev/act.py caretaker undo "Tidy the living room"
    tools/dev/act.py keeper love "Dinner at 7?"
    tools/dev/act.py keeper happiness 4 "Sunday pancakes"
"""
import json
import subprocess
import sys
import urllib.request

status = dict(
    line.split("=", 1)
    for line in subprocess.run(
        ["supabase", "status", "-o", "env"], capture_output=True, text=True, check=True
    ).stdout.splitlines()
    if "=" in line
)
API, KEY = status["API_URL"].strip('"'), status["PUBLISHABLE_KEY"].strip('"')
assert "127.0.0.1" in API, "local stack only"


def call(method, path, body=None, token=None):
    headers = {"apikey": KEY, "Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(
        API + path, method=method, headers=headers,
        data=json.dumps(body).encode() if body is not None else None)
    with urllib.request.urlopen(request) as response:
        raw = response.read()
        return json.loads(raw) if raw else None


who, action, text = sys.argv[1], sys.argv[2], sys.argv[3]
token = call("POST", "/auth/v1/token?grant_type=password",
             {"email": f"{who}@mika.test", "password": "farmfarm"})["access_token"]
if action == "complete":
    task = call("GET", f"/rest/v1/tasks?select=id&status=neq.done&title=eq.{urllib.request.quote(text)}", token=token)[0]
    call("POST", "/rest/v1/rpc/complete_task", {"p_task": task["id"]}, token)
elif action == "undo":
    task = call("GET", f"/rest/v1/tasks?select=id&status=eq.done&title=eq.{urllib.request.quote(text)}", token=token)[0]
    call("POST", "/rest/v1/rpc/undo_task", {"p_task": task["id"]}, token)
elif action == "love":
    call("POST", "/rest/v1/rpc/send_love", {"p_message": text}, token)
elif action == "happiness":
    call("POST", "/rest/v1/rpc/set_happiness",
         {"p_level": int(text), "p_note": sys.argv[4] if len(sys.argv) > 4 else None}, token)
print("ok")
