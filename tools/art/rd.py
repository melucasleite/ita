#!/usr/bin/env python3
"""Retro Diffusion client for the game's pixel art.

    tools/art/rd.py balance
    tools/art/rd.py run tools/art/specs/<batch>.json          # price only, spends nothing
    tools/art/rd.py run tools/art/specs/<batch>.json --yes    # generate

A spec is {"out": "<folder>", "defaults": {...}, "jobs": [{"name": ..., ...request fields}]}.
`input_image` and `reference_images` are file paths relative to the repo root.
Every generated file is recorded in <out>/manifest.json with its full request,
so any asset can be regenerated. The API key is read from .env at the repo root.
Standard library only.
"""

import argparse
import base64
import json
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
API = "https://api.retrodiffusion.ai/v2"


def api_key() -> str:
    for line in (ROOT / ".env").read_text().splitlines():
        if line.startswith("RETRO_DIFFUSION_API_KEY="):
            return line.split("=", 1)[1].strip()
    sys.exit("RETRO_DIFFUSION_API_KEY is missing from .env")


def call(method: str, path: str, body: dict | None = None, headers: dict | None = None) -> dict:
    request = urllib.request.Request(
        API + path,
        method=method,
        data=json.dumps(body).encode() if body is not None else None,
        headers={
            "X-RD-Token": api_key(),
            "Content-Type": "application/json",
            "User-Agent": "pixel-art-client/1.0",
            **(headers or {}),
        },
    )
    try:
        with urllib.request.urlopen(request, timeout=120) as response:
            return json.loads(response.read())
    except urllib.error.HTTPError as error:
        sys.exit(f"{method} {path} failed: {error.code} {error.read().decode()[:500]}")


def wait_for(task_id: str) -> dict:
    for _ in range(240):
        task = call("GET", f"/inferences/tasks/{task_id}")
        if task.get("status") == "succeeded":
            return task["result"]
        if task.get("status") == "failed":
            sys.exit(f"Generation failed: {task.get('error')}")
        time.sleep(2)
    sys.exit(f"Timed out waiting for task {task_id}")


def infer(payload: dict, paid: bool) -> dict:
    headers = {"Idempotency-Key": str(uuid.uuid4())} if paid else None
    response = call("POST", "/inferences", payload, headers)
    if "task_id" in response and "balance_cost" not in response:
        return wait_for(response["task_id"])
    return response.get("result", response)


def b64(path: str) -> str:
    return base64.b64encode((ROOT / path).read_bytes()).decode()


def build_payload(job: dict, defaults: dict) -> dict:
    payload = {**defaults, **{k: v for k, v in job.items() if k != "name"}}
    if "input_image" in payload:
        payload["input_image"] = b64(payload["input_image"])
    if "input_palette" in payload:
        payload["input_palette"] = b64(payload["input_palette"])
    if "reference_images" in payload:
        payload["reference_images"] = [b64(p) for p in payload["reference_images"]]
    return payload


def extension(data: bytes) -> str:
    return "gif" if data[:3] == b"GIF" else "png"


def run(spec_path: str, yes: bool) -> None:
    spec = json.loads(Path(spec_path).read_text())
    defaults = spec.get("defaults", {})
    out = ROOT / spec["out"]

    total = 0.0
    for job in spec["jobs"]:
        price = infer({**build_payload(job, defaults), "check_cost": True}, paid=False)
        cost = float(price.get("balance_cost", 0))
        total += cost
        print(f"  {job['name']:<28} ${cost:.2f}")
    print(f"Batch total: ${total:.2f} for {len(spec['jobs'])} job(s)")
    if not yes:
        print("Dry run. Add --yes to generate.")
        return

    out.mkdir(parents=True, exist_ok=True)
    manifest_path = out / "manifest.json"
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {}
    for job in spec["jobs"]:
        result = infer(build_payload(job, defaults), paid=True)
        files = []
        for index, image in enumerate(result.get("base64_images", [])):
            data = base64.b64decode(image)
            suffix = f"_{index + 1}" if len(result["base64_images"]) > 1 else ""
            file = out / f"{job['name']}{suffix}.{extension(data)}"
            file.write_bytes(data)
            files.append(file.name)
        manifest[job["name"]] = {
            "files": files,
            "request": {**defaults, **{k: v for k, v in job.items() if k != "name"}},
            "model": result.get("model"),
            "cost": result.get("balance_cost"),
        }
        manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")
        print(f"  {job['name']}: {', '.join(files)} (${result.get('balance_cost')})")
    print(f"Balance left: ${result.get('remaining_balance')}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("balance")
    runner = commands.add_parser("run")
    runner.add_argument("spec")
    runner.add_argument("--yes", action="store_true", help="actually generate (spends credit)")
    args = parser.parse_args()

    if args.command == "balance":
        print(json.dumps(call("GET", "/inferences/credits")))
    else:
        run(args.spec, args.yes)


if __name__ == "__main__":
    main()
