"""Guard: notice what breaks (in the game and in the mentor's own services), record it, and fix what can be fixed safely.

* Game errors arrive as `addon_error` events (Lua errors from any addon, Guidelime guide parse errors). A guide parse error right
  after a mentor edit is answered by undoing that edit (`tug restore`), saying so in the coach inbox, and writing an incident.
* Services (bridge, tunnel, combat watcher, points) that have died are restarted.
* Every incident is appended to ~/.wowmentor/coach/incidents.jsonl so the mentor reads it at the start of the next session
  (`wowui incidents`) and fixes the root cause instead of finding out from the player.
"""
import json, os, re, time

HOME = os.path.join(os.path.expanduser("~"), ".wowmentor", "coach")
SERVICES = ("com.wowmentor.bridge", "dev.wowfeed.bridge", "dev.wowfeed.tunnel", "dev.wowmentor.combatwatch", "dev.wowmentor.points", "dev.wowmentor.context")
REVERT_WINDOW = 3            # only an edit among the newest few can be the cause
MAX_REVERTS_PER_HOUR = 3


def guide_title_from_error(text):
    m = re.search(r'Parsing guide "([^"]+)"', text or "")
    return m.group(1) if m else None


def find_guides(listing, title):
    """`wowui tug list` text -> guide paths whose name or [title] contains `title`."""
    out = []
    for line in (listing or "").splitlines():
        m = re.match(r"^(\S.*?)\s{2,}\d+ lines\s+\[([^\]]*)\]", line)
        if m and (title.lower() in m.group(1).lower() or title.lower() in m.group(2).lower()):
            out.append(m.group(1).strip())
    return out


def newest_edit(versions):
    ids = [int(v["id"]) for v in versions if str(v.get("id", "")).isdigit()]
    return max(ids) if ids else None


def pick_revert(candidates, last_edit_id):
    """candidates: [(guide path, newest edit id)]. The guide whose newest edit is the most recent one overall, if it is recent."""
    best = None
    for path, eid in candidates:
        if eid is not None and last_edit_id is not None and 0 <= last_edit_id - eid <= REVERT_WINDOW:
            if best is None or eid > best[1]:
                best = (path, eid)
    return best


def incident(kind, text, action="", extra=None):
    os.makedirs(HOME, exist_ok=True)
    rec = {"t": int(time.time()), "kind": kind, "text": (text or "")[:300], "action": action}
    rec.update(extra or {})
    with open(os.path.join(HOME, "incidents.jsonl"), "a", encoding="utf-8") as fh:
        fh.write(json.dumps(rec) + "\n")
    return rec


def read_incidents(since=0, limit=50):
    path = os.path.join(HOME, "incidents.jsonl")
    out = []
    try:
        with open(path, encoding="utf-8") as fh:
            for ln in fh:
                try:
                    r = json.loads(ln)
                except ValueError:
                    continue
                if r.get("t", 0) >= since:
                    out.append(r)
    except OSError:
        pass
    return out[-limit:]


def dead_services(launchctl_text):
    """`launchctl list` text -> labels in SERVICES that are installed on this Mac (listed) but not running (no pid).
    A label that is not listed at all is not installed here (each Mac names its bridge differently), so it is never "restarted"."""
    up, listed = set(), set()
    for ln in (launchctl_text or "").splitlines():
        parts = ln.split()
        if len(parts) >= 3:
            listed.add(parts[2])
            if parts[0].isdigit():
                up.add(parts[2])
    return [s for s in SERVICES if s in listed and s not in up]
