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
    slots, raw = {}, {}
    for name, val in re.findall(r"^\[\d+\] (\w+): (.+)$", equip or "", re.M):
        slots[name] = None if val.strip() == "(empty)" else val.split(" #")[0].strip()
        raw[name] = val
    m = re.search(r"EMPTY SLOTS: (.+)$", equip or "", re.M)
    empty = [e.strip() for e in m.group(1).split(",")] if m else [k for k, v in slots.items() if v is None and k not in ("Shirt", "Tabard")]
    skip = ("Shirt", "Tabard")
    if re.search(r"\bWeapon (Staves|Polearms|Two-Handed)|INVTYPE_2HWEAPON|Two-Hand", raw.get("MainHand") or ""):
        skip += ("SecondaryHand",)          # a staff fills both hands: the off hand is not an empty slot
    empty = [e for e in empty if e not in skip]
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


def live_addons(section):
    """ADDONS feed section (read live from the other addons' memory) -> {addon: {key: value}} plus 'killed_by' rows."""
    out = {"killed_by": []}
    for ln in (section or "").splitlines():
        parts = ln.strip().split(" ", 1)
        if len(parts) < 2 and "=" not in parts[0]:
            continue
        name, rest = (parts[0], parts[1]) if "=" not in parts[0] else ("meta", ln.strip())
        kv = dict(re.findall(r"(\w+)=((?:(?! \w+=).)*)", rest))
        if "killed_by" in kv:
            out["killed_by"].append({"name": kv.get("killed_by"), "class": (kv.get("class") or "").title(), "deaths": int(kv.get("deaths") or 0)})
        else:
            out.setdefault(name, {}).update(kv)
    return out


def _n(v, d=0):
    try:
        return int(float(v))
    except (TypeError, ValueError):
        return d


def pvp_components(live, files, matchup_tip=None):
    """Lines for the PvP panel. `live` wins over `files` (addons.pvp()) when it has the number."""
    wl, wf = live.get("warledger", {}), live.get("warlords", {})
    honor = _n(wl.get("honor"), _n(files.get("honor")))
    cap = _n(wl.get("honor_cap"), _n(files.get("honor_cap")))
    rank = _n(wl.get("rank"), _n(files.get("rank")))
    t = files.get("totals") or {}
    kills, deaths = _n(wf.get("kills"), _n(t.get("kills"))), _n(wf.get("deaths"), _n(t.get("deaths")))
    comps = [{"id": "honor", "type": "text", "text": "Honor %d of %d, rank %d. Player kills %d, deaths %d." % (honor, cap, rank, kills, deaths)}]
    killers = live.get("killed_by") or files.get("killed_by") or []
    by_class = files.get("died_to_class") or {}
    top = sorted(killers, key=lambda x: -(x.get("deaths") or 0))[0] if killers else None
    if (not top or (top.get("deaths") or 0) < 2) and by_class and max(by_class.values()) >= 2:
        # no single player killed him twice: the class that killed him most says more than a one-off name
        cls, n = max(by_class.items(), key=lambda kv: kv[1])
        txt = "Most deaths to %ss: %d." % (cls, n)
        tip = matchup_tip(cls) if matchup_tip else None
        comps.append({"id": "nemesis", "type": "text", "text": txt + (" " + tip if tip else "")})
        killers = []
    elif killers:
        k = top
        txt = "Killed you most: %s (%s), %d time%s." % (k["name"], k["class"], k["deaths"], "" if k["deaths"] == 1 else "s")
        tip = matchup_tip(k["class"]) if matchup_tip else None
        if tip:
            txt += " " + tip
        comps.append({"id": "nemesis", "type": "text", "text": txt})
    elif not any(c["id"] == "nemesis" for c in comps):
        comps.append({"id": "nemesis", "type": "text", "muted": True, "text": "No player has killed you yet."})
    gear = files.get("warlock_gear") or []
    if gear:
        g = gear[0]
        need = max(0, (g.get("honor") or 0) - honor)
        # the overlay never prints HIS level; the item's own requirement is shown, because the Premier blue set is wearable only
        # from 55 (Mobalytics/Wowhead Forever, Dec 2026): until then honor is banked (cap 25000), not spent
        lv = next((int(x) for r in (g.get("requires") or []) for x in re.findall(r"Level (\d+)", str(r))), None)
        req = (" Wearable from level %d: bank honor and marks until then." % lv) if lv else ""
        comps.append({"id": "gear", "type": "text", "text": "First PvP item: %s, %d honor%s from %s.%s %s" % (
            g["name"], g["honor"], (" and %d marks" % g["marks"]) if g.get("marks") else "", g["vendor"], req, ("%d honor to go." % need) if need else "You can afford it.")})
    comps.append({"id": "how", "type": "text", "muted": True, "text": "Honor comes from battlegrounds and world kills. Type /warledger to plan gear, /wl for your kill log."})
    return comps


def ah_components(now, cj_scan_t, auctionator_age_s, craft_lines):
    cj_days = (now - cj_scan_t) / 86400.0 if cj_scan_t else None
    need = cj_days is None or cj_days > 3
    comps = []
    if need:
        comps.append({"id": "do", "type": "callout", "level": "warn", "title": "Scan now",
                      "text": "1. Type /cj scan. 2. Keep this window open until it says the scan finished. 3. Type /reload. Crafter's Journal prices are %s." % (
                          ("%d days old" % round(cj_days)) if cj_days is not None else "missing")})
    else:
        comps.append({"id": "do", "type": "callout", "level": "good", "title": "Prices are fresh", "text": "No scan needed. Crafter's Journal scanned %.0f hours ago." % (cj_days * 24)})
    if auctionator_age_s is not None:
        comps.append({"id": "auc", "type": "text", "muted": True, "text": "Auctionator prices: %s old." % (("%.0f hours" % (auctionator_age_s / 3600.0)) if auctionator_age_s < 2 * 86400 else ("%d days" % round(auctionator_age_s / 86400.0)))})
    if craft_lines:
        comps.append({"id": "buy", "type": "text", "text": "Next crafts: " + " | ".join(craft_lines[:4])})
    else:
        comps.append({"id": "buy", "type": "text", "muted": True, "text": "Nothing to buy for your next crafts."})
    comps.append({"id": "sell", "type": "text", "muted": True, "text": "Sell: item tooltips say Mentor: keep or sell. Never auction below the vendor price."})
    return comps
