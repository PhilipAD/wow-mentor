"""Combat log reader and rotation model for the mentor (stdlib only).

Reads WoWCombatLog*.txt (the game writes it while /combatlog is on), splits it into fights, and measures what the player did:
damage by spell, DoT uptime, idle time between casts, mana use, damage taken, deaths, kills, and who the fight was against
(a single target, a pack of 2 to 4, a boss, another player). It then replays the player's own measured numbers (damage per cast
and per tick, cast time, mana cost, DoT length) through a small simulator to compare rotations for 1, 2, 3 and 4 targets.

Nothing here is a guess about game data: every number comes from the player's own log. A spell the player never cast in a log
cannot be modelled; `rotation()` says which ones are missing. Wowhead tooltip numbers can be added later through `extra`.
"""
import glob, json, os, re, statistics, time
from datetime import datetime

CHANNELS = ("Drain", "Wrack", "Hellfire", "Rain of Fire", "Health Funnel", "Shoot")
# A channel logs SPELL_CAST_SUCCESS when it STARTS, so the time after it is busy for up to its full length (he may cut it early).
# The wand logs one SPELL_CAST_SUCCESS per shot. Lengths: Wowhead Forever spell pages (Wrack 6 s since the 10 Nov rework).
CHANNEL_LEN = {"Drain Life": 5.0, "Drain Mana": 5.0, "Drain Soul": 15.0, "Wrack": 6.0, "Hellfire": 15.0, "Rain of Fire": 8.0,
               "Health Funnel": 10.0, "Shoot": 2.0}
# DoTs that are optional for Affliction (front-loaded Fire damage, 1.2 damage per mana in his logs against 1.9 to 2.6 for Corruption and
# Bane of Agony; Wowhead Forever: "on mobs with a lot of health" while leveling, not cast at all in the Wrack build): their uptime is not
# judged, only whether they were worth the mana.
OPTIONAL_DOTS = ("Immolate",)
GAP = 6.0            # seconds without combat activity that end a fight
GCD = 1.5
IDLE_TOL = 0.8       # reaction and latency allowance before a gap counts as idle
PARTY = 0x6          # COMBATLOG_OBJECT_AFFILIATION_PARTY | _RAID
HOSTILE = 0x40
MINE = 0x1
PLAYER_T = 0x400
PETISH = 0x3000      # pet (0x1000) or guardian (0x2000)
DAMAGE = ("SPELL_DAMAGE", "SPELL_PERIODIC_DAMAGE", "RANGE_DAMAGE", "SWING_DAMAGE", "SPELL_BUILDING_DAMAGE", "DAMAGE_SHIELD")
LINE = re.compile(r"^(\d+)/(\d+)(?:/(\d+))?\s+(\d+):(\d+):(\d+)\.(\d+)(?:[+-]\d+)?\s+(.*)$")


def split_csv(s):
    out, cur, q = [], [], False
    for ch in s:
        if ch == '"':
            q = not q
        elif ch == "," and not q:
            out.append("".join(cur)); cur = []
        else:
            cur.append(ch)
    out.append("".join(cur))
    return out


def fnum(v, d=0.0):
    try:
        return float(v)
    except (TypeError, ValueError):
        return d


def flags(v):
    try:
        return int(v, 16)
    except (TypeError, ValueError):
        return 0


def parse_line(line, year=None):
    """-> dict(t, ev, f) or None. f is the list of csv fields after the event name."""
    m = LINE.match(line.strip())
    if not m:
        return None
    mo, d, y, h, mi, s, ms, rest = m.groups()
    yr = int(y) if y and int(y) > 99 else (2000 + int(y) if y else (year or datetime.now().year))
    try:
        t = datetime(yr, int(mo), int(d), int(h), int(mi), int(s)).timestamp() + float("0." + ms)
    except ValueError:
        return None
    f = split_csv(rest)
    return {"t": t, "ev": f[0], "f": f[1:]}


def decode(rec, adv=True, alen=19):
    """Name the fields of one event. Returns dict or None for events we ignore."""
    ev, f = rec["ev"], rec["f"]
    if ev.startswith(("COMBAT_LOG_VERSION", "ENCOUNTER_", "ZONE_CHANGE", "MAP_CHANGE")) or len(f) < 8:
        return {"t": rec["t"], "ev": ev, "raw": f} if ev.startswith("ENCOUNTER_") else None
    o = {"t": rec["t"], "ev": ev, "sg": f[0], "sn": f[1], "sf": flags(f[2]), "dg": f[4], "dn": f[5], "df": flags(f[6])}
    i = 8
    if ev.startswith(("SPELL", "RANGE", "DAMAGE_SHIELD")):
        if len(f) < 11:
            return None
        o["sid"], o["spell"], o["school"] = f[8], f[9], f[10]
        i = 11
    has_adv = ev in ("SPELL_CAST_SUCCESS", "SWING_DAMAGE", "DAMAGE_SHIELD") or (ev.endswith(("_DAMAGE", "_HEAL", "_ENERGIZE")) and not ev.endswith(("MISSED", "_LANDED")))
    if ev.startswith("SPELL_AURA") or ev in ("SPELL_CAST_START", "SPELL_CAST_FAILED"):
        has_adv = False
    # the block is recognised by its shape (two GUIDs), not by the ADVANCED_LOG_ENABLED flag, which the Forever client sets to 0 while still writing it
    if has_adv and len(f) >= i + alen and "-" in f[i] and (f[i + 1].startswith("0000") or "-" in f[i + 1]):
        a = f[i:i + alen]
        o["info"] = a[0]
        o["hp"], o["maxhp"] = fnum(a[2]), fnum(a[3])
        o["ptype"], o["power"], o["maxpower"], o["cost"] = a[alen - 9], fnum(a[alen - 8]), fnum(a[alen - 7]), fnum(a[alen - 6])
        i += alen
    if ev in DAMAGE or ev.endswith("_DAMAGE"):
        if len(f) > i:
            o["amount"] = fnum(f[i])
            o["overkill"] = max(0.0, fnum(f[i + 2], 0.0)) if len(f) > i + 2 else 0.0
            o["crit"] = len(f) > i + 7 and f[i + 7] == "1"
    elif ev.startswith("SPELL_AURA") and len(f) > i:
        o["aura"] = f[i]
    return o


def hostile_npc(g):
    return g.startswith(("Creature-", "Vehicle-"))


def new_fight(t):
    return {"start": t, "end": t, "targets": {}, "spells": {}, "pet": 0.0, "taken": 0.0, "taken_by": {}, "casts": [], "auras": {},
            "open": {}, "party": set(), "maxhp_me": None, "enemy_spells": set(), "enemy_casts": {}, "debuffs_on_me": {}, "enemy_buffs": {}, "deaths": 0, "kills": 0, "kill_names": [], "encounter": None, "mana0": None, "mana1": None, "maxmana": None, "heal": 0.0}


def spell_row(fight, name, sid):
    return fight["spells"].setdefault(name, {"id": sid, "casts": 0, "hits": 0, "ticks": 0, "direct": 0.0, "periodic": 0.0, "crits": 0,
                                             "cast_times": [], "costs": [], "apps": 0, "durations": []})


def analyse(lines, me=None, year=None):
    """Parse an iterable of log lines -> {"me": guid, "name": str, "fights": [...]}"""
    adv, alen = True, 19
    recs = []
    for ln in lines:
        if "COMBAT_LOG_VERSION" in ln[:48]:
            mv = re.search(r"COMBAT_LOG_VERSION,(\d+)", ln)
            alen = 19 if mv and int(mv.group(1)) >= 22 else 17
            continue
        r = parse_line(ln, year)
        if not r:
            continue
        if r["ev"].endswith("_LANDED"):
            continue
        d = decode(r, adv, alen)
        if d:
            recs.append(d)
    myguid, myname = me, None
    if not myguid:
        for d in recs:
            if d["ev"] == "SPELL_CAST_SUCCESS" and d["sf"] & MINE and d["sf"] & PLAYER_T and d["sg"].startswith("Player-"):
                myguid, myname = d["sg"], d["sn"]
                break
    fights, cur, starts = [], None, {}
    pending = {}
    for d in recs:
        ev, t = d["ev"], d["t"]
        if ev == "ENCOUNTER_START":
            starts[t] = d["raw"]
            if cur:
                cur["encounter"] = d["raw"][1] if len(d["raw"]) > 1 else "encounter"
            continue
        if ev == "ENCOUNTER_END":
            if cur and cur["encounter"] is None:
                cur["encounter"] = d["raw"][1] if len(d["raw"]) > 1 else "encounter"
            if cur:
                cur["encounter_end"] = t
            continue
        mine_src = d["sg"] == myguid or (d["sf"] & MINE and d["sf"] & PETISH)
        mine_dst = d["dg"] == myguid
        if cur and t - cur["end"] <= GAP and d.get("info") == myguid and d.get("maxhp"):
            cur["maxhp_me"] = max(cur["maxhp_me"] or 0.0, d["maxhp"])      # his own max health, from the advanced block
        # another player of his party or raid hitting one of his enemies: a group fight (no Fear, a healer, a tank)
        if cur and t - cur["end"] <= GAP and not mine_src and d["sg"].startswith("Player-") and d["sf"] & PARTY \
                and (ev in DAMAGE or ev.endswith("_DAMAGE")) and d["dg"] in cur["targets"]:
            cur["party"].add(d["sg"])
        # what the enemies in this fight do, whoever they do it to: casts, the buffs they put up, the debuffs they put on him
        if cur and t - cur["end"] <= GAP and d.get("spell") and not mine_src and (d["sf"] & HOSTILE or d["sg"] in cur["targets"]):
            involved = d["sg"] in cur["targets"] or mine_dst or (d["df"] & MINE and d["df"] & PETISH)
            if involved:
                who = "player" if d["sg"].startswith("Player-") else "npc"
                if ev in ("SPELL_CAST_SUCCESS", "SPELL_CAST_START"):
                    key = d["spell"]
                    c = cur["enemy_casts"].setdefault(key, {"n": 0, "by": who, "started": 0})
                    c["n" if ev == "SPELL_CAST_SUCCESS" else "started"] += 1
                elif ev == "SPELL_AURA_APPLIED" and mine_dst and d.get("aura") == "DEBUFF":
                    cur["debuffs_on_me"][d["spell"]] = cur["debuffs_on_me"].get(d["spell"], 0) + 1
                elif ev == "SPELL_AURA_APPLIED" and d["dg"] == d["sg"] and d.get("aura") == "BUFF":
                    cur["enemy_buffs"][d["spell"]] = cur["enemy_buffs"].get(d["spell"], 0) + 1
        if not (mine_src or mine_dst):
            continue
        if ev == "SPELL_CAST_START" and d["sg"] == myguid:
            pending[d["spell"]] = t
            if cur is None:
                continue
        hostile_other = (d["df"] & HOSTILE) if mine_src else (d["sf"] & HOSTILE)
        active = ev in DAMAGE or ev.endswith("_DAMAGE") or ev in ("SPELL_CAST_SUCCESS", "SPELL_CAST_START", "PARTY_KILL")
        if cur and t - cur["end"] > GAP:
            fights.append(cur); cur = None
        if cur is None:
            if not (active and (hostile_other or ev.endswith("_DAMAGE")) and not (mine_dst and not mine_src and d["sg"] == myguid)):
                continue
            if ev in ("SPELL_CAST_SUCCESS", "SPELL_CAST_START") and not (d["df"] & HOSTILE):
                continue                                              # buffing or drinking does not start a fight
            cur = new_fight(t)
        if not (hostile_other or mine_dst or ev in ("SPELL_CAST_START", "SPELL_CAST_SUCCESS")):
            continue
        cur["end"] = t
        if ev == "UNIT_DIED":
            continue
        if mine_dst and d["sg"].startswith("Player-") and d["sg"] != myguid and d.get("spell"):
            cur["enemy_spells"].add(d["spell"])
        if ev == "SPELL_CAST_START" and mine_src and d["sg"] == myguid:
            pending[d["spell"]] = t
        elif ev == "SPELL_CAST_SUCCESS" and d["sg"] == myguid:
            row = spell_row(cur, d["spell"], d["sid"])
            row["casts"] += 1
            if d["spell"] in pending:
                row["cast_times"].append(t - pending.pop(d["spell"]))
            if d.get("info") == myguid:
                if d.get("ptype") == "0":
                    row["costs"].append(d.get("cost", 0.0))
                    if cur["mana0"] is None:
                        cur["mana0"] = d.get("power")
                    cur["mana1"], cur["maxmana"] = d.get("power"), d.get("maxpower")
            cur["casts"].append((t, d["spell"], 0.0))
        elif ev in DAMAGE or ev.endswith("_DAMAGE"):
            amt = d.get("amount", 0.0) - d.get("overkill", 0.0) * 0       # overkill kept in the amount: it is damage dealt
            if mine_src:
                name = d.get("spell") or "Melee"
                if d["sf"] & PETISH and d["sg"] != myguid:
                    cur["pet"] += amt
                    row = spell_row(cur, "Pet: " + name, d.get("sid", "0"))
                else:
                    row = spell_row(cur, name, d.get("sid", "0"))
                row["hits"] += 1
                if ev == "SPELL_PERIODIC_DAMAGE":
                    row["ticks"] += 1; row["periodic"] += amt
                else:
                    row["direct"] += amt
                row["crits"] += 1 if d.get("crit") else 0
                tg = cur["targets"].setdefault(d["dg"], {"name": d["dn"], "dmg": 0.0, "first": t, "last": t, "player": d["dg"].startswith("Player-"),
                                                          "npc": hostile_npc(d["dg"]), "maxhp": d.get("maxhp", 0.0)})
                tg["dmg"] += amt; tg["last"] = t
            elif mine_dst:
                if d["sg"].startswith("Player-") and d.get("spell"):
                    cur["enemy_spells"].add(d["spell"])
                cur["taken"] += amt
                src = d["sn"] or "?"
                cur["taken_by"][src] = cur["taken_by"].get(src, 0.0) + amt
        elif ev == "SPELL_HEAL" and mine_src:
            cur["heal"] += d.get("amount", 0.0)
        elif ev in ("SPELL_AURA_APPLIED", "SPELL_AURA_REFRESH") and d["sg"] == myguid and d["df"] & HOSTILE:
            key = (d["dg"], d["spell"])
            if ev == "SPELL_AURA_APPLIED" or key not in cur["open"]:
                cur["open"][key] = t
                spell_row(cur, d["spell"], d["sid"])["apps"] += 1
            else:
                spell_row(cur, d["spell"], d["sid"])["apps"] += 1
        elif ev == "SPELL_AURA_REMOVED" and d["sg"] == myguid and (d["dg"], d["spell"]) in cur["open"]:
            t0 = cur["open"].pop((d["dg"], d["spell"]))
            cur["auras"].setdefault((d["dg"], d["spell"]), []).append((t0, t))
            spell_row(cur, d["spell"], d["sid"])["durations"].append(t - t0)
        elif ev == "PARTY_KILL" and d["sg"] == myguid:
            cur["kills"] += 1; cur["kill_names"].append(d["dn"])
    if cur:
        fights.append(cur)
    # deaths of the player
    for d in recs:
        if d["ev"] == "UNIT_DIED" and d["dg"] == myguid:
            for fgt in fights:
                if fgt["start"] - 1 <= d["t"] <= fgt["end"] + GAP:
                    fgt["deaths"] += 1
                    break
    out = [summary(fg) for fg in fights]
    # a "fight" in which he cast nothing and lived is mobs hitting him (or his demon, or a Fire Shield on him) while he ran past, rode a
    # taxi or was away from the keys: not a fight he fought. Counting them made Average DPS read "pack 1 1" (20 of the last 30 fights
    # on 26 Dec) and the idle numbers read 100% active. A death stays: the review explains it.
    return {"me": myguid, "name": myname, "fights": [f for f in out if (f["damage"] > 0 or f["taken"] > 0) and (f["casts"] > 0 or f["deaths"])]}


def kind_of(fg):
    tg = fg["targets"].values()
    players = [t for t in tg if t["player"]]
    if fg["encounter"]:
        return "boss"
    if players and sum(t["dmg"] for t in players) >= 0.5 * max(1.0, sum(t["dmg"] for t in tg)):
        return "pvp"
    n = len([t for t in tg if t["npc"] and t["dmg"] > 0])
    if any(t.get("maxhp", 0) >= 60000 and fg["end"] - fg["start"] > 30 for t in tg):
        return "boss"
    return "pack%d" % min(max(n, 1), 4)


def summary(fg):
    dur = max(fg["end"] - fg["start"], 1.0)
    mine = {k: v for k, v in fg["spells"].items() if not k.startswith("Pet: ")}
    dmg = sum(v["direct"] + v["periodic"] for v in mine.values())
    pet = fg["pet"]
    spells = []
    for name, v in sorted(fg["spells"].items(), key=lambda kv: -(kv[1]["direct"] + kv[1]["periodic"])):
        tot = v["direct"] + v["periodic"]
        if tot <= 0 and not v["casts"]:
            continue
        spells.append({"spell": name, "id": v["id"], "casts": v["casts"], "damage": round(tot), "share": round(tot / (dmg + pet), 3) if dmg + pet else 0,
                       "direct": round(v["direct"]), "periodic": round(v["periodic"]), "ticks": v["ticks"], "hits": v["hits"],
                       "crit_rate": round(v["crits"] / v["hits"], 3) if v["hits"] else 0, "apps": v["apps"],
                       "cast_time": round(statistics.median(v["cast_times"]), 2) if v["cast_times"] else 0.0,
                       "cost": round(statistics.median(v["costs"])) if v["costs"] else 0,
                       "dot_len": round(statistics.median(v["durations"]), 1) if v["durations"] else 0.0})
    # DoT uptime on each target I damaged
    upt = {}
    for (g, spell), ivs in fg["auras"].items():
        tg = fg["targets"].get(g)
        if not tg:
            continue
        alive = max(tg["last"] - tg["first"], 1.0)
        cov = sum(max(0.0, min(b, tg["last"]) - max(a, tg["first"])) for a, b in ivs)
        upt.setdefault(spell, []).append(min(1.0, cov / alive))
    uptime = {k: round(sum(v) / len(v), 2) for k, v in upt.items()}
    # idle time ("always be casting"): every stretch in which he could have cast and did not, from the start of the fight to its
    # end. SPELL_CAST_SUCCESS comes when a cast ENDS (cast-time spells), or when it STARTS (instants and channels), so after an
    # instant the next cast may land one global cooldown plus its cast time later; after a cast-time spell the global cooldown has
    # already run, so only the next cast time; after a channel, its whole length (he may cut it early: then no idle).
    casts = sorted(fg["casts"])
    ctime = {x["spell"]: x["cast_time"] for x in spells}

    def busy(sp):
        if sp in CHANNEL_LEN:
            return CHANNEL_LEN[sp]
        c = ctime.get(sp, 0.0)
        return max(0.0, GCD - c) if c > 0 else GCD
    idle = 0.0
    if casts:
        lead = casts[0][0] - fg["start"] - ctime.get(casts[0][1], 0.0)
        idle += lead if lead > IDLE_TOL else 0.0
        for (t0, s0, _), (t1, s1, _) in zip(casts, casts[1:]):
            gap, need = t1 - t0, busy(s0) + ctime.get(s1, 0.0)
            if gap > need + IDLE_TOL:
                idle += gap - need
        tail = fg["end"] - casts[-1][0] - busy(casts[-1][1])
        idle += tail if tail > IDLE_TOL else 0.0
    else:
        idle = dur                                   # he did nothing at all in it
    idle = min(idle, dur)
    ncast = len(casts)
    cost = sum(x["cost"] * x["casts"] for x in spells)
    return {"start": fg["start"], "seconds": round(dur, 1), "kind": kind_of(fg), "damage": round(dmg), "pet_damage": round(pet),
            "dps": round(dmg / dur, 1), "total_dps": round((dmg + pet) / dur, 1),
            "targets": [{"name": t["name"], "damage": round(t["dmg"]), "player": t["player"]} for t in sorted(fg["targets"].values(), key=lambda x: -x["dmg"])][:6],
            "spells": spells, "dot_uptime": uptime, "casts": ncast, "cpm": round(ncast / dur * 60, 1), "idle_s": round(idle, 1),
            "active_pct": round(100 * max(0.0, 1 - idle / dur)), "mana_spent": round(cost), "mana_start": fg["mana0"], "mana_end": fg["mana1"],
            "max_mana": fg["maxmana"], "max_health": round(fg["maxhp_me"]) if fg["maxhp_me"] else None, "party": len(fg["party"]), "taken": round(fg["taken"]), "taken_by": {k: round(v) for k, v in sorted(fg["taken_by"].items(), key=lambda kv: -kv[1])[:4]},
            "enemy_spells": sorted(set(fg["enemy_spells"]) | {k for k, v in fg["enemy_casts"].items() if v["by"] == "player"})[:40],
            "enemy_casts": {k: v["n"] + v["started"] for k, v in sorted(fg["enemy_casts"].items(), key=lambda kv: -(kv[1]["n"] + kv[1]["started"]))[:25]},
            "debuffs_on_me": dict(sorted(fg["debuffs_on_me"].items(), key=lambda kv: -kv[1])[:15]), "enemy_buffs": dict(sorted(fg["enemy_buffs"].items(), key=lambda kv: -kv[1])[:15]),
            "opener": [c[1] for c in casts if c[1] not in ("Shoot", "Auto Shot")][:5], "deaths": fg["deaths"], "kills": fg["kills"], "kill_names": fg["kill_names"][:6], "encounter": fg["encounter"]}


# ---------------------------------------------------------------- the rotation model
def spell_book(fights, extra=None, aoe_out=None):
    """Per-spell measured numbers across the given fights (sums over fights so one outlier does not rule)."""
    agg = {}
    for f in fights:
        for s in f["spells"]:
            if s["spell"].startswith("Pet: "):
                continue
            a = agg.setdefault(s["spell"], {"hits": 0, "tpa": [], "casts": 0, "direct": 0.0, "periodic": 0.0, "ticks": 0, "apps": 0, "cast_time": [], "cost": [], "dot_len": []})
            a["hits"] += s["hits"]
            if s["apps"] and s["ticks"]:
                a["tpa"].append(s["ticks"] / s["apps"])
            a["casts"] += s["casts"]; a["direct"] += s["direct"]; a["periodic"] += s["periodic"]; a["ticks"] += s["ticks"]; a["apps"] += s["apps"]
            if s["cast_time"]:
                a["cast_time"].append(s["cast_time"])
            if s["cost"]:
                a["cost"].append(s["cost"])
            if s["dot_len"]:
                a["dot_len"].append(s["dot_len"])
    book, aoe = {}, []
    for name, a in agg.items():
        n = max(a["casts"], a["apps"], 1)
        if a["ticks"] and (a["apps"] or a["casts"]):
            kind = "dot"
        elif a["direct"] > 0 and a["casts"] and a["hits"] / a["casts"] >= 2.5 and not a["cast_time"]:
            aoe.append(name)
            continue
        elif a["direct"] > 0 and a["casts"]:
            kind = "direct"
        elif a["ticks"] and a["casts"]:
            kind = "channel"
        else:
            continue
        sp = {"kind": kind, "cast": statistics.median(a["cast_time"]) if a["cast_time"] else 0.0,
              "cost": statistics.median(a["cost"]) if a["cost"] else 0.0, "n": n}
        if kind == "channel":
            per = a["ticks"] / a["casts"]
            sp.update(cast=round(per * 1.0, 2), direct=a["periodic"] / a["casts"], channel=True)
            sp["kind"] = "direct"
        if kind == "dot":
            sp["dur"] = max(a["dot_len"]) if a["dot_len"] else 0.0       # the longest seen is the full length; shorter ones were cut off by a death
            sp["ticks"] = max(a["tpa"]) if a["tpa"] else a["ticks"] / max(a["apps"], a["casts"], 1)
            sp["tick_dmg"] = a["periodic"] / max(a["ticks"], 1)
            sp["direct"] = a["direct"] / max(a["casts"], 1)
            if not sp["dur"]:
                kind = None
        else:
            sp["direct"] = a["direct"] / max(a["casts"], 1)
        if kind:
            book[name] = sp
    for k, v in (extra or {}).items():
        book[k] = v
    if aoe_out is not None:
        aoe_out.extend(aoe)
    return book


def simulate(book, policy, seconds, targets, mana=None, refresh_at=0.0):
    """Greedy replay. policy: "filler" (best direct spell only), "dots1" (DoTs on one target, then filler), "dotsall" (DoTs on every
    target, then filler). Returns dict(damage, dps, mana_used, oom_at). Damage counts only ticks that land inside `seconds`."""
    fillers = [(n, s) for n, s in book.items() if s["kind"] == "direct"]
    dots = [(n, s) for n, s in book.items() if s["kind"] == "dot"]
    if not fillers and not dots:
        return None
    def dmg_rate(s):
        return s["direct"] / max(s["cast"], GCD)
    filler = max(fillers, key=lambda x: dmg_rate(x[1])) if fillers else None
    t, total, spent = 0.0, 0.0, 0.0
    ends, lost, acc = {}, {}, {}
    oom = None
    order = sorted(dots, key=lambda x: -(x[1]["ticks"] * x[1]["tick_dmg"] + x[1]["direct"]) / max(x[1]["cast"], GCD))
    ntargets = {"filler": 0, "dots1": 1, "dotsall": targets}[policy] if policy != "filler" else 0
    tcycle = 0
    while t < seconds - 0.05:
        choice, tgt = None, None
        for n, s in order:
            for i in range(min(ntargets, targets)):
                if ends.get((i, n), -1) - refresh_at <= t:
                    choice, tgt = (n, s), i
                    break
            if choice:
                break
        if not choice:
            choice = filler
            tgt = tcycle % targets
            tcycle += 1
        if not choice:
            break
        n, s = choice
        dt = max(s["cast"], GCD)
        if mana is not None and spent + s["cost"] > mana:
            oom = t
            break
        spent += s["cost"]
        if t + s["cast"] > seconds:
            break
        total += s.get("direct", 0.0)
        if s["kind"] == "dot":
            land = t + s["cast"]
            step = s["dur"] / max(s["ticks"], 1)
            k = 1
            while k <= s["ticks"] and land + k * step <= seconds + 1e-9:
                total += s["tick_dmg"]; k += 1
            lost[(tgt, n)] = s["ticks"] - (k - 1)
            acc[(tgt, n)] = 0.0
            ends[(tgt, n)] = land + s["dur"]
        if s.get("channel") and n == "Wrack":
            # Wrack: DoTs on the channelled target tick twice as often while it runs, so ticks that would have landed after the
            # fight ends are pulled inside it (the damage of the whole DoT is unchanged, only its timing)
            for key in list(lost):
                if key[0] == tgt and ends.get(key, 0) > t:
                    acc[key] += min(dt, ends[key] - t)
        t += dt
    for key, extra in acc.items():
        sp = book[key[1]]
        step = sp["dur"] / max(sp["ticks"], 1)
        total += min(lost.get(key, 0), extra / step) * sp["tick_dmg"]
    return {"damage": round(total), "dps": round(total / seconds, 1), "mana": round(spent), "oom_at": round(oom, 1) if oom is not None else None,
            "dpm": round(total / spent, 2) if spent else None}


def rotation(fights, extra=None, mana=None):
    """Compare policies for 1 to 4 targets over several fight lengths, using the numbers measured in `fights`."""
    aoe = []
    book = spell_book(fights, extra, aoe)
    if not book:
        return {"ok": False, "errors": ["no damaging casts found in these fights (log more fights, with /combatlog on)"], "book": {}}
    out = {"ok": True, "spells": {k: {kk: round(vv, 2) if isinstance(vv, float) else vv for kk, vv in v.items()} for k, v in book.items()}, "scenarios": []}
    lens = sorted({10, 20, 40, 90})
    for n in (1, 2, 3, 4):
        for secs in lens:
            rows = []
            for pol in ("filler", "dots1", "dotsall"):
                for ra in ((0.0,) if pol == "filler" else (0.0, 2.0)):
                    r = simulate(book, pol, secs, n, mana, ra)
                    if r:
                        rows.append(dict(r, policy=pol, refresh_early=ra))
            if rows:
                best = max(rows, key=lambda r: r["dps"])
                out["scenarios"].append({"targets": n, "seconds": secs, "best": best["policy"], "refresh_early": best["refresh_early"],
                                         "best_dps": best["dps"], "table": rows})
    out["aoe"] = sorted(aoe)
    out["missing"] = sorted(set(s["spell"] for f in fights for s in f["spells"] if s["casts"] and s["spell"] not in book and s["spell"] not in aoe and not s["spell"].startswith("Pet: ")))
    return out


def advice(fights, rot=None, mana=None):
    """Plain sentences the coach can say, each backed by a number from the logs."""
    tips = []
    if not fights:
        return ["No fights found. Keep /combatlog on and fight something."]
    by = {}
    for f in fights:
        by.setdefault(f["kind"], []).append(f)
    for f in fights[-6:]:
        ticking = set(x["spell"] for x in f["spells"] if x["ticks"])        # only damage over time: Fear and curses are not "uptime" spells
        for sp, u in f["dot_uptime"].items():
            if u < 0.85 and f["seconds"] >= 12 and not sp.startswith(CHANNELS) and sp in ticking and sp not in OPTIONAL_DOTS:
                tips.append("%s uptime was %d%% in a %ds %s fight: refresh it just before it ends." % (sp, round(u * 100), f["seconds"], f["kind"]))
        if f["active_pct"] < ACTIVE_GOAL and f["seconds"] >= 10:
            tips.append("Only %d%% of a %ds %s fight was spent casting (%.1fs idle, goal %d%% or more): queue the next spell sooner." % (f["active_pct"], f["seconds"], f["kind"], f["idle_s"], ACTIVE_GOAL))
        if f["mana_start"] is not None and f["max_mana"] and f["mana_end"] is not None and f["mana_end"] < 0.1 * f["max_mana"] and f["seconds"] > 20:
            tips.append("You ended a %ds fight with under 10%% mana: use the cheaper spell per damage there." % f["seconds"])
        if f["deaths"]:
            tips.append("You died in a %s fight against %s; most damage came from %s." % (f["kind"], ", ".join(t["name"] for t in f["targets"][:2]) or "?", next(iter(f["taken_by"]), "?")))
    if rot and rot.get("ok"):
        for f in fights[-6:]:
            n = {"pack1": 1, "pack2": 2, "pack3": 3, "pack4": 4}.get(f["kind"])
            if not n or f["seconds"] < 8:
                continue
            near = min((sc for sc in rot["scenarios"] if sc["targets"] == n), key=lambda sc: abs(sc["seconds"] - f["seconds"]), default=None)
            if near and 0.6 <= near["seconds"] / f["seconds"] <= 1.6 and near["best_dps"] > f["dps"] * 1.12 and f["casts"] >= 3 and f["dps"] >= 5:
                how = {"filler": "casting only your main damage spell", "dots1": "DoTs on one target, then Drain Life", "dotsall": "DoTs on every target, then Drain Life"}[near["best"]]
                tips.append("You did %.0f DPS; %s would reach about %.0f with your own numbers." % (f["dps"], how, near["best_dps"]))
    try:
        from . import combatknow as K
        for f in fights[-3:]:
            if f["kind"] == "pvp":
                cls = K.class_from_spells(f.get("enemy_spells", []) + [x["name"] for x in []])
                tip = K.matchup_tip(cls) if cls else None
                if tip:
                    tips.insert(0, tip)
            for text, src in K.BY_KIND.get(f["kind"], [])[:1]:
                if f["seconds"] >= 8:
                    tips.append("%s (%s)" % (text, K.SOURCES[src]))
            if f["kind"] == "boss":
                for sp, u in f["dot_uptime"].items():
                    if u < K.BENCH["dot_uptime_boss"] and not sp.startswith(CHANNELS):
                        tips.append("%s uptime %d%% on a boss; the reference is %d%% or more." % (sp, round(u * 100), round(K.BENCH["dot_uptime_boss"] * 100)))
        age = K.days_old()
        if age > 14:
            tips.append("Reference data is %d days old: ask the mentor to re-check Wowhead and the hotfix list." % age)
    except Exception:
        pass
    seen, out = set(), []
    for t in tips:
        if t not in seen:
            seen.add(t); out.append(t)
    return out[:12]


# ---------------------------------------------------------------- files
def log_dirs():
    cands = []
    env = os.environ.get("WOWMENTOR_WOW_DIR")
    if env:
        cands.append(env)
    try:
        from .. import config
        cfg = config.load() if hasattr(config, "load") else {}
        if cfg.get("wow_dir"):
            cands.append(cfg["wow_dir"])
    except Exception:
        pass
    cands += ["/Applications/World of Warcraft/_forever_", os.path.expanduser("~/Applications/World of Warcraft/_forever_"),
              "C:/Program Files (x86)/World of Warcraft/_forever_", "C:/Program Files/World of Warcraft/_forever_"]
    return [os.path.join(c, "Logs") for c in cands if os.path.isdir(os.path.join(c, "Logs"))]


def newest_logs(n=1, directory=None):
    dirs = [directory] if directory else log_dirs()
    files = []
    for d in dirs:
        files += glob.glob(os.path.join(d, "WoWCombatLog*.txt"))
    files = [f for f in files if os.path.getsize(f) > 0]
    return sorted(files, key=os.path.getmtime)[-n:]


def read_lines(paths):
    for p in paths:
        with open(p, encoding="utf-8", errors="replace") as fh:
            for ln in fh:
                yield ln


def report(paths, me=None, last=None, kind=None):
    res = analyse(read_lines(paths), me=me)
    fights = res["fights"]
    if kind:
        fights = [f for f in fights if f["kind"] == kind]
    if last:
        fights = fights[-last:]
    rot = rotation(fights)
    return {"ok": True, "player": res["name"], "files": [os.path.basename(p) for p in paths], "fights": fights, "rotation": rot, "advice": advice(fights, rot)}


def death_text(d, clock=None):
    """One plain paragraph for a live death event (the addon reports it at once; the log file lags by minutes)."""
    k = d.get("killer") or {}
    n = int(d.get("attackers") or 1)
    who = k.get("name") or "something unknown"
    hits = ", ".join("%s %s for %s" % (h.get("source"), h.get("spell"), h.get("amount")) for h in (d.get("last_hits") or [])[:3])
    names = []
    for h in d.get("last_hits") or []:
        if h.get("source") and h["source"] not in names:
            names.append(h["source"])
    n = max(n, len(names))
    cls = None
    try:
        from . import combatknow as K
        cls = K.class_from_spells([h.get("spell") for h in d.get("last_hits") or []])
    except Exception:
        pass
    if cls and K.MATCHUPS.get(cls) and n <= 2:
        m = K.MATCHUPS[cls]
        return "Died %s%s to %s (%s). %sNext time: %s. %s" % (time.strftime("%H:%M", time.localtime(d.get("t") or (clock or time.time)())), (" at " + (d.get("subzone") or d.get("zone"))) if (d.get("subzone") or d.get("zone")) else "",
                                                             who, cls, ("Last hits: " + hits + ". ") if hits else "", m[1], m[2])
    if n >= 3:
        fix = "%d were on you. Pull one, Fear the second, and leave as soon as a third joins." % n
    elif n == 2:
        fix = "Two were on you. Fear one at once and kill the other with your demon."
    elif k.get("elite"):
        fix = "It was an elite. Skip it solo, or Fear and Drain Life from full health with a Healthstone ready."
    else:
        fix = "Use the Healthstone and Drain Life before half health, and Fear to get distance."
    where = d.get("subzone") or d.get("zone") or ""
    stamp = time.strftime("%H:%M", time.localtime(d.get("t") or (clock or time.time)()))
    return "Died %s%s to %s. %s%s" % (stamp, (" at " + where) if where else "", who, ("Last hits: " + hits + ". ") if hits else "", fix)


CURSE_HELP = ("Curse of Weakness (20 mana) on mobs that hit hard, Curse of Tongues on casters, Curse of Recklessness on humanoids that run for help. "
              "It sits beside Bane of Agony, not instead of it.")


try:
    from . import combatknow as _K
    ACTIVE_GOAL = int(_K.BENCH.get("active_pct", 90))
except Exception:
    ACTIVE_GOAL = 90


def curses_cast(f):
    return sum(x["casts"] or x["apps"] for x in f["spells"] if x["spell"].startswith("Curse of") and not x["spell"].startswith("Pet"))


def patterns(fights, limit=5):
    """What repeats across many fights (not one fight's mistake): each line is a short sentence backed by counts.
    Ordered by how much it costs. Needs at least 5 fights."""
    n = len(fights)
    if n < 5:
        return []
    out = []                       # (weight, text)
    # 1. deaths: where they happen
    dead = [f for f in fights if f["deaths"]]
    if dead:
        big = [f for f in dead if f["kind"] in ("pack3", "pack4")]
        pvpd = [f for f in dead if f["kind"] == "pvp"]
        if len(big) * 2 >= len(dead) and big:
            out.append((100, "%d of your %d deaths came with 3 or more mobs. Pull fewer, Fear the extra one." % (len(big), len(dead))))
        elif len(pvpd) * 2 >= len(dead) and pvpd:
            out.append((100, "%d of your %d deaths were to players. Fear first, Death Coil when they reach you." % (len(pvpd), len(dead))))
        else:
            out.append((90, "You died in %d of %d fights." % (len(dead), n)))
    # 2. a DoT that is low again and again
    up = {}
    for f in fights:
        if f["seconds"] < 12:
            continue
        ticking = {x["spell"] for x in f["spells"] if x["ticks"]}
        for sp, u in f["dot_uptime"].items():
            if sp in ticking and not sp.startswith(CHANNELS) and sp not in OPTIONAL_DOTS:
                up.setdefault(sp, []).append(u)
    worst = sorted(((sum(v) / len(v), sp, len(v), len([x for x in v if x < 0.8])) for sp, v in up.items() if len(v) >= 4), key=lambda x: x[0])
    if worst and worst[0][0] < 0.8:
        a, sp, cnt, low = worst[0]
        out.append((80 + (0.8 - a) * 50, "%s is up only %d%% on average (low in %d of %d longer fights). It falls off before you recast it." % (sp, round(a * 100), low, cnt)))
    # 2b. curses: never used although several are known
    longer = [f for f in fights if f["seconds"] >= 25 and f["kind"] in ("pack1", "pack2", "boss", "pvp")]
    nocurse = [f for f in longer if not curses_cast(f)]
    if len(longer) >= 4 and len(nocurse) * 5 >= len(longer) * 4:
        out.append((85, "No curse in %d of %d longer fights. Add one: %s" % (len(nocurse), len(longer), CURSE_HELP)))
    # 3. short single fights where slow DoTs are wasted
    short = [f for f in fights if f["kind"] == "pack1" and f["seconds"] < 12]
    wasted = [f for f in short if any(x["spell"] in ("Bane of Agony", "Siphon Life") and x["casts"] for x in f["spells"])]
    if len(short) >= 4 and len(wasted) * 2 >= len(short):
        out.append((60, "In %d of %d short single fights you cast Bane of Agony or Siphon Life. They barely tick: skip them there." % (len(wasted), len(short))))
    # 4. packs of 3+ without an area spell
    packs = [f for f in fights if f["kind"] in ("pack3", "pack4")]
    noaoe = [f for f in packs if not any(x["spell"] in ("Hellfire", "Rain of Fire") and x["casts"] for x in f["spells"])]
    if len(packs) >= 3 and len(noaoe) * 2 >= len(packs):
        out.append((55, "In %d of %d fights with 3 or more mobs you used no area spell. Rain of Fire or Hellfire when they are together." % (len(noaoe), len(packs))))
    # 5. idle time: the goal is under 10% of the fight (Warcraft Logs active time; real level-60 Affliction median 88%, Swing Timer)
    timed = [f for f in fights if f["seconds"] >= 10]
    idle = [f for f in timed if f["active_pct"] < ACTIVE_GOAL]
    if timed and len(idle) * 3 >= len(timed):
        pct = 100.0 * sum(f.get("idle_s", 0) for f in timed) / max(1.0, sum(f["seconds"] for f in timed))
        out.append((50 + min(30, pct), "Idle %d%% of your fight time (goal under %d%%), %d of %d fights over it. Queue the next spell before the current one ends." % (round(pct), 100 - ACTIVE_GOAL, len(idle), len(timed))))
    # 5b. mana into the weak spells: Immolate and hard-cast Shadow Bolt against the DoTs (Wowhead and Icy Veins Forever, Dec 2026:
    # Drain Life fills from 30, the wand finishes, Shadow Bolt only on a Shadow Trance proc; Drain Life ranks 1-4 +20% on 11 Dec)
    spent, dmg = {}, {}
    for f in fights:
        for x in f["spells"]:
            if x["spell"].startswith("Pet: ") or not x.get("cost"):
                continue
            hard = x["spell"] != "Shadow Bolt" or (x.get("cast_time") or 0) >= 1.0
            if hard:
                spent[x["spell"]] = spent.get(x["spell"], 0) + x["cost"] * x["casts"]
                dmg[x["spell"]] = dmg.get(x["spell"], 0) + x["damage"]
    tot = sum(spent.values())
    weak = [s for s in ("Immolate", "Shadow Bolt") if spent.get(s)]
    wm = sum(spent[s] for s in weak)
    good = [(dmg[s] / spent[s], s) for s in ("Bane of Agony", "Corruption") if spent.get(s, 0) >= 500]
    if tot and wm / tot >= 0.25 and good:
        per = sum(dmg[s] for s in weak) / wm
        out.append((70, "%s took %d%% of your mana at %.1f damage per mana; %s gives %.1f. Fill with Drain Life and finish with the wand: hard-cast Shadow Bolt only on a Shadow Trance proc, Immolate only on elites." % (
            " and ".join(weak), round(100 * wm / tot), per, max(good)[1], max(good)[0])))
    # 6. wand share
    tot = sum(f["damage"] for f in fights) or 1
    wand = sum(x["damage"] for f in fights for x in f["spells"] if x["spell"] == "Shoot")
    if wand / tot > 0.25:
        out.append((40, "Your wand does %d%% of your damage. Use it to finish, not as the main attack while you have mana." % round(100 * wand / tot)))
    # 7. trend
    solo = [f for f in fights if f["kind"] in ("pack1", "pack2") and f["seconds"] >= 10]
    if len(solo) >= 10:
        h = len(solo) // 2
        a, b = sum(f["dps"] for f in solo[:h]) / h, sum(f["dps"] for f in solo[h:]) / (len(solo) - h)
        if a > 0 and abs(b - a) / a >= 0.15:
            out.append((30, "Your damage per second is %s %d%% compared with your earlier fights (%.0f then, %.0f now)." % ("up" if b > a else "down", round(abs(b - a) / a * 100), a, b)))
    # 8. pvp record
    pv = [f for f in fights if f["kind"] == "pvp"]
    if len(pv) >= 2:
        w, l = len([f for f in pv if f["kills"] and not f["deaths"]]), len([f for f in pv if f["deaths"]])
        out.append((35, "PvP so far: %d won, %d lost, %d with no kill either way." % (w, l, len(pv) - w - l)))
    # 9. what goes well
    if up:
        best = max(((sum(v) / len(v), sp, len(v)) for sp, v in up.items() if len(v) >= 4), default=None)
        if best and best[0] >= 0.9:
            out.append((10, "Good: %s is up %d%% of the time." % (best[1], round(best[0] * 100))))
    out.sort(key=lambda x: -x[0])
    return [t for _w, t in out[:limit]]
