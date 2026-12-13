"""Wowhead Forever tooltip lookups for the mentor: the open JSON tooltip endpoint, cached, rate limited and polite.

Wowhead publishes tooltip data for other sites at https://nether.wowhead.com/forever/tooltip/<type>/<id> (the same JSON its own embedded
tooltips use). That is the only thing this module touches. Pages on www.wowhead.com, its search, its list pages and anything behind its bot
protection are never fetched, and nothing here tries to get past a challenge. If Wowhead ever asks for a key or an allow-listed address,
set WOWMENTOR_WH_KEY (sent as the X-Api-Key header) or WOWMENTOR_WH_OFF=1 to switch the lookups off.

What it is for: a fact the offline Forever database does not hold (a quest or NPC added in a hotfix, an item's tooltip, a spell's text),
and a map position for an NPC or object, so the mentor does not have to guess or web-search.
Routes (GET, under /ui/<secret>/wh/): tooltip?type=<item|quest|npc|spell|zone|item-set>&id=<n>[&raw=1][&fresh=1], status.
Pure stdlib; thread-safe; every failure is an answer ({"ok": false, "errors": [...]}), never an exception.
"""
import html, json, os, re, threading, time, urllib.error, urllib.request
from html.parser import HTMLParser

from .. import __version__

BASE = "https://nether.wowhead.com/forever"
TYPES = ("item", "quest", "npc", "spell", "zone", "item-set")
MAX_BYTES = 200_000
TTL = 7 * 86400                 # a found tooltip is reused for a week; `fresh=1` skips the cache
NEG_TTL = 86400                 # "not found" is remembered for a day
MIN_GAP = 0.6                   # seconds between two network requests
PER_HOUR = 120                  # network requests per hour; cached answers are free
MAX_ENTRIES = 5000
UA = "wow-mentor/%s (a player's private WoW coach; occasional tooltip lookups)" % __version__


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


class _Text(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.out = []

    def handle_starttag(self, tag, attrs):
        if tag in ("br", "tr", "p", "div", "li"):
            self.out.append("\n")
        elif tag in ("td", "th"):
            self.out.append(" ")

    def handle_endtag(self, tag):
        if tag in ("tr", "p", "div", "li", "table"):
            self.out.append("\n")

    def handle_data(self, data):
        self.out.append(data)


def plain(markup):
    """Tooltip HTML -> readable text: one line per row, entities decoded, blank runs collapsed."""
    p = _Text()
    try:
        p.feed(markup or "")
        p.close()
    except Exception:
        return html.unescape(re.sub(r"<[^>]+>", " ", markup or ""))
    text = "".join(p.out)
    text = re.sub(r"[ \t\r\f\v]+", " ", text)
    text = re.sub(r" *\n *", "\n", text)
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def coords_of(data):
    """The tooltip JSON's map block -> {"zone": id, "points": [{"x", "y"}]} (relative 0-100 numbers, the same ones /way takes), or None."""
    m = data.get("map") if isinstance(data, dict) else None
    if not isinstance(m, dict):
        return None
    pts = []
    c = m.get("coords")
    if isinstance(c, dict):
        for lst in c.values():
            for xy in (lst if isinstance(lst, list) else []):
                if isinstance(xy, (list, tuple)) and len(xy) >= 2 and all(isinstance(v, (int, float)) for v in xy[:2]):
                    pts.append({"x": xy[0], "y": xy[1]})
    return {"zone": m.get("zone"), "points": pts[:40]} if pts else None


class Wowhead(object):
    def __init__(self, data_dir, fetch=None, base=None, clock=time.time, sleep=time.sleep):
        self.path = os.path.join(data_dir, "wowhead_cache.json")
        self.base = (base or os.environ.get("WOWMENTOR_WH_BASE") or BASE).rstrip("/")
        self.fetch = fetch or self._http
        self.clock, self.sleep = clock, sleep
        self.lock = threading.Lock()
        self.cache = {}
        self.sent = []                  # network request times, for the hourly limit
        self.last_net = 0.0
        self.last_error = None
        try:
            with open(self.path, encoding="utf-8") as f:
                d = json.load(f)
            if isinstance(d, dict):
                self.cache = {k: v for k, v in d.items() if isinstance(v, dict) and "t" in v}
        except (OSError, ValueError):
            pass

    # ---------------------------------------------------------------- network
    def _http(self, url):
        """(status, parsed json or None). One GET, no redirects, size capped."""
        headers = {"User-Agent": UA, "Accept": "application/json"}
        if os.environ.get("WOWMENTOR_WH_KEY"):
            headers["X-Api-Key"] = os.environ["WOWMENTOR_WH_KEY"]
        req = urllib.request.Request(url, headers=headers)
        opener = urllib.request.build_opener(_NoRedirect)
        try:
            with opener.open(req, timeout=10) as r:
                raw = r.read(MAX_BYTES + 1)
                status = r.status
        except urllib.error.HTTPError as e:
            return e.code, None
        if len(raw) > MAX_BYTES:
            return 502, None
        try:
            return status, json.loads(raw.decode("utf-8", "replace"))
        except ValueError:
            return 502, None

    def _save(self):
        if len(self.cache) > MAX_ENTRIES:
            for k, _ in sorted(self.cache.items(), key=lambda kv: kv[1]["t"])[:len(self.cache) - MAX_ENTRIES]:
                del self.cache[k]
        tmp = self.path + ".tmp"
        try:
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(self.cache, f)
            os.replace(tmp, self.path)
        except OSError:
            pass                        # the cache is a convenience: a full disk must not break lookups

    # ---------------------------------------------------------------- lookups
    def tooltip(self, kind, ident, raw=False, fresh=False):
        if os.environ.get("WOWMENTOR_WH_OFF") == "1":
            return 503, {"ok": False, "errors": ["Wowhead lookups are switched off (WOWMENTOR_WH_OFF=1)"]}
        if kind not in TYPES:
            return 400, {"ok": False, "errors": ["type must be one of: %s" % ", ".join(TYPES)]}
        if not isinstance(ident, int) or not 1 <= ident <= 9_999_999:
            return 400, {"ok": False, "errors": ["id must be a whole number from 1 to 9999999"]}
        key = "%s/%d" % (kind, ident)
        now = self.clock()
        with self.lock:
            hit = self.cache.get(key)
            if hit and not fresh:
                age = now - hit["t"]
                if hit.get("missing") and age < NEG_TTL:
                    return 404, {"ok": False, "errors": ["Wowhead has no %s %d (remembered for a day; add fresh=1 to ask again)" % (kind, ident)]}
                if not hit.get("missing") and age < TTL:
                    return 200, self._shape(kind, ident, hit["data"], raw, True, age)
            self.sent = [t for t in self.sent if now - t < 3600]
            if len(self.sent) >= PER_HOUR:
                return 429, {"ok": False, "errors": ["limit of %d Wowhead requests per hour reached; cached answers still work" % PER_HOUR]}
            wait = MIN_GAP - (now - self.last_net)
            if wait > 0:
                self.sleep(wait)
            self.last_net = self.clock()
            self.sent.append(self.last_net)
            try:
                status, data = self.fetch("%s/tooltip/%s/%d" % (self.base, kind, ident))
            except Exception as e:
                self.last_error = "%s: %r" % (key, e)
                if hit and not hit.get("missing"):
                    return 200, dict(self._shape(kind, ident, hit["data"], raw, True, now - hit["t"]), stale=True)
                return 502, {"ok": False, "errors": ["could not reach Wowhead: %s" % type(e).__name__]}
            if status == 404 or (status == 200 and isinstance(data, dict) and not data.get("name") and not data.get("tooltip")):
                self.cache[key] = {"t": self.clock(), "missing": True}
                self._save()
                return 404, {"ok": False, "errors": ["Wowhead has no %s %d" % (kind, ident)]}
            if status != 200 or not isinstance(data, dict):
                self.last_error = "%s: HTTP %s" % (key, status)
                if hit and not hit.get("missing"):
                    return 200, dict(self._shape(kind, ident, hit["data"], raw, True, now - hit["t"]), stale=True)
                return 502, {"ok": False, "errors": ["Wowhead answered HTTP %s" % status]}
            self.cache[key] = {"t": self.clock(), "data": data}
            self._save()
            return 200, self._shape(kind, ident, data, raw, False, 0)

    def _shape(self, kind, ident, data, raw, cached, age):
        text = plain(data.get("tooltip", ""))
        lv = re.search(r"\bLevel (\d+)", text)
        out = {"ok": True, "type": kind, "id": ident, "name": data.get("name"), "text": text, "cached": cached, "age_s": int(age),
               "source": "wowhead-forever-tooltip"}
        if lv:
            out["level"] = int(lv.group(1))
        if data.get("quality") is not None:
            out["quality"] = data.get("quality")
        if data.get("icon"):
            out["icon"] = data.get("icon")
        c = coords_of(data)
        if c:
            out["coords"] = c
        if raw:
            out["raw"] = data
        return out

    def status(self):
        now = self.clock()
        with self.lock:
            recent = len([t for t in self.sent if now - t < 3600])
            return {"ok": True, "base": self.base, "cached": len(self.cache), "requests_last_hour": recent, "limit_per_hour": PER_HOUR,
                    "min_gap_s": MIN_GAP, "off": os.environ.get("WOWMENTOR_WH_OFF") == "1", "last_error": self.last_error}

    # ---------------------------------------------------------------- http routes
    def handle(self, method, route, query):
        sub = route[3:] if route.startswith("wh/") else route
        q = lambda k: (query.get(k) or [None])[0] if isinstance(query.get(k), list) else query.get(k)
        if method != "GET":
            return 405, {"ok": False, "errors": ["GET only"]}
        if sub == "status":
            return 200, self.status()
        if sub == "tooltip":
            kind, ident = q("type"), q("id")
            try:
                ident = int(ident)
            except (TypeError, ValueError):
                return 400, {"ok": False, "errors": ["id must be a whole number"]}
            return self.tooltip(kind, ident, raw=q("raw") in ("1", "true"), fresh=q("fresh") in ("1", "true"))
        return 404, {"ok": False, "errors": ["unknown wh route %r (tooltip, status)" % sub]}
