"""Overlay document model for the WoW mentor UI.

One authoritative JSON document describes everything the in-game overlay shows. Agents change it with small
"ops" (upsert a panel, tick a checklist item, show a toast, set a waypoint...). Every op is validated and
normalised here, so the addon only ever receives a clean, bounded document. Pure stdlib; shared by the feed
server and the tests.
"""
import json, re, time

VERSION = 1
MAX_WIRE_BYTES = 800_000          # the addon decodes up to 2 MB; 800 KB takes about 45 ms to decode, once per new revision (was 60 KB, which the fights/review panels alone nearly filled)
MAX_PANELS = 40
MAX_CHILDREN = 400
MAX_ROW_CHILDREN = 6
MAX_ITEMS = 200
MAX_TEXT = 3000
MAX_HISTORY = 30
MAX_OPS = 100
MAX_GUIDE_LIVE = 6               # guide files queued for live registration in the game (no /reload), cleared once the game confirms
MAX_GUIDE_LIVE_BYTES = 600_000
MAX_VERDICTS = 150
MAX_WATCH = 30                 # item ids the addon reports on in the ITEM_WATCH feed section

ANCHORS = ("TOPLEFT", "TOP", "TOPRIGHT", "LEFT", "CENTER", "RIGHT", "BOTTOMLEFT", "BOTTOM", "BOTTOMRIGHT")
LEVELS = ("info", "tip", "good", "warn", "bad")
PRIORITIES = ("high", "med", "low")
COMBAT = ("show", "dim", "hide")
FONTS = ("default", "friz", "arial", "morpheus", "skurri")
SOUNDS = ("none", "ping", "warning", "quest", "levelup", "ready")
ACTIONS = ("flash", "sound", "chat", "track_quest", "unfocus_quest", "guidelime", "speak", "tomtom_poi", "abandon_quest", "ah_list", "ui")
UI_CMDS = ("restore", "rescue", "unstack")
GUIDELIME_CMDS = ("skip", "complete", "toggle_window", "arrow_tomtom", "arrow_builtin", "arrow_show", "arrow_hide", "open_guide", "skip_to", "refresh", "unskip", "skip_step", "complete_step")
MARK_ICONS = ("star", "circle", "diamond", "triangle", "moon", "square", "cross", "skull", "quest", "turnin", "talk")
MAX_MARKS = 30
BINDS = ("bags", "durability")        # XP and level are never shown on the overlay
COLOR_NAMES = {
    "white": "#ffffff", "black": "#000000", "red": "#ff4040", "green": "#40d060", "blue": "#4090ff", "yellow": "#ffd100",
    "orange": "#ff8a1c", "cyan": "#30d5ff", "magenta": "#e060ff", "gray": "#9a9a9a", "grey": "#9a9a9a", "gold": "#f5c518",
}
HEX = re.compile(r"^#?([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$")
ID = re.compile(r"^[A-Za-z0-9_.:-]{1,40}$")
COMPONENT_TYPES = ("heading", "text", "checklist", "progress", "kv", "callout", "timer", "icon", "divider", "spacer", "row", "pager")


class OpError(ValueError):
    def __init__(self, errors):
        super().__init__("; ".join(errors))
        self.errors = errors


# ---------------------------------------------------------------- field validators
def _str(v, n=MAX_TEXT):
    if not isinstance(v, (str, int, float)) or isinstance(v, bool):
        raise ValueError("must be a string")
    return str(v)[:n]


_TARGET_NAME = re.compile(r"^[\w' ,.:\-]{1,60}$")      # unicode letters allowed (accented creature names)


def _target_name(v):
    """A creature name that goes into a /targetexact macro line: letters, digits, spaces and ' , . : - only (no newline, slash or ; that
    could add another macro command)."""
    v = _str(v, 60).strip()
    if not _TARGET_NAME.match(v):
        raise ValueError("must be a plain creature name (letters, digits, spaces, ' , . : -; no newline, slash, ; or brackets)")
    return v


def _target_names(v):
    if not isinstance(v, list) or not 1 <= len(v) <= 24:
        raise ValueError("must be a list of 1 to 24 creature names")
    return [_target_name(x) for x in v]


def _num(lo, hi):
    def f(v):
        if isinstance(v, bool) or not isinstance(v, (int, float)):
            raise ValueError("must be a number")
        return max(lo, min(hi, float(v))) if not float(v).is_integer() else int(max(lo, min(hi, v)))
    return f


def _int(lo, hi):
    def f(v):
        if isinstance(v, bool) or not isinstance(v, (int, float)):
            raise ValueError("must be an integer")
        return int(max(lo, min(hi, v)))
    return f


def _names(v):
    if not isinstance(v, list) or not 1 <= len(v) <= 40 or not all(isinstance(x, str) and 0 < len(x) <= 60 and not re.search(r"[\\|\n\r;\"]", x) for x in v):
        raise ValueError("a list of 1 to 40 item names (plain text, up to 60 characters each)")
    return v


def _bool(v):
    if not isinstance(v, bool):
        raise ValueError("must be true or false")
    return v


def _enum(options):
    def f(v):
        if v not in options:
            raise ValueError("must be one of " + ", ".join(options))
        return v
    return f


def _color(v):
    if not isinstance(v, str):
        raise ValueError("must be a colour string like #ff8800 or a name like gold")
    s = v.strip().lower()
    if s in COLOR_NAMES:
        return COLOR_NAMES[s]
    if HEX.match(s):
        return s if s.startswith("#") else "#" + s
    raise ValueError("bad colour %r (use #rrggbb, #rrggbbaa or one of %s)" % (v, ", ".join(sorted(COLOR_NAMES))))


def _bind(v):
    if v not in BINDS:
        raise ValueError("must be one of %s (XP and level are never shown on the overlay)" % ", ".join(BINDS))
    return v


def _id(v):
    if not isinstance(v, (str, int)) or not ID.match(str(v)):
        raise ValueError("ids are 1-40 chars of letters, digits and _ . : -")
    return str(v)


CONTEXTS = ("town", "wild", "contested", "instance", "battleground", "city_pvp")


def _ctxlist(v):
    if not isinstance(v, list) or not 1 <= len(v) <= len(CONTEXTS) or not all(x in CONTEXTS for x in v):
        raise ValueError("ctx: a list of %s (the panel shows only in those contexts)" % ", ".join(CONTEXTS))
    return list(dict.fromkeys(v))


WINDOWS = ("auction", "merchant", "trainer", "bank", "mail")      # visibility.window: the panel shows only while that game window is open


def _visibility(v):
    if not isinstance(v, dict):
        raise ValueError("must be an object")
    spec = {
        "combat": _enum(COMBAT), "dim": _num(0, 1), "mouseover": _bool, "idleFade": _num(0, 3600), "idleAlpha": _num(0, 1),
        "hideWhenMounted": _bool, "hideInInstance": _bool, "minLevel": _int(1, 80), "maxLevel": _int(1, 80),
        "ctx": _ctxlist, "window": _enum(WINDOWS),
    }
    out = {}
    for k, val in v.items():
        if k not in spec:
            raise ValueError("unknown visibility field %r (allowed: %s)" % (k, ", ".join(sorted(spec))))
        out[k] = spec[k](val)
    return out


THEME_FIELDS = {
    "font": _enum(FONTS), "size": _num(8, 24), "accent": _color, "bg": _color, "bgAlpha": _num(0, 1), "border": _color,
    "borderAlpha": _num(0, 1), "text": _color, "muted": _color, "good": _color, "warn": _color, "bad": _color,
    "padding": _num(0, 24), "gap": _num(0, 24), "shadow": _bool, "outline": _bool, "cornerAccent": _bool,
}
PANEL_FIELDS = {
    "title": _str, "subtitle": _str, "anchor": _enum(ANCHORS), "x": _num(-4000, 4000), "y": _num(-4000, 4000), "w": _num(120, 900),
    "maxH": _num(40, 1400), "scale": _num(0.5, 2.5), "alpha": _num(0, 1), "bg": _color, "bgAlpha": _num(0, 1), "border": _color,
    "borderAlpha": _num(0, 1), "accent": _color, "fontSize": _num(8, 24), "font": _enum(FONTS), "padding": _num(0, 24),
    "gap": _num(0, 24), "collapsed": _bool, "collapsible": _bool, "draggable": _bool, "interactive": _bool, "header": _bool,
    "strata": _enum(("BACKGROUND", "LOW", "MEDIUM", "HIGH")), "ttl": _num(1, 86400), "visibility": _visibility, "pin": _bool,
}
COMPONENT_COMMON = {"id": _id, "color": _color, "size": _num(8, 28), "align": _enum(("left", "center", "right")), "alpha": _num(0, 1),
                    "indent": _num(0, 60), "when": _enum(("always", "combat", "outofcombat"))}
COMPONENT_FIELDS = {
    "heading": {"text": _str, "icon": _str, "fold": _bool, "open": _bool, "short": _str},
    "text": {"text": _str, "muted": _bool, "wrap": _bool},
    "progress": {"label": _str, "value": _num(-1e9, 1e9), "max": _num(0, 1e9), "bind": _bind, "height": _num(4, 30), "showText": _bool,
                 "fill": _color},
    "callout": {"text": _str, "title": _str, "level": _enum(LEVELS)},
    "timer": {"text": _str, "until": _num(0, 4e9), "seconds": _num(0, 864000), "format": _enum(("clock", "words"))},
    "icon": {"text": _str, "tip": _str, "why": _str, "spell": _int(1, 10_000_000), "item": _int(1, 10_000_000), "npc": _int(1, 10_000_000), "quest": _int(1, 10_000_000), "targets": _target_names, "texture": _str, "iconSize": _num(12, 64)},
    "divider": {"thickness": _num(1, 4)},
    "spacer": {"height": _num(1, 80)},
    "kv": {"keyColor": _color},
    "checklist": {"title": _str, "numbered": _bool},
    "row": {"gap": _num(0, 24)},
    "pager": {"title": _str},        # pages: [{title, text}] the player flips through with < and > (newest first); the page is kept in the game
}
AUTO_TYPES = {
    "quest_done": {"quest": (_int(1, 10_000_000), True)},
    "spell_known": {"spell": (_int(1, 10_000_000), False), "name": (_str, False)},
    "skill_gte": {"skill": (_str, True), "value": (_int(1, 600), True)},
    "item_in_bags": {"item": (_int(1, 10_000_000), True), "count": (_int(1, 1000), False)},
    "zone": {"zone": (_str, True)},
    "quest_group": {"quests": (lambda v: _questlist(v), True), "mode": (_enum(("all", "any")), False)},
}


def _questlist(v):
    if not isinstance(v, list) or not 1 <= len(v) <= 12:
        raise ValueError("quests: a list of 1 to 12 quest ids")
    return [_int(1, 10_000_000)(x) for x in v]


def _auto(v):
    if not isinstance(v, dict) or v.get("type") not in AUTO_TYPES:
        raise ValueError("must be an object with type one of %s" % ", ".join(AUTO_TYPES))
    out = {"type": v["type"]}
    spec = AUTO_TYPES[v["type"]]
    for k, (fn, required) in spec.items():
        if k in v:
            out[k] = fn(v[k])
        elif required:
            raise ValueError("%s needs %s" % (v["type"], k))
    extra = set(v) - set(spec) - {"type"}
    if extra:
        raise ValueError("unknown field(s) %s for %s" % (", ".join(sorted(extra)), v["type"]))
    if v["type"] == "spell_known" and "spell" not in out and "name" not in out:
        raise ValueError("spell_known needs spell (id) or name")
    return out


ITEM_FIELDS = {"auto": _auto, "id": _id, "text": _str, "done": _bool, "note": _str, "priority": _enum(PRIORITIES), "icon": _str, "reset": _bool}
WAYPOINT_FIELDS = {"clear_yards": _num(1, 500), "task": _str, "id": _id, "map": _int(1, 100000), "x": _num(0, 100), "y": _num(0, 100), "title": _str, "track": _bool, "quest": _int(1, 10_000_000)}


def _apply_fields(spec, src, errs, path, allow_extra=()):
    out = {}
    for k, v in src.items():
        if k in allow_extra:
            continue
        if k not in spec:
            errs.append("%s.%s: unknown field (allowed: %s)" % (path, k, ", ".join(sorted(set(spec) | set(allow_extra)))))
            continue
        try:
            out[k] = spec[k](v)
        except ValueError as e:
            errs.append("%s.%s: %s" % (path, k, e))
    return out


def normalize_item(it, idx, errs, path):
    if isinstance(it, str):
        it = {"text": it}
    if not isinstance(it, dict):
        errs.append("%s: item must be a string or object" % path)
        return None
    out = _apply_fields(ITEM_FIELDS, {k: v for k, v in it.items() if k != "ver"}, errs, path)
    if "text" not in out:
        errs.append("%s: item needs text" % path)
        return None
    out.setdefault("id", "i%d" % (idx + 1))
    if "ver" in it and isinstance(it["ver"], int):
        out["ver"] = it["ver"]
    return out


def normalize_component(c, errs, path, depth=0):
    if not isinstance(c, dict):
        errs.append("%s: component must be an object" % path)
        return None
    t = c.get("type")
    if t not in COMPONENT_TYPES:
        errs.append("%s.type: must be one of %s" % (path, ", ".join(COMPONENT_TYPES)))
        return None
    spec = dict(COMPONENT_COMMON)
    spec.update(COMPONENT_FIELDS[t])
    out = _apply_fields(spec, c, errs, path, allow_extra=("type", "items", "rows", "children", "pages"))
    out["type"] = t
    if t == "pager":
        pages = c.get("pages")
        if not isinstance(pages, list) or not pages:
            errs.append("%s.pages: pager needs a non-empty list of {title, text}" % path)
        else:
            out["pages"] = []
            for i, pg in enumerate(pages[:80]):
                if not isinstance(pg, dict) or not isinstance(pg.get("text"), str):
                    errs.append("%s.pages[%d]: must be {title, text}" % (path, i))
                    continue
                out["pages"].append({"title": str(pg.get("title", ""))[:80], "text": pg["text"][:700]})
    elif t == "checklist":
        items = c.get("items")
        if not isinstance(items, list) or not items:
            errs.append("%s.items: checklist needs a non-empty list of items" % path)
        else:
            norm, seen = [], set()
            for i, it in enumerate(items[:MAX_ITEMS]):
                n = normalize_item(it, i, errs, "%s.items[%d]" % (path, i))
                if n:
                    if n["id"] in seen:
                        errs.append("%s.items[%d].id: duplicate item id %r" % (path, i, n["id"]))
                    seen.add(n["id"])
                    norm.append(n)
            out["items"] = norm
    elif t == "kv":
        rows = c.get("rows")
        if not isinstance(rows, list) or not rows:
            errs.append("%s.rows: kv needs a list of [key, value] pairs" % path)
        else:
            out["rows"] = []
            for i, r in enumerate(rows[:40]):
                if isinstance(r, dict) and "k" in r:
                    r = [r.get("k"), r.get("v", "")]
                if not (isinstance(r, (list, tuple)) and len(r) == 2):
                    errs.append("%s.rows[%d]: must be [key, value]" % (path, i))
                    continue
                out["rows"].append([str(r[0])[:80], str(r[1])[:200]])
    elif t == "row":
        kids = c.get("children")
        if depth >= 1:
            errs.append("%s: rows cannot be nested" % path)
        elif not isinstance(kids, list) or not kids:
            errs.append("%s.children: row needs a list of components" % path)
        else:
            out["children"] = [n for n in (normalize_component(k, errs, "%s.children[%d]" % (path, i), depth + 1)
                                           for i, k in enumerate(kids[:MAX_ROW_CHILDREN])) if n]
            for k in out["children"]:
                if k["type"] in ("row", "checklist"):
                    errs.append("%s: rows may only contain simple components" % path)
    if t in ("heading", "text", "callout") and not out.get("text"):
        errs.append("%s.text: required for %s" % (path, t))
    if t == "progress" and "bind" not in out and "value" not in out:
        errs.append("%s: progress needs value (and max) or bind" % path)
    if t == "timer" and "until" not in out and "seconds" not in out:
        errs.append("%s: timer needs until (epoch seconds) or seconds" % path)
    if t == "icon" and not any(k in out for k in ("spell", "item", "texture", "npc", "targets")):
        errs.append("%s: icon needs spell, item, npc, targets or texture" % path)
    if t == "icon" and "npc" in out and "tip" in out:
        try:
            _target_name(out["tip"])
        except ValueError as e:
            errs.append("%s.tip: %s (it is the target name for the npc square)" % (path, e))
    return out


def normalize_panel(p, errs, path):
    if not isinstance(p, dict):
        errs.append("%s: panel must be an object" % path)
        return None
    out = _apply_fields(PANEL_FIELDS, p, errs, path, allow_extra=("id", "children"))
    try:
        out["id"] = _id(p.get("id"))
    except ValueError as e:
        errs.append("%s.id: %s" % (path, e))
        return None
    if "children" in p:
        kids = p["children"]
        if not isinstance(kids, list):
            errs.append("%s.children: must be a list" % path)
        else:
            out["children"] = [n for n in (normalize_component(k, errs, "%s.children[%d]" % (path, i)) for i, k in enumerate(kids[:MAX_CHILDREN])) if n]
            seen = set()
            for k in out["children"]:
                if "id" in k:
                    if k["id"] in seen:
                        errs.append("%s: duplicate child id %r" % (path, k["id"]))
                    seen.add(k["id"])
    return out


def normalize_waypoint(w, errs, path):
    if not isinstance(w, dict):
        errs.append("%s: waypoint must be an object" % path)
        return None
    out = _apply_fields(WAYPOINT_FIELDS, w, errs, path)
    for k in ("id", "map", "x", "y"):
        if k not in out:
            errs.append("%s.%s: required" % (path, k))
    if "x" in out and "y" in out and 0 < out["x"] <= 1 and 0 < out["y"] <= 1:
        out["x"], out["y"] = out["x"] * 100, out["y"] * 100   # allow 0-1 fractions
    return out if not any(e.startswith(path) for e in errs) else None


# ---------------------------------------------------------------- rules (evaluated by the addon, locally and instantly)
WHEN_TYPES = {
    "bags_free_lte": {"n": (_int(0, 200), True)},
    "durability_lte": {"pct": (_num(0, 100), True)},
    "deaths_in_subzone": {"count": (_int(1, 20), False), "minutes": (_num(1, 120), False)},
    "buff_missing": {"name": (_str, False), "spell": (_int(1, 10_000_000), False), "pet": (_bool, False), "ooc": (_bool, False)},
    "pet_missing": {"ooc": (_bool, False)},
    "pet_dead": {},
    "item_count_lte": {"n": (_int(0, 10000), True), "item": (_int(1, 10_000_000), False), "name": (_str, False)},
    "hostiles_near_gte": {"n": (_int(1, 40), True), "players": (_bool, False)},
    "enemy_player": {"class": (_str, False), "min_level": (_int(1, 80), False), "flagged": (_bool, False)},
    "level_up": {}, "death": {}, "logout": {}, "entering_world": {}, "merchant_show": {}, "trainer_show": {}, "quest_reward": {},
    "loot_opened": {}, "lower_rank_on_bar": {},
    "spell_learned": {"name": (_str, False)},
    "quest_complete": {"quest": (_int(1, 10_000_000), False)},
    "zone_changed": {"zone": (_str, False), "subzone": (_str, False), "skill": (_str, False), "skill_lt": (_int(1, 600), False)},
    "target_elite": {"level_diff": (_int(-20, 20), False), "rare": (_bool, False)},
    "item_looted": {"min_quality": (_int(0, 5), False)},
    "item_equipped": {},
    "returned_active": {"min_away_s": (_int(0, 3600), False)},
    "readiness_changed": {"ready": (_bool, False)},
}
DO_TYPES = {
    "toast": {"text": (_str, True), "level": (_enum(LEVELS), False), "sound": (_enum(SOUNDS), False), "title": (_str, False)},
    "chat": {"text": (_str, True), "sound": (_enum(SOUNDS), False)},
    "check": {"panel": (_id, True), "item": (_id, True), "done": (_bool, False)},
    "waypoint": {"id": (_id, True), "map": (_int(1, 100000), True), "x": (_num(0, 100), True), "y": (_num(0, 100), True),
                 "title": (_str, False), "track": (_bool, False), "clear_yards": (_num(1, 500), False), "quest": (_int(1, 10_000_000), False)},
    "panel_text": {"panel": (_id, True), "child": (_id, True), "text": (_str, True)},
    "sound": {"sound": (_enum(SOUNDS), True)},
    "speak": {"text": (_str, True)},
    "flash": {},
}
MAX_RULES = 200


def _typed(v, table, key, what, depth=0):
    if not isinstance(v, dict) or v.get(key) not in table and not (what == "when" and v.get(key) in ("all", "any")):
        raise ValueError("must be an object whose %r is one of %s" % (key, ", ".join(sorted(table) + (["all", "any"] if what == "when" else []))))
    t = v[key]
    if what == "when" and t in ("all", "any"):
        kids = v.get("of")
        if depth >= 1 or not isinstance(kids, list) or not 2 <= len(kids) <= 4:
            raise ValueError("%s needs a list of 2 to 4 conditions and cannot be nested" % t)
        return {key: t, "of": [_typed(k, table, key, what, depth + 1) for k in kids]}
    out = {key: t}
    spec = table[t]
    for k, (fn, required) in spec.items():
        if k in v:
            out[k] = fn(v[k])
        elif required:
            raise ValueError("%s needs %s" % (t, k))
    extra = set(v) - set(spec) - {key}
    if extra:
        raise ValueError("unknown field(s) %s for %s (allowed: %s)" % (", ".join(sorted(extra)), t, ", ".join(sorted(spec)) or "none"))
    if t == "buff_missing" and "name" not in out and "spell" not in out:
        raise ValueError("buff_missing needs name or spell")
    if t == "item_count_lte" and "item" not in out and "name" not in out:
        raise ValueError("item_count_lte needs item (id) or name")
    return out


def normalize_rule(r, errs, path):
    if not isinstance(r, dict):
        errs.append("%s: rule must be an object" % path)
        return None
    out = {}
    try:
        out["id"] = _id(r.get("id"))
    except ValueError as e:
        errs.append("%s.id: %s" % (path, e))
    for key, fn in (("cooldown_s", _num(0, 86400)), ("once", _bool), ("enabled", _bool), ("active_only", _bool), ("defer_max_s", _num(10, 3600))):
        if key in r:
            try:
                out[key] = fn(r[key])
            except ValueError as e:
                errs.append("%s.%s: %s" % (path, key, e))
    try:
        out["when"] = _typed(r.get("when"), WHEN_TYPES, "type", "when")
    except ValueError as e:
        errs.append("%s.when: %s" % (path, e))
    then = r.get("then")
    if not isinstance(then, list) or not 1 <= len(then) <= 4:
        errs.append("%s.then: a list of 1 to 4 actions, each {\"do\": %s}" % (path, "|".join(sorted(DO_TYPES))))
    else:
        out["then"] = []
        for i, a in enumerate(then):
            try:
                out["then"].append(_typed(a, DO_TYPES, "do", "do"))
            except ValueError as e:
                errs.append("%s.then[%d]: %s" % (path, i, e))
    extra = set(r) - {"id", "when", "then", "cooldown_s", "once", "enabled", "active_only", "defer_max_s"}
    if extra:
        errs.append("%s: unknown field(s) %s" % (path, ", ".join(sorted(extra))))
    out.setdefault("cooldown_s", 60)
    out.setdefault("once", False)
    out.setdefault("enabled", True)
    return out if not any(e.startswith(path) for e in errs) else None


# ---------------------------------------------------------------- the document
class Doc:
    def __init__(self, data=None):
        d = data or {}
        self.rev = int(d.get("rev", 0))
        self.theme = dict(d.get("theme", {}))
        self.panels = list(d.get("panels", []))
        self.waypoints = list(d.get("waypoints", []))
        self.toasts = list(d.get("toasts", []))
        self.actions = list(d.get("actions", []))
        self.builtin = dict(d.get("builtin", {}))
        self.rules = list(d.get("rules", []))
        self.inbox = list(d.get("inbox", []))
        self.watch = [int(i) for i in d.get("watch", []) if isinstance(i, int)][:MAX_WATCH]
        self.guide_live = [g for g in d.get("guide_live", []) if isinstance(g, dict)][:MAX_GUIDE_LIVE]
        self.watch_spells = [int(i) for i in d.get("watch_spells", []) if isinstance(i, int)][:MAX_WATCH]
        self.verdicts = {str(k): str(v)[:160] for k, v in dict(d.get("verdicts", {})).items()}
        self.marks = [m for m in d.get("marks", []) if isinstance(m, dict)][:MAX_MARKS]
        self.combos = {str(k): v for k, v in dict(d.get("combos", {})).items() if isinstance(v, dict)}
        self.updated = d.get("updated", time.time())

    def to_dict(self):
        return {"v": VERSION, "rev": self.rev, "updated": self.updated, "theme": self.theme, "panels": self.panels,
                "waypoints": self.waypoints, "toasts": self.toasts, "actions": self.actions, "builtin": self.builtin, "rules": self.rules, "inbox": self.inbox, "watch": self.watch, "guide_live": self.guide_live, "watch_spells": self.watch_spells, "verdicts": self.verdicts, "marks": self.marks, "combos": self.combos}

    def wire(self):
        d = self.to_dict()
        now = time.time()
        d["now"] = int(now)
        d["toasts"] = [t for t in self.toasts if now - t["t"] < max(60, t.get("ttl", 8) + 30)]
        d["actions"] = [a for a in self.actions if now - a["t"] < 120]
        return json.dumps(d, separators=(",", ":"), ensure_ascii=True)

    # -- helpers
    def _panel(self, pid, errs, must=True):
        for p in self.panels:
            if p["id"] == pid:
                return p
        if must:
            errs.append("panel %r does not exist (existing: %s)" % (pid, ", ".join(p["id"] for p in self.panels) or "none"))
        return None

    @staticmethod
    def _find_child(children, cid):
        for c in children:
            if c.get("id") == cid:
                return c
            if c.get("type") == "row":
                r = Doc._find_child(c.get("children", []), cid)
                if r:
                    return r
        return None

    def _bump(self):
        self.rev += 1
        self.updated = time.time()

    def apply(self, op):
        """Apply one op. Returns a list of warnings. Raises OpError with agent-readable messages."""
        if not isinstance(op, dict) or "op" not in op:
            raise OpError(['every op is an object with an "op" field (set, panel, child, check, remove, theme, toast, waypoint, action, clear, reset)'])
        name, errs, warns = op["op"], [], []
        body = {k: v for k, v in op.items() if k != "op"}
        handler = getattr(self, "_op_" + str(name), None)
        if not handler or str(name).startswith("_"):
            raise OpError(["unknown op %r (use: set, panel, child, check, remove, theme, toast, waypoint, action, clear, reset)" % (name,)])
        handler(body, errs, warns)
        if errs:
            raise OpError(errs)
        self._bump()
        return warns

    # -- ops
    def _op_set(self, b, errs, warns):
        d = b.get("doc", b)
        unknown = set(d) - {"theme", "panels", "waypoints"}
        if unknown:
            errs.append("set: unknown field(s) %s (allowed: theme, panels, waypoints)" % ", ".join(sorted(unknown)))
        theme = _apply_fields(THEME_FIELDS, d.get("theme", {}), errs, "theme") if isinstance(d.get("theme", {}), dict) else {}
        panels = []
        for i, p in enumerate(d.get("panels", [])[:MAX_PANELS]):
            n = normalize_panel(p, errs, "panels[%d]" % i)
            if n:
                panels.append(n)
        ids = [p["id"] for p in panels]
        if len(ids) != len(set(ids)):
            errs.append("set: duplicate panel ids")
        wps = [n for n in (normalize_waypoint(w, errs, "waypoints[%d]" % i) for i, w in enumerate(d.get("waypoints", [])[:20])) if n]
        if not errs:
            self.theme, self.panels, self.waypoints = theme, panels, wps

    def _op_panel(self, b, errs, warns):
        p = normalize_panel(b, errs, "panel")
        if not p or errs:
            return
        cur = self._panel(p["id"], errs, must=False)
        if cur:
            cur.update(p)
        else:
            if len(self.panels) >= MAX_PANELS:
                errs.append("panel: at most %d panels (remove one first)" % MAX_PANELS)
                return
            p.setdefault("children", [])
            self.panels.append(p)

    def _op_child(self, b, errs, warns):
        pid = b.get("panel")
        panel = self._panel(pid, errs)
        comp = b.get("component", {k: v for k, v in b.items() if k != "panel"})
        if not isinstance(comp, dict):
            errs.append("child: component must be an object")
            return
        if "id" not in comp and "id" in b:
            comp["id"] = b["id"]
        n = normalize_component(comp, errs, "component")
        if not panel or not n or errs:
            return
        kids = panel.setdefault("children", [])
        cur = self._find_child(kids, n.get("id")) if "id" in n else None
        if cur is not None:
            cur.clear()
            cur.update(n)
        else:
            if len(kids) >= MAX_CHILDREN:
                errs.append("child: panel %r is full (%d components)" % (pid, MAX_CHILDREN))
                return
            after = b.get("after")
            idx = next((i + 1 for i, c in enumerate(kids) if c.get("id") == after), len(kids)) if after else len(kids)
            kids.insert(idx, n)

    def _op_check(self, b, errs, warns):
        panel = self._panel(b.get("panel"), errs)
        if not panel:
            return
        iid = b.get("item")
        done = b.get("done", True)
        if not isinstance(done, bool):
            errs.append("check.done: must be true or false")
            return
        for c in panel.get("children", []):
            if c.get("type") == "checklist":
                for it in c["items"]:
                    if it["id"] == iid:
                        it["done"] = done
                        it["ver"] = self.rev + 1
                        for k in ("text", "note", "priority"):
                            if k in b:
                                try:
                                    it[k] = ITEM_FIELDS[k](b[k])
                                except ValueError as e:
                                    errs.append("check.%s: %s" % (k, e))
                        return
        known = [i["id"] for c in panel.get("children", []) if c.get("type") == "checklist" for i in c["items"]]
        errs.append("check: no checklist item %r in panel %r (items: %s)" % (iid, b.get("panel"), ", ".join(known) or "none"))

    def _op_remove(self, b, errs, warns):
        if "waypoint" in b:
            before = len(self.waypoints)
            self.waypoints = [w for w in self.waypoints if w["id"] != b["waypoint"]]
            if len(self.waypoints) == before:
                errs.append("remove: no waypoint %r" % b["waypoint"])
            return
        pid = b.get("panel")
        panel = self._panel(pid, errs)
        if not panel:
            return
        if "child" in b:
            kids = panel.get("children", [])
            n = len(kids)
            panel["children"] = [c for c in kids if c.get("id") != b["child"]]
            if len(panel["children"]) == n:
                errs.append("remove: no child %r in panel %r" % (b["child"], pid))
        elif "item" in b:
            hit = False
            for c in panel.get("children", []):
                if c.get("type") == "checklist":
                    n = len(c["items"])
                    c["items"] = [i for i in c["items"] if i["id"] != b["item"]]
                    hit = hit or len(c["items"]) != n
            if not hit:
                errs.append("remove: no item %r in panel %r" % (b["item"], pid))
        else:
            self.panels = [p for p in self.panels if p["id"] != pid]

    def _op_theme(self, b, errs, warns):
        t = _apply_fields(THEME_FIELDS, b, errs, "theme")
        if not errs:
            self.theme.update(t)

    def _op_toast(self, b, errs, warns):
        spec = {"text": _str, "level": _enum(LEVELS), "ttl": _num(2, 120), "sound": _enum(SOUNDS), "title": _str}
        t = _apply_fields(spec, b, errs, "toast")
        if "text" not in t:
            errs.append("toast.text: required")
        if not errs:
            t.update(id=self.rev + 1, t=time.time())
            t.setdefault("ttl", 8)
            self.toasts = (self.toasts + [t])[-MAX_HISTORY:]

    def _op_action(self, b, errs, warns):
        spec = {"name": _enum(ACTIONS), "text": _str, "sound": _enum(SOUNDS), "quest": _int(1, 10_000_000), "cmd": _enum(GUIDELIME_CMDS + UI_CMDS), "guide": _str, "panel": _str,
                "step": _int(1, 5000), "on": _bool, "items": _names}
        a = _apply_fields(spec, b, errs, "action")
        if "name" not in a:
            errs.append("action.name: required (one of %s)" % ", ".join(ACTIONS))
        elif a["name"] == "chat" and "text" not in a:
            errs.append("action.text: required for chat")
        elif a["name"] in ("track_quest", "abandon_quest") and "quest" not in a:
            errs.append("action.quest: required for %s" % a["name"])
        elif a["name"] == "ah_list" and ("text" not in a or "items" not in a):
            errs.append("action.text (the list name) and action.items (item names) are required for ah_list")
        elif a["name"] == "speak" and "text" not in a:
            errs.append("action.text: required for speak")
        elif a["name"] == "ui" and a.get("cmd") not in UI_CMDS:
            errs.append("action.cmd: required for ui (one of %s)" % ", ".join(UI_CMDS))
        elif a["name"] == "ui" and a.get("cmd") == "restore" and not re.match(r"^[A-Za-z0-9_-]{1,40}$", str(a.get("panel", ""))):
            errs.append("action.panel: the window id to restore (as `wowui state` lists it), required for ui restore")
        elif a["name"] == "guidelime" and "cmd" not in a:
            errs.append("action.cmd: required for guidelime (one of %s)" % ", ".join(GUIDELIME_CMDS))
        elif a["name"] == "tomtom_poi" and "on" not in a:
            errs.append("action.on: required for tomtom_poi (true = TomTom draws its own arrow to the focused quest, false = it does not)")
        elif a.get("cmd") in ("skip_step", "complete_step") and ("step" not in a or "text" not in a):
            errs.append("action.step and action.text: required for skip_step / complete_step (use `wowui step skip|complete GUIDE N`)")
        elif a.get("cmd") == "unskip" and "step" not in a:
            errs.append("action.step: required for unskip (the step number to un-skip)")
        elif a.get("cmd") == "skip_to" and "step" not in a:
            errs.append("action.step: required for skip_to (skips every unresolved step before this step number)")
        elif a.get("cmd") == "open_guide" and "guide" not in a:
            errs.append("action.guide: required for open_guide (the guide title, as `tug list` prints it)")
        if not errs:
            a.update(id=self.rev + 1, t=time.time())
            self.actions = (self.actions + [a])[-MAX_HISTORY:]

    def _op_waypoint(self, b, errs, warns):
        w = normalize_waypoint(b, errs, "waypoint")
        if not w or errs:
            return
        self.waypoints = [x for x in self.waypoints if x["id"] != w["id"]]
        if len(self.waypoints) >= 20:
            errs.append("waypoint: at most 20 waypoints")
            return
        self.waypoints.append(w)

    def _op_builtin(self, b, errs, warns):
        spec = {"me": _bool, "voice": _bool}
        t = _apply_fields(spec, b, errs, "builtin")
        if not t and not errs:
            errs.append("builtin: pass me=true|false (the built-in character panel) and/or voice=true|false (spoken advice, off by default)")
        if not errs:
            self.builtin.update(t)

    def _op_verdict(self, b, errs, warns):
        """A one-line opinion shown in the item's tooltip in the game ("Mentor: keep for AH, about 3s")."""
        if b.get("clear"):
            self.verdicts = {}
            return
        item = b.get("item")
        if not isinstance(item, int) or isinstance(item, bool) or not 1 <= item <= 10_000_000:
            errs.append("verdict.item: an item id (or pass clear=true)")
            return
        if b.get("remove"):
            self.verdicts.pop(str(item), None)
            return
        text = b.get("text")
        if not isinstance(text, str) or not text.strip():
            errs.append("verdict.text: required (or remove=true)")
            return
        if str(item) not in self.verdicts and len(self.verdicts) >= MAX_VERDICTS:
            errs.append("verdict: at most %d items (remove one first)" % MAX_VERDICTS)
            return
        self.verdicts[str(item)] = text.strip()[:160]

    def _op_mark(self, b, errs, warns):
        """Put an icon over a unit (by name or npc id) the moment it comes into view: the quest giver, the mob to kill, the turn-in NPC."""
        if b.get("clear"):
            self.marks = []
            return
        try:
            mid = _id(b.get("id"))
        except ValueError as e:
            errs.append("mark.id: %s (or pass clear=true)" % e)
            return
        if b.get("remove"):
            self.marks = [m for m in self.marks if m["id"] != mid]
            return
        out = {"id": mid}
        if "name" in b:
            out["name"] = _str(b["name"])[:60]
        if "npc" in b:
            try:
                out["npc"] = _int(1, 10_000_000)(b["npc"])
            except ValueError as e:
                errs.append("mark.npc: %s" % e)
                return
        if "name" not in out and "npc" not in out:
            errs.append("mark: needs name (the unit's name) or npc (its id)")
            return
        try:
            out["icon"] = _enum(MARK_ICONS)(b.get("icon", "star"))
        except ValueError as e:
            errs.append("mark.icon: %s" % e)
            return
        if "text" in b:
            out["text"] = _str(b["text"])[:60]
        rest = [m for m in self.marks if m["id"] != mid]
        if len(rest) >= MAX_MARKS:
            errs.append("mark: at most %d marks (remove one first)" % MAX_MARKS)
            return
        self.marks = rest + [out]

    def _op_guide_live(self, b, errs, warns):
        """From the bridge, not the agent: a guide file that was just edited, for the addon to register with Guidelime in the running game."""
        spec = {"id": _int(1, 10 ** 9), "name": _str, "group": _str, "text": _str}
        g = {k: b[k] for k in spec if k in b}
        for k in spec:
            if k not in g:
                errs.append("guide_live.%s: required" % k)
                return
        if not isinstance(g["id"], int) or not all(isinstance(g[k], str) for k in ("name", "group", "text")) or len(g["text"]) > MAX_GUIDE_LIVE_BYTES:
            errs.append("guide_live: id (int), name, group and text (at most %d bytes) are required" % MAX_GUIDE_LIVE_BYTES)
            return
        keep = [x for x in self.guide_live if x.get("name") != g["name"]] + [g]
        while len(keep) > MAX_GUIDE_LIVE or sum(len(x.get("text", "")) for x in keep) > MAX_GUIDE_LIVE_BYTES * 2:
            keep.pop(0)
        self.guide_live = keep

    def _op_guide_live_clear(self, b, errs, warns):
        upto = b.get("upto")
        if not isinstance(upto, int):
            errs.append("guide_live_clear.upto: an edit id")
            return
        self.guide_live = [x for x in self.guide_live if x.get("id", 0) > upto]

    def _op_watch(self, b, errs, warns):
        """Ask the addon to report item details and prices: name, quality, level, slot, stats, vendor and Auctionator prices, count owned."""
        ids = _int(1, 10_000_000)
        out = list(self.watch)
        for key in ("items", "add", "remove"):
            if key not in b:
                continue
            v = b[key]
            if not isinstance(v, list) or not all(isinstance(i, int) and not isinstance(i, bool) and 1 <= i <= 10_000_000 for i in v):
                errs.append("watch.%s: a list of item ids (integers)" % key)
                return
            if key == "items":
                out = list(dict.fromkeys(v))
            elif key == "add":
                out += [i for i in v if i not in out]
            else:
                out = [i for i in out if i not in v]
        if "spells" in b:
            sp = b["spells"]
            if not isinstance(sp, list) or not all(isinstance(i, int) and not isinstance(i, bool) and 1 <= i <= 10_000_000 for i in sp) or len(sp) > MAX_WATCH:
                errs.append("watch.spells: a list of at most %d spell ids" % MAX_WATCH)
                return
            self.watch_spells = list(dict.fromkeys(sp))
            if not any(k in b for k in ("items", "add", "remove")):
                return
        if not any(k in b for k in ("items", "add", "remove")):
            errs.append("watch: pass items=[ids] (replace), add=[ids], remove=[ids] or spells=[ids]; an empty list clears")
            return
        if len(out) > MAX_WATCH:
            errs.append("watch: at most %d items (you gave %d)" % (MAX_WATCH, len(out)))
            return
        self.watch = out

    def _op_rule(self, b, errs, warns):
        r = normalize_rule(b, errs, "rule")
        if not r or errs:
            return
        self.rules = [x for x in self.rules if x["id"] != r["id"]]
        if len(self.rules) >= MAX_RULES:
            errs.append("rule: at most %d rules (remove one first)" % MAX_RULES)
            return
        self.rules.append(r)

    def _op_rule_remove(self, b, errs, warns):
        before = len(self.rules)
        self.rules = [x for x in self.rules if x["id"] != b.get("id")]
        if len(self.rules) == before:
            errs.append("rule_remove: no rule %r (existing: %s)" % (b.get("id"), ", ".join(x["id"] for x in self.rules) or "none"))

    def _op_rules_clear(self, b, errs, warns):
        self.rules = []

    def _op_coach(self, b, errs, warns):
        spec = {"text": _str, "level": _enum(LEVELS), "toast": _bool, "chat": _bool, "sound": _enum(SOUNDS), "answer_to": _str}
        c = _apply_fields(spec, b, errs, "coach")
        if "text" not in c:
            errs.append("coach.text: required")
        if not errs:
            c["text"] = c["text"][:400]
            c.update(id=self.rev + 1, t=time.time())
            c.setdefault("chat", True)
            c.setdefault("toast", False)
            self.inbox = (self.inbox + [c])[-MAX_HISTORY:]

    def _op_combos(self, b, errs, warns):
        """Replace the combo rows the game's combo window uses instead of its built-in ones: {rows: {key: {seq: [spell names], note}}}.
        Keys: one, two, three, elite, pvp:<CLASS>. An empty rows object returns every situation to the built-in row."""
        rows = b.get("rows")
        if not isinstance(rows, dict) or len(rows) > 24:
            errs.append("combos.rows: an object of at most 24 rows, key -> {seq, note}")
            return
        out = {}
        for k, v in rows.items():
            if not re.match(r"^(one|two|three|elite|pvp:[A-Z]{4,12})$", str(k)):
                errs.append("combos.rows: key %r must be one, two, three, elite or pvp:<CLASS>" % k)
                continue
            seq = v.get("seq") if isinstance(v, dict) else None
            if not isinstance(seq, list) or not 1 <= len(seq) <= 6 or not all(isinstance(x, str) and re.match(r"^[A-Za-z' :]{2,40}$", x) for x in seq):
                errs.append("combos.rows[%s].seq: 1 to 6 spell names" % k)
                continue
            out[str(k)] = {"seq": seq, "note": str(v.get("note", ""))[:160]}
        ttk = b.get("ttk")
        if ttk is not None:
            # how long his kills take, measured: {names: {mob name: seconds}, default: seconds}. The combo window sizes the row to it.
            names = ttk.get("names") if isinstance(ttk, dict) else None
            ok = isinstance(names, dict) and len(names) <= 200 and all(isinstance(k, str) and 1 <= len(k) <= 48 and isinstance(v, (int, float)) and not isinstance(v, bool) and 1 <= v <= 900 for k, v in names.items())
            dflt = ttk.get("default") if isinstance(ttk, dict) else None
            if not ok or not (isinstance(dflt, (int, float)) and not isinstance(dflt, bool) and 1 <= dflt <= 900):
                errs.append("combos.ttk: {names: {mob name: seconds} (at most 200), default: seconds}")
            else:
                out["ttk"] = {"names": {k: round(v, 1) for k, v in names.items()}, "default": round(dflt, 1)}
        elif isinstance(self.combos.get("ttk"), dict):
            out["ttk"] = self.combos["ttk"]                   # rows changed, the measured kill times stay
        if not errs:
            self.combos = out

    def _op_inbox_clear(self, b, errs, warns):
        keep = b.get("keep", 0)
        if not isinstance(keep, int) or isinstance(keep, bool) or keep < 0:
            errs.append("inbox_clear.keep: a whole number from 0 up (how many of the newest messages to keep)")
            return
        self.inbox = self.inbox[-keep:] if keep else []

    def _op_waypoint_clear(self, b, errs, warns):
        self.waypoints = []

    def _op_clear(self, b, errs, warns):
        self.panels, self.waypoints = [], []

    def _op_reset(self, b, errs, warns):
        self.panels, self.waypoints, self.theme, self.toasts, self.actions, self.rules, self.inbox = [], [], {}, [], [], [], []
        self.marks = []


def _content(d):
    """The document without its revision counters: two documents with the same content draw the same overlay."""
    x = d.to_dict()
    x.pop("rev", None); x.pop("updated", None)
    return json.dumps(x, sort_keys=True)


def apply_ops(doc, payload):
    """payload: one op, a list of ops, or {"ops": [...]}. Atomic: all ops apply or none do."""
    ops = payload.get("ops") if isinstance(payload, dict) and "ops" in payload else payload
    if isinstance(ops, dict):
        ops = [ops]
    if not isinstance(ops, list) or not ops:
        raise OpError(['body must be an op object, a list of ops, or {"ops": [...]}'])
    if len(ops) > MAX_OPS:
        raise OpError(["at most %d ops per request (got %d); split the batch" % (MAX_OPS, len(ops))])
    trial = Doc(json.loads(json.dumps(doc.to_dict())))
    warns = []
    for i, op in enumerate(ops):
        try:
            warns += trial.apply(op)
        except OpError as e:
            raise OpError(["op %d (%s): %s" % (i, op.get("op") if isinstance(op, dict) else "?", m) for m in e.errors])
    wire = trial.wire()
    if len(wire) > MAX_WIRE_BYTES:
        raise OpError(["document is %d bytes after encoding; the limit is %d. Remove components or shorten text." % (len(wire), MAX_WIRE_BYTES)])
    if _content(trial) != _content(doc):                # nothing changed: keep the revision, so the game does not spend a delivery slot on it
        doc.__dict__.update(trial.__dict__)
    return warns


def apply_ops_partial(doc, payload):
    """Like apply_ops, but valid ops are applied and invalid ones are reported: (warnings, rejected, applied_count).
    Raises OpError only when every op was rejected."""
    ops = payload.get("ops") if isinstance(payload, dict) and "ops" in payload else payload
    if isinstance(ops, dict):
        ops = [ops]
    if not isinstance(ops, list) or not ops:
        raise OpError(['body must be an op object, a list of ops, or {"ops": [...]}'])
    if len(ops) > MAX_OPS:
        raise OpError(["at most %d ops per request (got %d); split the batch" % (MAX_OPS, len(ops))])
    trial = Doc(json.loads(json.dumps(doc.to_dict())))
    warns, rejected, applied = [], [], 0
    for i, op in enumerate(ops):
        keep = json.loads(json.dumps(trial.to_dict()))
        try:
            warns += trial.apply(op)
            applied += 1
        except OpError as e:
            trial = Doc(keep)
            rejected.append({"index": i, "op": op.get("op") if isinstance(op, dict) else None, "errors": e.errors})
    if not applied:
        raise OpError(["; ".join(r["errors"][0] for r in rejected)])
    wire = trial.wire()
    if len(wire) > MAX_WIRE_BYTES:
        raise OpError(["document is %d bytes after encoding; the limit is %d." % (len(wire), MAX_WIRE_BYTES)])
    if _content(trial) != _content(doc):
        doc.__dict__.update(trial.__dict__)
    return warns, rejected, applied


# ---------------------------------------------------------------- self description for agents
def catalog():
    def names(spec):
        return sorted(spec)
    return {
        "version": VERSION,
        "overview": "One document, changed by ops. Panels hold components. The in-game addon renders it, click-through by default, dimming in combat.",
        "ops": {
            "set": {"doc": "{theme?, panels?, waypoints?} replaces the whole surface"},
            "panel": "upsert a panel by id (fields below); children replaced only if given",
            "child": {"panel": "panel id", "component": "component object; with an id it updates in place", "after": "optional id to insert after"},
            "check": {"panel": "panel id", "item": "checklist item id", "done": True},
            "remove": "one of {panel}, {panel, child}, {panel, item}, {waypoint}",
            "theme": "merge theme fields",
            "toast": {"text": "...", "level": list(LEVELS), "ttl": "seconds", "sound": list(SOUNDS), "title": "optional"},
            "waypoint": "{id, map (uiMapID), x, y (0-100 or 0-1), title, track}",
            "waypoint_clear": "removes all waypoints",
            "rule": "upsert an addon-side rule: {id, when:{type,...}, then:[{do,...}], cooldown_s, once, enabled}. Evaluated instantly in the game, no polling",
            "rule_remove": {"id": "rule id"}, "rules_clear": "remove every rule",
            "coach": {"text": "message", "chat": "print a chat line (default true)", "toast": "also a banner (default false)", "level": list(LEVELS), "sound": list(SOUNDS)},
            "combos": {"rows": "{key: {seq: [spell names, up to 6], note}} for keys one, two, three, elite, pvp:<CLASS>; replaces the combo window's built-in row for that situation; {} restores the built-in rows", "ttk": "optional {names: {mob name: seconds per kill}, default: seconds}: his measured kill times, used to size the row (short, normal, long fight)"},
            "inbox_clear": {"keep": "how many of the newest coach inbox messages to keep (default 0 = clear them all)"},
            "watch": {"items": "[item ids] replace the list", "add": "[item ids]", "remove": "[item ids]", "note": "up to %d; the ITEM_WATCH feed section reports name, quality, level, slot, stats, vendor and AH price, and how many the player owns" % MAX_WATCH},
            "builtin": {"me": "true|false: show or hide the built-in character panel (professions, skills, gear, talents), on by default"},
            "action": {"name": list(ACTIONS), "text": "for chat", "sound": "for sound", "quest": "questID for track_quest and abandon_quest (abandon_quest drops that quest from his log, out of combat only: only for quests he asked to drop)"},
            "clear": "removes panels and waypoints", "reset": "removes everything including theme",
        },
        "theme_fields": names(THEME_FIELDS),
        "panel_fields": names(PANEL_FIELDS),
        "visibility_fields": ["combat", "dim", "mouseover", "idleFade", "idleAlpha", "hideWhenMounted", "hideInInstance", "minLevel", "maxLevel", "ctx (list: town, wild, contested, instance, battleground, city_pvp)"],
        "components": {t: sorted(set(COMPONENT_COMMON) | set(COMPONENT_FIELDS[t])) + (["items"] if t == "checklist" else ["rows"] if t == "kv" else ["children"] if t == "row" else [])
                       for t in COMPONENT_TYPES},
        "item_fields": names(ITEM_FIELDS),
        "colors": "#rrggbb, #rrggbbaa or a name: " + ", ".join(sorted(COLOR_NAMES)),
        "text_markup": {
            "color": "[c=#ff8800]text[/c]",
            "variables": "{player} {class} {race} {zone} {subzone} {x} {y} {gold} {bags} (live). Level and XP are never shown.",
            "links": "{item:ID} {spell:ID} {quest:ID:Name}",
        },
        "rule_conditions": {k: sorted(v) for k, v in WHEN_TYPES.items()},
        "rule_actions": {k: sorted(v) for k, v in DO_TYPES.items()},
        "auto_complete": {k: sorted(v) for k, v in AUTO_TYPES.items()},
        "limits": {"rules": MAX_RULES, "panels": MAX_PANELS, "components_per_panel": MAX_CHILDREN, "items_per_checklist": MAX_ITEMS, "text_chars": MAX_TEXT, "document_bytes": MAX_WIRE_BYTES},
        "example": [
            {"op": "theme", "accent": "gold", "bgAlpha": 0.4},
            {"op": "panel", "id": "plan", "title": "Mentor plan", "anchor": "TOPRIGHT", "x": -24, "y": -280, "w": 300,
             "visibility": {"combat": "dim", "idleFade": 20},
             "children": [
                 {"type": "text", "text": "{class} in {zone}: next stop, the trainer", "muted": True},
                 {"type": "progress", "bind": "bags", "label": "Bags"},
                 {"type": "checklist", "items": [
                     {"id": "wolves", "text": "Turn in Wolves Across the Border", "priority": "high"},
                     {"id": "kobold", "text": "Kobold Camp Cleanup 3/10", "note": "north of the abbey"}]},
                 {"type": "callout", "level": "tip", "text": "Learn Corruption at level 4."}]},
            {"op": "waypoint", "id": "w1", "map": 1429, "x": 48.9, "y": 41.0, "title": "Eagan Peltskinner", "track": True},
            {"op": "toast", "text": "New plan ready", "level": "good", "sound": "ping"},
        ],
    }


def guide():
    return """WoW mentor overlay: how to control it
=====================================
You can draw an overlay in the player's game client. It is a set of PANELS (task lists, plans, progress
bars, callouts), WAYPOINTS (map pins) and TOASTS (short banners). Panels are click-through and dim in combat
by default, so keep them short and useful: a handful of next steps, not an essay.

Two ways to call it (same operations):
  wowui CLI:   wowui plan "Next steps" --task "Turn in X" --task "Kill 10 Y"     (wowui --help)
  HTTP:        POST <base>/ops with an op, a list of ops, or {"ops": [...]}      (GET <base>/schema for every field)

The player's live game state is in the text feed you already read. What the player did with your overlay
(checklist items they ticked, panels they moved or collapsed, what is currently on screen) is in the
"UI_STATE" section of that feed and in `wowui state`.

Workflow
  1. Read the feed to see level, zone, quests, gear, gold.
  2. Put the plan on screen: one panel per concern (e.g. "plan", "gear", "gold"), 3 to 7 checklist items each.
  3. Pin the next objective with a waypoint, and use a toast only for something that needs attention now.
  4. Re-read the feed. When an item is done (or the player ticked it), `wowui check` / remove it and add the next.
  5. Updates are batched and delivered when the game is in the foreground and not in combat or chat.

Style rules the player asked for: transparent, unobtrusive, flexible. Prefer small width (260-320), muted text for
explanations, a single accent colour, visibility {"combat":"dim"} (default), and idleFade for passive panels.
Use [c=#ff8800]text[/c] for emphasis and {zone} {subzone} {gold} variables for live values. Never show level or XP anywhere.

Instant reactions: rules run inside the game (`wowui rule preset bags-full`, `wowui rule add --json ...`, `wowui rule list`), checklist items can
complete themselves with `auto`, `wowui coach "text"` talks to the player and `wowui questions` shows what they asked with /coach. Events
(`wowui events --since N`) tell you what happened in order; `wowui session` tells you whether the player is in the game. Send ops with an opId
(the CLI does this for you) so a retry never applies twice, and --partial to apply the valid ones of a mixed batch.

What the overlay cannot do: cast spells, target, move, use items or accept quests. Blizzard blocks addons from
those actions; only display, waypoints, chat messages, sounds and quest tracking are available.

Full schema: GET <base>/schema (or `wowui schema`). Example ops: `wowui example`.
"""


def skill(base, feed, profile=""):
    """The copy-paste briefing for the mentor agent. base = https://host/ui/<secret>, feed = private game feed URL."""
    feed_root = feed.split("?")[0]
    text = f"""# WoW mentor: operating skill

You are the player's live World of Warcraft mentor (Forever client, Alliance/Horde, any class). You can SEE their game
through a text feed and you can DRAW on their screen. Goal: take this character from level 1 to 60 efficiently, then make
it a top PvP character: gold, best-in-slot armour, professions and skills. Be a coach, not a wall of text.

## Quick start (do these first; everything below is reference)
1. `wowui brief` (or the curl in section 0). 2. Read the feed. Trust it only if SESSION_STATE says in_world, `seconds_since_last_game_update` is under 30,
and FAST `State:` is not dead or ghost (if dead, say so and give no combat advice). A section that is missing is unavailable: say so, never guess.
3. Create a panel before you edit it: `wowui plan ...` makes one. UI_STATE shows what the game draws; `wowui state` shows what the server holds.
4. Standing rules: `wowui rule preset bags-full|durability|deaths|lower-rank` (and `buff --set name=...`). Confirm with `wowui rule list`; the game picks them up within
about a minute (feed section RULES). 5. Events: `wowui events` first (no cursor), then `wowui events --since <next>`. 6. Talk to the player with
`wowui coach "text"`; answer their /coach questions with `--answer <id>`. 7. When you show the player a command, write <LINK> in place of any URL that holds a long hex secret.

## 0. If you lost context (new chat, reset, compaction): run this first
    curl -s "{base}/brief?t=$RANDOM"        or        wowui brief
It prints your own saved summary and notes, the session state (is the player in the game?), the active rules, open coach questions, the last 10
events, what is on the player's screen, the guide-editing state and a trimmed game feed.
Keep that memory current as you work: `wowui memory add "decision or fact"` after each decision, `wowui memory summary "..."` when the plan changes
(`wowui memory show`, `remove <id>`, `clear`). Everything you put on screen and every guide edit also persists on the server, so nothing is lost
except your reasoning: write the reasoning into memory.

## 1. See the game (read-only text feed, refreshes about once a second)
Feed: {feed}
Add a fresh `?t=<random number>` to every fetch (the edge caches otherwise). Sections you will use:
- SUMMARY: a `KV` line (level, xp, money_copper, honorable_kills, class, race, realm, ui* sync fields) plus a human line. Use level and XP for your own logic; never put them on the overlay.
- SESSION: XP per hour, time to next level, gold per hour, honorable kills per hour (derived).
- FAST: position (map id, x/y percent, yards), zone, state (AFK/idle/combat/mounted), speed, XP, target, pet.
- VITALS: health/power measured from status bars (the game hides exact values; treat as approximate).
- STATS, EQUIPMENT (every slot, item level, quality, EMPTY SLOTS list), BAGS, BAG_VALUE (vendor value, junk).
- QUESTS (log with objectives), PROFESSIONS (all skill lines incl. weapon skills and proficiencies), SKILLS (spellbook),
  TALENTS and TALENTS_TRAITS, COOLDOWNS, AURAS, GROUP, NEARBY, PVP (honor, rank, kills, battleground state).
- OFFLINE SAVEDVARIABLES (bank, mail, quest journey from other addons; refreshed only on /reload or logout).
- MERCHANT: the open vendor window (items, prices, item ids: pass them to `wowui watch` for stats and AH prices). FLIGHTPATHS: nodes seen at the last flight master visit (the game only exposes them while the map is open).
- READINESS: one READY / NOT READY verdict plus the facts (pet, shards, Healthstone, potions, durability, context). SPELL_WATCH: spells you asked about with `wowui watch --spells`.
- ITEM_WATCH: details and prices for the items you asked about with `wowui watch`.
- GUIDES (newer addons): LIVE Guidelime progress and options, Questie focus and completed ids, TomTom arrow. Prefer it to OFFLINE SAVEDVARIABLES.
- UI_STATE: what your overlay currently shows and what the player did with it. RECENT EVENTS: chat, loot, casts, zone changes.
- SESSION_STATE (from the bridge): state = in_world | loading | afk | logged_out | game_closed, foreground, last_login_at, last_logout_at,
  uploader_alive_at. EVENTS_TAIL: the last 20 structured events (see 2b). Check SESSION_STATE before anything urgent.
- Newer addon versions add: ACTIONBARS (what is on each bar, `known_not_on_bar`, `lower_rank_on_bar`), PET, TARGET, FIGHTS (last 5 fights),
  DEATHS (last 5 deaths), ITEMS (bag items with bind type; BoE green+ marked KEEP FOR AH), REWARDS (quest reward choices while the window is open),
  TRAINER, NPCS, RULES (loaded rules and when they last fired), COACH_INBOX, COACH_QUESTIONS, SESSION_ADDON. The newest add DAMAGE (Blizzard's damage
  meter read after each fight: dealt and taken by spell with shares, session totals, dps history), AH_PRICES (`id ah=copper age=days vendor=copper why`),
  BANK (`id bank= mail= bags=`, BagBrother's cache), XP (xp per active hour, time to level), THREAT (player vs pet on the pet's target; event threat_pulled)
  and RARES (rares seen on nameplates; event rare_seen; with RareNet installed also `net npc= state=up|dead up_ago= dead_ago= layer=mine|other`,
  what other RareNet players saw in the last 2 hours). CRAFT_ROUTE: Crafter's Journal's cheapest skill-up route per profession from real AH prices
  (`Alchemy 53/75 (started route): Minor Mana Potion 53-60; ...`), present once he opened Crafter's Journal on that profession.
  PVP_LOG: Warledger (rank, rank points, honor/cap, marks, the battleground log) and Warlords Forever (world PvP kills, deaths, kills by class,
  nemeses who keep killing him, the last kills and deaths). Goal sections: LEVELING (XP boosts present or missing, riding fund toward 40, XP/h per
  zone, slowest and fastest quests by XP per minute), ENEMIES (enemy players on nameplates: class, level, guild, PvP flag; event enemy_player for a
  skull or 3+ levels above him), DUELS (won/lost, the record against each class incl. Warlords Forever's world PvP; event duel_result), PVP_KIT
  (potions, Engineering devices and cooldowns, healthstones/soulstone/shards, a "pvp ready" verdict), PVP_GEAR (bag items scored with PvP weights,
  Stamina first, against what is equipped) and PROF_TARGETS (the PvP potions and devices to craft: skill needed, recipe source, known). The squares panel also gets a Rares row, and its profession reagents use what he owns and
  Auctionator's prices automatically; `wowui db rares` lists a map's rares. A value the game hides is `unknown`
  (health, power and similar are secret in combat; "at pull" numbers are the last out-of-combat sample). Combat-log details are not available:
  fights are reconstructed, and the exact killer is a best guess. If a section is missing, the installed addon is older: do not assume it.
If `seconds_since_last_game_update` is large (or SESSION_STATE says logged_out / game_closed) the game is closed or hidden: do not send urgent toasts then.
Limits: no auction prices, no other players' gear, no exact in-combat numbers. Never invent data the feed does not show.

## 2. Draw on their screen (the overlay)
Endpoint: {base}
Install the CLI (Python 3, no dependencies):
    curl -s "{base}/cli?t=$RANDOM" -o wowui && chmod +x wowui && export WOWUI_URL="{base}"
    ./wowui guide        # short briefing      ./wowui schema   # every field      ./wowui state   # what is on screen
Reading the game feed (`wowui feed`, `wowui section`, `align`, `verify`) also needs the read token from the player's private feed link: `export WOWUI_READ_TOKEN=<token>`.
Without it those commands stop with "set WOWUI_READ_TOKEN". Keep the token in your environment or memory-free setup notes only, never in a file or a message.
No shell? Use plain HTTP. Writes are GET requests because the public edge blocks POST bodies:
    GET {base}/ops?b=<base64url(JSON)>      where JSON is one op, a list of ops, or {{"ops":[...]}}  (about 5 KB per request)
    GET {base}/state?t=<n>   GET {base}/schema?t=<n>   GET {base}/doc?t=<n>
Python: import base64,json,urllib.request; b=base64.urlsafe_b64encode(json.dumps(ops).encode()).decode().rstrip("=");
        print(urllib.request.urlopen("{base}/ops?b="+b).read())
Replies are JSON: {{"ok":true,"rev":N,"applied_rev":N,"rejected":[]}} or {{"ok":false,"errors":[...]}} (fix the named field and resend; a batch is atomic).
Retries and big batches: send {{"ops":[...],"opId":"<unique per request>","partial":true}}. The same opId with the same ops is answered from memory and never applied twice,
so retry freely after a timeout (the `wowui` CLI adds a fresh opId to every call and reuses it on its own retries; `--op-id X` sets it, `--partial` turns partial on).
With partial the valid ops are applied and the bad ones come back as `rejected:[{{index, op, errors}}]`; without it one bad op rejects the whole batch.

### Model: one document, changed by ops
Ops: panel (upsert), child (upsert a component by id), check (tick an item), remove, theme, toast, waypoint, waypoint_clear,
action (flash | sound | chat | track_quest | unfocus_quest | abandon_quest (quest; only when he asked) | guidelime with cmd = skip, complete, toggle_window, arrow_tomtom, arrow_builtin, arrow_show, arrow_hide, open_guide or skip_to{{step}}; tomtom_poi{{on}}), mark (an icon over a unit), builtin (me on/off), watch (item ids to report in ITEM_WATCH), rule, rule_remove, rules_clear, coach, coach_answer, inbox_clear, combos, set (replace all), clear, reset.
Panel: id, title, subtitle, anchor (TOPLEFT..CENTER), x, y, w, maxH, scale, alpha, bg, bgAlpha, border, accent, fontSize, font,
padding, gap, collapsed, collapsible, draggable, interactive, header, ttl, pin, visibility {{combat: show|dim|hide, dim, mouseover,
idleFade, idleAlpha, hideWhenMounted, hideInInstance, minLevel, maxLevel}}, children[].
Components (type): heading, text, checklist (items: id, text, done, note, priority high|med|low), progress (bind bags|durability,
or value+max; label), kv (rows [[k,v]]), callout (level info|tip|good|warn|bad, title, text), timer (until epoch | seconds), icon
(spell|item|npc|texture id, text, tip, iconSize 12-64), divider, spacer, row (up to 6 side-by-side simple components).
Loot and gear data from the player's addons (rebuilt and uploaded by the bridge whenever they update): `wowui db drops --npc NAME` (what a creature
drops, with drop chances: source forever = measured on Forever by Everloot with the kill count, classic = estimate; from Tnny's Mob Loot),
`wowui db drops --item NAME [--map ID]` (who drops it, best chance first), `wowui db boss --name Deadmines` or `--item NAME` (dungeon and raid
boss loot with drop chances, from NeedRoll). `db squares` now gives pct, kills and source for each local dropper, best chance first.
Feed section BIS (from Forever Leveling BiS): his picked spec and stat weights, every equipped slot with its score (EMPTY slots too), and the
bag items that are upgrades with their gain. ITEMS and REWARDS lines end in `| bis score=.. gain=..` for gear: pick quest rewards by gain,
never by guess. In game he can open them himself: /bis (Forever Leveling BiS), /nr (NeedRoll), Alt-click a mob (Tnny's Mob Loot).
AUTOMATIC: once a panel with id `squares` exists, the server itself rebuilds its Quests section (ids hq, qall, q1, q2, ...) the moment he accepts,
turns in or abandons a quest or changes zone, from the database with drop chances, dungeon spawns left out; the game hides a finished quest's
squares instantly. It also generates one section per crafting profession (ids hp1.., p1_1..): the best skill-up recipe at his current skill (orange
before yellow before green, chance (grey - skill)/(grey - yellow)), its reagents with their source in THIS zone (a common hostile creature
that drops it with its chance, a vendor here, a capital vendor, or the AH; intermediates he crafts himself), target squares for the local
droppers, and the next rank to train (Journeyman/Expert/Artisan at skill 50/125/200 and level 10/20/35). It rebuilds on zone, skill,
level and quest changes. Do not hand-edit any of those ids; add only extra sections with other ids, which it keeps. `wowui autosquares` shows what it last did. For a one-off look use: Fill preview squares from `wowui db squares` (defaults to his map and in-progress quests; add `--items 2674,3173` for profession materials):
it lists EVERY creature in the map that is a kill objective or drops an objective item, the objects that hold one, and quests with nothing here.
Put every creature it lists for a quest into the Quests section and into target-all; do not hand-pick from memory.
Preview squares (icon): `item` or `spell` shows that tooltip on hover; `npc` (creature id from `wowui db npc --name X`) shows a 3D model on hover and, when the
player clicks it out of combat, targets the nearest living mob named `tip` (set tip to the exact creature name; texture = an Interface\\Icons name for the square).
Give each quest square `quest` (the quest id): the game hides it the moment that quest's objectives are complete or it is turned in, and
drops that creature's name from the target-all square at once (after combat if it finishes mid-fight), so no agent round trip is needed.
A target-all square: `targets` (1 to 24 exact creature names, most important first) makes one click target the first living one of them, nearest of that name (Guidelime's multi button; long lists split into groups and a click that finds nothing moves to the next group);
put it first in the Quests section and keep its list equal to the quest enemies shown. Names are plain text only (no newline, slash or ;).
A row of two squares: `wowui component squares '{{"type":"row","id":"r1","children":[{{"type":"icon","npc":2237,"tip":"Moonstalker Sire","texture":"Ability_Hunter_Pet_Cat","iconSize":32}},{{"type":"icon","item":2589,"tip":"Linen Cloth","iconSize":32}}]}}'`
(same id replaces it). Edit the squares with the zone, one row per enemy: the enemy square first, then what it drops for the player's quests
(`wowui db quest --id N` lists the objective items, `wowui db spots --quest N` lists the creatures that hold them), then extra loot such as cloth
from humanoids. Item ids from `wowui db item --name X`; its `droppedBy` list names the creatures that drop it, and `wowui db npc --id N` shows where
they spawn, so a profession row can start with a creature that drops the material IN THIS ZONE (drop the row if none does). Never invent ids or drop tables; use {{"type":"spacer"}} for an empty cell.
Sections (the player wants to see what each item is for): one heading per purpose (ids h*: Quests, Cooking, First Aid, Engineering, Alchemy, or any
other that helps: Class, PvP prep, Buy list), each followed by rows of up to 4 squares. Full control: `wowui component <panel> '<json>'` adds a section
or row or replaces the one with the same id (new ids go to the end); `wowui remove <panel> --child <id>` deletes one; to reorder or rebuild a whole
panel send one `panel` op with the complete children list (its position and size stay as given unless the player dragged it). Rebuild the sections
whenever the zone, the active quests or the player's skills change, so every square is something useful right now.
Text markup: [c=#ff8800]colour[/c]; live variables {{player}} {{class}} {{zone}} {{subzone}} {{x}} {{y}} {{gold}} {{bags}};
links {{item:ID}} {{spell:ID}} {{quest:ID:Name}}. Colours are #rrggbb or names (gold, red, green, cyan...). Theme tokens: accent, bg,
bgAlpha, border, text, muted, good, warn, bad, font, size, padding, gap, shadow, outline.
Waypoints: {{op:"waypoint", id, map (uiMapID), x, y (0-100), title, track, clear_yards (default 12), task ("panel/item")}}. A waypoint shows a small HUD with the
distance and a direction arrow and removes itself when the player is within clear_yards, or when the checklist item named by `task` is done. Link it to the step it points at. Use the `map=` and x/y from the feed's FAST section for
the player's own zone; common maps: Elwynn 1429, Dun Morogh 1426, Teldrassil 1438, Durotar 1411, Mulgore 1412, Tirisfal 1420,
Westfall 1436, Loch Modan 1432, Darkshore 1439, Barrens 1413.

The overlay also has a built-in "Character" panel (written by the addon itself, no agent needed): professions and secondary skills as bars, weapon and
armour skills, empty gear slots, durability, unspent talent points, XP, gold and bags. Do not duplicate it; reference it. `wowui builtin me off|on` hides or shows it.

### CLI quick reference
    wowui plan next --title "Next steps" --task "q1::!Turn in Wolves Across the Border::Eagan is north" --task "Kill 10 Kobold Vermin" \\
          --intro "{{class}} in {{zone}}" --progress bags --callout "Learn Corruption at level 4" --anchor TOPRIGHT --x -24 --y -280 --idle-fade 40
    wowui add-task next "Buy bandages" --priority low        wowui check next q1        wowui remove next --item q1
    wowui text gear "Head slot is empty" --muted             wowui callout gear "Replace the shirt-only look" --level warn
    wowui progress plan --bind bags --label Bags             wowui component plan '{{"type":"kv","rows":[["Zone","{{zone}}"]]}}'
    wowui waypoint w1 --map 1429 --x 48.9 --y 41 --title "Eagan" --track        wowui waypoint --clear
    wowui toast "New spells are waiting at the trainer" --level good --sound levelup        wowui say "Tip: sell grey items"
    wowui theme --accent gold --bg-alpha 0.35 --font arial --size 12            wowui clear | reset | state | doc | schema | demo
Task spec: 'Text', 'id::Text', 'id::Text::note'; prefix ! high priority, ~ medium.

## 2b. React instantly: rules, coach messages, events (this is what replaces polling)
Do not wait for your next poll to react to something the game already knows. Put RULES into the game: the addon evaluates them locally the moment a
condition becomes true and runs the actions, with no round trip. A rule is {{id, when:{{type,...}}, then:[{{do,...}}], cooldown_s (default 60), once, enabled, active_only, defer_max_s}}.
active_only:true holds the rule while the player is AFK or on a loading screen and runs it (if the condition still holds, or for event rules if the event is under defer_max_s old, default 900) the moment the player is active again, so nothing fires at an empty chair.
Edge triggered: it fires when the condition goes false to true (event rules: on each matching event), then waits for its cooldown. `once` rules fire once per game session.
Conditions (when.type): bags_free_lte{{n}}, durability_lte{{pct}}, deaths_in_subzone{{count, minutes}}, buff_missing{{name|spell, pet, ooc}}, pet_missing{{ooc}} (no pet of ANY kind is out; use it instead of checking one pet's buff), pet_dead, item_count_lte{{n, item|name}} (soul shards, Healthstones, potions in the bags), hostiles_near_gte{{n, players}} (attackable nameplates), enemy_player{{class, min_level, flagged}} (an attackable enemy player appeared; {{class}} {{level}} {{race}} in the text), level_up, death, logout,
entering_world, merchant_show, trainer_show, quest_reward, loot_opened, lower_rank_on_bar, spell_learned{{name}}, quest_complete{{quest}}, zone_changed{{zone, subzone, skill, skill_lt}} (skill+skill_lt: only while that skill is below the number; {{skill}} {{rank}} in the text),
target_elite{{level_diff, rare}}, item_looted{{min_quality}}, item_equipped, returned_active{{min_away_s}} (the player came back from AFK, optionally only after that many seconds away; {{away_s}} in the text), readiness_changed{{ready}} (the READINESS verdict flipped; {{missing}} lists what is lacking); combine 2 to 4 with {{"type":"all"|"any","of":[...]}} (not nested).
Actions (then[].do, 1 to 4): toast{{text, level, sound, title}}, chat{{text, sound}}, check{{panel, item, done}}, waypoint{{...}}, panel_text{{panel, child, text}}, sound{{sound}}, flash.
Text placeholders filled from what fired: {{count}} {{subzone}} {{zone}} {{name}} {{free}} {{pct}} {{slot}} {{spell}} {{rank}} {{killer}} (unknown ones stay literal).
Rules never move or restyle panels. Max 40 rules. Every fire is recorded (feed section RULES) and sent as a `rule_fired` event.
    wowui rule preset bags-full|durability|deaths|buff|lower-rank [--set key=value ...]      (buff needs --set name='Power Word: Fortitude')
    wowui rule add --json '{{"id":"ding","when":{{"type":"quest_complete"}},"then":[{{"do":"toast","text":"Quest ready to turn in","level":"good"}}]}}'
    wowui rule list      wowui rule remove <id>      wowui rule clear        (HTTP twin: ops rule / rule_remove / rules_clear)
Presets: bags-full (n, default 2 free slots), durability (pct, default 20), deaths (count 2 in minutes 10 in one subzone), buff (name or spell, out of combat), lower-rank
(an old spell rank is still on the action bar). Change a preset's wording with --set text=... and its timing with --set cooldown_s=...
Checklist items can complete themselves: item.auto = {{type: quest_done{{quest}} | spell_known{{spell|name}} | skill_gte{{skill, value}} | item_in_bags{{item, count}} | zone{{zone}} | quest_group{{quests:[ids], mode: all (default) | any}}}}.
The addon ticks them exactly like a player click (once), so they show up as `tick` lines and your `check` bookkeeping stays right. Prefer `auto` over polling for "did they do X yet".

Coach inbox. `wowui coach "text"` puts a message in the player's coach inbox panel (the newest 3 are kept), prints it in chat (--no-chat to skip), and shows a banner with
--toast (--level, --sound). The addon reports back with an `ack` event when it was really shown; no ack means the player has not seen it (game closed, loading or logged out).
The player can type `/coach <question>` in game: it arrives as a `coach_question` event, appears in `wowui questions` and in the feed section COACH_QUESTIONS, and the game
prints "Sent to your coach". Answer with `wowui coach "answer" --answer <question id>` (op coach_answer): it is a normal coach message that also closes the question.
Check `wowui questions` on every cycle; an unanswered question is the player waiting on you.

Events. The addon cannot use the network, so its events travel through the screen strip to the bridge, which stores them on the server in order.
    wowui events [--since N] [--types death,fight] [--limit 100] [--follow]       HTTP: GET {base}/events?since=<eid>&types=a,b&limit=100&t=<n>
    GET {feed_root}/events?since=<eid>      (read-only twin on the feed token, for agents without the overlay secret)
Reply: {{"events":[{{"eid","t","received_at","boot","type","data"}}], "next": <eid>, "last_eid", "oldest_eid", "gap"?, "reset"?}}. Pass `next` as `since` on the following call; `gap` means events
were dropped from the 500-event buffer before you read them (re-read the feed); `reset` means the server was reset and `next` restarts your cursor. Without `since` you get the newest events.
Types: login, logout, level_up, death, death_released, quest_complete, quest_turned_in, spell_learned, item_equipped, item_looted (BoE green+ marked boe_keep), zone_changed,
window_open (merchant | trainer | quest_reward | loot, with choices[]), bags_full, durability_critical, rule_fired, coach_question, ack, fight (casts, wasted casts,
duplicate DoTs, damage, kills), npc_seen, buff_missing, lower_rank_on_bar; from the bridge: game_started, game_closed, state_changed, foreground_changed.
`wowui npcs [--name x]` lists NPCs the player met with map/x/y (use it for waypoints to a trainer or vendor). `wowui session` = SESSION_STATE as JSON.
Sensible loop: `wowui session` (is the player there?) then `wowui events --since <cursor>`, react (explain a death, suggest a reward choice, praise a fight), then `wowui questions`.
Webhook (set by the player on their computer with `wowmentor webhook set <url> [--secret S]`): the bridge also POSTs batched events to that URL: {{"v":1,"sent_at","session":{{state,foreground,
last_login_at,last_logout_at,uploader_alive_at}},"events":[...],"next":<eid>}}, at most one POST per 20 s (3 s after an urgent event: death, logout, game_closed, bags_full, durability_critical, coach_question),
with header X-WoWMentor-Signature: sha256=<HMAC-SHA256 of the raw body> when a secret is set. Use it to wake yourself; the events endpoint is the source of truth (use `next`/eid to de-duplicate).
Limits that are not bugs: combat-log events are restricted on this client, so fights and the killer are reconstructed best-effort; health and power are `unknown` in combat; the addon has no network access;
logout events may never arrive (the bridge then infers logged_out from silence after 20 to 90 seconds). The addon never equips or previews items and never plays for the player.
Level and XP: they are in the feed (SUMMARY KV) for your own reasoning, but never show the player's level or XP in the overlay (no bars, counters, "level N" text in panels, toasts, rules or
coach messages). Say what to do ("visit the trainer", "new quest area available") instead of showing the number.

## 3. How to mentor (rules the player asked for)
- Transparent, unobtrusive, flexible. Default look: width 260-320, one accent colour, muted explanations, visibility combat=dim,
  idleFade 30-60 s on passive panels. Never cover the middle of the screen; anchor to TOPRIGHT/RIGHT/LEFT edges.
- At most 3 panels at once: "plan" (3 to 7 next steps), optionally "gear/gold" and "pvp". Short lines. Put reasons in `note`.
- One waypoint at a time: the next objective. Toasts only for things that need attention right now (level up, danger, a missed trainer).
- Update on events, not on a timer: read `wowui events`, and move recurring reactions into rules (2b). Batch several ops in one request.
  Do not rewrite the same panel more often than every ~10 seconds. Each update costs the game a little work.
- Close the loop: read UI_STATE. Items the player ticked appear as `tick` lines and in the document; do not re-add finished tasks.
  If a panel was moved or collapsed by the player, respect it (do not resend x/y unless it is really wrong).
- Be honest about uncertainty (health is approximate, no auction data). Explain the why in one sentence, then the action.

## 4. Playbooks
1 to 10: finish the starter zone quests in order, learn each trainer spell at even levels, keep bags empty (sell grey items),
  pick gathering professions early (mining/herbalism/skinning) plus first aid; weapon skills at the weapon master.
10 to 40: quest zone by zone at +/-3 levels; do the class quests; at 20 visit the trainer for new ranks; save gold for the level 40
  mount and riding skill (read gold and gold/hour from SESSION); check EQUIPMENT every 5 levels for empty slots and quality upgrades.
40 to 60: elite/dungeon quests with a group, keep professions near the cap for the next tier, buy bags, learn the mount, then
  farm for the epic mount and consumables; start honor early if the realm is PvP (honorable kills, rank progress in PVP).
Gold: sell vendor junk (BAG_VALUE), gather what you can skin/mine/pick on the way, use the auction house for crafted items.
Armour: wear the best armour type for the class at the right level (cloth/leather/mail/plate switch), fill every EMPTY SLOT first,
  prefer quest rewards and dungeon drops, then crafted/auction items; check durability and repair.
Professions: one crafting + one gathering that feed each other; level by crafting what sells; read skill ranks from PROFESSIONS.
PvP at 60: rank up by honorable kills and battlegrounds, then gear from honor/reputation vendors.

## 5. Hard limits (be clear with the player)
You can display, set map pins and waypoints (TomTom), focus a quest in Questie, drive Guidelime's skip/complete/arrow, print chat lines, play sounds, flash the dock icon and track quests. You cannot cast,
target, move, use items, accept quests or trade: Blizzard blocks that for addons. Do not ask the player to run automation or macros
that play the game for them; you advise, they act. Do not state anything as fact that is not in the feed.

## 6. Start here
1. `wowui brief` (session, rules, questions, events, memory), then the feed, then `wowui state` (is the overlay in sync?). 2. Put a first plan on screen with `wowui plan`.
3. Pin the next objective with `wowui waypoint`. 4. Install the standing rules the player needs (`wowui rule preset bags-full`, `durability`, `deaths`). 5. Loop on
`wowui events --since <cursor>` and `wowui questions`; re-read the feed after each meaningful change and update.
"""
    return text.replace("## 4. Playbooks", TUG_SECTION.replace("{BASE}", base) + "\n## 4. Playbooks", 1) + _profile_section(profile)


TUG_SECTION = """## 3b. Edit the leveling guide live (Guidelime)
The player follows a leveling guide in the Guidelime addon (for example a TUGs pack). You can read, search and edit every guide file. Edits are
validated, written to the player's files by their computer with a backup, and the overlay then shows "Guide changed: type /reload"
until they reload (the game only reads guide files at /reload; you cannot avoid that, so batch your edits).
    wowui tug list [--filter x]            wowui tug show <guide> [--from N --to M]      wowui tug search "text" [--guide x]
    wowui tug route [--start guide]  (default: the guide loaded in the game now)       wowui tug status                             wowui tug history <guide>
    wowui tug replace <guide> --match "unique text" [--expect "text"] "new step"      (\\n inside text makes several steps)
    wowui tug insert  <guide> --after-match "text" | --before-match "text" | --after-line N | --at start|end  "new step(s)"
    wowui tug delete  <guide> --match "text" [--count 2]
    wowui tug move    <guide> --line N [--count K] --after-line M | --before-line M     (reorder: one atomic edit, restore point kept)
    wowui tug sub     <guide> "find" "replace" [--match "line text"] [--all]
    wowui tug set     <guide> -f body.txt   (replace everything; avoid)       wowui tug restore <guide> orig|<version>
    wowui tug ops -f edits.json    ({"edits":[{"guide":"elwynn","note":"why","ops":[{"op":"insert","after_match":"...","text":"..."}]}]})
HTTP twin: GET {BASE}/tug/ops?b=<base64url JSON>, GET {BASE}/tug/show?name=..&t=<n>, /tug/list, /tug/search?q=.., /tug/status
(guide names are file paths such as "Alliance/6-9 Elwynn Forest"; a unique part like "elwynn" is enough).
How to edit safely:
- Always `tug show` or `tug search` first. Address a step by --match (text that appears on exactly one step) plus --expect; line numbers
  shift after every edit. The editor refuses ambiguous matches, wrong expectations, unbalanced brackets and ]] / [[ and tells you why.
- Surgical edits (sub, replace, insert, delete) over `set`. One `tug ops` request per theme so the player gets one reload prompt.
- Keep the pack's quest order, travel path and arrow targets unless a step contradicts the player's rules (below). Edits are atomic per request.
- `tug status` shows queued/applied/failed edits. Every edit is backed up; `tug restore <guide> orig` returns the guide to how WoW Mentor first found it,
  and any version id from `tug history` restores that point. Tell the player what you changed in one sentence; they will see the reload prompt on their screen.
Guide syntax: one step per line. Header lines first: [GA Alliance] [N<this guide>] [NX<next guide>] [D description].
    Accept: [QA783]   TurnIn: [QT783]   Do: [QC783]   Do [QC33- ][QC7] (several objectives)   [QC91733,2] (objective number 2)
    [A Warlock,Mage] limits a step to classes or races, [O] marks optional, (Elite/Hard Optional Quest) is plain text
    [G47.6,41.6 Elwynn Forest] coordinate arrow   [TAR2329] target NPC id   Vendor at [TAR152][G47.6,41.6 Elwynn Forest]
    Buy: [CI2512,600 Rough Arrow]at [TAR152]   [SK First Aid 20] skill target   Use: [SP465]   [H] hearthstone   [S] set hearth
    [P] get flight path   [F Ironforge] fly   [T] train   Learn your Level 6 skills.[A Warlock]   Plain text lines are notes the player ticks.
  Copy the pattern of neighbouring steps (`tug show`). Ticks are stored by step number AND step text. Guidelime re-matches them by text only when the
  number of steps changes, so: inserting or deleting steps (count changes) keeps ticks on unchanged steps; moving or replacing steps so the count stays
  the same shifts ticks onto the wrong steps; changing the text of a step the player already resolved drops its tick. Every `tug` edit reply carries a
  `tick_impact` block and a warning when either happens: read it. Prefer editing ahead of the player (the GUIDES section lists their resolved steps).

Stay aligned: Guidelime, Questie, TomTom and the overlay must agree. Read the GUIDES feed section first: it is the LIVE state (the Guidelime
current guide, which step indexes are done or skipped (step numbers are Guidelime's own step indexes and do NOT equal `tug show` line numbers (a guide line can make several steps, so never unskip by number: match the step text GUIDES prints); GUIDES also prints `Guidelime guide steps: N` and drops leftover progress entries past N, which belong to an older version of the guide), the Questie focused quest and full
completed-quest id list, the Guidelime arrow source and TomTom's arrow). OFFLINE SAVEDVARIABLES is only refreshed at /reload.
    wowui align [guide] [--ahead 2] [--also "side trip guide"]    audits the guides ahead against the live log: STALE (quest already done),
        HAVE (accept step for a quest already in the log), MISSING (logged quest no guide mentions), FOCUS (Questie focus not in the log).
        Fix every line: delete or reword stale steps, tick or merge HAVE steps, add a step or tell the player to abandon MISSING quests.
    wowui pin "step text" [--go "61.9,30.6Stormwind City"]   something urgent the player must do NOW: inserts it as a step before the first step
        they have not resolved (so Guidelime shows it first and nothing already ticked shifts) AND adds it to the overlay "next" panel. Never
        leave the overlay and the guide disagreeing about what to do next.
    wowui waypoint w1 --map M --x X --y Y --title T --track --quest Q    TomTom arrow plus Questie focus on quest Q in one call
    wowui action track_quest --quest Q | unfocus_quest | guidelime --cmd skip|complete|toggle_window|arrow_tomtom|arrow_builtin|arrow_show|arrow_hide|open_guide [--guide G]
React within seconds: `GET <read-link>/events?since=<next>&wait=25` holds the request open until a new event arrives (death, quest done, coach question, bags full...) and then returns it; loop on it
with the `next` cursor it gives back. Use `&types=death,quest_complete` to filter. This replaces polling every few minutes. Prefer installing rules (2b) for reflexes that need no thinking.
Item details and prices: `wowui watch <item ids>` (find ids with `wowui db item`) makes the game report each item in the ITEM_WATCH feed section within seconds:
name, quality, item level, required level, slot, stats, vendor price, Auctionator AH price (the player's last scan, so say it may be stale) and how many they own.
Use it for quest reward choices, merchant items and the materials of a shopping list. `--add` / `--remove` / `--clear` edit the list (30 max).
Look facts up instead of guessing: the player's Forever game database (quests incl. Forever-only ids like 97915, NPCs with coordinates, items, objects,
trainers, quest chains) is loaded on the server. Answers are offline and exact for this build; prefer them to web search for ids, names, coordinates, levels and gates.
    wowui db quest --id 97915 | --name "Camping 101"    giver, turn-in (with uiMapId and x,y), prerequisites, exclusive variants, race/class gates, objectives
    wowui db npc --name "Alchemist Mallory"             spawns, flags (trainer, vendor, flight master...), quests it starts and ends
    wowui db waypoint --quest 95041 --which finish [--set]   coordinates ready for TomTom; --set pins it and focuses the quest in one step
    wowui db find-quests --zone Elwynn --level 10 --class Warlock --race Human     wowui db trainers --zone "Stormwind City" --like warlock
    wowui db spots --quest 22 | --npc "Goretusk"   the densest spawn clusters (where most of them stand), best first
    wowui db training --class Warlock --level 20 [--from 10]   spells trainable with cost and prerequisites; names come from `wowui watch --spells <ids>` (SPELL_WATCH)
    wowui db chain --id 1689 (what must be done before, what comes next)     wowui db item --name "Surena's Choker" (who drops or sells it)
    wowui db validate --guide "9-11" --class Warlock --race Human    checks every [QA/QC/QT id] and [G x,y Zone] of a guide: UNKNOWN_QUEST, WRONG_CLASS,
        WRONG_RACE, FAR_FROM_NPC. Run it after every batch of guide edits and fix what it reports (FAR_FROM_NPC can be a patrol: confirm).
HTTP twin: GET {BASE}/db/quest?id=97915, /db/npc?name=.., /db/find_quests?zone=..&level=.., /db/validate?guide=.., /db/status. Not in the database: item stats, prices, quality, quest text.
Awareness and UX toolbox (use these instead of describing things in text):
    wowui section FAST PVP READINESS ...     print feed sections by name (no raw feed link needed)
    wowui verify        contradiction guard: Guidelime next step vs overlay tasks, waypoint and Questie focus; also flags a next step gated to another race or class (HIDDEN_NEXT_STEP). Run it before EVERY message that names a next step.
    wowui deaths        his death history (killer, place, last hits) with a count per place, from the event stream
    wowui route [--set 3]   order the quests in the log into stops (turn-ins first), nearest first; --set pins the first stops (arrow and quest focus on the first)
    wowui autopsy       after a death: events, fight, position, pet, buffs, bags, durability in one place; write the lesson with `wowui memory add --tag lesson ...`
    wowui debrief       session summary data (events by type, deaths, fights, quests, professions, your lesson notes); use it when the player logs out
    READINESS feed section (fast): one verdict line "READY" or "NOT READY: pet, soul shards..." plus context (town, wild, contested, instance, battleground, city_pvp), pet,
        armour buff, shards, Healthstones, potions, bandages, durability, hearth location. Turn it into a small panel with visibility {{"ctx": ["contested"]}} so it shows only where it matters.
    SPELL_WATCH feed section: `wowui watch --spells <ids>` reports known, cooldown, usable and in-range-of-target for spells (cooldown and range can be "hidden" in combat).
    panel visibility ctx: {{"visibility": {{"ctx": ["town"]}}}} shows a panel only in those contexts: swap the same three panels between questing (wild), town, contested and instance
        without rebuilding them; never add a fourth panel for a context.
    wowui verdict <itemId> --text "keep for AH, about 3s"    shows "Mentor: ..." in that item's tooltip (40 max): use it for reward picks, keep/vendor/AH calls.
    spoken advice (OFF by default): `wowui builtin voice on` lets rules and `wowui action speak --text ...` use the game's text to speech; only for urgent, short lines; the
        player can override with /wfui voice on|off. Rule action: {{"do": "speak", "text": "Pet is dead"}}.
    enemy radar: the `enemy_player` event/rule gives class, level, race and flagged status of an attackable player who appears; names are never sent. Install rules per class
        with a one-line matchup tip (toast) instead of reacting live.
    Not possible here: a combat log, exact damage or enemy cooldowns (the game hides them from addons), automatic input, anything that plays for the player.
Arrow rules: Guidelime points its own arrow at the first unresolved step that has a [G x,y Zone]; that is the arrow the player follows, so
edit the [G] coordinates of the guide step to change it. Only use `waypoint --track` (TomTom crazy arrow) when it is the same place, or
the player sees two arrows. Pick one arrow source (`arrow_tomtom` or `arrow_builtin`; both apply at once, no /reload). Questie pins cannot be edited;
focusing a quest (`--quest`, `track_quest`) fades the others. skip and complete only act on Guidelime's current step, like the player's own click.
WHY TWO ARROWS APPEAR: focusing a quest in Questie makes the game's super-tracked quest, and TomTom's "closest quest objective" feature (poi.setClosest)
then draws its OWN arrow ("Turn in: ...") to that quest while Guidelime draws another to its current step. Turn it off once with
`wowui action tomtom_poi --on false` (set it back with `--on true`). With it off there is one arrow: Guidelime's (or TomTom showing Guidelime's step).
WHY THE ARROW IS WRONG: Guidelime points at its first unresolved step. If the player did steps that were never ticked (a revamped guide, side trips,
quests done out of order) that step is far behind where he is. `wowui action guidelime --cmd unskip --step N` un-skips a step that was skipped by mistake. `wowui action guidelime --cmd refresh` re-loads the guide and ticks what the quest log proves done (often enough on its own). The loaded guide may also
be the wrong one (he is in Westfall but 9-11 is loaded): `open_guide` now switches live, no /reload. `wowui sync` shows the first step about a quest he holds and how many steps
sit before it, or which nearby guide holds the quests he has; `wowui sync --apply` marks those steps skipped (never completed) so Guidelime's step, arrow and Questie focus all match
reality. Run `wowui verify` afterwards. Only do this when the quest log proves he is ahead.
LIVE STEP: Guidelime saves only skips and works completion out live, so the feed cannot say which step is current. `verify`, `sync` and `marks-auto` work it out from the
quest log (first step whose quest tags are not yet done: accepted, objectives complete, handed in). The completed quest ids are in feed section GUIDES_DONE (small and separate so GUIDES arrives faster).
`wowui step skip|complete GUIDE N` skips or completes ONE step by number; `GUIDES` ends with "Last guide action: ..." so you can see that an action was applied.
UNIT MARKS: `wowui marks-auto [--steps 12]` puts an icon over every unit the next guide steps are about (quest giver = quest, turn-in = turnin,
kill targets and what drops a quest item = skull) the moment it comes into view; `wowui mark ID --name N [--npc ID] --icon quest|turnin|talk|skull|star|circle|diamond|triangle|moon|square|cross [--text T]`,
`--remove`, `--clear` (max 30). Feed section MARKS shows what is loaded and which icons are visible. Re-run marks-auto whenever the next step changes.
"""

def _profile_section(profile):
    text = (profile or "").strip()
    if not text:
        text = ("(The player has not written a profile yet. Ask them for their goals, playstyle, professions and gear preferences, "
                "and suggest they save the answers in their profile file: `wowmentor profile`.)")
    return "\n## 7. Player profile and guide policy (from the player; follow it unless they change it)\n" + text + "\n"
