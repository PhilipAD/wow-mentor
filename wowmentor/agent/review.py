"""Combo review: for every past fight, the combo the window showed for that situation, what he pressed, and what to change.

One page per fight, newest first, for every kind of fight (one enemy, packs, elites, players). The rows here are the same ones the
addon's combo window uses (UI.lua, comboFor and PVP_COMBO); a row tuned or on trial from his own fights replaces the built-in one.
"""
import time

ROWS = {
    "one": (["Corruption", "Bane of Agony", "Drain Life"], "One enemy"),
    "two": (["Corruption", "Bane of Agony", "Drain Life"], "2 enemies"),
    "three": (["Fear", "Corruption", "Bane of Agony", "Rain of Fire"], "3 enemies"),
    "four": (["Fear", "Corruption", "Rain of Fire", "Drain Life"], "4 or more"),
    "elite": (["Amplify Curse", "Bane of Agony", "Curse of Weakness", "Corruption", "Immolate", "Drain Life"], "Elite"),
    "pvp:MAGE": (["Bane of Agony", "Corruption", "Curse of Tongues", "Searing Pain", "Fear"], "Player: Mage"),
    "pvp:PRIEST": (["Curse of Tongues", "Corruption", "Bane of Agony", "Fear", "Drain Mana"], "Player: Priest"),
    "pvp:WARLOCK": (["Fear", "Curse of Tongues", "Corruption", "Bane of Agony", "Drain Life"], "Player: Warlock"),
    "pvp:SHAMAN": (["Curse of Tongues", "Corruption", "Bane of Agony", "Searing Pain", "Fear"], "Player: Shaman"),
    "pvp:DRUID": (["Corruption", "Bane of Agony", "Curse of Tongues", "Fear", "Drain Life"], "Player: Druid"),
    "pvp:HUNTER": (["Corruption", "Bane of Agony", "Curse of Weakness", "Fear", "Drain Life"], "Player: Hunter"),
    "pvp:ROGUE": (["Will to Survive", "Fear", "Corruption", "Bane of Agony", "Curse of Weakness", "Drain Life"], "Player: Rogue"),
    "pvp:WARRIOR": (["Curse of Weakness", "Corruption", "Bane of Agony", "Fear", "Drain Life"], "Player: Warrior"),
    "pvp:PALADIN": (["Corruption", "Bane of Agony", "Curse of Tongues", "Fear", "Drain Life"], "Player: Paladin"),
    "pvp:?": (["Corruption", "Bane of Agony", "Fear", "Drain Life"], "Player"),
}
INTERRUPTERS = {"MAGE": "Counterspell", "SHAMAN": "Earth Shock", "ROGUE": "Kick", "WARRIOR": "Pummel"}
HEALS = ("Heal", "Greater Heal", "Lesser Heal", "Flash Heal", "Holy Light", "Flash of Light", "Healing Touch", "Regrowth", "Healing Wave", "Lesser Healing Wave", "Chain Heal")
STUNS = ("Hammer of Justice", "Cheap Shot", "Kidney Shot", "Charge Stun", "Intercept Stun", "Bash", "Pounce", "War Stomp", "Gouge")
FILLERS = ("Shadow Bolt", "Drain Life", "Shoot", "Drain Soul", "Searing Pain", "Rain of Fire", "Drain Mana")
# never demanded: Immolate is for mobs with a lot of health only (Wowhead Forever leveling guide, 22 Dec); Amplify Curse has a 3 min cooldown
OPTIONAL = ("Immolate", "Amplify Curse")
CURSE_SECS = 20        # a curse is only asked for in a fight this long
SKIP = ("Pet: ", "Life Tap", "Create ", "Summon ", "Demon Armor", "Demon Skin", "Shoot")
H = "[c=#f5c518]%s[/c]"


def situation(f, class_of=None):
    k = f.get("kind", "")
    if k == "pvp":
        c = class_of(f.get("enemy_spells", [])) if class_of else None
        key = "pvp:" + c.upper() if c else "pvp:?"
        return key if key in ROWS else "pvp:?"
    if k == "boss" or any(t.get("elite") for t in f.get("targets") or []):
        return "elite"
    return {"pack1": "one", "pack2": "two", "pack3": "three", "pack4": "four"}.get(k)


def cast_names(f):
    return {x["spell"] for x in f.get("spells") or [] if x.get("casts") and not x["spell"].startswith("Pet: ")}


def pressed(f, limit=6):
    out = []
    for sp in f.get("opener") or []:
        if not sp.startswith(SKIP) and (not out or out[-1] != sp):
            out.append(sp)
    return out[:limit]


def should_have(f, key, row, known=None, order=False):
    """Up to four short lines: what the combo asked for that he did not do, and what the enemy did that had an answer."""
    out, cast, did = [], cast_names(f), pressed(f)
    if not cast and f.get("deaths"):
        return ["You were killed before you could act (%d sec). Nothing in the combo would have changed it: watch the list of players in view." % f.get("seconds", 0)]
    secs, pvp, died = f.get("seconds", 0), key.startswith("pvp:"), bool(f.get("deaths"))
    group = (f.get("party") or 0) > 0                         # a party member hit the same enemies: the tank holds them, no Fear
    core = [s for s in row if s not in FILLERS and s not in OPTIONAL and (known is None or s in known)]
    if group:
        core = [s for s in core if s != "Fear"]
    if not pvp and secs < CURSE_SECS:
        core = [s for s in core if not s.startswith("Curse of")]
    if not pvp and key in ("one", "two") and secs < 10:
        core = core[:1]                                      # a fight this short has no room for the whole row
    missing = [s for s in core if s not in cast]
    if key in ("two", "three", "four") and not group and "Fear" not in cast and (known is None or "Fear" in known) and "Fear" not in missing:
        out.append("Fear the second enemy: it was never cast.")
    if missing:
        out.append("Never cast: %s." % ", ".join(missing))
    want = [s for s in row if known is None or s in known][:2]
    # opening order only for a row measured from his own fights (tuned or on trial): for the built-in rows either DoT first is fine
    if order and len(did) >= 2 and len(want) == 2 and not missing and did[:2] != want and set(want) <= set(did):
        out.append("Order: open %s, then %s (you opened %s)." % (want[0], want[1], did[0]))
    if pvp:
        cls = key.split(":")[1]
        if cls in INTERRUPTERS and "Shadow Bolt" in cast:
            out.append("Shadow Bolt was hard-cast into a class with %s. Use instants and Searing Pain." % INTERRUPTERS[cls])
        heals = sum(v for k, v in (f.get("enemy_casts") or {}).items() if k in HEALS)
        if heals:
            out.append("He healed %d time%s. Fear on the cast, or Curse of Tongues first." % (heals, "" if heals == 1 else "s"))
        stun = next((k for k in (f.get("debuffs_on_me") or {}) if k in STUNS), None)
        if stun and (known is None or "Will to Survive" in known) and "Will to Survive" not in cast:
            out.append("%s landed on you. Will to Survive breaks it." % stun)
        if "Polymorph" in (f.get("debuffs_on_me") or {}):
            out.append("You were Polymorphed. DoT first so they tick through it, Fear the moment it ends.")
        if not any(c.startswith("Curse of") for c in cast) and not any("Curse" in m for m in missing):
            out.append("No curse on him.")
    # his real max health from the log (about 1,430 at 38 since the 1 Dec +25% health); the old 800 fallback flagged half a bar
    if died or (not group and f.get("taken", 0) >= 0.6 * max(f.get("max_health") or 1400, 1)):
        if not any("Healthstone" in c for c in cast) and (known is None or "Create Healthstone" in known):
            out.append("%sHealthstone not used." % ("You died. " if died else "Took a lot. "))
        elif died:
            out.append("You died. Leave earlier: Fear, then run.")
    return out[:4]


def page(f, class_of=None, rows=None, known=None):
    key = situation(f, class_of)
    if not key:
        return None
    seq, label = ROWS[key]
    tuned = (rows or {}).get(key)
    mark = ""
    if tuned and tuned.get("seq") and f["start"] >= (tuned.get("since") or 0):   # a row only counts for fights after it went up
        seq, mark = tuned["seq"], " (trial)" if str(tuned.get("note", "")).startswith("Trial") else " (tuned)"
    seq = [s for s in seq if known is None or s in known]
    foe = ""
    if not key.startswith("pvp:") and f.get("targets"):
        foe = ": " + f["targets"][0]["name"]
    result = "died" if f.get("deaths") else ("won" if f.get("kills") else "no kill")
    title = "%s %s%s%s" % (time.strftime("%H:%M", time.localtime(f["start"])), label, foe, ", " + result if (key.startswith("pvp:") or f.get("deaths")) else "")
    did = pressed(f)
    fixes = should_have(f, key, seq, known, order=bool(mark))
    L = [H % ("Combo shown" + mark), "  " + " > ".join(seq),
         H % "You pressed", "  " + (" > ".join(did) if did else "nothing recorded"),
         H % "Result", "  %ds, %d killed, took %d%s" % (f.get("seconds", 0), f.get("kills", 0), f.get("taken", 0), ", [c=#ff5a36]died[/c]" if f.get("deaths") else "")]
    ec = list((f.get("enemy_casts") or {}).items())[:4]
    if key.startswith("pvp:") and ec:
        L += [H % "He used", "  " + ", ".join("%s x%d" % kv for kv in ec)]
    L.append(H % "Should have")
    L += ["  %d. %s" % (i, x) for i, x in enumerate(fixes, 1)] if fixes else ["  Followed the combo. Nothing to change."]
    return {"title": title, "text": "\n".join(L)[:690], "start": f["start"], "key": key, "clean": not fixes}


def pages(fights, class_of=None, rows=None, known=None, limit=40, max_bytes=10000):
    out, size = [], 0
    for f in sorted(fights, key=lambda x: -x["start"]):
        if f.get("damage", 0) <= 0 and not f.get("deaths"):
            continue
        p = page(f, class_of, rows, known)
        if not p:
            continue
        size += len(p["title"]) + len(p["text"]) + 30
        if len(out) >= limit or size > max_bytes:
            break
        if time.time() - p["start"] > 20 * 3600:
            p["title"] = time.strftime("%d %b ", time.localtime(p["start"])) + p["title"]
        out.append(p)
    return out


def summary(pgs):
    """One line over the pages shown: how often the combo was followed, and the most common miss."""
    if not pgs:
        return "No fights stored yet."
    clean = sum(1 for p in pgs if p["clean"])
    miss = {}
    for p in pgs:
        for ln in p["text"].split("\n"):
            ln = ln.strip()
            if ln[:2] not in ("1.", "2.", "3.", "4."):
                continue
            body = ln[3:]
            if body.startswith("Never cast: "):                # one count per spell, so it names what he skips
                keys = [s.strip() + " never cast" for s in body[len("Never cast: "):].rstrip(".").split(",")]
            elif body.startswith("Fear the second enemy"):
                keys = ["Fear never cast"]
            else:
                keys = [body.split(":")[0].split(".")[0] if not body.startswith(("You died. ", "Took a lot. ")) else body.split(". ", 1)[1].rstrip(".")]
            for k in set(keys):
                miss[k] = miss.get(k, 0) + 1
    top = max(miss.items(), key=lambda kv: kv[1]) if miss else None
    return "Followed the combo in %d of %d fights.%s" % (clean, len(pgs), (" Most common miss: %s (%d fights)." % top) if top else "")
