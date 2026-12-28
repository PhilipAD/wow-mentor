#!/usr/bin/env python3
"""Auto-run `verify.py` when the game's SavedVariables were just written (after /reload, logout or exit) or every 15 min.

Started by launchd (dev.wowmentor.verifyauto, StartInterval 45). It only runs verify when something is new:
only while the game runs on this Mac or closed in the last 10 min; the mtime signature of APIAudit.lua / WarlockSense.lua / SoundAlerter.lua changed, or the last run is older than 15 min.
Output: ~/.wowmentor/audit/verify-latest.txt (full text) and verify-history.jsonl (one summary line per run);
also posts a thin `auto_verify` event to the WoWFeed server so the agent can pick it up with `wowui events --types auto_verify`.
"""
import json, os, re, subprocess, sys, time

KIT = os.path.dirname(os.path.abspath(__file__))
AUDIT = os.path.expanduser("~/.wowmentor/audit")
SV = "/Applications/World of Warcraft/_forever_/WTF/Account/NORLED/SavedVariables"
STATE = os.path.join(KIT, ".verify-state.json")
OUT = os.path.join(AUDIT, "verify-latest.txt")
HIST = os.path.join(AUDIT, "verify-history.jsonl")
FILES = ["APIAudit.lua", "WarlockSense.lua", "SoundAlerter.lua"]
PERIOD = 900


def sig():
    parts = []
    for f in FILES:
        try:
            parts.append("%s:%d" % (f, os.path.getmtime(os.path.join(SV, f))))
        except OSError:
            parts.append(f + ":-")
    return "|".join(parts)


def post(ev):
    try:
        sys.path.insert(0, os.path.expanduser("~/.wowmentor/sense"))
        import sense
        sense.post_event(ev)
    except Exception:
        pass


def main():
    os.makedirs(AUDIT, exist_ok=True)
    try:
        st = json.load(open(STATE))
    except Exception:
        st = {}
    s, now = sig(), time.time()
    # only on the Mac where the game is played (or just closed): the other Mac gets these files from the sync
    # and has no live game to check
    if subprocess.run(["pgrep", "-f", "[_]forever_/World of Warcraft.app/Contents/MacOS/World of Warcraft"],   # [_]: never matches a pgrep looking for the game
                      capture_output=True).returncode == 0:
        st["game_seen"] = now
    if now - st.get("game_seen", 0) > 600:
        try:
            json.dump(st, open(STATE, "w"))
        except OSError:
            pass
        return
    if s == st.get("sig") and (now - st.get("ran_at", 0)) < PERIOD:
        try:
            json.dump(st, open(STATE, "w"))      # keeps game_seen
        except OSError:
            pass
        return
    try:
        p = subprocess.run([sys.executable, os.path.join(KIT, "verify.py")], capture_output=True, text=True, timeout=180)
        out = (p.stdout or "") + (("\nSTDERR:\n" + p.stderr) if (p.stderr or "").strip() else "")
        rc = p.returncode
    except Exception as e:
        out, rc = "verify.py failed: %r" % (e,), 99
    stamp = time.strftime("%Y-%m-%d %H:%M:%S")
    with open(OUT, "w", encoding="utf-8") as f:
        f.write("verify %s (exit %s)\n%s" % (stamp, rc, out))
    m = re.search(r"TOTAL: (\d+) PASS, (\d+) WARN, (\d+) FAIL", out)
    row = {"t": int(now), "time": stamp, "sig": s, "exit": rc,
           "pass": int(m.group(1)) if m else None, "warn": int(m.group(2)) if m else None, "fail": int(m.group(3)) if m else None}
    try:
        with open(HIST, "a", encoding="utf-8") as f:
            f.write(json.dumps(row) + "\n")
        # keep the last 200 rows
        lines = open(HIST, encoding="utf-8").read().splitlines()
        if len(lines) > 200:
            open(HIST, "w", encoding="utf-8").write("\n".join(lines[-200:]) + "\n")
    except OSError:
        pass
    try:
        json.dump({"sig": s, "ran_at": now, "game_seen": st.get("game_seen", 0)}, open(STATE, "w"))
    except OSError:
        pass
    print(stamp, "verify:", m.group(0) if m else "no TOTAL line (exit %s)" % rc, flush=True)
    if m:
        post({"type": "auto_verify", "t": int(now), "data": {"pass": row["pass"], "warn": row["warn"], "fail": row["fail"], "sig_changed": s != st.get("sig")}})


if __name__ == "__main__":
    main()
