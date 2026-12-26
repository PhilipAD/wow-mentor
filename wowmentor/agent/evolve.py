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
# Affliction from 30: DoTs, then Drain Life as the filler (Soul Siphon +36% with Corruption, Bane of Agony and Siphon Life up; Drain Life
# ranks 1-4 +20% on 11 Dec). Shadow Bolt only on a Nightfall proc, so it is never in the tail. Wowhead Forever leveling guide, 22 Dec 2026.
DEFAULT_TAIL = {"one": ["Bane of Agony", "Corruption", "Siphon Life", "Drain Life"], "two": ["Corruption", "Bane of Agony", "Fear", "Drain Life"],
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


# When he always opens the same way there is nothing to compare, so one alternative is put on trial until it has MIN_N fights.
# Challengers come from his own measurements (Corruption does the most damage per second spent casting) and the usual advice.
CHALLENGER = {"one": ("Corruption", "Bane of Agony", "Immolate"), "two": ("Corruption", "Bane of Agony", "Fear"), "three": ("Fear", "Corruption", "Bane of Agony")}
TRIAL_MIN = 12


def experiments(fights, class_of=None):
    """-> {key: {"seq", "note", "have", "need"}}: an opening to try where the data cannot yet compare two openings."""
    out = {}
    for key, d in coverage(fights, class_of).items():
        if key not in CHALLENGER or d["fights"] < TRIAL_MIN:
            continue
        ops = sorted(d["openings"].items(), key=lambda kv: -kv[1])
        usual = ops[0][0]
        rest = d["fights"] - ops[0][1]
        if rest >= MIN_N and len(ops) > 1 and ops[1][1] >= MIN_N:
            continue                                   # a second opening already has enough fights: propose() judges it
        trial = CHALLENGER[key]
        if " > ".join(trial) == usual:
            trial = next((tuple(o.split(" > ")) for o, _n in ops[1:] if o != "(unknown)" and len(o.split(" > ")) >= 2), None)
            if not trial:
                continue
        have = d["openings"].get(" > ".join(trial), 0)
        if have >= MIN_N:
            continue
        seq = list(trial) + [x for x in DEFAULT_TAIL[key] if x not in trial]
        out[key] = {"seq": seq[:6], "have": have, "need": MIN_N, "usual": usual,
                    "note": "Trial %d of %d: open this way so it can be measured against your usual opening." % (have + 1, MIN_N)}
    return out


# ---------------------------------------------------------------- how long a fight will last
# The row should fit the fight: a 24 second DoT is wasted on something that dies in 8. Kill times come from his own fights, per mob
# name (median seconds per kill when he fought it alone), with the median over all single fights as the fallback.
def _one_kill(f):
    return f.get("kind") == "pack1" and f.get("kills") == 1 and not f.get("deaths") and f.get("seconds", 0) >= 3 and f.get("targets") and not f["targets"][0].get("player")


def ttk_table(fights, limit=180):
    """-> {"names": {mob: seconds}, "default": seconds, "n": fights used}. Names with at least 2 clean kills, newest first up to `limit`."""
    by, order = {}, []
    for f in sorted(fights, key=lambda x: -x.get("start", 0)):
        if _one_kill(f):
            nm = f["targets"][0]["name"]
            if nm not in by:
                order.append(nm)
            by.setdefault(nm, []).append(f["seconds"])
    allv = [v for vs in by.values() for v in vs]
    if len(allv) < 5:
        return None
    names = {nm: round(statistics.median(by[nm]), 1) for nm in order if len(by[nm]) >= 2 and len(nm) <= 48}
    return {"names": dict(list(names.items())[:limit]), "default": round(statistics.median(allv), 1), "n": len(allv)}


def ttk_accuracy(fights):
    """How good the prediction is, measured honestly: each kill is predicted from the OTHER kills of that mob (or the overall median
    when there are none) and compared with what happened. -> {"n", "median_error_s", "within_5s", "class_right"} or None."""
    rows = [(f["targets"][0]["name"], f["seconds"]) for f in fights if _one_kill(f)]
    if len(rows) < 8:
        return None
    cls = lambda s: "short" if s < 10 else ("long" if s > 25 else "normal")
    errs, right = [], 0
    for i, (nm, secs) in enumerate(rows):
        same = [s for j, (n2, s) in enumerate(rows) if j != i and n2 == nm]
        rest = [s for j, (_n2, s) in enumerate(rows) if j != i]
        pred = statistics.median(same) if len(same) >= 2 else statistics.median(rest)
        errs.append(abs(pred - secs))
        right += cls(pred) == cls(secs)
    return {"n": len(rows), "median_error_s": round(statistics.median(errs), 1), "within_5s": round(sum(1 for e in errs if e <= 5) / len(errs), 2), "class_right": round(right / len(rows), 2)}
