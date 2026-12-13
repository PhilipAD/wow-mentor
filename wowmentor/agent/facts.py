"""Hard facts for planning: what the player can actually do right now. Read these before writing any travel or guide step.

Each fact comes from the live feed. Flight points are remembered across continents in a small file, because the game only shows the
map of the continent he is on. A flight point marked DISTANT is NOT discovered.
"""
import json, os, re, time

SEED_KNOWN = ["Stormwind, Elwynn", "Sentinel Hill, Westfall", "Lakeshire, Redridge", "Ironforge, Dun Morogh", "Thelsamar, Loch Modan", "Darkshire, Duskwood",
              "Auberdine, Darkshore", "Rut'theran Village, Teldrassil", "Astranaar, Ashenvale"]


def _path():
    return os.path.join(os.path.expanduser("~"), ".wowmentor", "coach", "flight-known.json")


def flight_points(section, path=None, now=None):
    """Update the remembered set from the FLIGHTPATHS feed section and return {"known": [...], "not_known": [...]}."""
    path = path or _path()
    try:
        with open(path, encoding="utf-8") as f:
            st = json.load(f)
    except (OSError, ValueError):
        st = {"known": list(SEED_KNOWN), "not_known": []}
    known, unknown = set(st.get("known", [])), set(st.get("not_known", []))
    m = re.search(r"KNOWN flight points[^:]*: (.+)$", section or "", re.M)
    if m and "none recorded" not in m.group(1):
        known |= {x.strip() for x in m.group(1).split(";") if x.strip()}
    for name, ty in re.findall(r"^\s+(.+?) \[(CURRENT|REACHABLE|DISTANT|NONE)\]\s*$", section or "", re.M):
        if name.startswith("zzOLD"):
            continue
        if ty in ("CURRENT", "REACHABLE"):
            known.add(name); unknown.discard(name)
        elif ty == "DISTANT":
            unknown.add(name); known.discard(name)
    out = {"known": sorted(known), "not_known": sorted(unknown), "t": int(now or time.time())}
    try:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(out, f)
    except OSError:
        pass
    return out


def knows_flight(name, known):
    """`name` as written in a guide ("Darkshire", "Ashenvale", "Booty Bay") against "Town, Zone" entries."""
    n = name.strip().lower()
    for k in known:
        town, _, zone = k.partition(",")
        if n == town.strip().lower() or n == zone.strip().lower() or n == k.lower() or zone.strip().lower().startswith(n) or n.startswith(zone.strip().lower() + " "):
            return True
    return False


def flights_in_text(text):
    out = [m.strip() for m in re.findall(r"\[F\s+([^\]]+)\]", text or "")]
    out += [m.strip(" .") for m in re.findall(r"\b[Ff]ly (?:from [A-Z][\w' ]+? )?to ([A-Z][\w']+(?: [A-Z][\w']+){0,2})", re.sub(r"\[F\s+[^\]]+\]", "", text or ""))]
    return [x for x in dict.fromkeys(out) if x]


def check_text(text, known):
    """Flight destinations in a guide step that he has not discovered."""
    return [d for d in flights_in_text(text) if not knows_flight(d, known)]


def compose(feed_section):
    """feed_section(name) -> text. Returns ordered (label, value) facts."""
    fp = flight_points(feed_section("FLIGHTPATHS"))
    system, misc, summ = feed_section("SYSTEM") or "", feed_section("MISC") or "", feed_section("SUMMARY") or ""
    g = lambda pat, src: (re.search(pat, src, re.M).group(1).strip() if re.search(pat, src, re.M) else "unknown")
    riding = re.findall(r"Riding: ?(.+)$|(\w+ Riding)", misc, re.M)
    facts = [
        ("Flight points he KNOWS (plan flights only between these)", "; ".join(fp["known"]) or "none"),
        ("Flight points NOT discovered (never plan a flight to these)", "; ".join(fp["not_known"][:40]) or "none seen"),
        ("Hearthstone is bound to", g(r"^Bind location: (.+)$", system)),
        ("Hearthstone", g(r"^Hearthstone cooldown: (.+)$", misc)),
        ("Riding", ", ".join(sorted({a or b for a, b in riding})) or "none learned: he travels on foot"),
        ("Gold", g(r"Gold (\d+g \d+s \d+c)", summ)),
        ("Where he is", g(r"^Zone: ([^|\n]+)", feed_section("FAST") or "")),
    ]
    return facts, fp


# ---------------------------------------------------------------- every data source: what it is, how to read it, what NOT to infer
# live = comes through the feed within seconds; "saved" = only as fresh as the last /reload or logout; "file" = written by the game in bursts.
SOURCES = {
    "FAST": ("live", "position, zone, subzone, resting, speed", "health and mana numbers are hidden by the game: use VITALS"),
    "VITALS": ("live", "health and power measured from the status bars", "approximate percentages, not exact numbers"),
    "SUMMARY": ("live", "class, gold, KV line (overlay revision, slot, combat flag)", "the Level and XP line is for the mentor only: never put it on the overlay"),
    "QUESTS": ("live", "the quest log with objective counts", "COMPLETE means ready to hand in, not handed in; handed-in quests are in GUIDES_DONE"),
    "GUIDES": ("live", "current Guidelime guide, resolved step indexes, arrow settings", "step indexes are Guidelime's own, not `tug show` line numbers: match by text"),
    "GUIDES_DONE": ("live", "ids of every quest already handed in", "complete list only after Questie finished loading (2 to 3 minutes after /reload)"),
    "FLIGHTPATHS": ("saved at the last flight master visit", "flight points on the continent he was on", "DISTANT = NOT discovered. Only CURRENT and REACHABLE are known. Other continents are missing: use `wowui facts`"),
    "EQUIPMENT": ("live", "what he wears, item level, empty slots", "no stats here: ask ITEM_WATCH or the BiS gain"),
    "BAGS": ("live", "bag contents and free slots", "the bank is not included: BANK section or BagBrother (saved)"),
    "PROFESSIONS": ("live", "skill lines with current and maximum", "the maximum is the trained cap, not the profession's limit"),
    "TALENTS_TRAITS": ("live", "talent ranks and whether a point is unspent", "this client gives one point per level; Legacy points are not visible to addons"),
    "AH_PRICES": ("live from Auctionator's memory", "price and age in days for items he holds or the overlay names", "age=1 means seen yesterday; an item that was never scanned has no line"),
    "ITEM_WATCH": ("live", "details and price for the ids set with `wowui watch`", "at most 30 ids"),
    "ADDONS": ("live from the other addons' memory", "Warledger honor, Warlords Forever kills and deaths, RareNet, Crafter's Journal scan time, NeedRoll, BiS spec", "read only; a missing addon gives no line"),
    "PVP": ("live", "honor, rank, flags", "honorable kills are lifetime"),
    "DEATHS": ("live", "death history with the last hits and attacker count", "attacker count can be lower than the names in last hits"),
    "FIGHTS": ("live", "the addon's own fight summaries with the cast list", "damage numbers come from the combat log file, which lags by minutes"),
    "COOLDOWNS": ("live", "spell cooldowns that are readable", "hidden in combat on this client"),
    "MISC": ("live", "hearthstone cooldown, riding, mounts known, mail", "mounts known counts collected mounts, not riding skill"),
    "SYSTEM": ("live", "hearthstone bind location, loaded addons, combat logging on or off", ""),
    "UI_STATE": ("live but pushed rarely", "what the overlay shows, panel positions, ticks", "can be minutes old: check its 'updated' age before trusting 'shown'"),
    "MERCHANT": ("saved at the last vendor visit", "what the vendor sold", "prices change with reputation"),
    "RECIPES": ("saved at the last trade skill window", "known recipes", "can be many hours old: check the age line"),
    "combat log file": ("file, lags by up to a few minutes", "every hit, cast and aura: `wowui combat`", "the game writes it in bursts; a new file starts each session"),
    "addon SavedVariables": ("saved at /reload or logout", "`wowui addons data <addon>`: prices, plans, PvP log, bank", "never live; check age_s in `wowui addons list`"),
    "Forever database": ("offline copy on the server", "`wowui db`: quests, NPCs, objects, items, trainers, spawn points", "no item stats, prices or slots; coordinates are spawn points, patrols move"),
    "Wowhead": ("web, cached 7 days", "`wowui wh` tooltips, `wowui whb` pages", "tooltip numbers are for level 60 unless stated; rate limited"),
}


def section_ages(feed_text):
    return {m.group(1): int(m.group(2)) for m in re.finditer(r"^--- ([A-Z_0-9]+) \(updated (\d+)s ago\)", feed_text or "", re.M)}


def render(feed_text, feed_section):
    facts, fp = compose(feed_section)
    ages = section_ages(feed_text)
    L = ["# Facts for planning (%s)" % time.strftime("%Y-%m-%d %H:%M"), "", "Use these, do not assume. A step that needs something not listed here is wrong.", ""]
    L += ["- %s: %s" % (k, v) for k, v in facts]
    L += ["", "## Data sources: how fresh, what they mean, what not to infer"]
    for name, (fresh, what, caveat) in SOURCES.items():
        age = (" | updated %ds ago" % ages[name]) if name in ages else ""
        L.append("- %s [%s%s]: %s.%s" % (name, fresh, age, what, (" CAUTION: " + caveat + ".") if caveat else ""))
    other = sorted(set(ages) - set(SOURCES))
    if other:
        L.append("- Other feed sections (no notes yet): " + ", ".join("%s %ds" % (n, ages[n]) for n in other))
    return "\n".join(L) + "\n"
