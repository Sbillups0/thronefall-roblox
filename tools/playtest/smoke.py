#!/usr/bin/env python3
"""Scripted Studio playtest: python3 tools/playtest/smoke.py [--ref BRANCH] [solo lose gacha coop]

Builds the working tree (or a git ref) plus the probe scripts into a temporary place, plays it in Studio windows
of its own through Studio's MCP server, and prints failures only. Your open place and checkout are not touched.
Needs macOS, rojo, and Studio's Assistant > Manage MCP Servers > "Enable Studio as MCP server".
"""

import argparse
import base64
import io
import json
import os
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
from pathlib import Path

from studio_mcp import Studio, StudioError

HERE = Path(__file__).resolve().parent
REPO = HERE.parent.parent
STUDIO_APP = "/Applications/RobloxStudio.app"
SCENARIOS = ("solo", "lose", "gacha", "coop")
TIMEOUT = 200

# Rojo-built places miss these defaults of a place created in Studio. Deferred signals matter most: with immediate ones
# CharacterAdded fires before the character is parented and HeroService ignores it.
PLACE_DEFAULTS = {
    "Workspace": {"SignalBehavior": "Deferred", "StreamingEnabled": True, "StreamOutBehavior": "Opportunistic"},
    "Players": {"RespawnTime": 3},
    "StarterPlayer": {"CharacterUseJumpPower": False},
    "TextChatService": {"ChatVersion": "TextChatService"},
}

START = """
local S = game:GetService("StudioTestService")
workspace:SetAttribute("SmokeResult", nil)
task.spawn(function()
	local args = { Scenario = "%s" }
	local ok, res = pcall(function()
		if args.Scenario == "coop" then return S:ExecuteMultiplayerTestAsync(2, args) end
		return S:ExecutePlayModeAsync(args)
	end)
	workspace:SetAttribute("SmokeResult", if ok then tostring(res) else "ERR " .. tostring(res))
end)
"""


def build(ref, out):
    """Copy the source, add the probe scripts and build the place."""
    src = out / "src"
    if ref:
        tar = subprocess.run(["git", "-C", REPO, "archive", ref], check=True, capture_output=True).stdout
        tarfile.open(fileobj=io.BytesIO(tar)).extractall(src, filter="data")
    else:
        src.mkdir()
        shutil.copytree(REPO / "src", src / "src")
        for name in ("default.project.json", "rokit.toml"):
            shutil.copy(REPO / name, src)
    shutil.copy(HERE / "SmokeProbe.luau", src / "src/server/Services")
    shutil.copy(HERE / "SmokePuppet.client.luau", src / "src")
    project = json.loads((src / "default.project.json").read_text())
    project["tree"]["StarterPlayer"]["StarterPlayerScripts"]["SmokePuppet"] = {"$path": "src/SmokePuppet.client.luau"}
    for service, props in PLACE_DEFAULTS.items():
        node = project["tree"].setdefault(service, {})
        node["$properties"] = props | node.get("$properties", {})
    (src / "default.project.json").write_text(json.dumps(project))
    place = out / "place.rbxl"
    subprocess.run(["rojo", "build", "-o", place], cwd=src, check=True, capture_output=True)
    return place


def free_gb():
    """Memory available, in GB. Two windows plus the co-op clients peak around 8."""
    out = subprocess.run(["memory_pressure", "-Q"], capture_output=True, text=True).stdout
    total = int(subprocess.run(["sysctl", "-n", "hw.memsize"], capture_output=True, text=True).stdout)
    percent = [int(w.rstrip("%")) for w in out.split() if w.endswith("%")]
    return total * (percent[-1] if percent else 0) / 100 / 1e9


def studio_pids():
    return set(subprocess.run(["pgrep", "-x", "RobloxStudio"], capture_output=True, text=True).stdout.split())


def open_window(place):
    """Open `place` in a new Studio window; returns (client, pid)."""
    studio = Studio()
    for _ in range(3):  # now and then Studio starts without opening the file
        before = studio_pids()
        subprocess.run(["open", "-n", "-g", "-a", STUDIO_APP, str(place)], check=True)
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            time.sleep(1)
            listed = json.loads(studio.text(studio.call("list_roblox_studios"))).get("studios", [])
            match = [s for s in listed if s.get("file") == place.name]
            pids = studio_pids() - before
            if match and pids:
                studio.studio_id = match[0]["id"]
                return studio, pids.pop()
        new = studio_pids() - before
        if len(new) != 1:
            break  # someone else opened Studio too, so don't guess which window is ours
        os.kill(int(new.pop()), signal.SIGKILL)
    studio.close()
    raise StudioError("the test window never connected; is the MCP server enabled in Studio?")


def luau(studio, code, datamodel="Edit"):
    return studio.text(studio.call("execute_luau", timeout=8, code=code, datamodel_type=datamodel))


def play(studio, scenario, shots):
    luau(studio, START % scenario)
    deadline, key_sent = time.monotonic() + TIMEOUT, False
    while time.monotonic() < deadline:
        time.sleep(1)
        try:
            res = luau(studio, 'return workspace:GetAttribute("SmokeResult") or "PENDING"')
        except StudioError:
            continue  # Studio stops answering for a moment while play mode loads
        if "PENDING" not in res:
            start = res.find("{")
            if start < 0:
                raise StudioError(res)
            return json.loads(res[start : res.rfind("}") + 1])
        if scenario == "solo" and not key_sent:
            try:
                if '"N"' in luau(studio, 'return {workspace:GetAttribute("SmokeKey")}', "Server"):
                    key_sent = True
                    studio.call(
                        "user_keyboard_input",
                        datamodel_type="Client",
                        actions=[
                            {"action": "keyDown", "key_code": "N"},
                            {"action": "wait", "wait_time_ms": 1000},
                            {"action": "keyUp", "key_code": "N"},
                        ],
                    )
            except StudioError:
                pass  # play mode still starting; the probe reports a missing key press
    shot = shots / f"{scenario}.png"
    try:
        for c in studio.call("screen_capture", datamodel_type="Client", capture_id="Smoke"):
            if c.get("type") == "image":
                shot.write_bytes(base64.b64decode(c["data"]))
    except StudioError:
        shot = "no screenshot"
    raise StudioError(f"no result after {TIMEOUT}s ({shot})")


def report(scenario, res, verbose):
    if not res["Checks"]:
        print(f"SKIP {scenario}: not in this ref")
        return True
    failed = [c for c in res["Checks"] if not c[1]]
    ok = not failed and not res["Errors"]
    total = len(res["Checks"])
    print(
        f"{'PASS' if ok else 'FAIL'} {scenario}: {total - len(failed)}/{total} checks, {len(res['Errors'])} errors, "
        f"{res['Seconds']}s, night server FPS {res['NightFps']}"
    )
    for c in res["Checks"] if verbose else failed:
        print(f"  {'ok  ' if c[1] else 'FAIL'} {c[0]}" + ("" if c[1] else f" -- {c[2]}"))
    for e in dict.fromkeys(res["Errors"]):
        print(f"  ERROR {e}")
    if verbose:
        for w in dict.fromkeys(res["Warnings"]):
            print(f"  warn {w}")
    return ok


def main():
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(1))  # still closes the test windows
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("scenarios", nargs="*", metavar="scenario", help="solo, lose, gacha, coop (default: all)")
    ap.add_argument("--ref", help="git ref to test instead of the working tree")
    ap.add_argument("-v", "--verbose", action="store_true", help="list passing checks and warnings too")
    opts = ap.parse_args()
    scenarios = opts.scenarios or list(SCENARIOS)
    if set(scenarios) - set(SCENARIOS):
        ap.error(f"scenarios are {', '.join(SCENARIOS)}")

    out = Path(tempfile.mkdtemp(prefix="smoke-"))
    place = build(opts.ref, out)
    # Two windows side by side: about two minutes in total. The nights run in real time.
    lanes = [[s for s in lane if s in scenarios] for lane in (["solo"], ["lose", "gacha", "coop"])]
    lanes = [lane for lane in lanes if lane]
    if len(lanes) > 1 and free_gb() < 9:
        lanes = [sum(lanes, [])]  # low on memory: one window at a time
    windows, verdicts, lock = [], [], threading.Lock()

    def run_lane(studio, lane):
        for scenario in lane:
            try:
                res = play(studio, scenario, out)
                with lock:
                    verdicts.append(report(scenario, res, opts.verbose))
            except (StudioError, ValueError, OSError) as e:
                with lock:
                    verdicts.append(False)
                    print(f"FAIL {scenario}: {e}")

    try:
        for i, _ in enumerate(lanes):
            copy = out / f"smoke-{os.getpid()}-{i}.rbxl"
            shutil.copy(place, copy)
            windows.append(open_window(copy))
        threads = [threading.Thread(target=run_lane, args=(w[0], lane)) for w, lane in zip(windows, lanes)]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
    finally:
        for studio, pid in windows:
            studio.close()
# Only the windows opened above. SIGKILL because a polite quit waits on a save prompt.
            os.kill(int(pid), signal.SIGKILL)
            subprocess.run(["pkill", "-9", "-f", "--", f"-editpid {pid} "])  # co-op test server left by that window
    if all(verdicts):
        shutil.rmtree(out)
    else:
        print(f"Test place kept in {out}")
    return 0 if all(verdicts) else 1


if __name__ == "__main__":
    sys.exit(main())
