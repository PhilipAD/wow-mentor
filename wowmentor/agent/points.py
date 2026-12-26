"""What to spend the next talent point and the next Legacy point on, from the live feed (talent ranks, skills) plus a small plan.

Talents are read from the game (TALENTS_TRAITS); the plan below is the Affliction path to Wrack from the Wowhead Forever and wowfdb builds.
The game does not report Legacy points to addons, so Legacy keeps a tiny state file the mentor (or the player) updates:
  wowui points --legacy-free 1 --legacy-spent "Thrill of Adventure=1"
Nothing here prints the player's level or XP: the overlay never shows those.
"""
import json, os, re

# (talent, final rank, points that must already be spent in the tree before it can be taken)
PLAN = [("Improved Corruption", 5, 0), ("Suppression", 4, 0), ("Improved Life Tap", 2, 0), ("Amplify Curse", 1, 0), ("Fel Concentration", 3, 0),
        ("Pandemic", 3, 0), ("Improved Drains", 2, 0), ("Siphon Life", 1, 20), ("Improved Drains", 3, 0), ("Soul Siphon", 3, 0), ("Nightfall", 2, 0),
        ("Shadow Mastery", 2, 25), ("Wrack", 1, 30), ("Shadow Mastery", 5, 25), ("Improved Bane of Agony", 2, 0), ("Suppression", 5, 0)]
# Points 28-30 go to Shadow Mastery (+2% Shadow damage a point, needs 25 in the tree), not Curse of Exhaustion (a slow, no damage):
# Wowhead's Forever Affliction builds (22-23 Dec 2026) take Shadow Mastery 5/5, Improved Bane of Agony 2/2 and Suppression 5/5, and no Exhaustion.
# Wrack (Affliction tier 7) opens at 30 points spent, so it is the 31st point: take it the moment the gate opens (level 40 with one
# point a level), not after another Shadow Mastery rank (that pushed it to 41). Shadow Mastery stops at 2 until Wrack is in.
# Legacy: (perk, final rank) in the order points should go (account-wide points, per-character perks, 16 spendable; a reset at the class
# trainer costs 10 gold, so spend only per this order). Talented (5 ranks): talent points start one level earlier per rank (still 51 max),
# so each rank is one more Affliction talent for the rest of the climb to 60 (rank 1 now = Wrack one level sooner). Thrill of Adventure
# gives 1% health and mana per rank over 10 sec after a kill outside dungeons. Wowhead Legacy overview, 18 Dec 2026.
LEGACY_PLAN = [("Thrill of Adventure", 1), ("Talented", 5), ("Thrill of Adventure", 3), ("Well Rested", 5)]
LEGACY_SOURCES = "Alchemy 150, Engineering 150 or Experienced Warlock at 45"


def parse_talents(text):
    ranks = {}
    for name, r in re.findall(r"^\s+(.+?) #\d+ rank (\d+)/\d+", text or "", re.M):
        ranks[name.strip()] = int(r)
    return {"ranks": ranks, "unspent": bool(re.search(r"HasUnspentTalentPoints:\s*true", text or "")), "spent": sum(ranks.values())}


def parse_skills(text):
    out = {}
    for name, a, b in re.findall(r"^\s+([A-Za-z ]+?): (\d+)/(\d+)\s*$", text or "", re.M):
        if name not in ("Affliction", "Demonology", "Destruction"):
            out[name] = (int(a), int(b))
    return out


def next_talents(ranks, spent, count=4):
    """Simulate the next `count` points in plan order, honouring 'points already spent' gates."""
    ranks, out, spent = dict(ranks), [], spent
    for _ in range(count):
        pick = None
        for name, target, gate in PLAN:
            if ranks.get(name, 0) < target and spent >= gate:
                pick = (name, max(t for n, t, g in PLAN if n == name), ranks.get(name, 0) + 1)
                break
        if not pick:
            break
        ranks[pick[0]] = pick[2]
        spent += 1
        out.append(pick)
    return out


def load_legacy(path):
    try:
        with open(path, encoding="utf-8") as f:
            d = json.load(f)
        return {"free": int(d.get("free", 0)), "spent": dict(d.get("spent", {}))}
    except (OSError, ValueError, TypeError):
        return {"free": 0, "spent": {"Thrill of Adventure": 1}}


def save_legacy(path, st):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(st, f)


def next_legacy(st):
    for name, target in LEGACY_PLAN:
        if st["spent"].get(name, 0) < target:
            return name, st["spent"].get(name, 0) + 1, max(t for n, t in LEGACY_PLAN if n == name)
    return None


def compose(talents_text, skills_text, legacy):
    t = parse_talents(talents_text)
    sk = parse_skills(skills_text)
    nxt = next_talents(t["ranks"], t["spent"], 4)
    lines = {}
    if not t["ranks"]:
        # No talents read (game closed, feed down, or the section not sent yet): never fall back to the plan's first point.
        lines["talent"] = "Talents: not read from the game yet. This updates a few minutes after you log in."
        lines["then"] = ""
    elif not nxt:
        lines["talent"] = "Talents: the Wrack path is complete. Hold new points for your second spec."
    else:
        n, tgt, r = nxt[0]
        head = "Talent point to spend now" if t["unspent"] else "Next talent point"
        lines["talent"] = "%s: %s (%d of %d)." % (head, n, r, tgt)
        rest = ", ".join("%s (%d of %d)" % (x[0], x[2], x[1]) for x in nxt[1:4])
        lines["then"] = ("Then: " + rest + ".") if rest else ""
        if any(x[0] == "Wrack" for x in nxt) or t["spent"] >= 26:
            lines["then"] = (lines["then"] + " Wrack needs 30 points spent in Affliction.").strip()
        gated = [x for x in PLAN if x[2] > t["spent"] and t["ranks"].get(x[0], 0) < x[1]]
        if gated and gated[0][0] == "Siphon Life" and not any(x[0] == "Siphon Life" for x in nxt):
            lines["then"] = (lines["then"] + " Siphon Life opens at 20 points spent.").strip()
    lg = next_legacy(legacy)
    free = legacy.get("free", 0)
    src = LEGACY_SOURCES
    for name in ("Alchemy", "Engineering"):
        if name in sk:
            src = src.replace("%s 150" % name, "%s 150 (now %d)" % (name, sk[name][0]))
    if lg:
        spend = "%s (%d of %d)" % lg
        if free > 0:
            lines["legacy"] = "Legacy: %d free point%s. Spend on %s." % (free, "s" if free != 1 else "", spend)
        else:
            lines["legacy"] = "Legacy: no free point. Next goes to %s. It comes from %s." % (spend, src)
    else:
        lines["legacy"] = "Legacy: the plan is complete. Ask the mentor for the next perk."
    return lines
