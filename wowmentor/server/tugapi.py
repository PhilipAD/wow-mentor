"""Server side of live guide editing.

The Mac bridge uploads every guide file (a cache the agent can read), the agent sends edits, the server validates
them against the cache (dry run) and queues them, the bridge applies the queue to the real files and reports back.
After a successful apply the server puts a "type /reload" notice on the player's overlay and clears it when the
bridge sees the game reload. Pure stdlib; called by feed_server.py with the UI lock held.
"""
import os, base64, json, re, sys, time

from .. import config as cfgmod
from . import tugdoc


class TugAPI:
    def __init__(self, path, overlay):
        self.path = path
        self.overlay = overlay          # callable(list of overlay ops, panel_exists_name=None) -> bool
        self.s = {"guides": {}, "queue": [], "seq": 0, "results": [], "versions": {}, "reload": {"needed": False, "edits": [], "boot": None, "since": 0},
                  "sync_t": 0.0, "bridge_t": 0.0}
        d = cfgmod.read_json(path)          # corrupt file: kept as .bak, start empty
        if isinstance(d, dict):
            try:
                self.s.update(d)
                for k, kind in (("guides", dict), ("queue", list), ("results", list), ("versions", dict), ("reload", dict)):
                    if not isinstance(self.s[k], kind):
                        raise ValueError(k)
            except (ValueError, TypeError):
                cfgmod.set_aside(path)
                self.s.update({"guides": {}, "queue": [], "seq": 0, "results": [], "versions": {}, "reload": {"needed": False, "edits": [], "boot": None, "since": 0}})
        elif d is not None:
            cfgmod.set_aside(path)

    def save(self):
        try:
            cfgmod.write_json_atomic(self.path, self.s)
        except OSError as e:           # full disk: the in-memory state is still right; the next change retries
            print("tug: could not save (%s)" % type(e).__name__, file=sys.stderr, flush=True)

    # ---------------------------------------------------------------- helpers
    def resolve(self, name):
        g = self.s["guides"]
        if name in g:
            return name
        if not name:
            raise tugdoc.TugError(["name: required (see `wowui tug list`)"])
        low = name.lower()
        exact = [k for k in g if k.lower() == low or k.lower() == low + ".lua"]
        if exact:
            return exact[0]
        hits = [k for k in g if low in k.lower()]
        if len(hits) == 1:
            return hits[0]
        if not hits:
            raise tugdoc.TugError(["no guide matches %r (try `wowui tug list`)" % name])
        raise tugdoc.TugError(["%r matches %d guides: %s" % (name, len(hits), ", ".join(sorted(hits)[:8]))])

    def lines_of(self, name):
        return tugdoc.split_file(self.s["guides"][name]["text"])[1]

    def guide_title(self, lines):
        for l in lines:
            m = re.match(r"^\[N(?!X)\s*(.*?)\]", l)
            if m:
                return m.group(1)
        return ""

    # ---------------------------------------------------------------- reads
    def handle(self, method, route, q, body):
        sub = route.split("/", 1)[1] if "/" in route else ""
        try:
            fn = getattr(self, "r_" + sub.replace("-", "_"), None)
            if not fn:
                return 404, {"ok": False, "errors": ["unknown tug route %r" % sub]}
            return fn(method, q, body)
        except tugdoc.TugError as e:
            return 400, {"ok": False, "errors": e.errors}

    def r_list(self, method, q, body):
        out = []
        for name, g in sorted(self.s["guides"].items()):
            lines = self.lines_of(name)
            nx = next((re.match(r"^\[NX\s*(.*?)\]", l).group(1) for l in lines if re.match(r"^\[NX", l)), "")
            out.append({"name": name, "title": self.guide_title(lines), "next": nx, "lines": len(lines), "bytes": len(g["text"]), "hash": g["hash"]})
        f = (q.get("filter") or [""])[0].lower()
        if f:
            out = [o for o in out if f in o["name"].lower() or f in o["title"].lower()]
        return 200, {"ok": True, "count": len(out), "guides": out, "synced_age_s": round(time.time() - self.s["sync_t"], 1) if self.s["sync_t"] else None}

    def r_show(self, method, q, body):
        name = self.resolve((q.get("name") or [""])[0])
        lines = self.lines_of(name)
        try:
            a = int((q.get("from") or ["1"])[0]); b = int((q.get("to") or [str(len(lines))])[0])
        except ValueError:
            raise tugdoc.TugError(["from and to must be integers"])
        return 200, {"ok": True, "name": name, "title": self.guide_title(lines), "total": len(lines), "hash": self.s["guides"][name]["hash"],
                     "from": a, "to": min(b, len(lines)), "text": tugdoc.numbered(lines, a, b)}

    def r_search(self, method, q, body):
        needle = (q.get("q") or [""])[0]
        if not needle:
            raise tugdoc.TugError(["q: required"])
        only = (q.get("guide") or [""])[0]
        hits = []
        for name in sorted(self.s["guides"]):
            if only and only.lower() not in name.lower():
                continue
            for i, l in enumerate(self.lines_of(name), 1):
                if needle.lower() in l.lower():
                    hits.append({"guide": name, "line": i, "text": l[:200]})
        return 200, {"ok": True, "count": len(hits), "hits": hits[:80], "truncated": len(hits) > 80}

    def r_route(self, method, q, body):
        by_title = {self.guide_title(self.lines_of(n)): n for n in self.s["guides"]}
        start = (q.get("start") or [""])[0]
        if not start:
            def first_num(n):
                m = re.search(r"(\d+)", n)
                return (int(m.group(1)) if m else 999, n)
            start = min(self.s["guides"], key=first_num) if self.s["guides"] else ""
        cur = self.resolve(start)
        chain, seen = [], set()
        while cur and cur not in seen and len(chain) < 80:
            seen.add(cur)
            lines = self.lines_of(cur)
            nx = next((re.match(r"^\[NX\s*(.*?)\]", l).group(1) for l in lines if re.match(r"^\[NX", l)), "")
            chain.append({"name": cur, "title": self.guide_title(lines), "lines": len(lines), "next": nx})
            cur = by_title.get(nx)
        return 200, {"ok": True, "count": len(chain), "route": chain}

    def r_status(self, method, q, body):
        s = self.s
        pending = [e for e in s["queue"] if e["status"] == "queued"]
        return 200, {"ok": True, "guides": len(s["guides"]), "pending": len(pending), "recent": s["results"][-10:], "reload": s["reload"],
                     "live": {"enabled": os.environ.get("WOWMENTOR_LIVE_APPLY", "1") != "0", "acked_through": s["reload"].get("live_acked", 0),
                              "waiting_for_game": s["reload"].get("last_edit_id", 0) > s["reload"].get("live_acked", 0),
                              "note": "reload.needed stays true until the game confirms the edit live (5 to 60 s); the player is only prompted if that takes 2 minutes"},
                     "bridge_age_s": round(time.time() - s["bridge_t"], 1) if s["bridge_t"] else None}

    def r_history(self, method, q, body):
        name = self.resolve((q.get("name") or [""])[0])
        return 200, {"ok": True, "name": name, "versions": self.s["versions"].get(name, [])}

    # ---------------------------------------------------------------- agent edits
    def r_ops(self, method, q, body):
        if method == "GET":
            try:
                raw = q["b"][0]
                body = json.loads(base64.urlsafe_b64decode(raw + "=" * (-len(raw) % 4)))
            except Exception as e:
                raise tugdoc.TugError(["GET /tug/ops needs ?b=<base64url JSON>: %s" % e])
        edits = body.get("edits") if isinstance(body, dict) and "edits" in body else [body]
        if not isinstance(edits, list) or not edits or not all(isinstance(e, dict) for e in edits):
            raise tugdoc.TugError(['body must be {"guide": ..., "ops": [...]} or {"edits": [that, ...]}'])
        trial, results = {}, []
        for k, e in enumerate(edits):
            name = self.resolve(e.get("guide", ""))
            if "restore" in e:
                if str(e["restore"]) not in [v["id"] for v in self.s["versions"].get(name, [])] + ["orig"]:
                    raise tugdoc.TugError(["edit %d: restore %r is not a known version (see `wowui tug history`)" % (k, e["restore"])])
                results.append((name, None, {"restore": str(e["restore"])}, e.get("note", ""), ["restore " + str(e["restore"])], [], None, None))
                continue
            text = trial.get(name, self.s["guides"][name]["text"])
            try:
                out, summary, warns, new = tugdoc.apply_to_text(text, e.get("ops"))
            except tugdoc.TugError as err:
                raise tugdoc.TugError(["edit %d (%s): %s" % (k, name, m) for m in err.errors])
            old = tugdoc.split_file(text)[1]
            trial[name] = out
            imp = tugdoc.impact(old, tugdoc.split_file(out)[1])
            results.append((name, e["ops"], None, e.get("note", ""), summary, warns + ([imp["warning"]] if imp.get("warning") else []), tugdoc.context(None, summary, new, old), imp))
        replies = []
        for name, ops, restore, note, summary, warns, ctx, *rest in results:
            self.s["seq"] += 1
            entry = {"id": self.s["seq"], "guide": name, "ops": ops, "restore": restore, "note": str(note)[:200], "t": time.time(), "status": "queued", "summary": summary}
            self.s["queue"].append(entry)
            if name in trial:
                self.s["guides"][name]["text"] = trial[name]
                self.s["guides"][name]["hash"] = tugdoc.sha(trial[name])
            replies.append({"id": entry["id"], "guide": name, "summary": summary, "warnings": warns, "preview": ctx, "tick_impact": rest[0] if rest else None})
        self.s["queue"] = self.s["queue"][-200:]
        self.save()
        return 200, {"ok": True, "queued": replies, "note": "applied to the guide file within a few seconds; the player then gets a /reload prompt"}

    # ---------------------------------------------------------------- new guides
    def r_create(self, method, q, body):
        """Create a brand-new guide modelled on an existing one (same pack, same wrapper). Body: {"name": "Alliance/36-37 X",
        "like": <an existing guide>, "text": <steps, one per line>, "after": <optional guide whose [NX] should point at the new
        one; the new guide then points at that guide's old next guide>, "note": ...}. The bridge writes the file, lists it in the
        pack's .toc, and the running game registers it live; the .toc line is what loads it at the next full game start."""
        if method == "GET":
            try:
                raw = q["b"][0]
                body = json.loads(base64.urlsafe_b64decode(raw + "=" * (-len(raw) % 4)))
            except Exception as e:
                raise tugdoc.TugError(["GET /tug/create needs ?b=<base64url JSON>: %s" % e])
        if not isinstance(body, dict):
            raise tugdoc.TugError(['body must be {"name": ..., "like": ..., "text": ...}'])
        name = tugdoc.check_new_name(body.get("name"))
        failed = {e["guide"] for e in self.s["queue"] if e.get("create") and e["status"] == "failed"}
        if any((k.lower() == name.lower() or k.lower() == name.lower() + ".lua") and k not in failed for k in self.s["guides"]):
            raise tugdoc.TugError(["a guide named %r already exists (edit it with `wowui tug replace` or pick another name)" % name])
        like = self.resolve(body.get("like", ""))
        after = self.resolve(body["after"]) if body.get("after") else None
        next_title = None
        relink = None
        if body.get("next"):
            nt = body["next"]
            if not isinstance(nt, str) or len(nt) > 80 or "[" in nt or "]" in nt or "\n" in nt:
                raise tugdoc.TugError(["next: the title of the guide that follows, e.g. \"32-33 Stranglethorn Vale\""])
            next_title = nt.strip() or None
        if after:
            after_lines = self.lines_of(after)
            if next_title is None:
                next_title = next((re.match(r"^\[NX\s*(.*?)\]", l).group(1) for l in after_lines if re.match(r"^\[NX", l)), None) or None
            if any(re.match(r"^\[NX", l) for l in after_lines):
                relink = [{"op": "replace", "match": "[NX", "expect": "[NX", "text": "[NX%s]" % name.split("/")[-1]}]
            else:                                   # the guide had no next guide yet: add the [NX] line right after its [N] header
                relink = [{"op": "insert", "after_match": "[N%s]" % self.guide_title(after_lines), "text": "[NX%s]" % name.split("/")[-1]}]
        if next_title and next_title == name.split("/")[-1]:
            raise tugdoc.TugError(["the new guide would point at itself: %r is also the guide that already follows --after; give the guide that should follow it with --next" % next_title])
        if after:
            try:
                relinked, _, _, _ = tugdoc.apply_to_text(self.s["guides"][after]["text"], relink)
            except tugdoc.TugError as err:
                raise tugdoc.TugError(["after %s: %s" % (after, m) for m in err.errors])
        text, lines = tugdoc.build_new_file(self.s["guides"][like]["text"], name, body.get("text"), next_title)
        note = str(body.get("note", ""))[:200]
        self.s["seq"] += 1
        entry = {"id": self.s["seq"], "guide": name, "ops": None, "restore": None, "create": {"like": like, "text": text},
                 "note": note, "t": time.time(), "status": "queued", "summary": ["created guide %s (%d lines) modelled on %s" % (name, len(lines), like)]}
        self.s["queue"].append(entry)
        self.s["guides"][name] = {"text": text, "hash": tugdoc.sha(text), "t": time.time()}
        replies = [{"id": entry["id"], "guide": name, "summary": entry["summary"], "warnings": [], "lines": len(lines)}]
        if after:
            self.s["seq"] += 1
            e2 = {"id": self.s["seq"], "guide": after, "ops": relink, "restore": None, "note": ("link to new guide: " + note)[:200], "t": time.time(),
                  "status": "queued", "summary": ["[NX] of %s now points at %s" % (after, name.split("/")[-1])],
                  "needs": entry["id"], "undo": self.s["guides"][after]["text"]}
            self.s["queue"].append(e2)
            self.s["guides"][after] = {"text": relinked, "hash": tugdoc.sha(relinked), "t": time.time()}
            replies.append({"id": e2["id"], "guide": after, "summary": e2["summary"], "warnings": []})
        self.s["queue"] = self.s["queue"][-200:]
        self.save()
        return 200, {"ok": True, "queued": replies, "note": "the new guide file is written and listed in the pack's .toc within a few seconds and registered in the running game; "
                     "it is loaded by the game itself at the next full game start (not /reload)"}

    # ---------------------------------------------------------------- bridge
    def r_file(self, method, q, body):
        self.s["bridge_t"] = time.time()
        name, text = body.get("name"), body.get("text")
        if not isinstance(name, str) or not isinstance(text, str) or len(text) > 200_000:
            raise tugdoc.TugError(["name and text required"])
        self.s["guides"][name] = {"text": text, "hash": tugdoc.sha(text), "t": time.time()}
        if isinstance(body.get("versions"), list):
            self.s["versions"][name] = body["versions"][-30:]
        self.s["sync_t"] = time.time()
        self.save()
        return 200, {"ok": True}

    def r_pending(self, method, q, body):
        self.s["bridge_t"] = time.time()
        self._maybe_notice()
        return 200, {"ok": True, "queue": [{k: v for k, v in e.items() if k != "undo"} for e in self.s["queue"] if e["status"] == "queued"][:20]}

    def r_applied(self, method, q, body):
        self.s["bridge_t"] = time.time()
        eid = body.get("id")
        entry = next((e for e in self.s["queue"] if e["id"] == eid), None)
        if not entry:
            raise tugdoc.TugError(["unknown edit id"])
        ok = bool(body.get("ok"))
        entry["status"] = "applied" if ok else "failed"
        if ok:
            entry.pop("undo", None)
        entry["errors"] = body.get("errors", [])
        entry["done"] = time.time()
        self.s["results"].append({"id": eid, "guide": entry["guide"], "ok": ok, "note": entry["note"], "summary": entry["summary"][:4], "errors": entry["errors"][:3], "t": time.time()})
        self.s["results"] = self.s["results"][-40:]
        if isinstance(body.get("text"), str):
            self.s["guides"][entry["guide"]] = {"text": body["text"], "hash": tugdoc.sha(body["text"]), "t": time.time()}
        if isinstance(body.get("versions"), list):
            self.s["versions"][entry["guide"]] = body["versions"][-30:]
        if ok:
            r = self.s["reload"]
            line = "%s: %s" % (entry["guide"].split("/")[-1][:30], entry["note"] or "; ".join(entry["summary"][:2]))
            if not r["needed"]:
                r.update(needed=True, edits=[], boot=body.get("boot"), since=time.time())
            r["edits"] = (r["edits"] + [line[:90]])[-6:]
            if entry.get("create"):
                r["created"] = (r.get("created", []) + [entry["guide"].split("/")[-1][:40]])[-5:]
            r["last_edit_id"] = max(r.get("last_edit_id", 0), eid)
            self._live(eid, entry["guide"], body.get("text"))
            # Wait until the agent has gone quiet (one prompt per batch of edits), but never longer than MAX_WAIT after the first edit:
            # a long revamp must not hide the prompt for the whole run. Raised even when the game is closed: the bridge clears it at the
            # first live boot, so a player who starts the game later is not left with a stale prompt.
            now = time.time()
            live = os.environ.get("WOWMENTOR_LIVE_APPLY", "1") != "0"
            quiet = float(os.environ.get("WOWMENTOR_RELOAD_QUIET_S") or (120 if live else 45))     # live apply confirms in 5 to 60 s: the prompt is only the fallback
            r["notify_due"] = min(now + quiet, (r.get("since") or now) + float(os.environ.get("WOWMENTOR_RELOAD_MAX_WAIT_S", "300")))
            self._maybe_notice()
        else:
            if entry.get("create") and entry["guide"] in self.s["guides"] and self.s["guides"][entry["guide"]].get("hash") == tugdoc.sha(entry["create"]["text"]):
                del self.s["guides"][entry["guide"]]            # the file was never written: do not keep a phantom guide in the cache
            if isinstance(entry.get("undo"), str) and entry["guide"] in self.s["guides"]:
                self.s["guides"][entry["guide"]] = {"text": entry["undo"], "hash": tugdoc.sha(entry["undo"]), "t": time.time()}   # a skipped re-link: back to the real text
            entry.pop("undo", None)
            self.overlay([{"op": "toast", "title": "Guide edit failed", "text": ("; ".join(entry["errors"])[:160] or "unknown error"), "level": "bad"}])
        self.save()
        return 200, {"ok": True}

    def _live(self, eid, name, text):
        """Hand the edited guide to the addon so Guidelime picks it up in the running game: no /reload. If the game does not confirm it
        (older addon, Guidelime changed, game closed), the usual reload prompt appears after the quiet period."""
        if os.environ.get("WOWMENTOR_LIVE_APPLY", "1") == "0" or not isinstance(text, str):
            return
        try:
            pre, lines, suf, eol = tugdoc.split_file(text)
            m = re.search(r',\s*"([^"]*)"\s*\)\s*$', suf)
            if not m:
                return
            self.overlay([{"op": "guide_live", "id": eid, "name": name, "group": m.group(1), "text": eol.join(lines) + eol}])
        except Exception:
            return

    def r_live(self, method, q, body):
        """The bridge saw the addon confirm it registered edits up to `id`: nothing to reload."""
        self.s["bridge_t"] = time.time()
        eid = body.get("id") if isinstance(body, dict) else None
        if not isinstance(eid, int):
            raise tugdoc.TugError(["id (an edit id) required"])
        r = self.s["reload"]
        self.s["reload"]["live_acked"] = max(self.s["reload"].get("live_acked", 0), eid)
        self.overlay([{"op": "guide_live_clear", "upto": eid}])
        if r.get("needed") and eid >= r.get("last_edit_id", 0):
            r.update(needed=False, edits=[], created=[], since=0, notify_due=None, notified=False)
            self.overlay([{"op": "remove", "panel": "tug-reload"}], panel_exists="tug-reload")
        self.save()
        return 200, {"ok": True}

    def _maybe_notice(self):
        r = self.s["reload"]
        due = r.get("notify_due")
        if not r.get("needed") or not due or time.time() < due:
            return
        if any(e["status"] in ("queued", "applying") for e in self.s["queue"]):
            r["notify_due"] = time.time() + 5       # more edits are on the way: keep waiting
            return
        first = not r.get("notified")
        r["notify_due"], r["notified"] = None, True
        self._notice(first)

    def _notice(self, first=True):
        r = self.s["reload"]
        text = "\n".join(r["edits"])
        self.overlay([
            {"op": "panel", "id": "tug-reload", "title": "Guide changed: type /reload", "anchor": "TOP", "x": 0, "y": -190, "w": 380,
             "accent": "orange", "bgAlpha": 0.7, "collapsible": False, "draggable": True, "visibility": {"combat": "dim", "mouseover": True},
             "children": [
                 {"type": "callout", "level": "warn", "text": "Your mentor edited the leveling guide (%d change(s)). Type /reload when you are out of combat to load it." % len(r["edits"])},
                 {"type": "text", "muted": True, "size": 11, "text": text[:600]}] +
                ([{"type": "text", "size": 11, "text": "New guide: %s. It is in Guidelime's list after the reload; the game loads it by itself from the next full start (a /reload does not re-read the pack's file list)." % ", ".join(r["created"])[:200]}] if r.get("created") else [])},
        ] + ([{"op": "toast", "text": "Guide edited: type /reload to load the changes", "level": "warn", "sound": "ping", "ttl": 10}] if first else []))

    def r_reloaded(self, method, q, body):
        self.s["bridge_t"] = time.time()
        r = self.s["reload"]
        if r["needed"]:
            r.update(needed=False, edits=[], created=[], since=0, notify_due=None, notified=False)
            self.overlay([{"op": "remove", "panel": "tug-reload"}, {"op": "toast", "text": "Guide reloaded", "level": "good", "ttl": 4}], panel_exists="tug-reload")
            self.save()
        return 200, {"ok": True}
