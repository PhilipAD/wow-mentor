"""Every other addon the player runs, as data the mentor can use: what it is for, where its data lives, how fresh it is, how to read
it, and how (if at all) the mentor may change it.

Facts that shape everything here:
* An addon's data reaches disk only at /reload, logout or exit (SavedVariables). `age_s` says how old each file is; never treat it as live.
* Writing a SavedVariables file while the game runs is pointless (the game overwrites it at logout), so `write` is either "in game,
  through the WoWFeed addon" (an overlay action or a slash command the player runs) or "file, only while the game is closed".
* Prices: Auctionator keeps the newest auction prices (binary CBOR inside a Lua string); Crafter's Journal keeps full-scan snapshots
  and its locked leveling plans. `prices()` merges them and tells you the age of each.
"""
import glob, json, os, re, time

REGISTRY = {
    "Auctionator": {"use": "auction prices (newest seen minimum per item), posting history, vendor prices, shopping lists",
                    "read": "prices (file), feed AH_PRICES and ITEM_WATCH (live: price and age in days for watched, bag, bank and overlay items)",
                    "write": "wowui addons shoplist <name> <items> makes a shopping list in the game (API v1 CreateShoppingList). It has no slash command; a full scan is a button he presses",
                    "api": "Auctionator.API.v1: GetAuctionPriceByItemID, GetAuctionAgeByItemID, GetVendorPriceByItemID, CreateShoppingList, MultiSearch, RegisterForDBUpdate",
                    "ask_when": "any gold, crafting cost or sell-or-vendor question"},
    "CraftersJournal": {"slash": "/cj (scan, cancel, options, errors)", "use": "cheapest route to level each profession, known recipes, trainer fees, full AH scan snapshots",
                        "read": "profession_plan, prices, sv", "write": "in game only (its window); a full scan needs the AH open for the whole scan",
                        "ask_when": "what to craft next and what it costs; whether its scan is too old"},
    "ForeverLevelingBiS": {"slash": "/bis", "use": "best-in-slot gear for class, spec and level from quests, dungeons, crafting", "read": "sv (spec only; the list is in game)", "write": "in game", "ask_when": "gear targets"},
    "Warledger": {"slash": "/warledger", "use": "PvP plan: rank, honor, marks, reputations and the wanted gear with costs", "read": "sv", "write": "in game", "ask_when": "PvP gear and honor planning"},
    "WarlordsForever": {"slash": "/wl", "use": "world PvP log: kills, deaths, enemy healers seen, enemy players and classes met", "read": "sv", "write": "in game", "ask_when": "PvP review, who killed him, matchups met"},
    "ForeverDR": {"slash": "/fdr", "use": "diminishing returns timers on enemy players (Fear, stuns)", "read": "sv (settings)", "write": "in game /fdr", "ask_when": "PvP control advice"},
    "RareNet": {"slash": "/rarenet", "use": "rare mob sightings shared between players, journal of rares found", "read": "sv", "write": "in game /rarenet", "ask_when": "rares in the zone"},
    "TnnysMobLoot": {"slash": "/tml", "use": "what each mob drops with chances; mobs and zones he has met", "read": "sv", "write": "in game /tml", "ask_when": "farming a drop"},
    "NeedRoll": {"slash": "/nr", "use": "loot browser for dungeons, raids, PvP, factions, professions; quest loot seen", "read": "sv", "write": "in game", "ask_when": "which dungeon drops an upgrade"},
    "BagBrother": {"use": "bag and bank contents as last saved (Bagnon)", "read": "sv", "write": "none", "ask_when": "what is in the bank (bags are live in the feed)"},
    "Bagnon": {"use": "bag interface", "read": "sv (settings)", "write": "in game", "ask_when": "never for data"},
    "Guidelime": {"use": "the leveling guide steps and progress", "read": "feed GUIDES (live), sv", "write": "wowui tug (guide text), overlay action guidelime", "ask_when": "always: it is the route"},
    "GuideLime_TUGs_Forever": {"use": "the guide pack files", "read": "wowui tug show", "write": "wowui tug", "ask_when": "editing the route"},
    "Questie": {"use": "quest database, map icons, completed quests", "read": "wowui db (offline copy), feed GUIDES_DONE", "write": "overlay action track_quest", "ask_when": "where a quest starts or ends"},
    "QuestieDB": {"use": "the data Questie reads", "read": "wowui db", "write": "none", "ask_when": "quest, npc, item, object lookups"},
    "QuestieTrace": {"use": "data collection for Questie (consent is off)", "read": "sv", "write": "none", "ask_when": "never"},
    "TomTom": {"slash": "/way, /cway, /tomtom", "use": "the arrow and waypoints", "read": "feed GUIDES (arrow state), sv", "write": "wowui waypoint, overlay action", "ask_when": "pointing him somewhere"},
    "WhatsTraining": {"slash": "/wt", "use": "spells available at the trainer, pet abilities learned", "read": "sv, wowui db training", "write": "in game", "ask_when": "what to train"},
    "AutoForever": {"use": "auto accept and turn in quests, sell junk, repair", "read": "sv (three switches)", "write": "file while the game is closed, or in game", "ask_when": "why something sold or was accepted by itself"},
    "WoWFeed": {"use": "the mentor's own addon: feed, overlay, rules, coach", "read": "wowui feed/section/state", "write": "wowui (everything)", "ask_when": "always"},
}


def wow_dirs():
    from . import combatlog
    out = []
    for d in combatlog.log_dirs():
        w = os.path.realpath(os.path.dirname(d))
        if w not in out:
            out.append(w)
    return out


def sv_files(wow=None):
    """{addon: [paths]} for account and character SavedVariables."""
    out = {}
    for w in ([wow] if wow else wow_dirs()):
        for p in glob.glob(os.path.join(w, "WTF", "Account", "*", "SavedVariables", "*.lua")) + glob.glob(os.path.join(w, "WTF", "Account", "*", "*", "*", "SavedVariables", "*.lua")):
            name = os.path.basename(p)[:-4]
            if not name.startswith("Blizzard_"):
                out.setdefault(name, []).append(p)
    return out


def installed(wow=None):
    names = set()
    for w in ([wow] if wow else wow_dirs()):
        for d in glob.glob(os.path.join(w, "Interface", "AddOns", "*")):
            n = os.path.basename(d)
            if os.path.isdir(d) and not n.startswith("WFSlot") and not n.startswith("Bagnon_"):
                names.add(n)
    return sorted(names)


def inventory(wow=None, now=None):
    now = now or time.time()
    files = sv_files(wow)
    rows = []
    for n in installed(wow):
        r = dict(REGISTRY.get(n, {"use": "not classified yet: the mentor should look at it", "read": "sv", "write": "unknown", "ask_when": "unknown"}), addon=n)
        ps = files.get(n, [])
        r["data_files"] = len(ps)
        r["age_s"] = int(now - max(os.path.getmtime(p) for p in ps)) if ps else None
        r["bytes"] = sum(os.path.getsize(p) for p in ps)
        rows.append(r)
    return rows


def load_sv(addon, wow=None):
    """Parsed SavedVariables of one addon: {variable: value} merged over its account and character files."""
    from ..bridge import luasv
    out = {}
    paths = sv_files(wow).get(addon, [])
    # account file first, then character files oldest first: the character being played (its file is rewritten at every
    # reload and logout) wins over an alt's older file with the same variables
    acct = [p for p in paths if os.path.basename(os.path.dirname(os.path.dirname(os.path.dirname(p)))) == "Account"]   # Account/<name>/SavedVariables/x.lua
    chars = sorted((p for p in paths if p not in acct), key=lambda p: os.path.getmtime(p) if os.path.exists(p) else 0)
    for p in acct + chars:
        try:
            d = luasv.parse_file(p)
        except Exception:
            continue
        if isinstance(d, dict):
            out.update(d)
    return out


def dig(value, path):
    for part in [p for p in (path or "").split(".") if p]:
        if isinstance(value, dict):
            if part in value:
                value = value[part]
            elif part.lstrip("-").isdigit() and int(part) in value:
                value = value[int(part)]
            else:
                return None
        else:
            return None
    return value


def shape(v, depth=2, width=12):
    """A small outline of a big table so it can be explored without printing megabytes."""
    if isinstance(v, dict):
        if depth <= 0:
            return "{%d keys}" % len(v)
        out = {str(k): shape(x, depth - 1, width) for k, x in list(v.items())[:width]}
        if len(v) > width:
            out["..."] = "%d more keys" % (len(v) - width)
        return out
    if isinstance(v, str) and len(v) > 80:
        return v[:80] + "..."
    return v


# ---------------------------------------------------------------- Auctionator price database (CBOR in a Lua string)
def lua_string_bytes(raw, start):
    """raw[start] is the opening quote of a Lua string literal; returns its bytes with Lua escapes undone."""
    out, i, n = bytearray(), start + 1, len(raw)
    simple = {ord("n"): 10, ord("r"): 13, ord("t"): 9, ord("a"): 7, ord("b"): 8, ord("f"): 12, ord("v"): 11, ord("\\"): 92, ord('"'): 34, ord("'"): 39, 10: 10}
    while i < n:
        c = raw[i]
        if c == 34:
            break
        if c == 92 and i + 1 < n:
            d = raw[i + 1]
            if 48 <= d <= 57:
                j = i + 1
                while j < n and j < i + 4 and 48 <= raw[j] <= 57:
                    j += 1
                out.append(int(raw[i + 1:j]) & 255)
                i = j
                continue
            out.append(simple.get(d, d))
            i += 2
            continue
        out.append(c)
        i += 1
    return bytes(out)


def cbor(b, i=0):
    """Minimal CBOR decoder (ints, bytes, text, arrays, maps, simple values, floats). Returns (value, next index)."""
    import struct
    t, a = b[i] >> 5, b[i] & 31
    i += 1
    if a < 24:
        n = a
    elif a == 24:
        n = b[i]; i += 1
    elif a == 25:
        n = int.from_bytes(b[i:i + 2], "big"); i += 2
    elif a == 26:
        n = int.from_bytes(b[i:i + 4], "big"); i += 4
    elif a == 27:
        n = int.from_bytes(b[i:i + 8], "big"); i += 8
    else:
        n = None
    if t == 0:
        return n, i
    if t == 1:
        return -1 - n, i
    if t in (2, 3):
        s = b[i:i + n]
        return (s.decode("utf-8", "replace") if t == 3 else s), i + n
    if t == 4:
        out = []
        for _ in range(n):
            v, i = cbor(b, i); out.append(v)
        return out, i
    if t == 5:
        out = {}
        for _ in range(n):
            k, i = cbor(b, i)
            v, i = cbor(b, i)
            out[k.decode("latin-1") if isinstance(k, bytes) else k] = v
        return out, i
    if t == 6:
        return cbor(b, i)
    if a == 25:
        return struct.unpack(">e", n.to_bytes(2, "big"))[0], i
    if a == 26:
        return struct.unpack(">f", n.to_bytes(4, "big"))[0], i
    if a == 27:
        return struct.unpack(">d", n.to_bytes(8, "big"))[0], i
    return {20: False, 21: True}.get(a), i


def auctionator_prices(path):
    """{item id: {"min": copper, "day": newest Auctionator day number seen}} from every realm block in the file."""
    try:
        with open(path, "rb") as f:
            raw = f.read()
    except OSError:
        return {}
    s = raw.find(b"AUCTIONATOR_PRICE_DATABASE")
    e = raw.find(b"AUCTIONATOR_POSTING_HISTORY", s)
    if s < 0:
        return {}
    block = raw[s:e if e > 0 else len(raw)]
    out = {}
    for m in re.finditer(rb'\["[^"\n]*"\] = "', block):
        try:
            data, _ = cbor(lua_string_bytes(block, m.end() - 1))
        except Exception:
            continue
        if not isinstance(data, dict):
            continue
        for key, rec in data.items():
            key = key.decode("latin-1") if isinstance(key, bytes) else str(key)
            mid = re.match(r"^(\d+)$", key)
            if not mid or not isinstance(rec, dict) or not isinstance(rec.get("m"), (int, float)):
                continue
            days = []                                  # h = highest daily minimum, a = quantity seen, l = lowest (only when it differs): any of them dates a sighting
            for fld in ("h", "a", "l"):
                if isinstance(rec.get(fld), dict):
                    days += [int(str(k)) for k in rec[fld] if str(k).isdigit()]
            cur = out.get(int(mid.group(1)))
            day = max(days) if days else 0
            if cur is None or day >= cur["day"]:
                out[int(mid.group(1))] = {"min": int(rec["m"]), "day": day}
    return out


def prices(wow=None, now=None):
    """Merged price table: {"items": {id: {"min", "source", "age_s"}}, "sources": {...}}. Auctionator wins when it is newer."""
    now = now or time.time()
    items, sources = {}, {}
    files = sv_files(wow)
    cj = load_sv("CraftersJournal", wow).get("CraftersJournalDB") or {}
    for realm, sc in (cj.get("scans") or {}).items():
        if not isinstance(sc, dict) or not isinstance(sc.get("items"), dict):
            continue
        age = int(now - (sc.get("time") or 0))
        sources["CraftersJournal scan (%s)" % realm] = {"items": len(sc["items"]), "age_s": age}
        for iid, r in sc["items"].items():
            if isinstance(r, dict) and r.get("minUnit"):
                items[int(iid)] = {"min": int(r["minUnit"]), "avg": r.get("avgUnit"), "qty": r.get("quantity"), "source": "CraftersJournal", "age_s": age}
    for p in files.get("Auctionator", []):
        if "SavedVariables" in p and "Account" in p:
            ap = auctionator_prices(p)
            if not ap:
                continue
            top = max(v["day"] for v in ap.values()) or 0
            sv = load_sv("Auctionator", wow)
            last = dig(sv, "AUCTIONATOR_SAVEDVARS.TimeOfLastBrowseScan") or os.path.getmtime(p)
            sources["Auctionator"] = {"items": len(ap), "age_s": int(now - last), "newest_day": top}
            for iid, r in ap.items():
                age = max(int(now - last), 0) + max(0, top - r["day"]) * 86400
                if iid not in items or age < items[iid]["age_s"]:
                    items[iid] = dict(items.get(iid, {}), min=r["min"], source="Auctionator", age_s=age)
    return {"items": items, "sources": sources}


def gold(c):
    c = int(round(c or 0))
    g, s, k = c // 10000, (c // 100) % 100, c % 100
    return ("%dg " % g if g else "") + ("%ds " % s if s or g else "") + "%dc" % k


def profession_plan(wow=None):
    """Crafter's Journal locked plans: per profession from, to, when the prices were locked."""
    cj = load_sv("CraftersJournal", wow).get("CraftersJournalDB") or {}
    out = {}
    for guid, ch in (cj.get("characters") or {}).items():
        for prof, p in (ch.get("prof") or {}).items():
            lock = p.get("lock") if isinstance(p, dict) else None
            if isinstance(lock, dict):
                out[prof] = {"from": lock.get("from"), "to": lock.get("to"), "target": p.get("target"), "price_items": sorted(int(k) for k in (lock.get("prices") or {}) if str(k).isdigit()),
                             "locked_at": lock.get("scanTime")}
    return {"plans": out, "trainer_fees": cj.get("trainerFees") or {}, "last_scan_fail": cj.get("lastScanFail") or {}, "last_full_scan": cj.get("lastFullScan") or {}}


# ---------------------------------------------------------------- typed views of each addon's data
def _first_char(d):
    return next(iter(d.values()), {}) if isinstance(d, dict) and d else {}


def pvp(wow=None):
    """Warlords Forever (kills, deaths, who) and Warledger (honor, rank, the Warlock gear list with costs)."""
    wf = load_sv("WarlordsForever", wow)
    ch = wf.get("WarlordsForeverCharDB") or {}
    log = sorted((v for v in (ch.get("log") or {}).values() if isinstance(v, dict)), key=lambda e: e.get("t", 0))
    players = [v for v in (ch.get("players") or {}).values() if isinstance(v, dict)]
    killers = sorted((p for p in players if p.get("deaths")), key=lambda p: -p.get("deaths", 0))
    died_to = {}
    for e in log:
        if e.get("kind") == "death" and e.get("class"):
            c = str(e["class"]).title()
            died_to[c] = died_to.get(c, 0) + 1
    wl = load_sv("Warledger", wow).get("WarledgerDB") or {}
    me = _first_char(wl.get("characters") or {})
    gear = []
    for it in (wl.get("items") or {}).values():
        if isinstance(it, dict) and "Warlock" in (it.get("classes") or {}).values():
            gear.append({"id": it.get("id"), "name": it.get("name"), "honor": it.get("honor") or 0, "marks": sum((it.get("marks") or {}).values()),
                         "vendor": it.get("vendor"), "requires": list((it.get("requires") or {}).values())})
    gear.sort(key=lambda g: g["honor"])
    return {"totals": ch.get("totals") or {}, "recent": log[-10:], "killed_by": [{"name": p.get("name"), "class": str(p.get("class", "")).title(), "level": p.get("level"), "deaths": p.get("deaths")} for p in killers[:5]],
            "died_to_class": died_to, "honor": me.get("honor"), "honor_cap": me.get("honorMax"), "rank": me.get("rank"), "rank_points": me.get("rankPoints"), "wishlist": list((me.get("wishlist") or {}).keys()),
            "warlock_gear": gear}


def bank(wow=None):
    """BagBrother: what is in the bank tabs and bags as last saved. {item id: count}."""
    bb = _first_char((load_sv("BagBrother", wow).get("BrotherBags") or {}).get("forever") or {})
    out, money = {}, bb.get("money")
    for key, tab in bb.items():
        if isinstance(tab, dict) and isinstance(tab.get("items"), dict):
            where = "bank" if tab.get("bankType") is not None or tab.get("name") else "bags"
            for v in tab["items"].values():
                m = re.match(r"^(\d+)[^;]*(?:;(\d+))?$", str(v))
                if m:
                    slot = out.setdefault(int(m.group(1)), {"bank": 0, "bags": 0})
                    slot[where] += int(m.group(2) or 1)
    return {"items": out, "money": money}


def rares(wow=None):
    rn = load_sv("RareNet", wow).get("RareNetDB") or {}
    return {"found": [{"npc": int(k), "times": v.get("found"), "last": v.get("lastFound"), "looted": v.get("looted")} for k, v in (rn.get("journal") or {}).items() if isinstance(v, dict) and str(k).isdigit()],
            "alive_now": len(rn.get("alive") or {}), "net_blocked_at": rn.get("netBlockedAt")}


def loot_seen(wow=None, top=15):
    """Tnny's Mob Loot: mobs he looted most and what they gave."""
    db = load_sv("TnnysMobLoot", wow).get("TnnysMobLootDB") or {}
    rows = []
    for k, v in (db.get("npcs") or {}).items():
        if isinstance(v, dict) and v.get("looted"):
            rows.append({"npc": int(k) if str(k).isdigit() else k, "name": v.get("name"), "looted": v.get("looted"),
                         "items": {int(i): x.get("n") for i, x in (v.get("items") or {}).items() if isinstance(x, dict) and str(i).isdigit()}})
    rows.sort(key=lambda r: -r["looted"])
    return rows[:top]


def digest(wow=None, now=None):
    """Plain lines the mentor reads at the start of a session: what each addon knows right now and how old it is."""
    now = now or time.time()
    L = ["# Addon digest (%s)" % time.strftime("%Y-%m-%d %H:%M", time.localtime(now)), ""]
    pr = prices(wow, now)
    for name, s in pr["sources"].items():
        L.append("- Prices, %s: %d items, newest data %.1f days old." % (name, s["items"], s["age_s"] / 86400.0))
    fresh = len([1 for v in pr["items"].values() if v["age_s"] < 3 * 86400])
    L.append("- Prices under 3 days old: %d of %d items.%s" % (fresh, len(pr["items"]), "" if fresh > 500 else " A full scan is needed before any cost advice is trusted."))
    pp = profession_plan(wow)
    for prof, p in pp["plans"].items():
        L.append("- Crafter's Journal plan, %s: %s to %s, prices locked %.0f days ago." % (prof, p["from"], p["to"], (now - (p["locked_at"] or now)) / 86400.0))
    for realm, f in pp["last_scan_fail"].items():
        if now - f.get("time", 0) < 3 * 86400:
            L.append("- Last scan failed %.1f hours ago: %s" % ((now - f["time"]) / 3600.0, str(f.get("reason"))[:90]))
    v = pvp(wow)
    t = v["totals"]
    L.append("- PvP (Warlords Forever): %s kills, %s deaths. Honor %s of %s, rank %s." % (t.get("kills", 0), t.get("deaths", 0), v["honor"], v["honor_cap"], v["rank"]))
    for k in v["killed_by"]:
        L.append("  - Killed %s time(s) by %s (%s)." % (k["deaths"], k["name"], k["class"]))
    if v["warlock_gear"]:
        g = v["warlock_gear"][0]
        L.append("- PvP gear (Warledger): %d Warlock items listed; cheapest is %s for %s honor from %s." % (len(v["warlock_gear"]), g["name"], g["honor"], g["vendor"]))
    b = bank(wow)
    L.append("- Bank and bags (BagBrother, as last saved): %d different items." % len(b["items"]))
    r = rares(wow)
    L.append("- Rares found (RareNet): %d." % len(r["found"]))
    ls = loot_seen(wow, 3)
    if ls:
        L.append("- Most looted mobs (Tnny's Mob Loot): " + ", ".join("%s x%d" % (x["name"], x["looted"]) for x in ls) + ".")
    spec = _first_char((load_sv("ForeverLevelingBiS", wow).get("ForeverLevelingBiSDB") or {}).get("chars") or {}).get("spec")
    L.append("- Leveling BiS spec setting: %s." % (spec or "not set"))
    return "\n".join(L) + "\n"


def newest_sv_mtime(wow=None):
    ts = [os.path.getmtime(p) for ps in sv_files(wow).values() for p in ps]
    return max(ts) if ts else 0
