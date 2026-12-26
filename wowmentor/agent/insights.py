"""Findings from the player's own fights: measured, with counts, never from a guide.

Input is the list of fight summaries the combat watcher stores (fights.jsonl). Every finding says how many fights it rests on, and is
marked "early" below 15 per side. Differences use medians, so one odd fight does not decide anything. Nothing here is causal proof:
a finding says what went together in his fights, and names the obvious other explanation where there is one.
"""
import statistics

PET_OF = {"Pet: Firebolt": "Imp", "Pet: Lash of Pain": "Succubus", "Pet: Torment": "Voidwalker", "Pet: Suffering": "Voidwalker", "Pet: Spell Lock": "Felhunter", "Pet: Shadow Bite": "Felhunter"}
MIN_N = 5


def med(xs):
    return statistics.median(xs) if xs else 0.0


def pet_of(f):
    for s in f.get("spells", []):
        if s["spell"] in PET_OF:
            return PET_OF[s["spell"]]
    return "Pet (melee only)" if any(s["spell"].startswith("Pet: ") for s in f.get("spells", [])) else "no pet"


def cast_any(f, names):
    return any((s.get("casts") or s.get("apps")) and s["spell"].startswith(names) for s in f.get("spells", []))


def _tag(n1, n2=None):
    n = min(n1, n2) if n2 is not None else n1
    return "early signal" if n < 15 else "solid"


def spell_efficiency(fights):
    agg = {}
    for f in fights:
        for s in f.get("spells", []):
            if s["spell"].startswith("Pet: ") or not s.get("casts"):
                continue
            a = agg.setdefault(s["spell"], {"dmg": 0.0, "casts": 0, "mana": 0.0, "time": 0.0})
            a["dmg"] += s.get("damage", 0); a["casts"] += s["casts"]
            a["mana"] += s["casts"] * (s.get("cost") or 0)
            a["time"] += s["casts"] * max(s.get("cast_time") or 0, 1.5)
    rows = []
    for name, a in agg.items():
        if a["casts"] >= 10 and a["dmg"] > 0:
            rows.append({"spell": name, "casts": a["casts"], "dmg_per_cast": round(a["dmg"] / a["casts"]), "dmg_per_mana": round(a["dmg"] / a["mana"], 2) if a["mana"] else None,
                         "dmg_per_cast_second": round(a["dmg"] / a["time"], 1)})
    return rows


def usage_audit(fights, known=None):
    """Is each spell used when its situation comes up? Returns only the ones that are clearly under-used, each with its counts.
    A spell that is used about as often as its situation arises is not mentioned at all. `known` = spell names in his spellbook
    (None = judge only spells he has cast at least once)."""
    cast_ever = {s["spell"] for f in fights for s in f.get("spells", []) if s.get("casts") or s.get("apps")}
    has = (lambda n: n in known) if known is not None else (lambda n: n in cast_ever)
    real = [f for f in fights if f.get("damage", 0) > 0 and f.get("casts", 2) >= 2 and f.get("seconds", 0) >= 6]
    out = []
    def rate(situation, used, name, need, expect, say):
        """situation: fights where the spell fits; flag when it was used in under `expect` of at least `need` such fights."""
        if len(situation) < need:
            return
        n = len([f for f in situation if used(f)])
        if n / len(situation) < expect:
            out.append({"key": "usage:" + name, "spell": name, "used": n, "of": len(situation), "text": say % (n, len(situation))})
    mobs = [f for f in real if f["kind"].startswith("pack")]
    longer = [f for f in mobs if f["seconds"] >= 20]
    if any(has(c) for c in ("Curse of Weakness", "Curse of Recklessness", "Curse of Tongues", "Curse of the Elements")):
        rate(longer, lambda f: cast_any(f, ("Curse of",)), "Curse", 8, 0.5, "A curse in %d of %d fights of 20 seconds or more. It is one instant cast beside Bane of Agony: Curse of the Elements on mobs with a lot of health (it raises your Shadow damage), Weakness on hard hitters.")
    if has("Amplify Curse"):
        rate(longer, lambda f: cast_any(f, ("Amplify Curse",)), "Amplify Curse", 10, 0.15, "Amplify Curse in %d of %d longer fights. It is free and off the global cooldown: press it before Bane of Agony whenever it is ready.")
    packs = [f for f in mobs if f["kind"] in ("pack2", "pack3", "pack4")]
    if has("Fear"):
        rate(packs, lambda f: cast_any(f, ("Fear", "Howl of Terror")), "Fear", 8, 0.4, "Fear in %d of %d pulls of 2 or more. Fear the second mob at the start, not when it is going wrong.")
    hurt = [f for f in mobs if f.get("taken", 0) >= 300 and f["seconds"] >= 15]
    if has("Drain Life"):
        rate(hurt, lambda f: cast_any(f, ("Drain Life",)), "Drain Life", 6, 0.35, "Drain Life in %d of %d fights where you took 300 damage or more. It heals you while it damages.")
    died = [f for f in real if f.get("deaths")]
    rate(died, lambda f: cast_any(f, ("Minor Healthstone", "Lesser Healthstone", "Healthstone", "Greater Healthstone", "Major Healthstone")), "Healthstone", 3, 0.5,
         "A Healthstone in %d of the %d fights you died in. Keep one made and use it before half health.")
    big = [f for f in mobs if f["kind"] in ("pack3", "pack4")]
    if has("Rain of Fire") or has("Hellfire"):
        rate(big, lambda f: cast_any(f, ("Rain of Fire", "Hellfire")), "Rain of Fire", 6, 0.4, "Rain of Fire or Hellfire in %d of %d pulls of 3 or more. Use it when they stand together.")
    oom = [f for f in mobs if f.get("max_mana") and f.get("mana_end") is not None and f["mana_end"] < 0.2 * f["max_mana"] and f["seconds"] >= 15]
    if has("Life Tap"):
        rate(oom, lambda f: cast_any(f, ("Life Tap",)), "Life Tap", 5, 0.5, "Life Tap in %d of %d fights that ended under 20%% mana. Tap while your demon holds the mob.")
    pvp = [f for f in real if f["kind"] == "pvp"]
    if has("Fear"):
        rate(pvp, lambda f: cast_any(f, ("Fear", "Howl of Terror", "Death Coil")), "Fear in PvP", 4, 0.6, "Fear in %d of %d fights against players. Fear is how a Warlock wins time against a player.")
    return out


def parse_top(top):
    """'Antara Warrior 41.2 | Doom* WARLOCK 24.4' -> [{'name', 'class', 'dps', 'me'}]. A star after the name marks him."""
    out = []
    for part in str(top or "").split(" | "):
        bits = part.rsplit(" ", 2)
        if len(bits) != 3:
            continue
        try:
            dps = float(bits[2])
        except ValueError:
            continue
        out.append({"name": bits[0].rstrip("*"), "class": bits[1].upper(), "dps": dps, "me": bits[0].endswith("*")})
    return out


def rank_summary(ranks):
    """Group fights from the game's damage meter -> numbers, or None. `ranks`: rows {rank, of, share, dps, top}."""
    rows = [r for r in (ranks or []) if r.get("of", 0) >= 2 and r.get("rank")]
    if len(rows) < 3:
        return None
    avg_rank = sum(r["rank"] for r in rows) / len(rows)
    share = sum(r.get("share", 0) for r in rows) / len(rows)
    best, others_same = [], []
    mine = []
    for r in rows:
        es = parse_top(r.get("top"))
        me = next((e for e in es if e["me"]), None)
        if not me:
            continue
        mine.append(me["dps"])
        top_other = max((e["dps"] for e in es if not e["me"]), default=0)
        best.append(top_other)
        for e in es:
            if not e["me"] and e["class"] == me["class"]:
                others_same.append((e["name"], e["dps"], me["dps"]))
    return {"n": len(rows), "avg_rank": round(avg_rank, 1), "share": round(share), "mine": round(sum(mine) / len(mine), 1) if mine else None,
            "best_other": round(sum(best) / len(best), 1) if best else None, "same_class": others_same}


def _avg(v):
    return sum(v) / len(v) if v else None


def targets(ranks, n=10):
    """The three numbers he steers by, from his last `n` group fights against the `n` before: casts a minute (22), idle seconds a
    fight (under 3) and group rank (top 2). -> list of {"key", "now", "before", "goal", "ok", "better"} (before may be None)."""
    rows = [r for r in (ranks or []) if r.get("of", 0) >= 2 and r.get("rank")]
    if len(rows) < 3:
        return []
    def vals(part):
        cpm = [60.0 * r["casts"] / r["fight_secs"] for r in part if r.get("casts") is not None and (r.get("fight_secs") or 0) >= 8]
        idle = [r["idle"] for r in part if r.get("idle") is not None and (r.get("fight_secs") or 0) >= 8]
        return _avg(cpm), _avg(idle), _avg([r["rank"] for r in part])
    now, before = vals(rows[-n:]), vals(rows[-2 * n:-n]) if len(rows) >= n + 3 else (None, None, None)
    spec = (("casts", 0, 22, True), ("idle", 1, 3, False), ("rank", 2, 2, False))
    out = []
    for key, i, goal, higher in spec:
        if now[i] is None:
            continue
        ok = now[i] >= goal if higher else now[i] <= goal
        better = None if before[i] is None else ((now[i] > before[i]) == higher if now[i] != before[i] else None)
        out.append({"key": key, "now": round(now[i], 1), "before": None if before[i] is None else round(before[i], 1), "goal": goal, "ok": ok, "better": better})
    return out


def targets_text(ranks, n=10):
    label = {"casts": ("Casts a minute", "target 22 or more"), "idle": ("Idle seconds a fight", "target under 3"), "rank": ("Group rank", "target top 2")}
    L = []
    for t in targets(ranks, n):
        name, goal = label[t["key"]]
        col = "#5bd37a" if t["ok"] else "#ff5a36"
        trend = "" if t["better"] is None else (" (better than %s)" % t["before"] if t["better"] else " (worse than %s)" % t["before"])
        L.append("[c=%s]%s: %s[/c], %s%s" % (col, name, t["now"], goal, trend))
    return "\n".join(L)


def dungeon_report(ranks, t0, t1, zone=None):
    """One message for a finished dungeon run, from the group fights between t0 and t1. None when there were fewer than 3."""
    rows = [r for r in (ranks or []) if t0 <= (r.get("t") or 0) <= t1 and r.get("of", 0) >= 2 and r.get("rank")]
    if len(rows) < 3:
        return None
    mine, per = [], {}
    for r in rows:
        for e in parse_top(r.get("top")):
            if e["me"]:
                mine.append(e["dps"])
            else:
                per.setdefault((e["name"], e["class"]), []).append(e["dps"])
    if not mine:
        return None
    me = _avg(mine)
    top = max(((k, _avg(v)) for k, v in per.items() if len(v) >= max(3, len(rows) // 3)), key=lambda kv: kv[1], default=None)
    idle = sum(r.get("idle") or 0 for r in rows)
    secs = sum(r.get("fight_secs") or r.get("secs") or 0 for r in rows)
    cpm = _avg([60.0 * r["casts"] / r["fight_secs"] for r in rows if r.get("casts") is not None and (r.get("fight_secs") or 0) >= 8])
    txt = "%s done: %d group fights, average rank #%.1f, %.0f DPS." % (zone or "Dungeon", len(rows), _avg([r["rank"] for r in rows]), me)
    if top and top[1] > me:
        txt += " Top: %s (%s) %.0f, you were at %d%%." % (top[0][0].split(" ")[0], top[0][1].title(), top[1], round(100 * me / top[1]))
    elif top:
        txt += " You led the group (next: %s %.0f)." % (top[0][0].split(" ")[0], top[1])
    if cpm is not None:
        txt += " Casts a minute %.0f." % cpm
    measured = any(r.get("idle") is not None for r in rows)      # older records carry no idle or cast counts
    if secs and measured:
        txt += " Idle %ds (%d%% of the fighting)." % (idle, round(100.0 * idle / secs))
    if secs and measured and idle / float(secs) >= 0.08:
        txt += " Biggest fix: the idle time."
    elif cpm is not None and cpm < 20:
        txt += " Biggest fix: cast faster, 22 a minute or more."
    elif top and top[1] > me * 1.25:
        txt += " Biggest fix: Rain of Fire on held packs and a full mana pool at each pull."
    return txt


def findings(fights, known=None, extra=None, ranks=None):
    """-> list of {"key", "text", "n", "strength"} ordered by usefulness. `extra`: (key, text, minutes, weight) rows from progress.py."""
    out = []
    def add(key, text, n, strength=None, weight=50):
        out.append({"key": key, "text": text, "n": n, "strength": strength or _tag(n), "weight": weight})
    # only fights he actually fought: being hit while running past is not a fight
    mobs = [f for f in fights if f.get("kind", "").startswith("pack") and f.get("seconds", 0) >= 6 and f.get("damage", 0) > 0 and f.get("casts", 2) >= 2]
    # casting rate decides damage: measured from his own fights
    cr = [f for f in fights if f.get("seconds", 0) >= 15 and f.get("damage", 0) > 0 and f.get("cpm")]
    lo = [f["dps"] for f in cr if f["cpm"] < 14]
    hi = [f["dps"] for f in cr if f["cpm"] >= 22]
    mid = [f["dps"] for f in cr if 14 <= f["cpm"] < 22]
    if len(lo) >= 5 and len(hi) >= 5:
        import statistics as _st
        add("castrate", "Casts a minute decide your damage: under 14 casts a minute %d DPS (%d fights, %d%% of them), 14 to 22 %d DPS, 22 or more %d DPS (%d fights). Keep casting the whole fight." % (
            round(_st.median(lo)), len(lo), round(100 * len(lo) / len(cr)), round(_st.median(mid)) if mid else 0, round(_st.median(hi)), len(hi)), len(cr), None, 80)
    # pulling with a full mana pool: DPS in fights that start under 85% against fights that start full
    sm = [f for f in fights if f.get("seconds", 0) >= 15 and f.get("damage", 0) > 0 and f.get("mana_start") and f.get("max_mana")]
    lowm = [f["dps"] for f in sm if f["mana_start"] < 0.85 * f["max_mana"]]
    fullm = [f["dps"] for f in sm if f["mana_start"] >= 0.95 * f["max_mana"]]
    if len(lowm) >= 5 and len(fullm) >= 5:
        import statistics as _st2
        add("startmana", "You started %d%% of your fights under 85%% mana (%d DPS) against %d DPS when you pulled with a full pool (%d fights). Drink to full before the pull." % (
            round(100 * len(lowm) / len(sm)), round(_st2.median(lowm)), round(_st2.median(fullm)), len(fullm)), len(sm), None, 70)
    # where he stands among the people he plays with, from the game's own damage meter
    rs = rank_summary(ranks)
    if rs:
        txt = "In %d group fights you ranked #%.1f on average and did %d%% of the group's damage (%s DPS)." % (rs["n"], rs["avg_rank"], rs["share"], rs["mine"])
        if rs["best_other"]:
            txt += " The best player in those fights averaged %s DPS." % rs["best_other"]
        if rs["same_class"]:
            nm = {}
            for name, d, m in rs["same_class"]:
                nm.setdefault(name, []).append((d, m))
            name, v = max(nm.items(), key=lambda kv: len(kv[1]))
            txt += " Another %s, %s, averaged %.1f DPS against your %.1f in %d of the same fights." % (name and "of your class", name, sum(d for d, _ in v) / len(v), sum(m for _, m in v) / len(v), len(v))
        add("rank", txt, rs["n"], None, 85)
    # what enemy players actually did to him, by class (from every cast, buff and debuff in the log)
    try:
        from . import combatknow as K
        byc = {}
        for f in fights:
            if f.get("kind") != "pvp":
                continue
            cls = K.class_from_spells(f.get("enemy_spells", []))
            if cls:
                d = byc.setdefault(cls, {"n": 0, "lost": 0, "won": 0, "casts": {}, "debuffs": {}, "buffs": {}})
                d["n"] += 1; d["lost"] += 1 if f.get("deaths") else 0; d["won"] += 1 if f.get("kills") and not f.get("deaths") else 0
                for k, v in (f.get("enemy_casts") or {}).items():
                    d["casts"][k] = d["casts"].get(k, 0) + v
                for k, v in (f.get("debuffs_on_me") or {}).items():
                    d["debuffs"][k] = d["debuffs"].get(k, 0) + v
                for k, v in (f.get("enemy_buffs") or {}).items():
                    d["buffs"][k] = d["buffs"].get(k, 0) + v
        for cls, d in sorted(byc.items(), key=lambda kv: -kv[1]["n"]):
            top = lambda m, n=4: ", ".join("%s x%d" % (k, v) for k, v in sorted(m.items(), key=lambda kv: -kv[1])[:n])
            bits = []
            if d["casts"]:
                bits.append("cast " + top(d["casts"]))
            if d["debuffs"]:
                bits.append("put on you " + top(d["debuffs"], 3))
            if d["buffs"]:
                bits.append("used " + top(d["buffs"], 3))
            if bits:
                add("enemy:" + cls, "%s (%d fight%s, won %d, lost %d): %s." % (cls, d["n"], "" if d["n"] == 1 else "s", d["won"], d["lost"], "; ".join(bits)), d["n"], "early signal" if d["n"] < 5 else "solid", 58)
    except Exception:
        pass
    if len(mobs) < MIN_N:
        rows = [{"key": k, "text": t, "n": m, "strength": "solid" if m >= 120 else "early signal", "weight": w} for k, t, m, w in (extra or [])]
        return out + rows + [{"key": "more", "text": "Only %d fights stored. Findings start at %d." % (len(mobs), MIN_N), "n": len(mobs), "strength": "none", "weight": 0}]
    # 1. damage per mana and per second of casting, measured
    eff = spell_efficiency(fights)
    pm = sorted([e for e in eff if e["dmg_per_mana"]], key=lambda e: -e["dmg_per_mana"])
    if len(pm) >= 2:
        add("mana", "Damage per mana, measured: " + ", ".join("%s %.1f" % (e["spell"], e["dmg_per_mana"]) for e in pm[:4]) + ". %s gives %.1f times the damage per mana of %s." % (
            pm[0]["spell"], pm[0]["dmg_per_mana"] / max(pm[-1]["dmg_per_mana"], 0.01), pm[-1]["spell"]), sum(e["casts"] for e in pm), "solid" if min(e["casts"] for e in pm[:2]) >= 30 else "early signal", 80)
    ps = sorted(eff, key=lambda e: -e["dmg_per_cast_second"])
    if len(ps) >= 2:
        add("tempo", "Damage per second spent casting: " + ", ".join("%s %.0f" % (e["spell"], e["dmg_per_cast_second"]) for e in ps[:4]) + ".", sum(e["casts"] for e in ps), None, 60)
    # 2. which demon: speed and safety
    by = {}
    for f in mobs:
        by.setdefault(pet_of(f), []).append(f)
    pets = {k: v for k, v in by.items() if len(v) >= MIN_N}
    if len(pets) >= 2:
        rows = sorted(((med([x["total_dps"] for x in v]), med([x["taken"] / max(x["seconds"], 1) for x in v]), sum(1 for x in v if x["deaths"]) / len(v), k, len(v)) for k, v in pets.items()), reverse=True)
        add("pet", "By demon: " + "; ".join("%s %.0f total DPS, you take %.1f a second, died in %d%% (%d fights)" % (k, d, t, round(100 * dr), n) for d, t, dr, k, n in rows) +
            ". Other explanation: you may use each demon on different mobs.", sum(r[4] for r in rows), _tag(min(r[4] for r in rows)), 75)
    # 3. curses: do fights with one go better
    longer = [f for f in mobs if f["seconds"] >= 20]
    wc, nc = [f for f in longer if cast_any(f, ("Curse of",))], [f for f in longer if not cast_any(f, ("Curse of",))]
    if len(wc) >= MIN_N and len(nc) >= MIN_N:
        a, b = med([x["taken"] / x["seconds"] for x in wc]), med([x["taken"] / x["seconds"] for x in nc])
        add("curse", "With a curse you take %.1f damage a second, without one %.1f (%d and %d longer fights)." % (a, b, len(wc), len(nc)), len(wc) + len(nc), _tag(len(wc), len(nc)), 70)
    elif len(nc) >= MIN_N:
        add("curse", "No measurement of curses yet: only %d of %d longer fights had one. Cast a curse in the next few fights and this will compare them." % (len(wc), len(longer)), len(longer), "none", 40)
    # 4. Fear on packs
    packs = [f for f in mobs if f["kind"] in ("pack2", "pack3", "pack4")]
    wf, nf = [f for f in packs if cast_any(f, ("Fear", "Howl of Terror"))], [f for f in packs if not cast_any(f, ("Fear", "Howl of Terror"))]
    if len(wf) >= MIN_N and len(nf) >= MIN_N:
        a, b = med([x["taken"] / x["seconds"] for x in wf]), med([x["taken"] / x["seconds"] for x in nf])
        da, db = sum(1 for x in wf if x["deaths"]) / len(wf), sum(1 for x in nf if x["deaths"]) / len(nf)
        add("fear", "Pulls of 2 or more: with Fear you take %.1f a second and died in %d%%, without Fear %.1f and %d%% (%d and %d fights).%s" % (a, round(100 * da), b, round(100 * db), len(wf), len(nf),
            " Other explanation: you reach for Fear when a pull is already going badly, so this does not show Fear hurting. Try Fear at the start of the pull and it will compare again." if a > b else ""),
            len(wf) + len(nf), _tag(len(wf), len(nf)), 72)
    # 5. pull size: kills per minute of fighting, and risk
    rows = []
    for k in ("pack1", "pack2", "pack3", "pack4"):
        v = [f for f in mobs if f["kind"] == k]
        if len(v) >= MIN_N:
            secs = sum(x["seconds"] for x in v)
            rows.append((k, sum(x["kills"] for x in v) / max(secs / 60.0, 0.1), sum(1 for x in v if x["deaths"]) / len(v), len(v)))
    if len(rows) >= 2:
        best = max(rows, key=lambda r: r[1] * (1 - 2 * r[2]))
        add("pull", "Kills per minute of fighting: " + ", ".join("%s %.1f (died in %d%%, %d fights)" % (k.replace("pack", "pulls of "), kpm, round(100 * dr), n) for k, kpm, dr, n in rows) +
            ". Best trade of speed and risk so far: %s." % best[0].replace("pack", "pulls of "), sum(r[3] for r in rows), _tag(min(r[3] for r in rows)), 85)
    # 6. the mobs that hurt most
    hurt = {}
    for f in mobs:
        for name, dmg in (f.get("taken_by") or {}).items():
            h = hurt.setdefault(name, [0.0, 0, 0]); h[0] += dmg; h[1] += 1; h[2] += 1 if f["deaths"] else 0
    top = sorted(((d / n, name, n, k) for name, (d, n, k) in hurt.items() if n >= 3 and name != "nil"), reverse=True)[:3]
    if top:
        add("danger", "Hits hardest per fight: " + ", ".join("%s %.0f damage a fight (%d fights%s)" % (name, avg, n, ", %d deaths" % k if k else "") for avg, name, n, k in top) + ".", sum(t[2] for t in top), None, 45)
    # 7. mana at the end
    withmana = [f for f in mobs if f.get("max_mana") and f.get("mana_end") is not None and f["seconds"] >= 15]
    if len(withmana) >= MIN_N:
        low = [f for f in withmana if f["mana_end"] < 0.2 * f["max_mana"]]
        add("oom", "You ended %d of %d longer fights under 20%% mana.%s" % (len(low), len(withmana), " Mana is not what limits you: you can afford the curse and every DoT." if len(low) * 5 < len(withmana) else " Mana is limiting you: lean on the best damage per mana above."),
            len(withmana), None, 55)
    deb = {}
    for f in mobs:
        for k, v in (f.get("debuffs_on_me") or {}).items():
            deb[k] = deb.get(k, 0) + 1
    if deb:
        common = sorted(deb.items(), key=lambda kv: -kv[1])[:4]
        if common[0][1] >= 3:
            add("debuffs", "Debuffs mobs put on you most: " + ", ".join("%s (%d fights)" % kv for kv in common) + ".", sum(v for _k, v in common), None, 35)
    for u in usage_audit(fights, known):
        add(u["key"], "Under-used: " + u["text"], u["of"], _tag(u["of"]), 78)
    for key, text, minutes, weight in (extra or []):
        add(key, text, minutes, "solid" if minutes >= 120 else "early signal", weight)
    out.sort(key=lambda x: -x["weight"])
    return out


def render(fights, limit=None, known=None, extra=None, ranks=None):
    fs = findings(fights, known, extra, ranks)
    L = ["# What your own fights show (%d fights)" % len(fights), "", "Measured from your combat logs. 'early signal' means few fights so far: treat it as a hint.", ""]
    for i, f in enumerate(fs[:limit] if limit else fs, 1):
        L.append("%d. %s [%s, n=%d]" % (i, f["text"], f["strength"], f["n"]))
    return "\n".join(L) + "\n"
