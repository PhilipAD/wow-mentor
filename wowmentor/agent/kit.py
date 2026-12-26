"""Class kit check: what he could have by now and does not. Run at every level (the context watcher does it) or any time.

Three lists, each from data, none from memory:
  untrained   spells the class trainer teaches at or below his level that are not in his spellbook (Forever DB training list)
  grimoires   demon grimoires at or below his level that What's Training has not seen him learn (Forever DB items)
  unused      spells he knows that never appear in his stored fights
"""
import re

PET_ABILITIES = ("Blood Pact", "Fire Shield", "Phase Shift", "Firebolt", "Torment", "Sacrifice", "Suffering", "Consume Shadows", "Seduction", "Soothing Kiss",
                 "Lash of Pain", "Lesser Invisibility", "Devour Magic", "Tainted Blood", "Spell Lock", "Paranoia")
UTILITY_ONLY = ("Summon ", "Create ", "Ritual of", "Eye of Kilrogg", "Sense Demons", "Detect ", "Unending Breath", "Demon Skin", "Demon Armor", "Soulstone")


def spellbook(skills_text):
    """SKILLS feed section -> ({name: [ids]}, set of ids) for the class tabs."""
    known, ids, tab = {}, set(), None
    for ln in (skills_text or "").splitlines():
        m = re.match(r"^Spellbook tab: (.+)$", ln)
        if m:
            tab = m.group(1)
            continue
        m = re.match(r"^\s+(.+?) #(\d+)(?: \((.*?)\))?$", ln)
        if m and tab and tab != "General":
            known.setdefault(m.group(1), []).append(int(m.group(2)))
            ids.add(int(m.group(2)))
    return known, ids


def untrained(train_spells, known_ids, level):
    """Spells he could train now. A spell whose chain of requirements leads to a spell he neither knows nor can train (a talent
    he has not taken: Shadowburn, Forever's Conflagrate) is left out; a higher rank of a talent he has (Siphon Life 2) is kept."""
    by_id = {s.get("spell"): s for s in train_spells}
    ok = set(known_ids)
    changed = True
    while changed:                      # grow the set of spells he can reach: known ones, then trainers' spells whose needs are reachable
        changed = False
        for sid, s in by_id.items():
            if sid not in ok and all(r in ok for r in s.get("requires") or []):
                ok.add(sid)
                changed = True
    out = []
    for s in train_spells:
        if s.get("level", 99) <= level and s.get("spell") not in known_ids and s.get("spell") in ok:
            out.append(dict(s, rank=_rank(s, by_id)))
    return out


def _rank(s, by_id):
    """Rank of a trainer spell = length of its chain of lower ranks (each rank requires the one below; a talent rank 1 is not
    trained, so a chain ending in a spell the trainer does not list still counts that spell)."""
    n, cur, seen = 1, s, set()
    while cur and cur.get("requires") and len(cur["requires"]) == 1 and cur["requires"][0] not in seen:
        r = cur["requires"][0]
        seen.add(r)
        n += 1
        cur = by_id.get(r)
    return n


DEMON_OF = {"Blood Pact": "Imp", "Fire Shield": "Imp", "Phase Shift": "Imp", "Firebolt": "Imp",
            "Torment": "Voidwalker", "Sacrifice": "Voidwalker", "Suffering": "Voidwalker", "Consume Shadows": "Voidwalker",
            "Seduction": "Succubus", "Soothing Kiss": "Succubus", "Lash of Pain": "Succubus", "Lesser Invisibility": "Succubus",
            "Devour Magic": "Felhunter", "Tainted Blood": "Felhunter", "Spell Lock": "Felhunter", "Paranoia": "Felhunter"}


def learned_ids(wt_learned):
    """What's Training's WT_LearnedPetAbilities keys -> grimoire item ids. Keys are numbers or "SUC:16380"-style (demon prefix)."""
    out = set()
    for k in (wt_learned or {}):
        tail = str(k).split(":")[-1]
        if tail.isdigit():
            out.add(int(tail))
    return out


def missing_grimoires(items, learned_ids, level, pet_spells_text="", demons=None):
    """items: [{id, name, requiredLevel}] of every 'Grimoire of' item; learned_ids from What's Training.
    demons: the demons he can summon ({"Imp", "Succubus", ...}); grimoires for any other demon are left out. None means all."""
    out = []
    for it in items:
        rq = it.get("requiredLevel") or 0
        if rq > level or it["id"] in learned_ids:
            continue
        base = re.sub(r"^Grimoire of ", "", it["name"])
        ability = re.sub(r" \(Rank \d+\)$", "", base)
        if demons is not None and DEMON_OF.get(ability) and DEMON_OF[ability] not in demons:
            continue
        rank1 = "(Rank 1)" in base or "(Rank" not in base
        if rank1 and re.search(r"\b%s #\d+" % re.escape(ability), pet_spells_text or ""):
            continue                    # the current demon already has it (the learned list missed it)
        out.append({"id": it["id"], "name": base, "level": rq})
    return sorted(out, key=lambda x: (x["level"], x["name"]))


def unused(known, fights):
    seen = set()
    for f in fights:
        for s in f.get("spells", []):
            seen.add(s["spell"])
    return sorted(k for k in known if k not in seen and not k.startswith(UTILITY_ONLY))


def compose(untr, names, grims, unused_list, level_hidden=True):
    """Short lines for the overlay and the coach. `names`: {spell id: name}."""
    L = {}
    if untr:
        cost = sum(s.get("cost_copper", 0) for s in untr)
        nm = [(names.get(s["spell"]) or ("spell %d" % s["spell"])) + ((" (Rank %d)" % s["rank"]) if s.get("rank", 1) > 1 else "") for s in untr]
        L["train"] = "Train now (%d, about %dg %ds): %s." % (len(untr), cost // 10000, cost % 10000 // 100, ", ".join(nm[:8]))
    else:
        L["train"] = "Trainer: nothing new to learn."
    if grims:
        L["grimoires"] = "Demon grimoires to buy: " + ", ".join(g["name"] for g in grims[:6]) + "."
    else:
        L["grimoires"] = "Demon grimoires: all bought."
    if unused_list:
        L["unused"] = "Known but never cast in a fight: " + ", ".join(unused_list[:8]) + "."
    return L
