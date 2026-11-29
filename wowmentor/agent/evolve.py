"""The combo rows improve themselves from his fights.

For every situation the combo window knows (one enemy, two, three or more, each player class) the fights are grouped by how he
actually opened (the first three casts). When one opening has clearly done better than the rest, with enough fights on both sides,
that opening becomes the row for the situation. Everything is recomputed from all stored fights each time, so a row that stops being
better drops back to the built-in one by itself. Each change is written down with its numbers.

"Better" for mobs: no more deaths, and at least 12% fewer seconds per kill. For players: a higher win rate with no more deaths.
Needs 6 fights with the opening and 6 without. Spells he never used in an opening cannot be judged here.
"""
import statistics

MIN_N = 6
GAIN = 0.12
DEFAULT_TAIL = {"one": ["Bane of Agony", "Corruption", "Immolate", "Shadow Bolt"], "two": ["Bane of Agony", "Corruption", "Immolate", "Shadow Bolt"],
                "three": ["Fear", "Corruption", "Bane of Agony", "Rain of Fire"]}
SKIP = ("Life Tap", "Create ", "Summon ", "Demon Armor", "Demon Skin", "Lesser Healthstone", "Minor Healthstone", "Healthstone", "Soulstone", "First Aid", "Healing Potion", "Restore Mana", "Will to Survive")


def situation(f, class_of=None):
    k = f.get("kind", "")
    if k == "pack1":
        return "one"
    if k == "pack2":
        return "two"
    if k in ("pack3", "pack4"):
        return "three"
    if k == "pvp" and class_of:
        c = class_of(f.get("enemy_spells", []))
        return ("pvp:" + c.upper()) if c else None
    return None


def opening(f):
    seq = []
    for sp in f.get("opener") or []:
        if sp.startswith(SKIP) or sp in seq:
            continue
        seq.append(sp)
    return tuple(seq[:3])


def _stats(fs, pvp):
    n = len(fs)
    deaths = sum(1 for f in fs if f.get("deaths")) / n
    if pvp:
        return {"n": n, "deaths": deaths, "score": sum(1 for f in fs if f.get("kills") and not f.get("deaths")) / n}
    spk = [f["seconds"] / f["kills"] for f in fs if f.get("kills")]
    return {"n": n, "deaths": deaths, "score": statistics.median(spk) if len(spk) >= 3 else None}


def propose(fights, class_of=None):
    """-> ({key: {"seq", "note"}}, [evidence rows]). Recomputed from scratch every call."""
    groups = {}
    for f in fights:
        if f.get("damage", 0) <= 0 or f.get("seconds", 0) < 6:
            continue
        key, op = situation(f, class_of), opening(f)
        if key and len(op) >= 2:
            groups.setdefault(key, {}).setdefault(op, []).append(f)
    rows, evidence = {}, []
    for key, ops in groups.items():
        pvp = key.startswith("pvp:")
        allf = [f for fs in ops.values() for f in fs]
        best = None
        for op, fs in ops.items():
            rest = [f for f in allf if opening(f) != op]
            if len(fs) < MIN_N or len(rest) < MIN_N:
                continue
            a, b = _stats(fs, pvp), _stats(rest, pvp)
            if a["score"] is None or b["score"] is None or a["deaths"] > b["deaths"]:
                continue
            gain = (a["score"] - b["score"]) if pvp else (b["score"] - a["score"]) / b["score"]
            if gain >= GAIN and (best is None or gain > best[0]):
                best = (gain, op, a, b)
        if best:
            gain, op, a, b = best
            seq = list(op) + [x for x in DEFAULT_TAIL.get(key, ["Corruption", "Bane of Agony", "Fear", "Drain Life"]) if x not in op]
            if pvp:
                note = "From your fights: this opening won %d%% of %d fights, others %d%% of %d." % (round(100 * a["score"]), a["n"], round(100 * b["score"]), b["n"])
            else:
                note = "From your fights: %d%% faster kills over %d fights (%.0f sec a kill against %.0f)." % (round(100 * gain), a["n"], a["score"], b["score"])
            rows[key] = {"seq": seq[:6], "note": note}
            evidence.append({"key": key, "opening": list(op), "n": a["n"], "others": b["n"], "gain": round(gain, 3), "deaths": round(a["deaths"], 2), "deaths_others": round(b["deaths"], 2)})
    return rows, evidence


def coverage(fights, class_of=None):
    """How much data each situation has, so it is clear what cannot be judged yet."""
    out = {}
    for f in fights:
        key = situation(f, class_of)
        if key and f.get("damage", 0) > 0:
            d = out.setdefault(key, {"fights": 0, "openings": {}})
            d["fights"] += 1
            op = " > ".join(opening(f)) or "(unknown)"
            d["openings"][op] = d["openings"].get(op, 0) + 1
    return out
