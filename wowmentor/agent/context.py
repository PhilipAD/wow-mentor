"""Context refresh: keep the zone-dependent overlay text true to where the player is and what is in his log.

Pure functions only (the CLI fetches the data): given the FAST feed section, `db squares`, `db rares`, `route` output and the skill
lines, build the text for the `here` panel, the playbook "Now" line, and refreshed skill numbers in the `crafts` panel.
Never prints the player's level or XP.
"""
import re


def zone_of(fast):
    m = re.search(r"^Zone: ([^|\n]+?)\s*(?:\||$)", fast or "", re.M)
    return m.group(1).strip() if m else None


def map_of(fast):
    m = re.search(r"Position: map=(\d+)", fast or "")
    return int(m.group(1)) if m else None


def kill_lines(squares, limit=3):
    out = []
    for q in (squares or {}).get("quests", []):
        if q.get("nothing_here"):
            continue
        bits = [k.get("name") for k in q.get("kill", []) if k.get("name")]
        bits += [o.get("name") for o in q.get("objects", []) if o.get("name")]
        for it in q.get("items", []):
            who = [d["name"] for d in sorted(it.get("droppedHereBy", []), key=lambda d: -(d.get("pct") or 0))[:2]]
            obj = [o.get("name") for o in it.get("objectsHere", []) if o.get("name")][:1]
            if who or obj:
                bits.append("%s from %s" % (it.get("name"), " or ".join(who + obj)))
        if bits:
            out.append("%s: %s" % (q.get("name"), "; ".join(bits[:3])))
    return out[:limit]


def rare_line(rares, level, limit=2):
    rs = []
    for r in (rares or {}).get("rares", []):
        lv = (r.get("level") or [0])[0]
        if level is None or abs(lv - level) <= 4:
            sp = (r.get("spawns") or [[None, None]])[0]
            where = (" at %.1f,%.1f" % (sp[0], sp[1])) if sp and sp[0] is not None else ""
            rs.append("%s%s" % (r.get("name"), where))
    return ("Rares here: " + ", ".join(rs[:limit]) + ".") if rs else "No rares near your level here."


def parse_route(text):
    stops = []
    for ln in (text or "").splitlines():
        m = re.match(r"^\s*\d+\.\s+#(\d+)\s+(.+?)\s{2,}(turn-in|objective[^ ]*(?: \([^)]*\))?)\s+(.+?) ([\d.-]+),([\d.-]+) \(map (\d+)\)", ln)
        if m:
            zone = m.group(4).strip()
            if zone.startswith("("):                  # the objective column is cut: "(item from F Ashenvale"
                zone = zone.split(" ", 3)[-1]
            stops.append({"quest": int(m.group(1)), "name": m.group(2).strip(), "kind": "turn-in" if m.group(3).startswith("turn") else "objective",
                          "zone": zone, "map": int(m.group(7))})
    return stops


def now_line(stops, mapid):
    if not stops:
        return "Now: follow the guide steps."
    here = [s for s in stops if s["map"] == mapid]
    first = here[0] if here else stops[0]
    verb = "hand in" if first["kind"] == "turn-in" else "finish"
    txt = "Now: %s %s%s." % (verb, first["name"], " here" if first["map"] == mapid else " in " + first["zone"])
    rest = [s for s in stops if s is not first][:1]
    if rest:
        r = rest[0]
        txt += " Then %s %s in %s." % ("hand in" if r["kind"] == "turn-in" else "finish", r["name"], r["zone"])
    return txt


def turnin_line(stops, mapid):
    t = [s["name"] for s in stops if s["map"] == mapid and s["kind"] == "turn-in"]
    if t:
        return "Hand in here: " + ", ".join(t[:3]) + "."
    other = {}
    for s in stops:
        if s["kind"] == "turn-in":
            other.setdefault(s["zone"], 0)
            other[s["zone"]] += 1
    if other:
        z, n = max(other.items(), key=lambda kv: kv[1])
        return "No hand-ins here. Most waiting hand-ins: %s (%d)." % (z, n)
    return "No hand-ins waiting."


def refresh_skills(text, skills):
    """Replace 'Name 53/150' with the current numbers."""
    def rep(m):
        cur = skills.get(m.group(1))
        return "%s %d/%d" % (m.group(1), cur[0], cur[1]) if cur else m.group(0)
    return re.sub(r"\b(Alchemy|Engineering|First Aid|Cooking|Fishing|Tailoring|Enchanting)\b (\d+)/(\d+)", rep, text or "")


def here_components(zone, squares, rares, level, stops, mapid):
    kills = kill_lines(squares)
    return [
        {"id": "kills", "type": "callout", "level": "tip", "title": "Kill list",
         "text": (" | ".join(kills)) if kills else "Nothing in your quest log is here. Follow the guide steps."},
        {"id": "cook", "type": "text", "text": turnin_line(stops, mapid)},
        {"id": "fa", "type": "text", "text": rare_line(rares, level)},
        {"id": "eng", "type": "text", "text": "Loot cloth from humanoids for bandages. Buy Alchemy and Engineering mats on the AH, never gather."},
    ]


def next_tasks(stops, mapid, limit=4):
    items = []
    for s in stops[:limit]:
        here = s["map"] == mapid
        verb = "Hand in" if s["kind"] == "turn-in" else "Finish"
        items.append({"id": "q%d" % s["quest"], "text": "%s %s%s" % (verb, s["name"], "" if here else " (" + s["zone"] + ")"),
                      "priority": "high" if here else "med"})
    items.append({"id": "ready", "text": "Pet out, a soul shard and a Healthstone before you pull", "priority": "med"})
    return items


def gear_lines(equip):
    slots = {}
    for name, val in re.findall(r"^\[\d+\] (\w+): (.+)$", equip or "", re.M):
        slots[name] = None if val.strip() == "(empty)" else val.split(" #")[0].strip()
    m = re.search(r"EMPTY SLOTS: (.+)$", equip or "", re.M)
    empty = [e.strip() for e in m.group(1).split(",")] if m else [k for k, v in slots.items() if v is None and k not in ("Shirt", "Tabard")]
    empty = [e for e in empty if e not in ("Shirt", "Tabard")]
    out = {}
    if slots:
        w = [x for x in (slots.get("MainHand"), slots.get("SecondaryHand")) if x]
        out["weapon"] = "%s%s. Replace them when a staff or dagger with Intellect or spell damage drops." % (
            " and ".join(w) + (" are" if len(w) > 1 else " is") + " your weapon" + ("s" if len(w) > 1 else "") if w else "No weapon equipped",
            (", " + slots["Ranged"] + " is your wand") if slots.get("Ranged") else "")
        out["wand"] = ("Empty slots: %s. Fill them from dungeon quest rewards and drops. Repair first." % ", ".join(empty)) if empty else "Every slot is filled. Upgrade the lowest item level first."
    return out


def log_quests(quests_text):
    """QUESTS feed section -> [(id, name, complete)]."""
    return [(int(i), n.strip(), st == "COMPLETE") for st, n, i in re.findall(r"\[(COMPLETE|in progress|failed)\] (.+?) \(L\d+\) #(\d+)", quests_text or "")]


def turnin_ids(search_text):
    """`wowui tug search QT` output -> every quest id some guide hands in."""
    return set(int(x) for x in re.findall(r"\[QT(\d+)", search_text or ""))


def guide_gaps(log, covered):
    return [(qid, name, done) for qid, name, done in log if qid not in covered]


def turnin_ids_from_files(addons_dirs):
    """Every [QT<id>] in the guide packs on disk (complete, unlike a capped search)."""
    import glob, os
    ids = set()
    for d in addons_dirs:
        for f in glob.glob(os.path.join(d, "GuideLime*", "**", "*.lua"), recursive=True):
            try:
                with open(f, encoding="utf-8", errors="replace") as fh:
                    ids.update(int(x) for x in re.findall(r"\[QT(\d+)", fh.read()))
            except OSError:
                pass
    return ids
