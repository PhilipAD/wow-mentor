"""XP per hour and gold per hour from the player's own play, by zone and over time.

A watcher samples the feed about once a minute while the game runs (progress.jsonl: time, level, xp, gold, zone, guide). Rates are
computed only over time actually played: two samples more than 5 minutes apart are a break, not slow play. Gold is split into earned
and spent, because a trainer visit would otherwise look like a bad hour. The addon's own long-run zone pace (LEVELING feed section)
is read too, since it goes back further than the samples.
"""
import json, os, re, time

GAP = 300


def sample(feed_section, now=None):
    summ, fast, guides = feed_section("SUMMARY") or "", feed_section("FAST") or "", feed_section("GUIDES") or ""
    kv = dict(re.findall(r"\b(level|xp|xpmax|money_copper)=(\d+)", summ))
    if not {"level", "xp", "xpmax", "money_copper"} <= set(kv):
        return None
    z = re.search(r"^Zone: ([^|\n]+)", fast, re.M)
    g = re.search(r"current guide: .*?(\d+-\d+[^\n]*)$", guides, re.M)
    inst = re.search(r"instanceID=(\d+)", fast)
    return {"t": int(now or time.time()), "level": int(kv["level"]), "xp": int(kv["xp"]), "xpmax": int(kv["xpmax"]), "money": int(kv["money_copper"]),
            "zone": z.group(1).strip() if z else "?", "guide": g.group(1).strip() if g else "?"}


def record(s, path):
    """Append the sample when something changed or 5 minutes passed. Returns True when written."""
    if not s:
        return False
    last = None
    try:
        with open(path, "rb") as fh:
            fh.seek(max(0, os.path.getsize(path) - 600))
            lines = fh.read().decode("utf-8", "replace").strip().splitlines()
            last = json.loads(lines[-1]) if lines else None
    except (OSError, ValueError):
        last = None
    if last and all(last.get(k) == s[k] for k in ("level", "xp", "money", "zone")) and s["t"] - last.get("t", 0) < GAP:
        return False
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "a", encoding="utf-8") as fh:
            fh.write(json.dumps(s) + "\n")
        return True
    except OSError:
        return False


def load(path, since=0):
    out = []
    try:
        with open(path, encoding="utf-8") as fh:
            for ln in fh:
                try:
                    r = json.loads(ln)
                    if r.get("t", 0) >= since:
                        out.append(r)
                except ValueError:
                    pass
    except OSError:
        pass
    return out


def rates(samples, now=None):
    """-> {"overall": {...}, "last_hour": {...}, "zones": {zone: {...}}} with minutes played, xp, earned, spent, xp_h, gold_h."""
    now = now or time.time()
    def blank():
        return {"min": 0.0, "xp": 0, "earned": 0, "spent": 0}
    tot, hour, zones = blank(), blank(), {}
    for a, b in zip(samples, samples[1:]):
        dt = b["t"] - a["t"]
        if dt <= 0 or dt > GAP:
            continue
        if b["level"] == a["level"]:
            dxp = b["xp"] - a["xp"]
        elif b["level"] == a["level"] + 1:
            dxp = (a["xpmax"] - a["xp"]) + b["xp"]
        else:
            dxp = 0
        dxp = max(dxp, 0)
        dg = b["money"] - a["money"]
        for acc in [tot, zones.setdefault(a["zone"], blank())] + ([hour] if now - b["t"] <= 3600 else []):
            acc["min"] += dt / 60.0; acc["xp"] += dxp
            if dg >= 0:
                acc["earned"] += dg
            else:
                acc["spent"] += -dg
    def fin(x):
        h = x["min"] / 60.0
        x["xp_h"] = round(x["xp"] / h) if h > 0.05 else None
        x["earned_h"] = round(x["earned"] / h) if h > 0.05 else None
        x["min"] = round(x["min"], 1)
        return x
    return {"overall": fin(tot), "last_hour": fin(hour), "zones": {z: fin(v) for z, v in zones.items()}}


def zone_pace(leveling_text):
    """The addon's long-run pace: [(zone, xp per hour, minutes, deaths)]."""
    m = re.search(r"zone pace: (.+?)(?:\nquests timed|\Z)", leveling_text or "", re.S)
    if not m:
        return []
    out = []
    for z, xph, mins, deaths in re.findall(r"([A-Z][\w' ]+?) (\d+) xp/h over (\d+) min, (\d+)\s*deaths", m.group(1).replace("\n", " ")):
        out.append((z.strip(), int(xph), int(mins), int(deaths)))
    return out


def gold(c):
    c = int(round(c or 0))
    return ("%dg " % (c // 10000) if c >= 10000 else "") + "%ds" % (c % 10000 // 100)


def findings(samples, leveling_text="", now=None, xp_to_level=None):
    """Sentences with their basis, for the insights list: (key, text, minutes, weight)."""
    out = []
    r = rates(samples, now)
    o, h = r["overall"], r["last_hour"]
    if o["xp_h"] is not None and o["min"] >= 20:
        txt = "XP per hour while playing: %s over %d minutes sampled" % (format(o["xp_h"], ","), o["min"])
        if h["xp_h"] is not None and h["min"] >= 15:
            txt += "; the last hour %s" % format(h["xp_h"], ",")
        if xp_to_level and (h["xp_h"] or o["xp_h"]):
            txt += ". At that pace the next one is about %d minutes of play away" % round(xp_to_level / max(h["xp_h"] or o["xp_h"], 1) * 60)
        out.append(("xp", txt + ".", int(o["min"]), 88))
        zs = sorted(((v["xp_h"], z, v["min"]) for z, v in r["zones"].items() if v["min"] >= 15 and v["xp_h"] is not None), reverse=True)
        if len(zs) >= 2:
            out.append(("xpzone", "XP per hour by zone (sampled): " + ", ".join("%s %s (%d min)" % (z, format(x, ","), m) for x, z, m in zs[:4]) + ".", int(sum(m for _x, _z, m in zs)), 70))
    pace = zone_pace(leveling_text)
    if len(pace) >= 2:
        best = sorted(pace, key=lambda p: -p[1])
        out.append(("pace", "Longer history from the game: " + ", ".join("%s %s XP an hour over %d min with %d deaths" % (z, format(x, ","), m, d) for z, x, m, d in best[:4]) +
                    ". Fastest so far: %s." % best[0][0], sum(p[2] for p in pace), 82))
    if o["earned_h"] is not None and o["min"] >= 20:
        txt = "Gold per hour while playing: earned %s an hour, spent %s in total over %d minutes" % (gold(o["earned_h"]), gold(o["spent"]), o["min"])
        zs = sorted(((v["earned_h"], z, v["min"]) for z, v in r["zones"].items() if v["min"] >= 15 and v["earned_h"] is not None), reverse=True)
        if len(zs) >= 2:
            txt += ". By zone: " + ", ".join("%s %s an hour" % (z, gold(x)) for x, z, _m in zs[:3])
        out.append(("gold", txt + ".", int(o["min"]), 66))
    return out
