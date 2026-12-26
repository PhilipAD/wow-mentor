#!/usr/bin/env python3
"""wowui: control the in-game mentor overlay of a World of Warcraft client from the command line.

Designed for AI agents: every command prints one JSON object on stdout and exits 0 on success; on failure it
prints {"ok": false, "errors": [...]} on stderr and exits 1. `wowui guide` explains the model, `wowui schema`
lists every field, `wowui example` prints a full set of ops. Python 3 standard library only.

Connection (first match wins): --url, $WOWUI_URL, or the config of WoW Mentor on this Mac (~/.config/wowmentor/config.json).
  WOWUI_URL=https://<your-link>/ui/<secret>      (from `wowmentor links`)
"""
import argparse, base64, json, os, re, sys, time, urllib.parse, urllib.request, urllib.error, random, uuid

BUDGET = 5100   # bytes of JSON per GET request (the {"ops","opId"} wrapper adds ~90); the public zone blocks POST bodies and caps URL length
RETRIES = 3     # attempts per ops request; retries reuse the same opId, so the server never applies them twice


# ---------------------------------------------------------------- connection
def load_env():
    """WoW Mentor's own config on this machine (empty if the agent runs elsewhere and uses $WOWUI_URL)."""
    import json as _json
    home = os.path.abspath(os.path.expanduser(os.environ.get("WOWMENTOR_HOME", "~/.config/wowmentor")))
    try:
        with open(os.path.join(home, "config.json"), encoding="utf-8") as f:
            d = _json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def base_url(args):
    if args.url:
        return args.url.rstrip("/")
    if os.environ.get("WOWUI_URL"):
        return os.environ["WOWUI_URL"].rstrip("/")
    env = load_env()
    if env.get("ui_secret"):
        try:
            port = int(env.get("port", 8095))
        except (TypeError, ValueError):
            port = 8095
        root = (env.get("server_url") or "").strip().rstrip("/") or "http://127.0.0.1:%d" % port
        return "%s/ui/%s" % (root, env["ui_secret"])
    fail(["no endpoint: set WOWUI_URL=https://<your-link>/ui/<secret> (see `wowmentor links`) or pass --url"])


def fail(errors, code=1):
    print(json.dumps({"ok": False, "errors": errors}), file=sys.stderr)
    sys.exit(code)


def redact(url):
    """The URL without its query and without the secret path segments (/ui/<secret>, /<read-token>), for error messages and logs."""
    url = url.split("?")[0]
    url = re.sub(r"/ui/[^/]+", "/ui/<secret>", url)
    return re.sub(r"/[0-9a-fA-F]{16,}(?=/|$)", "/<token>", url)


_direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def _open(req, timeout):
    """Loopback is reached directly: a system proxy (VPN, debugging proxy) must not see the secret in the URL or swallow the call."""
    host = urllib.parse.urlparse(req.full_url).hostname or ""
    if host in ("127.0.0.1", "localhost", "::1"):
        return _direct.open(req, timeout=timeout)
    return urllib.request.urlopen(req, timeout=timeout)


def http(url, data=None, timeout=20, tries=1):
    """(status, body). With tries > 1, network errors and 5xx answers are retried with a short growing pause; callers that retry
    must send something idempotent (ops carry an opId)."""
    last = None
    for attempt in range(max(1, tries)):
        if attempt:
            time.sleep(min(4, 0.5 * (2 ** attempt)))
        req = urllib.request.Request(url, data=data, method="POST" if data is not None else "GET",
                                     headers={"Content-Type": "application/json", "User-Agent": "wowui/1.0"})
        try:
            with _open(req, timeout) as r:
                return r.status, r.read()
        except urllib.error.HTTPError as e:
            try:
                body = e.read()
            finally:
                e.close()
            if e.code >= 500 and attempt + 1 < tries:
                last = "HTTP %d" % e.code
                continue
            return e.code, body
        except OSError as e:
            last = e
            if attempt + 1 >= tries:
                break
    fail(["cannot reach %s: %s" % (redact(url), last if isinstance(last, str) else type(last).__name__)])


def nocache():
    return "t=%d%d" % (time.time() * 1000, random.randint(0, 999))


def get_json(base, route):
    code, body = http("%s/%s%s%s" % (base, route, "&" if "?" in route else "?", nocache()))
    try:
        return code, json.loads(body)
    except ValueError:
        return code, {"raw": body.decode("utf-8", "replace")[:300]}


def is_local(base):
    host = urllib.parse.urlparse(base).hostname or ""
    return host in ("127.0.0.1", "localhost", "::1")


def enc(ops):
    return base64.urlsafe_b64encode(json.dumps(ops, separators=(",", ":")).encode()).decode().rstrip("=")


def size(o):
    return len(json.dumps(o, separators=(",", ":")))


def split_ops(ops):
    """Break ops into groups that fit one GET. Oversized panel ops become a bare panel op plus child ops."""
    out = []
    for op in ops:
        if size(op) <= BUDGET:
            out.append(op)
        elif op.get("op") == "panel" and op.get("children"):
            head = {k: v for k, v in op.items() if k != "children"}
            head["children"] = []
            out.append(head)
            for c in op["children"]:
                if size(c) > BUDGET:
                    fail(["a single component is %d bytes; the public endpoint takes about %d per request. Shorten it." % (size(c), BUDGET)])
                out.append({"op": "child", "panel": op["id"], "component": c})
        elif op.get("op") == "set":
            d = op.get("doc", op)
            out.append({"op": "reset"})
            if d.get("theme"):
                out.append(dict(d["theme"], op="theme"))
            for p in d.get("panels", []):
                out.extend(split_ops([dict(p, op="panel")]))
            for w in d.get("waypoints", []):
                out.append(dict(w, op="waypoint"))
        else:
            fail(["an op is %d bytes; the public endpoint takes about %d per request. Shorten it." % (size(op), BUDGET)])
    return out


def wrap(ops, opid, partial):
    body = {"ops": ops, "opId": opid}
    if partial:
        body["partial"] = True
    return body


def send(base, ops, opid=None, partial=False):
    """Send ops. Every request carries an opId (uuid per invocation by default): a retry after a lost reply is answered by the
    server from memory instead of being applied twice. partial=True applies the valid ops and reports the rest in `rejected`."""
    if isinstance(ops, dict):
        ops = [ops]
    opid = opid or uuid.uuid4().hex
    if is_local(base):
        code, body = http(base + "/ops", json.dumps(wrap(ops, opid, partial)).encode(), tries=RETRIES)
        try:
            return code, json.loads(body)
        except ValueError:
            fail(["unexpected reply (HTTP %d): %s" % (code, body.decode("utf-8", "replace")[:120])])
    groups, cur = [], []
    for op in split_ops(ops):
        if cur and size(cur + [op]) > BUDGET:
            groups.append(cur); cur = []
        cur.append(op)
    if cur:
        groups.append(cur)
    last = (200, {"ok": True})
    for n, g in enumerate(groups):
        gid = opid if len(groups) == 1 else "%s-%d" % (opid, n)
        code, body = http("%s/ops?b=%s" % (base, enc(wrap(g, gid, partial))), tries=RETRIES)
        try:
            res = json.loads(body)
        except ValueError:
            fail(["unexpected reply (blocked by the edge?): " + body.decode("utf-8", "replace")[:120]])
        if code != 200 or not res.get("ok"):
            res["applied_requests"] = n
            return code, res
        last = (code, res)
    if len(groups) > 1:
        last[1]["requests"] = len(groups)
    return last


def run(args, ops):
    code, res = send(base_url(args), ops, getattr(args, "op_id", None), getattr(args, "partial", False))
    if code != 200 or not res.get("ok"):
        fail(res.get("errors") or [json.dumps(res)])
    print(json.dumps(res))


# ---------------------------------------------------------------- op builders
STYLE = {  # CLI flag -> (panel field, type)
    "title": ("title", str), "subtitle": ("subtitle", str), "anchor": ("anchor", str), "x": ("x", float), "y": ("y", float),
    "w": ("w", float), "max_h": ("maxH", float), "scale": ("scale", float), "alpha": ("alpha", float), "bg": ("bg", str),
    "bg_alpha": ("bgAlpha", float), "border": ("border", str), "border_alpha": ("borderAlpha", float), "accent": ("accent", str),
    "font_size": ("fontSize", float), "font": ("font", str), "padding": ("padding", float), "gap": ("gap", float), "ttl": ("ttl", float),
}


def add_style_flags(p):
    for flag, (field, typ) in STYLE.items():
        p.add_argument("--" + flag.replace("_", "-"), type=typ, dest="s_" + flag)
    p.add_argument("--collapsed", action="store_true", default=None)
    p.add_argument("--expanded", action="store_true")
    p.add_argument("--no-header", action="store_true")
    p.add_argument("--click-through", action="store_true", help="no mouse interaction at all (checklists cannot be ticked)")
    p.add_argument("--pin", action="store_true", help="never dim or hide in combat")
    p.add_argument("--combat", choices=["show", "dim", "hide"])
    p.add_argument("--dim", type=float, help="alpha multiplier while dimmed in combat (default 0.3)")
    p.add_argument("--idle-fade", type=float, help="seconds without change before the panel fades")
    p.add_argument("--idle-alpha", type=float)
    p.add_argument("--no-mouseover", action="store_true")
    p.add_argument("--hide-mounted", action="store_true")
    p.add_argument("--hide-instance", action="store_true")
    p.add_argument("--min-level", type=int)
    p.add_argument("--max-level", type=int)
    p.add_argument("--extra", help="JSON object of extra panel fields (see `wowui schema`)")


def style_fields(a):
    out = {}
    for flag, (field, typ) in STYLE.items():
        v = getattr(a, "s_" + flag, None)
        if v is not None:
            out[field] = v
    if a.collapsed:
        out["collapsed"] = True
    if a.expanded:
        out["collapsed"] = False
    if a.no_header:
        out["header"] = False
    if a.click_through:
        out["interactive"] = False
    if a.pin:
        out["pin"] = True
    vis = {}
    if a.combat:
        vis["combat"] = a.combat
    if a.dim is not None:
        vis["dim"] = a.dim
    if a.idle_fade is not None:
        vis["idleFade"] = a.idle_fade
    if a.idle_alpha is not None:
        vis["idleAlpha"] = a.idle_alpha
    if a.no_mouseover:
        vis["mouseover"] = False
    if a.hide_mounted:
        vis["hideWhenMounted"] = True
    if a.hide_instance:
        vis["hideInInstance"] = True
    if a.min_level is not None:
        vis["minLevel"] = a.min_level
    if a.max_level is not None:
        vis["maxLevel"] = a.max_level
    if vis:
        out["visibility"] = vis
    if a.extra:
        try:
            out.update(json.loads(a.extra))
        except ValueError as e:
            fail(["--extra is not valid JSON: %s" % e])
    return out


def parse_task(spec, idx):
    """'Text' | 'id::Text' | 'id::Text::note' | '!Text' (high priority) | '~Text' (medium)."""
    prio = None
    if spec[:1] in ("!", "~"):                      # marker before the whole spec: '!id::Text' or '!Text'
        prio, spec = ("high" if spec[0] == "!" else "med"), spec[1:]
    parts = spec.split("::")
    it = {}
    if len(parts) >= 2:
        it["id"], it["text"] = parts[0], parts[1]
        if len(parts) >= 3:
            it["note"] = parts[2]
    else:
        it["text"] = parts[0]
        it["id"] = "t%d" % (idx + 1)
    if it["text"].startswith("!"):
        it["text"], prio = it["text"][1:], "high"
    elif it["text"].startswith("~"):
        it["text"], prio = it["text"][1:], "med"
    if prio:
        it["priority"] = prio
    return it


def cmd_panel(a):
    op = {"op": "panel", "id": a.id}
    op.update(style_fields(a))
    run(a, op)


def cmd_plan(a):
    kids = []
    if a.intro:
        kids.append({"type": "text", "text": a.intro, "muted": True})
    if a.progress:
        kids.append({"type": "progress", "bind": a.progress, "label": a.progress.upper()})
    kids.append({"type": "checklist", "id": "tasks", "items": [parse_task(t, i) for i, t in enumerate(a.task)]})
    if a.callout:
        kids.append({"type": "callout", "level": a.level, "text": a.callout})
    op = {"op": "panel", "id": a.id, "children": kids}
    op.update(style_fields(a))
    op.setdefault("title", a.id.title())
    run(a, op)


def current_doc(a):
    code, res = get_json(base_url(a), "state")
    if code != 200:
        fail(["could not read state: %s" % json.dumps(res)[:200]])
    return res["doc"]


def cmd_add_task(a):
    doc = current_doc(a)
    panel = next((p for p in doc["panels"] if p["id"] == a.panel), None)
    if not panel:
        fail(["panel %r does not exist" % a.panel])
    cl = next((c for c in panel.get("children", []) if c.get("type") == "checklist" and (a.checklist is None or c.get("id") == a.checklist)), None)
    if not cl:
        fail(["panel %r has no checklist; create one with `wowui plan`" % a.panel])
    item = parse_task(a.text, len(cl["items"]))
    if a.id:
        item["id"] = a.id
    if a.note:
        item["note"] = a.note
    if a.priority:
        item["priority"] = a.priority
    cl["items"] = [i for i in cl["items"] if i["id"] != item["id"]] + [item]
    if "id" not in cl:
        cl["id"] = "tasks"
    run(a, {"op": "child", "panel": a.panel, "component": cl})


def cmd_text(a):
    c = {"type": "text", "text": a.text}
    if a.id:
        c["id"] = a.id
    if a.muted:
        c["muted"] = True
    if a.color:
        c["color"] = a.color
    if a.size:
        c["size"] = a.size
    run(a, {"op": "child", "panel": a.panel, "component": c})


def cmd_progress(a):
    c = {"type": "progress"}
    if a.bind:
        c["bind"] = a.bind
    if a.value is not None:
        c["value"] = a.value
    if a.max is not None:
        c["max"] = a.max
    if a.label:
        c["label"] = a.label
    if a.id:
        c["id"] = a.id
    if a.color:
        c["fill"] = a.color
    run(a, {"op": "child", "panel": a.panel, "component": c})


def cmd_callout(a):
    c = {"type": "callout", "text": a.text, "level": a.level}
    if a.title:
        c["title"] = a.title
    if a.id:
        c["id"] = a.id
    run(a, {"op": "child", "panel": a.panel, "component": c})


def cmd_component(a):
    try:
        c = json.loads(a.json)
    except ValueError as e:
        fail(["component JSON invalid: %s" % e])
    op = {"op": "child", "panel": a.panel, "component": c}
    if a.after:
        op["after"] = a.after
    run(a, op)


def cmd_check(a):
    run(a, {"op": "check", "panel": a.panel, "item": a.item, "done": not a.undo})


def cmd_remove(a):
    op = {"op": "remove", "panel": a.panel}
    if a.child:
        op["child"] = a.child
    if a.item:
        op["item"] = a.item
    run(a, op)


def cmd_toast(a):
    op = {"op": "toast", "text": a.text, "level": a.level}
    for k in ("title", "sound", "ttl"):
        if getattr(a, k) is not None:
            op[k] = getattr(a, k)
    run(a, op)


def cmd_say(a):
    run(a, {"op": "action", "name": "chat", "text": a.text, **({"sound": a.sound} if a.sound else {})})


def cmd_waypoint(a):
    if a.clear:
        run(a, {"op": "remove", "waypoint": a.id} if a.id else {"op": "waypoint_clear"})
        return
    if not a.id or a.map is None or a.x is None or a.y is None:
        fail(["waypoint needs ID --map <uiMapID> --x <0-100> --y <0-100> (or --clear [ID])"])
    op = {"op": "waypoint", "id": a.id, "map": a.map, "x": a.x, "y": a.y, "track": a.track}
    if a.title:
        op["title"] = a.title
    if a.quest:
        op["quest"] = a.quest
    run(a, op)


def cmd_action(a):
    op = {"op": "action", "name": a.name}
    if a.name == "ui" or getattr(a, "cmd", None) in ("restore", "rescue", "unstack"):
        op["name"] = "ui"
    for k in ("text", "sound", "quest", "cmd", "guide", "step", "panel"):
        if getattr(a, k, None) is not None:
            op[k] = getattr(a, k)
    if getattr(a, "on", None) is not None:
        op["on"] = a.on == "true"
    run(a, op)


def cmd_step(a):
    """Skip or complete ONE guide step by number (Guidelime keeps the mark by step number and text)."""
    text = tug_get(a, "show", name=a.guide, **{"from": a.n, "to": a.n})["text"]
    m = re.match(r"\s*(\d+)\s+(.*)", text.splitlines()[0]) if text.strip() else None
    if not m or int(m.group(1)) != a.n:
        fail(["no step %d in %s" % (a.n, a.guide)])
    run(a, {"op": "action", "name": "guidelime", "cmd": "skip_step" if a.what == "skip" else "complete_step", "step": a.n, "text": m.group(2)[:300]})


def cmd_mark(a):
    if a.clear:
        run(a, {"op": "mark", "clear": True})
    elif a.remove:
        run(a, {"op": "mark", "id": a.id, "remove": True})
    else:
        op = {"op": "mark", "id": a.id, "icon": a.icon}
        if a.name:
            op["name"] = a.name
        if a.npc:
            op["npc"] = a.npc
        if a.text:
            op["text"] = a.text
        run(a, op)


def _quest_units(a, qid, kind, cache):
    """Names and npc ids a quest tag points at: QA = giver, QT = turn-in, QC = what to kill (or what drops the item)."""
    if qid not in cache:
        code, res = get_json(base_url(a), "db/quest?" + urllib.parse.urlencode({"id": qid}))
        cache[qid] = (res.get("quests") or [None])[0] if code == 200 and res.get("ok", True) else None
    q = cache[qid]
    out = []
    if not q:
        return out
    if kind == "QA":
        out = [(n["id"], n["name"], "quest") for n in (q.get("startedBy") or {}).get("npcs", [])]
    elif kind == "QT":
        out = [(n["id"], n["name"], "turnin") for n in (q.get("finishedBy") or {}).get("npcs", [])]
    elif kind == "QC":
        obj = q.get("objectives") or {}
        kills = (obj.get("kill or talk") or []) + (obj.get("npc") or []) + (obj.get("kill") or [])
        out = [(n.get("id"), n.get("name"), "skull") for n in kills if n.get("name")]
        for it in obj.get("item", []):
            code, res = get_json(base_url(a), "db/item?" + urllib.parse.urlencode({"id": it["id"]}))
            item = (res.get("items") or [res])[0] if code == 200 else {}
            out += [(n.get("id"), n.get("name"), "skull") for n in (item.get("droppedBy") or [])[:4] if n.get("name")]
    return out


def cmd_marks_auto(a):
    """Mark the units the next guide steps are about (givers, turn-ins, kill targets) so they get an icon as soon as they come into view."""
    feed = read_feed(a)
    require_fresh(feed, ["GUIDES"])
    require_fresh(feed, ["GUIDES_DONE"])
    st = live_guide_state(feed)
    guide = a.guide or tug_name_for_title(a, st["title"])
    if not guide:
        fail(["could not tell the current guide; pass --guide"])
    first = live_open_line(a, guide, st, feed)
    if not first:
        fail(["the guide has no unresolved steps"])
    text = tug_get(a, "show", name=guide, **{"from": first, "to": first + max(1, a.steps) - 1})["text"]
    cache, seen, ops = {}, set(), []
    qlog = _quest_log(feed)
    for ln in text.splitlines():
        m = re.match(r"\s*(\d+)\s+(.*)", ln)
        if not m:
            continue
        for kind, qid in re.findall(r"\[(QA|QC|QT)(\d+)", m.group(2)):
            q = int(qid)      # skip what he has already done: accepted, finished or handed in
            if (kind == "QA" and (q in st["completed"] or q in qlog)) or (kind == "QC" and (q in st["completed"] or (q in qlog and qlog[q][0] == "COMPLETE"))) or (kind == "QT" and q in st["completed"]):
                continue
            for nid, name, icon in _quest_units(a, int(qid), kind, cache):
                key = (nid or name, icon)
                if key in seen or len(ops) >= 28:
                    continue
                seen.add(key)
                op = {"op": "mark", "id": "g%d" % (len(ops) + 1), "icon": icon, "name": name, "text": "%s %s" % (kind, qid)}
                if nid:
                    op["npc"] = nid
                ops.append(op)
        for name in re.findall(r"\[TAR\s*([^\]]+)\]", m.group(2)):
            name = name.strip()
            if ("t", name) not in seen and len(ops) < 28:
                seen.add(("t", name))
                ops.append({"op": "mark", "id": "g%d" % (len(ops) + 1), "icon": "skull", "name": name, "text": "target"})
    if not ops:
        print("# no units found in steps %d-%d of %s" % (first, first + a.steps - 1, guide))
        return
    print("# marking %d units from %s steps %d-%d: %s" % (len(ops), guide, first, first + a.steps - 1, ", ".join("%s(%s)" % (o["name"], o["icon"]) for o in ops)))
    run(a, [{"op": "mark", "clear": True}] + ops)


def cmd_sync(a):
    """Catch Guidelime's position up with where the player really is. Guidelime's own step is its first unresolved step; the live step is
    worked out from the quest log. Steps in between are skipped (marked skipped, never completed). If every step of the loaded guide is
    done, or none is about a quest he holds, recommend the nearby guide that holds his quests and switch to it live."""
    feed = read_feed(a)
    require_fresh(feed, ["GUIDES", "QUESTS"])
    require_fresh(feed, ["GUIDES_DONE"])
    st = live_guide_state(feed)
    guide = tug_name_for_title(a, st["title"]) if st["title"] else None
    if not guide:
        fail(["no Guidelime guide is loaded, or the GUIDES section is missing"])
    log = _quest_log(feed)
    gfirst = first_open_line(a, guide, st["resolved"])
    live = live_open_line(a, guide, st, feed) if gfirst else None
    has_tag = False
    if gfirst:
        for ln in tug_get(a, "show", name=guide, **{"from": gfirst})["text"].splitlines():
            m = re.match(r"\s*(\d+)\s+(.*)", ln)
            if m and any(int(q) in log for k, q in re.findall(r"\[(QA|QC|QT)(\d+)", m.group(2))):
                has_tag = True
                break
    if not gfirst or not has_tag:
        route = tug_get(a, "route", start=guide)["route"]
        names = [r if isinstance(r, str) else r.get("name") for r in route][:7]
        best = None
        for g in names:
            if g == guide:
                continue
            hits = {int(q) for q in re.findall(r"\[Q[ACT](\d+)", tug_get(a, "show", name=g)["text"])} & set(log)
            if hits and (best is None or len(hits) > best[1]):
                best = (g, len(hits))
        if not best:
            print("# no step ahead, and no nearby guide, is about a quest in his log: nothing to sync")
            return
        print("# the loaded guide has no open step about a quest he holds, but %s holds %d of his %d logged quests" % (best[0], best[1], len(log)))
        if not a.apply:
            print("# dry run: add --apply to switch Guidelime to it live (no /reload)")
            return
        run(a, [{"op": "action", "name": "guidelime", "cmd": "open_guide", "guide": best[0]}])
        return
    print("# Guidelime's own next step is line %d; the live step (from the quest log) is line %s" % (gfirst, live))
    skip = (live or gfirst) - gfirst
    if skip <= 0:
        print("# aligned: nothing to skip")
        return
    print("# %d step(s) between them would be skipped (marked skipped, not completed)" % skip)
    if not a.apply:
        print("# dry run: add --apply to send `skip_to %d`" % live)
        return
    if skip > a.max_skip:
        fail(["refusing to skip %d steps (limit %d): check `wowui tug show` and raise --max-skip if you are sure" % (skip, a.max_skip)])
    run(a, {"op": "action", "name": "guidelime", "cmd": "skip_to", "step": live})


def cmd_theme(a):
    op = {"op": "theme"}
    for flag, field, typ in (("accent", "accent", str), ("bg", "bg", str), ("bg_alpha", "bgAlpha", float), ("border", "border", str),
                             ("border_alpha", "borderAlpha", float), ("text", "text", str), ("muted", "muted", str), ("good", "good", str),
                             ("warn", "warn", str), ("bad", "bad", str), ("font", "font", str), ("size", "size", float),
                             ("padding", "padding", float), ("gap", "gap", float)):
        v = getattr(a, flag, None)
        if v is not None:
            op[field] = v
    if a.shadow is not None:
        op["shadow"] = a.shadow == "on"
    if a.outline is not None:
        op["outline"] = a.outline == "on"
    run(a, op)


def cmd_ops(a):
    raw = sys.stdin.read() if a.file in (None, "-") else open(a.file, encoding="utf-8").read()
    try:
        ops = json.loads(raw)
    except ValueError as e:
        fail(["input is not valid JSON: %s" % e])
    run(a, ops)


def cmd_simple(op):
    return lambda a: run(a, {"op": op})


def cmd_state(a):
    base = base_url(a)
    code, res = get_json(base, "state")
    if code != 200:
        fail(["state request failed: %s" % json.dumps(res)[:200]])
    doc, game = res["doc"], res.get("game", {})
    out = {
        "ok": True, "rev": doc["rev"], "applied_rev": game.get("rev_applied"), "in_sync": game.get("rev_applied") == doc["rev"],
        "game_report_age_s": res.get("game_age_s"), "panels": [p["id"] for p in doc["panels"]], "waypoints": [w["id"] for w in doc["waypoints"]],
        "game": {k: v for k, v in game.items() if k not in ("lines", "t")}, "ui_state": game.get("lines", []),
    }
    print(json.dumps(out, indent=None if a.compact else 2))


def cmd_doc(a):
    code, res = get_json(base_url(a), "state")
    print(json.dumps(res.get("doc", res), indent=2))


def cmd_schema(a):
    code, res = get_json(base_url(a), "schema")
    print(json.dumps(res, indent=2))


def cmd_guide(a):
    code, body = http("%s/guide?%s" % (base_url(a), nocache()))
    sys.stdout.write(body.decode("utf-8", "replace"))


def cmd_example(a):
    code, res = get_json(base_url(a), "schema")
    print(json.dumps(res.get("example", res), indent=2))


def cmd_demo(a):
    code, res = get_json(base_url(a), "schema")
    run(a, res["example"])


def cmd_feed(a):
    base = base_url(a)
    tok = os.environ.get("WOWUI_READ_TOKEN") or load_env().get("read_token")
    if not tok:
        fail(["set WOWUI_READ_TOKEN to the token in your private feed link (wowmentor links) to read the game feed"])
    root = base.split("/ui/")[0]
    code, body = http("%s/%s?%s" % (root, tok, nocache()))
    sys.stdout.write(body.decode("utf-8", "replace"))


def cmd_combat(a):
    """Read WoWCombatLog*.txt: fights, rotation model, advice. --watch keeps reading and tells the coach after each fight."""
    from . import combatlog as C
    if a.status:
        return combat_status(a, C)
    if a.watch:
        return combat_watch(a, C)
    paths = [a.file] if a.file else C.newest_logs(a.files)
    if not paths:
        fail(["no combat log found. Turn on /combatlog in game (the addon does it at login), fight something, and retry; or pass --file"])
    rep = C.report(paths, me=a.me, last=a.last, kind=a.kind)
    if a.brief:
        rep = {"ok": True, "advice": rep["advice"], "fights": [{k: f[k] for k in ("kind", "seconds", "dps", "damage", "active_pct", "dot_uptime", "kills", "deaths", "taken")} for f in rep["fights"]]}
    elif not a.model:
        rep.pop("rotation", None)
    print(json.dumps(rep))


def combat_home():
    d = os.path.join(os.path.expanduser("~"), ".wowmentor", "coach")
    os.makedirs(d, exist_ok=True)
    return d


def combat_write(C, fights, path_latest, path_hist, new):
    """Readable copy of what the watcher knows: newest fights, advice, model summary; plus an append-only history."""
    rot = C.rotation(fights[-30:])
    tips = C.advice(fights[-10:], rot)
    L = ["# Combat review (updated %s)" % time.strftime("%Y-%m-%d %H:%M:%S"), "", "## Advice"] + ["- " + t for t in tips] if tips else ["# Combat review", "", "No advice yet."]
    L += ["", "## Last fights"]
    for f in fights[-10:][::-1]:
        top = ", ".join("%s %d%%" % (x["spell"], round(x["share"] * 100)) for x in f["spells"][:3])
        L.append("- %s %ds %d DPS (active %d%%, mana used %d, taken %d%s) %s" % (f["kind"], f["seconds"], f["dps"], f["active_pct"], f["mana_spent"], f["taken"], ", DIED" if f["deaths"] else "", top))
    if rot.get("ok"):
        L += ["", "## Model (best policy by targets and fight length, DPS)"]
        for sc in rot["scenarios"]:
            L.append("- %d target(s), %ds: %s %.0f" % (sc["targets"], sc["seconds"], sc["best"], sc["best_dps"]))
        if rot.get("missing"):
            L.append("- not modelled yet (cast them once in a log): " + ", ".join(rot["missing"]))
    with open(path_latest, "w", encoding="utf-8") as fh:
        fh.write("\n".join(L) + "\n")
    with open(path_hist, "a", encoding="utf-8") as fh:
        for f in new:
            fh.write(json.dumps({k: f[k] for k in ("start", "seconds", "kind", "dps", "damage", "active_pct", "dot_uptime", "taken", "deaths", "kills")}) + "\n")


def no_source(t):
    return re.sub(r"\s*\((?:Wowhead|wowfdb|wowcamp|Blizzard|Warcraft)[^\n]*\)$", "", t or "")


def fight_fixes(C, f, rot=None):
    """Up to three short fixes for one fight, most important first. Each is one short line."""
    out = []
    if f["deaths"]:
        if f["kind"] == "pvp":
            from . import combatknow as K
            m = K.MATCHUPS.get(K.class_from_spells(f.get("enemy_spells", [])) or "")
            out.append("You died. Next time: %s." % m[1] if m else "You died. Fear early and keep distance.")
        else:
            out.append("You died. Fear one mob early, use the Healthstone before half health.")
    ticking = {x["spell"] for x in f["spells"] if x["ticks"]}
    low = sorted(((v, k) for k, v in f["dot_uptime"].items() if k in ticking and v < 0.85 and not k.startswith(C.CHANNELS)), key=lambda x: x[0])
    if low and f["seconds"] >= 12:
        out.append("%s was up only %d%%. Recast it just before it ends." % (low[0][1], round(low[0][0] * 100)))
    if f["active_pct"] < 85 and f["seconds"] >= 10:
        out.append("Idle %.0fs. Queue the next spell sooner." % f["idle_s"])
    if f["seconds"] >= 25 and f["kind"] in ("pack1", "pack2", "boss") and not C.curses_cast(f):
        out.append("No curse cast. Curse of Weakness (20 mana) on hard hitters, Tongues on casters.")
    n = {"pack1": 1, "pack2": 2, "pack3": 3, "pack4": 4}.get(f["kind"])
    if rot and rot.get("ok") and n and f["casts"] >= 3 and f["dps"] >= 5:
        near = min((sc for sc in rot["scenarios"] if sc["targets"] == n), key=lambda sc: abs(sc["seconds"] - f["seconds"]), default=None)
        if near and 0.6 <= near["seconds"] / f["seconds"] <= 1.6 and near["best_dps"] > f["dps"] * 1.12:
            how = {"filler": "Only your main damage spell", "dots1": "DoTs on one target, then Shadow Bolt", "dotsall": "DoTs on every target, then Shadow Bolt"}[near["best"]]
            if near["best_dps"] <= f["dps"] * 2:          # a bigger gap is more likely the model being generous than a real gain: give the order, not a number
                out.append("%s: about %.0f DPS (you did %.0f)." % (how, near["best_dps"], f["dps"]))
            else:
                out.append("Order to use: %s." % how[0].lower() + how[1:] if False else "Order to use: %s." % (how[0].lower() + how[1:]))
    if n == 1 and f["seconds"] < 12 and any(x["spell"] in ("Bane of Agony", "Siphon Life") and x["casts"] for x in f["spells"]):
        out.append("Short fight: skip Bane of Agony and Siphon Life.")
    if n and n >= 3 and f["seconds"] <= 25 and not any(x["spell"] in ("Hellfire", "Rain of Fire") and x["casts"] for x in f["spells"]):
        out.append("3 or more that die fast: Hellfire or Rain of Fire.")
    return out[:3]


def fight_page(C, f, rot=None):
    """One page of the fight review, laid out in short lines: numbers, damage, DoTs, then what to do better."""
    kind = f["kind"].replace("pack", "pack of ").replace("pvp", "PvP")
    foe = ""
    if f["kind"] == "pvp":
        from . import combatknow as K
        cls = K.class_from_spells(f.get("enemy_spells", []))
        who = next((x["name"] for x in f["targets"] if x.get("player")), None)
        foe = " vs %s" % (cls or (who.split("-")[0] if who else "a player"))
    elif f["targets"]:
        foe = " vs " + f["targets"][0]["name"]
    title = "%s %s%s" % (time.strftime("%H:%M", time.localtime(f["start"])), kind, foe)
    H = "[c=#f5c518]%s[/c]"
    L = ["%d DPS   %ds   cast %d%%   took %d%s" % (f["dps"], f["seconds"], f["active_pct"], f["taken"], "   [c=#ff5a36]died[/c]" if f["deaths"] else "")]
    dmg = [x for x in f["spells"] if x["damage"]][:4]
    if dmg:
        L.append(H % "Damage")
        L += ["  %s %d%%" % (x["spell"].replace("Pet: ", "Pet "), round(x["share"] * 100)) for x in dmg]
    ticking = {x["spell"] for x in f["spells"] if x["ticks"]}
    up = [(k, v) for k, v in f["dot_uptime"].items() if k in ticking]
    if up:
        L.append(H % "DoTs up")
        L += ["  %s %d%%" % (k, round(v * 100)) for k, v in up[:4]]
    fixes = fight_fixes(C, f, rot)
    L.append(H % "Do better")
    L += ["  %d. %s" % (i, x) for i, x in enumerate(fixes, 1)] if fixes else ["  Clean fight. Nothing to fix."]
    return {"title": title, "text": "\n".join(L)[:690]}


PAGER_MAX, PAGER_BYTES = 80, 12000      # the overlay document has a size limit, so the panel holds the newest fights that fit; the file keeps all


def fight_pages_store(C, fights, rot=None, path=None):
    """Every fight ever reviewed is kept in fight-pages.jsonl (one line each, keyed by its start time). Returns the newest pages that
    fit the overlay, newest first."""
    path = path or os.path.join(combat_home(), "fight-pages.jsonl")
    known = {}
    try:
        with open(path, encoding="utf-8") as fh:
            for ln in fh:
                try:
                    r = json.loads(ln)
                    known[r["start"]] = r
                except (ValueError, KeyError):
                    pass
    except OSError:
        pass
    new = []
    for f in fights:
        key = round(f["start"], 1)
        if key not in known:
            pg = fight_page(C, f, rot)
            known[key] = {"start": key, "title": pg["title"], "text": pg["text"]}
            new.append(known[key])
    if new:
        try:
            with open(path, "a", encoding="utf-8") as fh:
                for r in new:
                    fh.write(json.dumps(r) + "\n")
        except OSError:
            pass
    out, size = [], 0
    for key in sorted(known, reverse=True)[:PAGER_MAX]:
        r = known[key]
        size += len(r["title"]) + len(r["text"]) + 30
        if size > PAGER_BYTES:
            break
        day = time.strftime("%d %b ", time.localtime(r["start"])) if time.time() - r["start"] > 20 * 3600 else ""
        out.append({"title": day + r["title"], "text": r["text"]})
    return out


def combat_panel_ops(C, fights):
    """Text-only updates for the `fights` panel (created once, then only its content changes, so wherever the player puts it stays)."""
    rot = C.rotation(fights[-30:]) if fights else {"ok": False}
    by = {}
    for f in fights[-30:]:
        by.setdefault(f["kind"], []).append(f["dps"])
    avg = ", ".join("%s %d" % (k.replace("pack", "pack "), round(sum(v) / len(v))) for k, v in sorted(by.items())) or "none yet"
    ops = [{"op": "child", "panel": "fights", "component": {"id": "avg", "type": "text", "muted": True, "text": "Average DPS: " + avg}}]
    if fights:
        pages = fight_pages_store(C, fights, rot)
        ops.append({"op": "child", "panel": "fights", "component": {"id": "last", "type": "pager", "pages": pages}})
    else:
        ops.append({"op": "child", "panel": "fights", "component": {"id": "last", "type": "text", "text": "No fights logged yet. Fight something with /combatlog on."}})
    pats = C.patterns(fights)
    if pats:
        ops.append({"op": "child", "panel": "fights", "component": {"id": "patterns", "type": "callout", "level": "tip", "title": "Patterns over %d fights" % len(fights),
                                                                  "text": "\n".join("%d. %s" % (i, p) for i, p in enumerate(pats, 1))}})
    ops.append({"op": "remove", "panel": "fights", "child": "tip"})
    ops.append({"op": "remove", "panel": "fights", "child": "ref"})
    return ops


def combat_status(a, C):
    d = combat_home()
    hb = os.path.join(d, "combat-heartbeat")
    age = round(time.time() - os.path.getmtime(hb)) if os.path.exists(hb) else None
    logs = C.newest_logs(1)
    print(json.dumps({"ok": age is not None and age < 120, "watcher_heartbeat_age_s": age, "log": os.path.basename(logs[0]) if logs else None,
                      "log_bytes": os.path.getsize(logs[0]) if logs else 0, "reference_updated": __import__("wowmentor.agent.combatknow", fromlist=["x"]).UPDATED, "reference_age_days": __import__("wowmentor.agent.combatknow", fromlist=["x"]).days_old(),
                      "latest": os.path.join(d, "combat-latest.md"), "history": os.path.join(d, "combat-history.jsonl")}))


def combat_watch(a, C):
    """Poll the newest log; after each finished fight say one line to the coach inbox (--coach) and print it."""
    seen, last_sig, last_file, again, first, first_panel = 0, None, None, False, True, True
    rank_since = None
    home = combat_home()
    try:
        ev_since = get_ok(a, "events?limit=1")["last_eid"]
    except SystemExit:
        ev_since = None
    while True:
        if wait_for_local_game():
            try:
                ev_since = get_ok(a, "events?limit=1")["last_eid"]      # skip what happened while the other computer was playing
            except SystemExit:
                pass
        # live deaths: the addon reports a death within seconds, the log file only minutes later
        try:
            if ev_since is not None:
                res = get_ok(a, events_route(argparse.Namespace(types="death", limit=20, wait=None), ev_since))
                ev_since = res.get("next", ev_since)
                for e in res.get("events", []):
                    if (e.get("data") or {}).get("selftest"):
                        with open(os.path.join(home, "selftest-death"), "w") as fh:
                            fh.write(str(time.time()))
                        continue
                    txt = C.death_text(e.get("data") or {})
                    print(txt, flush=True)
                    ops = [{"op": "child", "panel": "fights", "component": {"id": "death", "type": "callout", "level": "bad", "title": "Last death", "text": txt}}]
                    if a.coach:
                        ops.append({"op": "coach", "text": txt[:390], "chat": True, "toast": False})
                    send(base_url(a), ops, None, True)
        except SystemExit:
            pass
        except Exception as e:
            print(json.dumps({"death_watch_error": type(e).__name__}), flush=True)
        # the group's damage ranking after each fight, and how long he stood idle: both come from the addon as events
        try:
            if ev_since is not None:
                res = get_ok(a, events_route(argparse.Namespace(types="meter_rank,idle_episode,instance_entered,instance_left", limit=40, wait=None), rank_since if rank_since is not None else ev_since))
                rank_since = res.get("next", rank_since)
                for e in res.get("events", []):
                    d = e.get("data") or {}
                    if e.get("type") == "meter_rank":
                        with open(os.path.join(home, "rank.jsonl"), "a", encoding="utf-8") as fh:
                            fh.write(json.dumps(dict(d, t=e.get("t"))) + "\n")
                        if a.coach and d.get("of", 0) >= 2:
                            send(base_url(a), {"op": "coach", "text": rank_line(d)[:390], "chat": True, "toast": False}, None)
                        try:                                 # the three numbers he steers by, on the Fights window
                            from . import insights as INS3
                            tt = INS3.targets_text(load_ranks())
                            if tt:
                                send(base_url(a), [{"op": "child", "panel": "fights", "component": {"id": "targets", "type": "callout", "level": "tip", "title": "Your targets (last 10 group fights)", "text": tt}}], None, True)
                        except SystemExit:
                            pass
                    elif e.get("type") == "instance_entered":
                        with open(os.path.join(home, "instance.json"), "w", encoding="utf-8") as fh:
                            json.dump({"t": e.get("t"), "zone": d.get("zone")}, fh)
                    elif e.get("type") == "instance_left":
                        from . import insights as INS2
                        try:
                            with open(os.path.join(home, "instance.json"), encoding="utf-8") as fh:
                                ent = json.load(fh)
                        except (OSError, ValueError):
                            ent = {"t": (e.get("t") or time.time()) - 3 * 3600, "zone": d.get("zone")}
                        rep = INS2.dungeon_report(load_ranks(), ent.get("t") or 0, e.get("t") or time.time(), d.get("zone") or ent.get("zone"))
                        if rep and a.coach:
                            send(base_url(a), {"op": "coach", "text": rep[:390], "chat": True, "toast": False}, None)
                    elif e.get("type") == "idle_episode":
                        with open(os.path.join(home, "idle.jsonl"), "a", encoding="utf-8") as fh:
                            fh.write(json.dumps({"t": e.get("t"), "secs": d.get("secs")}) + "\n")
        except SystemExit:
            pass
        except Exception as e:
            print(json.dumps({"rank_watch_error": type(e).__name__}), flush=True)
        try:
            with open(os.path.join(home, "combat-heartbeat"), "w") as fh:
                fh.write(str(int(time.time())))
        except OSError:
            pass
        cur = C.newest_logs(1)
        sig = (cur[0], os.path.getsize(cur[0])) if cur else None
        if cur and cur[0] != last_file:
            seen, last_file = 0, cur[0]
        if cur and (sig != last_sig or again):
            last_sig = sig
            res = C.analyse(C.read_lines(cur), me=a.me)
            fights = [f for f in res["fights"] if time.time() - (f["start"] + f["seconds"]) > C.GAP + 2]
            again = len(res["fights"]) > len(fights)
            if first and not a.replay:
                seen, first = len(fights), False
            for f in fights[seen:]:
                tips = C.advice([f])
                line = "%s %ds: %d DPS%s%s" % (f["kind"], f["seconds"], f["dps"], " | " + no_source(tips[0]) if tips else " | clean", " | died" if f["deaths"] else "")
                print(line, flush=True)
                if a.coach and f["seconds"] >= 6:
                    send(base_url(a), {"op": "coach", "text": line[:200], "chat": True, "toast": False}, None)      # chat = the Mentor tab, so it is seen even when the Coach panel is a hidden tab
            if a.panel and (len(fights) > seen or first_panel):
                try:
                    send(base_url(a), combat_panel_ops(C, res["fights"]), None, True)
                except SystemExit:
                    pass
                first_panel = False
            if len(fights) > seen:
                try:
                    insights_refresh(a, C, fights, panel=a.panel)
                except Exception as e:
                    print(json.dumps({"insights_error": type(e).__name__}), flush=True)
            if len(fights) > seen:
                combat_write(C, res["fights"], os.path.join(home, "combat-latest.md"), os.path.join(home, "combat-history.jsonl"), fights[seen:])
            seen = len(fights)
        time.sleep(a.every)


def cmd_points(a):
    """Next talent point and next Legacy point, from the live feed. --panel keeps the overlay panel `points` (text only) current; --watch repeats."""
    from . import points as PT
    home = os.path.join(os.path.expanduser("~"), ".wowmentor", "coach")
    lpath = os.path.join(home, "legacy-state.json")
    st = PT.load_legacy(lpath)
    changed = False
    if a.legacy_free is not None:
        st["free"], changed = a.legacy_free, True
    for item in a.legacy_spent or []:
        k, _, v = item.partition("=")
        st["spent"][k.strip()], changed = int(v or 0), True
    if changed:
        PT.save_legacy(lpath, st)
    last = None
    while True:
        if a.watch:
            wait_for_local_game()
            try:
                feed = read_feed(a)
            except SystemExit:                        # feed unreachable (tunnel or Tailscale down): keep watching, do not exit
                time.sleep(a.every)
                continue
        else:
            feed = read_feed(a)
        if a.watch:                                   # once a minute while playing: the XP and gold series for `wowui insights`
            try:
                from . import progress as PG
                PG.record(PG.sample(lambda n: feed_section(feed, n)), os.path.join(home, "progress.jsonl"))
            except Exception:
                pass
        lines = PT.compose(feed_section(feed, "TALENTS_TRAITS"), feed_section(feed, "PROFESSIONS"), PT.load_legacy(lpath))
        if lines != last:
            if a.panel:
                ops = [{"op": "child", "panel": "points", "component": {"id": k, "type": "text", "muted": k == "then", "text": v}} for k, v in lines.items() if v]
                if not lines.get("then"):
                    ops.append({"op": "remove", "panel": "points", "child": "then"})
                try:
                    send(base_url(a), ops, None, True)
                except SystemExit:
                    pass
            last = lines
        if not a.watch:
            print(json.dumps({"ok": True, "lines": lines, "legacy": PT.load_legacy(lpath)}))
            return
        time.sleep(a.every)


def _self(a_args):
    import subprocess
    r = subprocess.run([sys.argv[0]] + list(a_args), capture_output=True, text=True, timeout=120)
    return r.stdout


def cmd_incidents(a):
    from . import guard as G
    since = time.time() - a.hours * 3600 if a.hours else 0
    print(json.dumps({"ok": True, "incidents": G.read_incidents(since, a.limit)}))


def guard_once(a, G, state):
    """One pass: new addon_error events, dead services. Returns the incidents written."""
    out = []
    res = get_ok(a, events_route(argparse.Namespace(types="addon_error", limit=50, wait=None), state.get("since")))
    state["since"] = res.get("next", state.get("since"))
    for e in res.get("events", []):
        d = e.get("data") or {}
        text = d.get("text") or ""
        action = ""
        title = G.guide_title_from_error(text)
        if title and d.get("source") == "guidelime":
            cands = []
            for path in G.find_guides(_self(["tug", "list"]), title):
                try:
                    vs = json.loads(_self(["tug", "history", path])).get("versions", [])
                except ValueError:
                    continue
                cands.append((path, G.newest_edit(vs)))
            try:
                last = json.loads(_self(["tug", "status"])).get("reload", {}).get("last_edit_id")
            except ValueError:
                last = None
            pick = G.pick_revert(cands, last)
            hour = [t for t in state.setdefault("reverts", []) if time.time() - t < 3600]
            state["reverts"] = hour
            if pick and len(hour) < G.MAX_REVERTS_PER_HOUR:
                r = _self(["tug", "restore", pick[0], str(pick[1]), "--note", "guard: guide failed to parse after edit %d, undone" % pick[1]])
                hour.append(time.time())
                action = "undid edit %d on %s" % (pick[1], pick[0])
                send(base_url(a), {"op": "coach", "text": "A guide error was caught (%s). I undid my last edit to %s: reload to apply." % (text[:80], pick[0].split("/")[-1]), "chat": False, "toast": False}, None)
            else:
                action = "no safe automatic fix; the mentor will look at it"
        else:
            action = "recorded"
        out.append(G.incident("addon_error", text, action, {"source": d.get("source"), "eid": e.get("eid")}))
    # services
    st = sync_status()
    if st.get("age_s") is not None and (st["age_s"] > 1800 or not st.get("ok")) and time.time() - state.get("sync_said", 0) > 3600:
        state["sync_said"] = time.time()
        out.append(G.incident("sync_problem", "two-Mac sync: %s (last run %s min ago)" % (st.get("note"), st["age_s"] // 60), "recorded; it retries every 5 minutes"))
    if sys.platform == "darwin":
        import subprocess
        txt = subprocess.run(["launchctl", "list"], capture_output=True, text=True).stdout
        for label in G.dead_services(txt):
            subprocess.run(["launchctl", "kickstart", "-k", "gui/%d/%s" % (os.getuid(), label)], capture_output=True)
            out.append(G.incident("service_down", label, "restarted"))
    return out


def cmd_guard(a):
    from . import guard as G
    state = {"since": None}
    if state["since"] is None:
        state["since"] = get_ok(a, "events?limit=1")["last_eid"]
    while True:
        if a.watch and wait_for_local_game():
            try:
                state["since"] = get_ok(a, "events?limit=1")["last_eid"]
            except SystemExit:
                pass
        try:
            for r in guard_once(a, G, state):
                print(json.dumps(r), flush=True)
        except SystemExit:
            pass
        except Exception as e:
            print(json.dumps({"guard_error": type(e).__name__}), flush=True)
        if not a.watch:
            return
        time.sleep(a.every)


def context_refresh(a, why="manual", note_zone=None):
    """Rebuild the zone-dependent overlay text from the live feed and the Forever database (text only, positions untouched)."""
    from . import context as X, points as PT
    feed = read_feed(a)
    fast = feed_section(feed, "FAST")
    zone, mapid = X.zone_of(fast), X.map_of(fast)
    if not zone:
        return {"ok": False, "why": why, "errors": ["no zone in the feed yet"]}
    m = re.search(r"\blevel=(\d+)", feed_section(feed, "SUMMARY") or "")
    level = int(m.group(1)) if m else None
    def js(args):
        try:
            return json.loads(_self(args))
        except ValueError:
            return {}
    squares, rares = js(["db", "squares"]), js(["db", "rares"])
    stops = X.parse_route(_self(["route"]))
    skills = PT.parse_skills(feed_section(feed, "PROFESSIONS"))
    ops = [{"op": "panel", "id": "here", "title": "Kill and collect here: %s" % zone}]
    ops += [{"op": "child", "panel": "here", "component": c} for c in X.here_components(zone, squares, rares, level, stops, mapid)]
    ops.append({"op": "child", "panel": "playbook", "component": {"id": "l3", "type": "text", "text": X.now_line(stops, mapid)}})
    ops.append({"op": "child", "panel": "next", "component": {"id": "tasks", "type": "checklist", "items": X.next_tasks(stops, mapid)}})
    for cid, txt in X.gear_lines(feed_section(feed, "EQUIPMENT")).items():
        ops.append({"op": "child", "panel": "gear", "component": {"id": cid, "type": "text", "text": txt}})
    doc = js(["doc"])
    doc = doc.get("doc", doc)
    for p in doc.get("panels", []):
        if p.get("id") == "crafts":
            for c in p.get("children", []):
                if c.get("text"):
                    new = X.refresh_skills(c["text"], skills)
                    if new != c["text"]:
                        ops.append({"op": "child", "panel": "crafts", "component": dict(c, text=new)})
    # PvP panel and the auction house panel (created once at a default place; after that only their text changes)
    try:
        from . import addons as AD, combatknow as K
        have = set(p.get("id") for p in doc.get("panels", []))
        live = X.live_addons(feed_section(feed, "ADDONS"))
        if "pvp" not in have:
            ops.append({"op": "panel", "id": "pvp", "title": "PvP", "anchor": "LEFT", "x": 20, "y": 60, "w": 280, "bgAlpha": 0.35, "accent": "#f5c518", "fontSize": 12, "visibility": {"combat": "dim", "idleFade": 40}})
        tipf = lambda cls: (lambda m: ("%s: %s" % (m[1], m[2])) if m else None)(K.MATCHUPS.get(cls))
        mrp = re.search(r"\brank_points=(\d+)", feed_section(feed, "PVP_LOG") or "")
        if mrp:
            live.setdefault("warledger", {})["rank_points"] = mrp.group(1)
        ops += [{"op": "child", "panel": "pvp", "component": c} for c in X.pvp_components(live, AD.pvp(), tipf, level)]
        if "ah" not in have:
            ops.append({"op": "panel", "id": "ah", "title": "At the auction house", "anchor": "TOP", "x": 0, "y": -110, "w": 380, "bgAlpha": 0.7, "accent": "#ff5a36", "fontSize": 13, "pin": True, "visibility": {"window": "auction"}})
        craft = []
        for p in doc.get("panels", []):
            if p.get("id") == "squares":
                stack = list(p.get("children", []))
                while stack:
                    c = stack.pop(0)
                    if isinstance(c, dict):
                        if "AH mats" in (c.get("text") or ""):
                            craft.append(re.sub(r" \(.*?\)", "", c["text"]))
                        stack += [x for x in (c.get("children") or []) if isinstance(x, dict)]
        cj_t = max([X._n(live.get("craftersjournal", {}).get("scan_t"))] + [int(sc.get("time") or 0) for sc in ((AD.load_sv("CraftersJournal").get("CraftersJournalDB") or {}).get("scans") or {}).values() if isinstance(sc, dict)])
        auc = (AD.prices()["sources"].get("Auctionator") or {}).get("age_s")
        ops += [{"op": "child", "panel": "ah", "component": c} for c in X.ah_components(time.time(), cj_t, auc, craft)]
    except Exception as e:
        print(json.dumps({"context_panels_error": "%s: %s" % (type(e).__name__, str(e)[:120])}), flush=True)
    try:
        send(base_url(a), ops, None, True)
    except SystemExit:
        return {"ok": False, "why": why, "errors": ["could not send the overlay update"]}
    _self(["marks-auto"])
    # quests in the log that no guide hands in: tell the mentor (once each) so the step gets added in the right place
    try:
        from . import guard as G
        seenp = os.path.join(G.HOME, "guide-gaps.json")
        try:
            with open(seenp, encoding="utf-8") as fh:
                seen = set(json.load(fh))
        except (OSError, ValueError):
            seen = set()
        from . import combatlog as CL
        covered = X.turnin_ids_from_files([os.path.join(os.path.dirname(d), "Interface", "AddOns") for d in CL.log_dirs()])
        if covered:
            for qid, name, done in X.guide_gaps(X.log_quests(feed_section(feed, "QUESTS")), covered):
                if qid not in seen:
                    seen.add(qid)
                    G.incident("guide_gap", "%s (#%d%s) is in the quest log but no guide hands it in" % (name, qid, ", complete" if done else ""),
                               "mentor: add the turn-in step to the right guide next session", {"quest": qid})
            with open(seenp, "w", encoding="utf-8") as fh:
                json.dump(sorted(seen), fh)
    except Exception:
        pass
    try:
        from . import guard as G0
        with open(os.path.join(G0.HOME, "context-last.json"), "w", encoding="utf-8") as fh:
            json.dump({"t": time.time(), "why": why, "zone": zone, "ops": len(ops)}, fh)
    except OSError:
        pass
    if note_zone:
        from . import guard as G
        G.incident("zone_entered", zone, "overlay refreshed; mentor: re-research this zone (Wowhead, hotfixes) next session", {"map": mapid})
    return {"ok": True, "why": why, "zone": zone, "ops": len(ops)}


def cmd_context(a):
    """Refresh the zone-dependent panels now, or with --watch whenever the zone, the quest log or the level changes (and every 10 min)."""
    if not a.watch:
        print(json.dumps(context_refresh(a)))
        return
    since = get_ok(a, "events?limit=1")["last_eid"]
    last_zone, due, last_full = None, 0.0, 0.0
    from . import addons as AD, guard as GD
    sv_seen = AD.newest_sv_mtime()
    def addons_changed():
        """Addon data reached disk (a /reload or logout): rewrite the digest and warn once a day when prices are stale."""
        try:
            os.makedirs(GD.HOME, exist_ok=True)
            with open(os.path.join(GD.HOME, "addons-digest.md"), "w", encoding="utf-8") as fh:
                fh.write(AD.digest())
            pr = AD.prices()
            fresh = len([1 for v in pr["items"].values() if v["age_s"] < 3 * 86400])
            mark = os.path.join(GD.HOME, "price-nudge")
            if fresh < 500 and (not os.path.exists(mark) or time.time() - os.path.getmtime(mark) > 86400):
                open(mark, "w").close()
                send(base_url(a), {"op": "coach", "text": "Auction prices are old (%d fresh items). At the auction house run a full scan and keep the window open until it finishes, then /reload." % fresh, "chat": True, "toast": False}, None)
        except SystemExit:
            pass
        except Exception as e:
            print(json.dumps({"addons_error": type(e).__name__}), flush=True)
    addons_changed()
    trig = "zone_changed,quest_accepted,quest_turned_in,quest_complete,quest_removed,level_up,login,window_open"
    ah_said = 0.0
    print(json.dumps(context_refresh(a, "start")), flush=True)
    last_full = time.time()
    while True:
        if wait_for_local_game():
            try:
                since = get_ok(a, "events?limit=1")["last_eid"]
            except SystemExit:
                pass
        try:
            res = get_ok(a, events_route(argparse.Namespace(types=trig, limit=100, wait=None), since))
            since = res.get("next", since)
            zone_new = None
            for e in res.get("events", []):
                if e["type"] == "level_up" and not (e.get("data") or {}).get("selftest"):
                    try:
                        print(json.dumps(dict(kit_check(a, announce=True), why="level")), flush=True)
                    except (SystemExit, Exception) as ex:
                        print(json.dumps({"kit_error": type(ex).__name__}), flush=True)
                if e["type"] == "window_open":
                    if (e.get("data") or {}).get("window") == "auction" and time.time() - ah_said > 1800:
                        ah_said = time.time()
                        due = time.time() + 1          # the auction panel shows by itself; refresh its text now
                    continue
                if e["type"] == "zone_changed":
                    z = (e.get("data") or {}).get("zone")
                    if z and z != last_zone:
                        zone_new, last_zone = z, z
                        due = time.time() + 5
                else:
                    due = due or time.time() + 15
            m = AD.newest_sv_mtime()
            if m > sv_seen + 1:
                sv_seen = m
                addons_changed()
                print(json.dumps({"addons": "data changed on disk, digest rewritten"}), flush=True)
                try:
                    with open(os.path.join(GD.HOME, "master.md"), "w", encoding="utf-8") as fh:
                        fh.write(master_view(a))
                except (SystemExit, OSError, Exception):
                    pass
            if (due and time.time() >= due) or time.time() - last_full > 600:
                print(json.dumps(context_refresh(a, "zone" if zone_new else "events", note_zone=zone_new)), flush=True)
                due, last_full = 0.0, time.time()
        except SystemExit:
            pass
        except Exception as e:
            print(json.dumps({"context_error": type(e).__name__}), flush=True)
        time.sleep(a.every)


def cmd_addons(a):
    """Other addons as data: list (what each is for, data age), data <addon> [--path a.b.c], prices [ids or names], plan."""
    from . import addons as AD
    if a.what == "list":
        print(json.dumps({"ok": True, "note": "addon data reaches disk only at /reload or logout: age_s is how old it is", "addons": AD.inventory()}))
    elif a.what == "data":
        if not a.args:
            fail(["addons data <addon> [--path a.b.c] [--full]"])
        v = AD.dig(AD.load_sv(a.args[0]), a.path)
        print(json.dumps({"ok": v is not None, "addon": a.args[0], "path": a.path or "", "value": v if a.full else AD.shape(v, a.depth)}, default=str))
    elif a.what == "prices":
        pr = AD.prices()
        want = []
        for x in a.args:
            if x.isdigit():
                want.append((int(x), None))
            else:
                try:
                    res = json.loads(_self(["db", "item", "--name", x]))
                    want += [(it["id"], it.get("name")) for it in res.get("items", [])[:5]]
                except (ValueError, KeyError):
                    pass
        rows = []
        for iid, name in want:
            r = pr["items"].get(iid)
            rows.append(dict(r or {"min": None}, id=iid, name=name, text=AD.gold(r["min"]) if r else "no price seen"))
        print(json.dumps({"ok": True, "sources": pr["sources"], "known_items": len(pr["items"]), "prices": rows}))
    elif a.what == "plan":
        print(json.dumps(dict(AD.profession_plan(), ok=True), default=str))
    elif a.what in ("pvp", "bank", "rares", "loot"):
        fn = {"pvp": AD.pvp, "bank": AD.bank, "rares": AD.rares, "loot": AD.loot_seen}[a.what]
        print(json.dumps({"ok": True, a.what: fn()}, default=str))
    elif a.what == "digest":
        sys.stdout.write(AD.digest())
    elif a.what == "shoplist":
        if len(a.args) < 2:
            fail(["addons shoplist <list name> <item name>...  (makes an Auctionator shopping list in the game)"])
        run(a, {"op": "action", "name": "ah_list", "text": a.args[0], "items": a.args[1:]})
    else:
        fail(["addons list | data <addon> [--path] | prices <item id or name>... | plan | pvp | bank | rares | loot | digest | shoplist <name> <items>"])


def cmd_selftest(a):
    """End-to-end check of every trigger: injects harmless test events and waits for each watcher to react. Prints one row per check."""
    import subprocess, statistics
    from . import guard as G, addons as AD, points as PT, combatlog as CL
    rows = []
    def row(name, ok, detail):
        rows.append({"check": name, "ok": bool(ok), "detail": detail})
    def push(etype, data):
        ev = {"events": [{"type": etype, "t": int(time.time()), "src": "selftest:%s" % uuid.uuid4().hex[:10], "data": data}]}
        code, _ = http(base_url(a) + "/events/push", json.dumps(ev).encode(), tries=2)
        return code == 200
    def wait(fn, secs):
        t0 = time.time()
        while time.time() - t0 < secs:
            v = fn()
            if v:
                return round(time.time() - t0, 1)
            time.sleep(1)
        return None
    def mtime(name):
        p = os.path.join(G.HOME, name)
        return os.path.getmtime(p) if os.path.exists(p) else 0
    # 1 services
    if sys.platform == "darwin":
        dead = G.dead_services(subprocess.run(["launchctl", "list"], capture_output=True, text=True).stdout)
        row("services running", not dead, "all up" if not dead else "down: " + ", ".join(dead))
    # 2 the game is reporting
    try:
        st = get_ok(a, "state")
        age = st.get("game_age_s")
        row("game feed is live", age is not None and age < 30, "last report %ss ago" % age)
    except SystemExit:
        row("game feed is live", False, "server did not answer")
    # 3 transport lag of real events
    try:
        evs = get_ok(a, "events?limit=400")["events"]
        lag = [e["received_at"] - e["t"] for e in evs if e.get("boot") and e.get("received_at") and e.get("t")]
        if lag:
            row("event delay game to server", statistics.median(lag) < 15, "median %.1fs, worst %.1fs over %d events" % (statistics.median(lag), max(lag), len(lag)))
    except SystemExit:
        pass
    # 4 guard: error -> incident
    n0 = len(G.read_incidents())
    tag = "selftest %s" % uuid.uuid4().hex[:6]
    push("addon_error", {"source": "lua", "text": tag})
    d = wait(lambda: any(tag in r.get("text", "") for r in G.read_incidents()[n0 - 1 if n0 else 0:]), 60)
    row("error -> guard incident", d is not None, ("%ss" % d) if d is not None else "no incident within 60s")
    # 5 context: auction window, quest change
    for name, etype, data, secs in (("zone change -> panels refresh", "zone_changed", {"zone": "Selftest %s" % uuid.uuid4().hex[:5], "selftest": True}, 45),
                                    ("level up -> panels refresh", "level_up", {"selftest": True}, 60),
                                    ("auction window -> panels refresh", "window_open", {"window": "auction", "selftest": True}, 45),
                                    ("quest change -> panels refresh", "quest_accepted", {"quest": 0, "selftest": True}, 60)):
        m0 = mtime("context-last.json")
        time.sleep(1.1)
        push(etype, data)
        d = wait(lambda: mtime("context-last.json") > m0, secs)
        row(name, d is not None, ("%ss" % d) if d is not None else "no refresh within %ds" % secs)
    # 6 death -> fights watcher
    m0 = mtime("selftest-death")
    time.sleep(1.1)
    push("death", {"selftest": True, "killer": {"name": "selftest"}})
    d = wait(lambda: mtime("selftest-death") > m0, 40)
    row("death -> fights watcher", d is not None, ("%ss" % d) if d is not None else "not seen within 40s")
    # 7 watchers' own heartbeats and freshness
    hb = time.time() - mtime("combat-heartbeat")
    row("fight log watcher heartbeat", hb < 60, "%ds ago" % hb)
    logs = CL.newest_logs(1)
    if logs:
        row("combat log file", True, "game last wrote it %ds ago (the game writes it in bursts, so fight reviews lag by up to a few minutes)" % (time.time() - os.path.getmtime(logs[0])))
    else:
        row("combat log file", False, "none found: /combatlog is off")
    sv = AD.newest_sv_mtime()
    row("addon data -> digest", mtime("addons-digest.md") >= sv - 5, "digest written %ds after the last addon save" % (mtime("addons-digest.md") - sv))
    # 8 points panel matches the game
    try:
        feed = read_feed(a)
        want = PT.compose(feed_section(feed, "TALENTS_TRAITS"), feed_section(feed, "PROFESSIONS"), PT.load_legacy(os.path.join(G.HOME, "legacy-state.json")))
        doc = json.loads(_self(["doc"]))
        got = {c.get("id"): c.get("text") for p in doc.get("panels", []) if p.get("id") == "points" for c in p.get("children", [])}
        row("next points panel is current", got.get("talent") == want.get("talent"), got.get("talent") or "panel missing")
        ids = [p.get("id") for p in doc.get("panels", [])]
        row("live addon data in the feed", bool(feed_section(feed, "ADDONS")), "ADDONS section " + ("present" if feed_section(feed, "ADDONS") else "missing (needs /reload with the new addon)"))
        row("panels present", all(x in ids for x in ("next", "here", "fights", "points", "pvp", "ah")), ", ".join(ids))
    except SystemExit:
        row("next points panel is current", False, "could not read the feed")
    # 9 coach messages shown in game
    try:
        doc = json.loads(_self(["doc"]))
        acks = set(e["data"].get("id") for e in get_ok(a, "events?types=ack&limit=200")["events"])
        old = [m["id"] for m in doc.get("inbox", []) if time.time() - m.get("t", 0) > 120]
        miss = [i for i in old if i not in acks]
        row("coach messages shown in game", not miss, "all %d older messages acknowledged" % len(old) if not miss else "sent but never displayed (inbox panel hidden and no chat line): %s" % miss)
    except (SystemExit, ValueError, KeyError):
        pass
    # 10 has the game itself raised each event type (not just this test)? and has each in-game rule fired?
    try:
        evs = get_ok(a, "events?limit=400")["events"]
        real = {}
        for e in evs:
            if e.get("boot") and not (e.get("data") or {}).get("selftest"):
                real[e["type"]] = e["t"]
                if e["type"] == "window_open":
                    real["window_open:" + str((e.get("data") or {}).get("window"))] = e["t"]
        for et in ("login", "zone_changed", "quest_accepted", "quest_turned_in", "quest_complete", "fight", "death", "level_up", "window_open:merchant", "window_open:trainer",
                   "window_open:quest_reward", "window_open:loot", "window_open:auction", "readiness_changed", "buff_missing", "item_looted", "enemy_player", "ack", "addon_error"):
            row("game raised: " + et, et in real, ("last %d min ago" % ((time.time() - real[et]) / 60)) if et in real else "not seen from the game in the last 400 events (unproven, not broken)")
        fired = {}
        for e in get_ok(a, "events?types=rule_fired&limit=400")["events"]:
            fired[(e.get("data") or {}).get("rule")] = e["t"]
        doc = json.loads(_self(["doc"]))
        for r in doc.get("rules", []):
            rid = r.get("id")
            row("rule fired in play: %s" % rid, rid in fired, ("last %d min ago" % ((time.time() - fired[rid]) / 60)) if rid in fired else "has not fired in the stored history (its condition may simply not have happened)")
    except (SystemExit, ValueError, KeyError):
        pass
    hard = [r for r in rows if not r["ok"] and not r["check"].startswith(("game raised:", "rule fired in play:"))]
    print(json.dumps({"ok": not hard, "failed": [r["check"] for r in hard], "unproven": [r["check"] for r in rows if not r["ok"] and r not in hard], "rows": rows}, indent=1))


def master_view(a):
    """One page with everything the mentor knows right now, from the game, every addon, the guides and the watchers."""
    from . import addons as AD, points as PT, guard as G, combatlog as CL, context as X
    feed = read_feed(a)
    L = ["# Master view (%s)" % time.strftime("%Y-%m-%d %H:%M"), ""]
    sec = lambda n: feed_section(feed, n) or ""
    from . import facts as FA
    L += ["## Facts (use these, do not assume)"] + ["- %s: %s" % kv for kv in FA.compose(sec)[0]] + [""]
    summ = [l for l in sec("SUMMARY").splitlines() if l.startswith("Level ")]
    L += ["## Character", "- " + (summ[0] if summ else "unknown"), "- Zone: %s" % (X.zone_of(sec("FAST")) or "?")]
    eq = re.search(r"Equipped items:.*$", sec("EQUIPMENT"), re.M)
    if eq:
        L.append("- " + eq.group(0))
    pl = PT.compose(sec("TALENTS_TRAITS"), sec("PROFESSIONS"), PT.load_legacy(os.path.join(G.HOME, "legacy-state.json")))
    L += ["", "## Points"] + ["- " + v for v in pl.values() if v]
    g = re.search(r"current guide: (.+)$", sec("GUIDES"), re.M)
    L += ["", "## Route", "- Guide: %s" % (g.group(1) if g else "?")]
    stops = X.parse_route(_self(["route"]))
    L += ["- Next stops: " + "; ".join("%s %s (%s)" % ("hand in" if s["kind"] == "turn-in" else "do", s["name"], s["zone"]) for s in stops[:5])]
    gaps = [r["text"] for r in G.read_incidents() if r.get("kind") == "guide_gap"][-5:]
    if gaps:
        L += ["- Quests no guide hands in: " + "; ".join(x.split(" is in the quest log")[0] for x in gaps)]
    L += ["", "## Professions and gold"]
    sk = PT.parse_skills(sec("PROFESSIONS"))
    L.append("- Skills: " + ", ".join("%s %d/%d" % (k, v[0], v[1]) for k, v in sk.items() if k in ("Alchemy", "Engineering", "Cooking", "First Aid", "Fishing", "Tailoring")))
    try:
        doc = json.loads(_self(["doc"]))
    except ValueError:
        doc = {}
    for p in doc.get("panels", []):
        if p.get("id") == "squares":
            stack = list(p.get("children", []))
            while stack:
                c = stack.pop(0)
                if isinstance(c, dict):
                    if re.match(r"^[A-Z][A-Za-z ]+ \d+/\d+:", c.get("text") or ""):
                        L.append("- Next craft: " + c["text"])
                    stack += [x for x in (c.get("children") or []) if isinstance(x, dict)]
    L += ["", "## Addons (what each knows now)"] + [l for l in AD.digest().splitlines()[2:] if l.strip()]
    L += ["", "## Fights"]
    logs = CL.newest_logs(1)
    if logs:
        fights = CL.analyse(CL.read_lines(logs))["fights"]
        L.append("- %d fights in this log." % len(fights))
        L += ["- " + p for p in CL.patterns(fights)]
    L += ["", "## Problems caught (last day)"]
    inc = [r for r in G.read_incidents(time.time() - 86400) if r.get("kind") in ("addon_error", "service_down") and "selftest" not in r.get("text", "")]
    L += ["- %s: %s (%s)" % (r["kind"], r["text"][:110], r.get("action")) for r in inc[-6:]] or ["- none"]
    L += ["", "## What the mentor can change", "- Guides: wowui tug (insert, replace, delete, new). Overlay: wowui panel/component/coach/toast/rule. Arrow: wowui waypoint.",
          "- Auctionator: wowui addons shoplist. Other addons: read only (wowui addons data <addon>); their windows open with their slash commands (wowui addons list)."]
    return "\n".join(L) + "\n"


def cmd_master(a):
    txt = master_view(a)
    from . import guard as G
    try:
        with open(os.path.join(G.HOME, "master.md"), "w", encoding="utf-8") as fh:
            fh.write(txt)
    except OSError:
        pass
    sys.stdout.write(txt)


def cmd_facts(a):
    """Hard facts for planning (known flight points, hearthstone, riding, gold) and how to read every data source."""
    from . import facts as FA, guard as G
    feed = read_feed(a)
    txt = FA.render(feed, lambda n: feed_section(feed, n))
    try:
        with open(os.path.join(G.HOME, "facts.md"), "w", encoding="utf-8") as fh:
            fh.write(txt)
    except OSError:
        pass
    sys.stdout.write(txt)


def flight_warnings(a, text):
    """Flight destinations in new guide text that he has not discovered (empty when the feed cannot be read)."""
    try:
        from . import facts as FA
        feed = read_feed(a)
        fp = FA.flight_points(feed_section(feed, "FLIGHTPATHS"))
        return FA.check_text(text, fp["known"])
    except (SystemExit, Exception):
        return []


def local_game_running():
    """Is WoW running on THIS computer? The watchers act only then, so two Macs never both answer the same event."""
    if sys.platform != "darwin":
        return True
    try:
        import subprocess
        return subprocess.run(["pgrep", "-f", "World of Warcraft.app/Contents/MacOS/World of Warcraft"], capture_output=True).returncode == 0
    except Exception:
        return True


def wait_for_local_game(every=20):
    """Block while the game is not running here. Returns True if it had to wait (callers then start from a clean state)."""
    waited = False
    while not local_game_running():
        waited = True
        time.sleep(every)
    return waited


def sync_status():
    p = os.path.join(os.path.expanduser("~"), ".wowmentor", "sync-status.json")
    try:
        with open(p, encoding="utf-8") as fh:
            st = json.load(fh)
    except (OSError, ValueError):
        return {"ok": False, "note": "no sync has run on this computer yet", "age_s": None}
    st["age_s"] = int(time.time() - st.get("t", 0))
    return st


def cmd_macsync(a):
    """Two-Mac sync: when it last ran here and whether it worked (it runs by itself every 5 minutes)."""
    st = sync_status()
    st["how"] = "newest file wins both ways: mentor code, notes, guide pack, WoWFeed addon, WTF/Account. Saved data is never written into a Mac while WoW runs there."
    print(json.dumps(st))


def fight_store(C, fights=None, path=None):
    """All fights ever analysed, with their full numbers (fights.jsonl, keyed by start time). Adds `fights`, returns everything."""
    path = path or os.path.join(combat_home(), "fights.jsonl")
    known = {}
    try:
        with open(path, encoding="utf-8") as fh:
            for ln in fh:
                try:
                    r = json.loads(ln)
                    known[r["start"]] = r
                except (ValueError, KeyError):
                    pass
    except OSError:
        pass
    new, seen_new = [], set()
    for f in (fights or []):
        k = round(f["start"], 1)
        if k not in known and k not in seen_new:
            seen_new.add(k); new.append(f)
    if new:
        try:
            with open(path, "a", encoding="utf-8") as fh:
                for f in new:
                    f = dict(f, start=round(f["start"], 1))
                    known[f["start"]] = f
                    fh.write(json.dumps(f) + "\n")
        except OSError:
            pass
    return [known[k] for k in sorted(known)]


def load_ranks():
    """Every group fight the game's damage meter has shown him in (rank.jsonl, one line per fight)."""
    out = []
    try:
        with open(os.path.join(combat_home(), "rank.jsonl"), encoding="utf-8") as fh:
            for ln in fh:
                try:
                    out.append(json.loads(ln))
                except ValueError:
                    pass
    except OSError:
        pass
    return out


def rank_line(d):
    """The scorecard line after a group fight: rank, damage, how he cast, and the one thing to fix. From the addon's meter_rank event."""
    from .insights import parse_top
    es = parse_top(d.get("top"))
    best = max((e["dps"] for e in es if not e["me"]), default=0)
    order = ", ".join("%s %s %.0f" % (e["name"].split(" ")[0], e["class"].title(), e["dps"]) for e in es[:4])
    mine = d.get("dps") or 0
    secs = d.get("fight_secs") or d.get("secs") or 0
    casts, idle = d.get("casts"), d.get("idle") or 0
    cpm = round(60.0 * casts / secs) if casts is not None and secs >= 8 else None
    head = "Fight %ss: #%s of %s, %s%% of the damage, %s DPS" % (secs or "?", d.get("rank"), d.get("of"), d.get("share"), mine)
    if best and mine and best > mine:
        head += " (%d%% of the best, %.0f)" % (round(100 * mine / best), best)
    elif es and es[0]["me"]:
        head += " (you led)"
    bits = []
    if cpm is not None:
        bits.append("casts %d a minute" % cpm)
    if casts is not None and secs >= 8:
        bits.append("idle %ds" % idle)
    # the one thing to fix, most costly first (idle and cast rate are what his own fights showed matter most)
    fix = ""
    if secs >= 12 and idle >= 4 and secs and idle / float(secs) >= 0.1:
        fix = " Fix: you stood idle %ds. Cast the moment the last one lands." % idle
    elif cpm is not None and secs >= 15 and cpm < 18:
        fix = " Fix: %d casts a minute. Your DPS jumps at 22 or more." % cpm
    elif secs >= 15 and (d.get("rank") or 0) > 1 and best and mine < 0.7 * best:
        fix = " Fix: keep every DoT up, then Shadow Bolt or wand, never stand still."
    return head + ((", " + ", ".join(bits)) if bits else "") + "." + fix + " " + order


def insights_refresh(a, C, fights, panel=True):
    """Store the fights, recompute the findings, write insights.md and put the top ones on the Fights panel."""
    from . import insights as INS, kit as KT
    allf = fight_store(C, fights)
    try:
        known = set(KT.spellbook(feed_section(read_feed(a), "SKILLS"))[0]) or None
    except (SystemExit, Exception):
        known = None
    extra = []
    try:
        from . import progress as PG
        feed = read_feed(a)
        summ = feed_section(feed, "SUMMARY") or ""
        mx = re.search(r"xp=(\d+) xpmax=(\d+)", summ)
        extra = PG.findings(PG.load(os.path.join(combat_home(), "progress.jsonl")), feed_section(feed, "LEVELING") or "", None, (int(mx.group(2)) - int(mx.group(1))) if mx else None)
    except (SystemExit, Exception):
        extra = []
    ranks = load_ranks()
    txt = INS.render(allf, known=known, extra=extra, ranks=ranks)
    try:
        with open(os.path.join(combat_home(), "insights.md"), "w", encoding="utf-8") as fh:
            fh.write(txt)
    except OSError:
        pass
    try:
        combo_evolve(a, allf)
    except (SystemExit, Exception) as e:
        print(json.dumps({"evolve_error": type(e).__name__}), flush=True)
    try:
        review_refresh(a, allf, known, panel)
    except Exception as e:
        print(json.dumps({"review_error": type(e).__name__}), flush=True)
    top = [f for f in INS.findings(allf, known, extra, ranks) if f["strength"] != "none"][:3]
    if panel and top:
        body = "\n".join("%d. %s%s" % (i, f["text"], " (early: %d fights)" % f["n"] if f["strength"] == "early signal" else "") for i, f in enumerate(top, 1))
        try:
            send(base_url(a), [{"op": "child", "panel": "fights", "component": {"id": "insights", "type": "callout", "level": "good", "title": "From your own data (%d fights)" % len(allf), "text": body[:780]}}], None, True)
        except SystemExit:
            pass
    return allf, txt


def cmd_insights(a):
    """Findings measured from his own stored fights (pet, curses, Fear, pull size, damage per mana). --backfill reads every log file first."""
    from . import combatlog as C
    fights = []
    if a.backfill:
        for p in C.newest_logs(50):
            fights += C.analyse(C.read_lines([p]))["fights"]
    allf, txt = insights_refresh(a, C, fights, panel=a.panel)
    if a.json:
        from . import insights as INS
        from . import progress as PG
        print(json.dumps({"ok": True, "fights": len(allf), "findings": INS.findings(allf), "spells": INS.spell_efficiency(allf), "rates": PG.rates(PG.load(os.path.join(combat_home(), "progress.jsonl")))}))
    else:
        sys.stdout.write(txt)


def kit_check(a, announce=False):
    """Untrained spells, grimoires not bought, spells never used. Updates the playbook line; with announce, also tells the coach."""
    from . import kit as KT, addons as AD, combatlog as C
    feed = read_feed(a)
    known, ids = KT.spellbook(feed_section(feed, "SKILLS"))
    m = re.search(r"\blevel=(\d+)", feed_section(feed, "SUMMARY") or "")
    level = int(m.group(1)) if m else 1
    cls = (re.search(r"class=(\w+)", feed_section(feed, "SUMMARY") or "") or [None, "WARLOCK"])[1].title()
    try:
        train = json.loads(_self(["db", "training", "--class", cls])).get("spells", [])
    except ValueError:
        train = []
    untr = KT.untrained(train, ids, level)
    cache_p = os.path.join(combat_home(), "spell-names.json")
    try:
        with open(cache_p, encoding="utf-8") as fh:
            names = {int(k): v for k, v in json.load(fh).items()}
    except (OSError, ValueError):
        names = {}
    for s in untr:
        if s["spell"] not in names:
            try:
                w = json.loads(_self(["wh", "spell", str(s["spell"])]))
                if w.get("name"):
                    names[s["spell"]] = w["name"]
            except ValueError:
                pass
    try:
        with open(cache_p, "w", encoding="utf-8") as fh:
            json.dump(names, fh)
    except OSError:
        pass
    items = {}
    if cls == "Warlock":
        for ab in KT.PET_ABILITIES:
            try:
                for it in json.loads(_self(["db", "item", "--name", "Grimoire of " + ab])).get("items", []):
                    items[it["id"]] = it
            except ValueError:
                pass
    learned = KT.learned_ids(AD.load_sv("WhatsTraining").get("WT_LearnedPetAbilities"))
    demons = {n[len("Summon "):] for n in known if n.startswith("Summon ")}
    grims = KT.missing_grimoires(list(items.values()), learned, level, feed_section(feed, "PET"), demons)
    lines = KT.compose(untr, names, grims, KT.unused(known, fight_store(C)))
    try:
        with open(os.path.join(combat_home(), "kit.md"), "w", encoding="utf-8") as fh:
            fh.write("# Class kit check (%s)\n\n" % time.strftime("%Y-%m-%d %H:%M") + "\n".join("- " + v for v in lines.values()) + "\n")
    except OSError:
        pass
    ops = [{"op": "child", "panel": "playbook", "component": {"id": "kit", "type": "text", "text": " ".join(v for k, v in lines.items() if k != "unused")}}]
    if announce and (untr or grims):
        ops.append({"op": "coach", "text": ("New level. " + lines["train"] + " " + lines["grimoires"])[:390], "chat": True, "toast": True})
    try:
        send(base_url(a), ops, None, True)
    except SystemExit:
        pass
    return {"ok": True, "untrained": len(untr), "grimoires": len(grims), "lines": lines}


def cmd_kit(a):
    print(json.dumps(kit_check(a, announce=a.announce)))


def combo_evolve(a, fights):
    """Recompute the tuned combo rows from every stored fight; send them when they changed and say what changed and why."""
    from . import evolve as EV, combatknow as K
    rows, evidence = EV.propose(fights, K.class_from_spells)
    statep = os.path.join(combat_home(), "combo-evolution.json")
    try:
        with open(statep, encoding="utf-8") as fh:
            st = json.load(fh)
    except (OSError, ValueError):
        st = {"rows": {}, "history": []}
    cov = EV.coverage(fights, K.class_from_spells)
    trials = EV.experiments(fights, K.class_from_spells)
    for key, tr in trials.items():                      # a measured row always wins over a trial
        if key not in rows:
            rows[key] = {"seq": tr["seq"], "note": tr["note"]}
            if key not in st.get("trials", {}):
                st.setdefault("history", []).append({"t": int(time.time()), "change": "%s: trial started, %s instead of %s" % (key, " > ".join(tr["seq"][:3]), tr["usual"])})
    st["trials"] = trials
    ttk = EV.ttk_table(fights)
    acc = EV.ttk_accuracy(fights)
    changed = rows != st.get("rows")
    ttk_changed = ttk is not None and ttk != st.get("ttk")
    if changed or ttk_changed:
        op = {"op": "combos", "rows": rows}
        if ttk:
            op["ttk"] = {"names": ttk["names"], "default": ttk["default"]}
        send(base_url(a), [op], None, True)
        st["ttk"] = ttk
    st["ttk_accuracy"] = acc
    if changed:
        for key in sorted(set(rows) | set(st.get("rows", {}))):
            new, old = rows.get(key), st.get("rows", {}).get(key)
            if new != old:
                what = ("%s: now opens %s. %s" % (key, " > ".join(new["seq"][:3]), new["note"])) if new else ("%s: back to the built-in row (the tuned one is no longer clearly better)" % key)
                if new and old and new["seq"] == old["seq"] and new["note"].startswith("Trial"):
                    continue                             # only the trial counter moved: no message
                st.setdefault("history", []).append({"t": int(time.time()), "change": what})
                try:
                    send(base_url(a), {"op": "coach", "text": ("Combo updated. " + what)[:390], "chat": True, "toast": False}, None)
                except SystemExit:
                    pass
        st["rows"] = rows
    st["evidence"], st["coverage"], st["checked"] = evidence, cov, int(time.time())
    try:
        with open(statep, "w", encoding="utf-8") as fh:
            json.dump(st, fh, indent=1)
    except OSError:
        pass
    return {"rows": rows, "evidence": evidence, "coverage": cov, "changed": changed, "trials": trials, "ttk": {"default": ttk and ttk["default"], "names": ttk and len(ttk["names"]), "accuracy": acc}}


def review_refresh(a, fights, known=None, panel=True):
    """Rebuild the Combo review pages from every stored fight and put them on the `review` panel (created once, then only its text changes)."""
    from . import review as RV, combatknow as K
    rows = {}
    try:
        with open(os.path.join(combat_home(), "combo-evolution.json"), encoding="utf-8") as fh:
            st = json.load(fh)
        rows = {k: dict(v) for k, v in (st.get("rows") or {}).items()}
        for k, r in rows.items():                         # when the row went up: the newest history line about it
            r["since"] = max((h.get("t", 0) for h in st.get("history", []) if str(h.get("change", "")).startswith(k + ":")), default=time.time())
    except (OSError, ValueError):
        pass
    pgs = RV.pages(fights, K.class_from_spells, rows, known)
    if panel:
        ops = []
        try:
            code, res = get_json(base_url(a), "state")
            have = [p["id"] for p in res["doc"]["panels"]] if code == 200 else []
        except Exception:
            have = ["review"]
        if "review" not in have:
            ops.append({"op": "panel", "id": "review", "title": "Combo review", "anchor": "RIGHT", "x": -24, "y": 0, "w": 300, "children": []})
        ops.append({"op": "child", "panel": "review", "component": {"id": "sum", "type": "text", "muted": True, "text": RV.summary(pgs)}})
        if pgs:
            ops.append({"op": "child", "panel": "review", "component": {"id": "pages", "type": "pager", "pages": [{"title": p["title"], "text": p["text"]} for p in pgs]}})
        try:
            res = send(base_url(a), ops, None, True)
            res = res[1] if isinstance(res, tuple) else res
            if isinstance(res, dict) and (res.get("rejected") or not res.get("ok", True)):
                print(json.dumps({"review_rejected": res.get("rejected") or res})[:900], flush=True)
        except SystemExit:
            pass
    return pgs


def cmd_review(a):
    """Combo review: per past fight, the combo shown, what he pressed and what to change."""
    from . import combatlog as C, review as RV, kit as KT
    try:
        known = set(KT.spellbook(feed_section(read_feed(a), "SKILLS"))[0]) or None
    except (SystemExit, Exception):
        known = None
    pgs = review_refresh(a, fight_store(C), known, panel=a.panel)
    if a.json:
        print(json.dumps({"ok": True, "summary": RV.summary(pgs), "pages": pgs}))
    else:
        print(RV.summary(pgs))
        for p in pgs[: a.limit]:
            print("\n== " + p["title"] + "\n" + p["text"])


def cmd_combos(a):
    """Tuned combo rows: what the fights support, how much data each situation has, and the change history."""
    from . import combatlog as C
    res = combo_evolve(a, fight_store(C))
    try:
        with open(os.path.join(combat_home(), "combo-evolution.json"), encoding="utf-8") as fh:
            res["history"] = json.load(fh).get("history", [])[-10:]
    except (OSError, ValueError):
        pass
    print(json.dumps(dict(res, ok=True)))


def cmd_verdict(a):
    if a.clear:
        run(a, {"op": "verdict", "clear": True})
    elif a.remove:
        run(a, {"op": "verdict", "item": int(a.item), "remove": True})
    else:
        if not a.text:
            fail(["verdict needs --text 'short opinion' (or --remove / --clear)"])
        run(a, {"op": "verdict", "item": int(a.item), "text": a.text})


def cmd_watch(a):
    op = {"op": "watch"}
    if a.spells:
        op["spells"] = [int(i) for i in a.spells]
    if a.clear:
        op["items"] = []
    elif a.ids:
        op["items"] = [int(i) for i in a.ids]
    if a.add:
        op["add"] = [int(i) for i in a.add]
    if a.remove:
        op["remove"] = [int(i) for i in a.remove]
    if len(op) == 1:
        fail(["watch needs item ids, --add, --remove, --spells or --clear. Find ids with `wowui db item --name ...`"])
    run(a, op)


# ---------------------------------------------------------------- game database (Forever quests, NPCs, items; offline, from the player's Mac)
def cmd_db(a):
    route = a.dbcmd.replace("-", "_")
    params = {}
    for k in ("id", "name", "zone", "level", "tol", "like", "which", "guide", "q", "npc", "quest", "frm", "map", "quests", "items", "item"):
        v = getattr(a, k, None)
        if v is not None:
            params[k] = v
    if getattr(a, "klass", None):
        params["class"] = a.klass
    if "frm" in params:
        params["from"] = params.pop("frm")
    if getattr(a, "race", None):
        params["race"] = a.race
    if route == "rares" and "map" not in params:
        feed = read_feed(a)                     # default to where he is, at his level
        pos = _fast(feed)
        if not pos:
            fail(["no position in the feed: pass --map <uiMapId>"])
        params["map"] = pos[0]
        lv = re.search(r"\blevel=(\d+)", feed or "")
        if lv and "level" not in params:
            params["level"] = lv.group(1)
    if route == "squares" and ("map" not in params or "quests" not in params):
        feed = read_feed(a)                     # default to where he is and the quests he is still working on
        if "map" not in params:
            pos = _fast(feed)
            if not pos:
                fail(["no position in the feed: pass --map <uiMapId>"])
            params["map"] = pos[0]
        if "quests" not in params:
            params["quests"] = ",".join(str(i) for i, (st, _t) in sorted(_quest_log(feed).items()) if st == "in progress")
    q = urllib.parse.urlencode(params)
    code, res = get_json(base_url(a), "db/%s%s" % (route, "?" + q if q else ""))
    if code != 200 or not res.get("ok", True):
        fail(res.get("errors") or [json.dumps(res)[:300]])
    if getattr(a, "set", False) and route == "waypoint":
        f = res["first"]
        op = {"op": "waypoint", "id": a.wid, "map": f["uiMapId"], "x": f["x"], "y": f["y"], "title": f["title"], "track": True}
        if a.quest:
            op["quest"] = int(a.quest) if str(a.quest).isdigit() else None
            if op["quest"] is None:
                del op["quest"]
        run(a, op)
        return
    print(json.dumps(res, indent=2, ensure_ascii=False))


# ---------------------------------------------------------------- Wowhead Forever tooltips (open JSON endpoint, cached by the server)
def cmd_wh(a):
    if a.whcmd == "status":
        route = "wh/status"
    else:
        params = {"type": a.whcmd, "id": a.id}
        if a.raw:
            params["raw"] = "1"
        if a.fresh:
            params["fresh"] = "1"
        route = "wh/tooltip?" + urllib.parse.urlencode(params)
    code, res = get_json(base_url(a), route)
    if code != 200 or not res.get("ok", True):
        fail(res.get("errors") or [json.dumps(res)[:300]])
    if getattr(a, "text_only", False):
        print(res.get("text", ""))
        return
    print(json.dumps(res, indent=2, ensure_ascii=False))


def cmd_whb(a):
    """Read Wowhead pages through a visible Chrome window the player opens and approves (see wowmentor/agent/whbrowser.py)."""
    try:
        from . import whbrowser as B
    except ImportError:
        fail(["`wowui whb` runs on the computer that has WoW Mentor installed, because it opens a browser window there; this copy of wowui is the single downloaded file"])
    try:
        if a.whbcmd == "start":
            res = B.start()
        elif a.whbcmd == "stop":
            res = B.stop()
        elif a.whbcmd == "status":
            res = B.status()
        else:
            res = B.get(a.path, fresh=a.fresh, retry_now=a.retry_now, save_html=a.html)
            if a.out:
                with open(a.out, "w", encoding="utf-8") as f:
                    json.dump(res, f, ensure_ascii=False)
                res = dict(res, saved_to=a.out)
            n = max(0, a.max_rows)
            for lv in res.get("listviews", []):
                if len(lv["rows"]) > n:
                    lv["rows_not_shown"] = len(lv["rows"]) - n
                    lv["rows"] = lv["rows"][:n]
            res["entities"] = [dict(e, data=({k: v for k, v in list(e["data"].items())[:24]})) for e in res.get("entities", [])[:20]]
            res["gatherer"] = [{"type": g["type"], "build": g["build"], "entries": len(g["data"])} for g in res.get("gatherer", [])]
    except B.WhError as e:
        print(json.dumps(dict({"ok": False, "errors": [e.msg]}, **e.extra), ensure_ascii=False), file=sys.stderr)
        sys.exit(1)
    print(json.dumps(res, indent=2, ensure_ascii=False))


# ---------------------------------------------------------------- awareness helpers: sections, contradiction guard, route, autopsy, debrief
FRESH_LIMITS = {"GUIDES": 120, "QUESTS": 300, "GUIDES_DONE": 400}


def require_fresh(feed, names, max_age=None):
    """Refuse to answer from a missing or stale feed section (GUIDES and QUESTS take 2 to 3 minutes to come back after a /reload)."""
    bad = []
    for n in names:
        m = re.search(r"^--- %s \(updated (\d+)s ago\)" % re.escape(n), feed, re.M)
        if not m:
            bad.append("%s is missing from the feed" % n)
        elif int(m.group(1)) > (max_age or FRESH_LIMITS.get(n, 90)):
            bad.append("%s is %ss old" % (n, m.group(1)))
    if bad:
        fail(["not enough fresh data: " + "; ".join(bad) + ". After a /reload GUIDES and QUESTS take 2 to 3 minutes to return: wait and retry, do not act on old data."])


def cmd_section(a):
    feed = read_feed(a)
    for name in a.names:
        body = feed_section(feed, name.upper())
        print("--- %s" % name.upper())
        print(body.rstrip() if body else "(section not in the feed: the addon may be older, or nothing to report)")


def _fast(feed):
    f = feed_section(feed, "FAST")
    m = re.search(r"Position: map=(\d+) \(([^)]*)\) x=([\d.]+) y=([\d.]+)", f)
    return (int(m.group(1)), float(m.group(3)), float(m.group(4)), m.group(2)) if m else None


def _quest_log(feed):
    qs = feed_section(feed, "QUESTS")
    return {int(i): (st, t) for st, t, i in re.findall(r"\[(COMPLETE|in progress|failed)\] (.+?) \(L\d+\) #(\d+)", qs)}


def cmd_verify(a):
    """Contradiction guard: compare Guidelime's next step, the overlay tasks, the waypoint and Questie's focus before you say anything."""
    feed = read_feed(a)
    require_fresh(feed, ["GUIDES", "QUESTS"])
    require_fresh(feed, ["GUIDES_DONE"])
    st = live_guide_state(feed)
    problems, info = [], []
    guide = tug_name_for_title(a, st["title"]) if st["title"] else None
    if not guide:
        fail(["no Guidelime guide is loaded in the game, or the GUIDES section is missing (older addon?)"])
    line = live_open_line(a, guide, st, feed)
    text = tug_get(a, "show", name=guide, **{"from": line, "to": line + 14})["text"] if line else ""
    steps = [re.match(r"\s*(\d+)\s+(.*)", l) for l in text.splitlines()]
    steps = [(int(m.group(1)), m.group(2)) for m in steps if m]
    nxt = steps[0] if steps else None
    next_q = {int(i) for n, t in steps for i in re.findall(r"\[Q[ACT](\d+)", t)}
    first_q = {int(i) for i in re.findall(r"\[Q[ACT](\d+)", nxt[1])} if nxt else set()
    m = re.search(r"\[G\s*([\d.]+)\s*,\s*([\d.]+)", nxt[1]) if nxt else None
    info.append("Guidelime live step (worked out from the quest log; the feed cannot report it) (%s line %s): %s" % (guide, nxt[0] if nxt else "?", (nxt[1][:110] if nxt else "(none: guide finished?)")))
    info.append("Questie focus: %s | arrow source: %s | resolved steps: %d" % (st["focus"] or "none", st["arrow"], len(st["resolved"])))
    doc = current_doc(a)
    open_items, task_q = [], set()
    for p in doc.get("panels", []):
        for c in p.get("children", []):
            if c.get("type") == "checklist":
                for it in c.get("items", []):
                    if not it.get("done"):
                        open_items.append((p["id"], it.get("id"), it.get("text", "")))
                        au = it.get("auto") or {}
                        if isinstance(au.get("quest"), int):
                            task_q.add(au["quest"])
    info.append("Overlay open tasks: %s" % ("; ".join("%s/%s: %s" % (p, i, t[:50]) for p, i, t in open_items[:8]) or "none"))
    wps = doc.get("waypoints", [])
    info.append("Overlay waypoints: %s" % (", ".join("%s map %s %.1f,%.1f %s" % (w["id"], w["map"], w["x"], w["y"], w.get("title", "")) for w in wps) or "none"))
    if st["focus"] and next_q and st["focus"] not in next_q:
        problems.append("FOCUS_MISMATCH Questie focus #%s is not a quest of the next Guidelime steps %s: `wowui action track_quest --quest %s`" % (st["focus"], sorted(next_q)[:4], sorted(first_q or next_q)[0]))
    if not st["focus"] and first_q:
        problems.append("NO_FOCUS the next step is about quest %s but Questie focuses nothing: `wowui action track_quest --quest %s`" % (sorted(first_q)[0], sorted(first_q)[0]))
    if task_q and next_q and not (task_q & next_q):
        problems.append("OVERLAY_OFF_GUIDE the open overlay tasks cover quests %s but the next guide steps are about %s" % (sorted(task_q)[:5], sorted(next_q)[:5]))
    if not open_items:
        problems.append("OVERLAY_EMPTY no open overlay tasks while the guide has a next step: `wowui pin` or `wowui plan`")
    if m and wps:
        gx, gy = float(m.group(1)), float(m.group(2))
        w = next((x for x in wps if x.get("track")), wps[0])
        d = ((w["x"] - gx) ** 2 + (w["y"] - gy) ** 2) ** 0.5
        if d > 6:
            problems.append("ARROW_MISMATCH waypoint %s at %.1f,%.1f is %.0f units from Guidelime's next [G] %.1f,%.1f (same map not checked): align them or use track=false" % (w["id"], w["x"], w["y"], d, gx, gy))
    if nxt:
        for tagtxt in re.findall(r"\[A\s+([^\]]+)\]", nxt[1]):
            parts = {x.strip().lower() for x in tagtxt.split(",")}
            if not any(x.startswith("!") for x in parts) and not ({"human", "warlock", "alliance"} & parts):
                problems.append("HIDDEN_NEXT_STEP step %d is gated to [A %s], so it never shows for a Human Warlock and Guidelime's real next step is a later one: delete it or re-gate it (`wowui tug delete`), or use `--cmd skip`" % (nxt[0], tagtxt.strip()))
    log = _quest_log(feed)
    for qid in sorted(first_q):
        if qid in log and log[qid][0] == "COMPLETE":
            info.append("note: quest #%d is COMPLETE in the log: the next step is probably its turn-in" % qid)
    print("\n".join("  " + i for i in info))
    print("# %d problem(s)" % len(problems))
    for pr in problems:
        print("PROBLEM " + pr)
    print("# anything the feed hides is UNKNOWN: do not state it as fact. Fix problems before you message the player.")


def cmd_route(a):
    """Order the quests in the log into stops (turn-ins first where done), nearest first; optionally pin the first stops."""
    feed = read_feed(a)
    log = _quest_log(feed)
    if not log:
        fail(["the quest log in the feed is empty"])
    pos = _fast(feed)
    ids = [i for i in log if a.only is None or str(i) in a.only.split(",")]
    done = [i for i in ids if log[i][0] == "COMPLETE"]
    params = {"quests": ",".join(map(str, ids)), "done": ",".join(map(str, done))}
    if pos:
        params.update(map=pos[0], x=pos[1], y=pos[2])
    code, res = get_json(base_url(a), "db/route?" + urllib.parse.urlencode(params))
    if code != 200 or not res.get("ok", True):
        fail(res.get("errors") or [json.dumps(res)[:300]])
    for n, s in enumerate(res["stops"], 1):
        print("%2d. #%-6d %-34s %-22s %s %.1f,%.1f (map %s)%s" % (n, s["quest"], s["name"][:34], s["kind"][:22], s["zone"], s["x"], s["y"], s["uiMapId"], "  <- here" if n == 1 else ""))
    if res["no_location_known"]:
        print("no location in the database for: %s" % res["no_location_known"])
    if a.set and res["stops"]:
        ops = []
        for n, s in enumerate(res["stops"][: a.set], 1):
            op = {"op": "waypoint", "id": "route%d" % n, "map": s["uiMapId"], "x": s["x"], "y": s["y"], "title": "%d. %s" % (n, s["name"]), "track": n == 1}
            if n == 1:
                op["quest"] = s["quest"]
            ops.append(op)
        run(a, ops)


def cmd_autopsy(a):
    """Everything known about the latest death, in one place: events, the nearest fight, position, pet, buffs, bags, durability."""
    feed = read_feed(a)
    code, ev = get_json(base_url(a), "events?types=death,fight&limit=6")
    evs = ev.get("events", []) if code == 200 else []
    print("# latest death and fight events (newest last)")
    for e in evs[-4:]:
        print(json.dumps(e, ensure_ascii=False)[:600])
    for name in ("DEATHS", "FIGHTS", "DAMAGE", "FAST", "PET", "AURAS", "ACTIONBARS", "BAGS", "EQUIPMENT"):
        body = feed_section(feed, name)
        if body:
            print("--- %s" % name)
            print("\n".join(body.rstrip().splitlines()[: (14 if name in ("DEATHS", "FIGHTS", "DAMAGE", "FAST", "PET", "AURAS") else 8)]))
    print("# Write the lesson with `wowui memory add --tag lesson ...`; check pet out, armor buff (Demon Armor from level 20, else Demon Skin), shards, Healthstone, potion; name where it happened and warn before going back.")


def cmd_debrief(a):
    feed = read_feed(a)
    code, ev = get_json(base_url(a), "events?limit=500")
    counts = {}
    for e in ev.get("events", []) if code == 200 else []:
        counts[e["type"]] = counts.get(e["type"], 0) + 1
    print("# events in the buffer by type: %s" % (", ".join("%s=%d" % kv for kv in sorted(counts.items(), key=lambda kv: -kv[1])[:14]) or "none"))
    for name in ("SESSION", "XP", "DAMAGE", "DEATHS", "FIGHTS", "QUESTS", "PROFESSIONS"):
        body = feed_section(feed, name)
        if body:
            print("--- %s" % name)
            print("\n".join(body.rstrip().splitlines()[:10]))
    code, m = get_json(base_url(a), "memory")
    lessons = [n for n in (m.get("notes") or []) if n.get("tag") == "lesson"][-8:] if code == 200 else []
    print("--- lessons so far")
    print("\n".join("- #%s %s" % (n["id"], n["text"]) for n in lessons) or "(none yet)")
    print("# Say what went well and one thing to fix next, then `wowui memory add --tag lesson \"...\"`.")


# ---------------------------------------------------------------- live guide editing (Guidelime TUGs on the player's Mac)
def unescape(t):
    return t.replace("\\n", "\n") if t is not None else t


def tug_get(a, route, **params):
    q = urllib.parse.urlencode({k: v for k, v in params.items() if v is not None})
    code, res = get_json(base_url(a), "tug/%s%s%s" % (route, "?" + q if q else "", ""))
    if code != 200 or not res.get("ok", True):
        fail(res.get("errors") or [json.dumps(res)[:300]])
    return res


def tug_send(a, edits):
    """Send one edit request or a list. Public endpoint: GET with base64 (chunked), local: POST."""
    base = base_url(a)
    # a new step must not send him on a flight he has not discovered: refused in the guide he is on now, a warning in later guides
    fw = []
    try:
        texts = []
        def walk(v):
            if isinstance(v, dict):
                for k, x in v.items():
                    if k in ("text", "with", "lines", "new") and isinstance(x, str):
                        texts.append(x)
                    else:
                        walk(x)
            elif isinstance(v, list):
                for x in v:
                    walk(x)
        walk(edits)
        unknown = flight_warnings(a, "\n".join(texts)) if texts else []
        if unknown:
            cur = re.search(r"current guide: .*?(\d+-\d+[^\n]*)$", feed_section(read_feed(a), "GUIDES") or "", re.M)
            guides = [e.get("guide", "") for e in edits if isinstance(e, dict)]
            on_now = bool(cur) and any(cur.group(1).strip().lower() in g.lower() for g in guides)
            fw = ["flight to %s: he has NOT discovered that flight point (wowui facts lists the ones he knows)" % u for u in unknown]
            if on_now and os.environ.get("WOWUI_ALLOW_UNKNOWN_FLIGHTS") != "1":
                fail(fw + ["this is the guide he is on now, so the edit is refused. Route him with known flight points, boats or on foot (or set WOWUI_ALLOW_UNKNOWN_FLIGHTS=1 if he will discover it on the way)."])
    except SystemExit:
        raise
    except Exception:
        fw = []
    body = edits[0] if len(edits) == 1 else {"edits": edits}
    if is_local(base):
        code, raw = http(base + "/tug/ops", json.dumps(body).encode())
        res = json.loads(raw)
    else:
        groups, cur = [], []
        for e in edits:
            if size(e) > BUDGET:
                fail(["one edit is %d bytes; the public endpoint takes about %d per request. Split it into several inserts." % (size(e), BUDGET)])
            if cur and size(cur + [e]) > BUDGET:
                groups.append(cur); cur = []
            cur.append(e)
        groups.append(cur)
        res = {"ok": True, "queued": []}
        for g in groups:
            b = enc(g[0] if len(g) == 1 else {"edits": g})
            code, raw = http("%s/tug/ops?b=%s" % (base, b))
            r = json.loads(raw)
            if not r.get("ok"):
                r["applied_requests"] = groups.index(g)
                res = r
                break
            res["queued"] += r["queued"]
    if not res.get("ok"):
        fail(res.get("errors") or [json.dumps(res)])
    if fw:
        res["flight_warnings"] = fw
    print(json.dumps(res, indent=2))


def addr(a):
    d = {}
    for k in ("line", "match", "nth", "expect"):
        v = getattr(a, k, None)
        if v is not None:
            d[k] = v
    return d


def cmd_tug_list(a):
    r = tug_get(a, "list", filter=a.filter)
    if getattr(a, "json", False):
        print(json.dumps(r["guides"], indent=2))
        return
    for g in r["guides"]:
        print("%-44s %4d lines  [%s] -> %s" % (g["name"], g["lines"], g["title"], g["next"] or "-"))


def cmd_tug_show(a):
    r = tug_get(a, "show", name=a.guide, **{"from": a.frm, "to": a.to})
    print("# %s  [%s]  lines %d-%d of %d  hash %s" % (r["name"], r["title"], r["from"], r["to"], r["total"], r["hash"]))
    print(r["text"])


def cmd_tug_search(a):
    r = tug_get(a, "search", q=a.text, guide=a.guide)
    for h in r["hits"]:
        print("%s:%d  %s" % (h["guide"], h["line"], h["text"]))
    print("# %d hit(s)%s" % (r["count"], " (truncated)" if r["truncated"] else ""))


def cmd_tug_route(a):
    start = a.start
    if not start:      # default to the guide the player has loaded now, not the start of the chain
        try:
            start = tug_name_for_title(a, live_guide_state(read_feed(a))["title"])
        except SystemExit:
            start = None
    r = tug_get(a, "route", start=start)
    print(json.dumps(r["route"], indent=2))


def cmd_tug_replace(a):
    op = {"op": "replace", "text": unescape(a.text)}
    op.update(addr(a))
    tug_send(a, [{"guide": a.guide, "ops": [op], "note": a.note or ""}])


def cmd_tug_insert(a):
    op = {"op": "insert", "text": unescape(a.text)}
    for k in ("after_line", "after_match", "before_line", "before_match", "at", "nth"):
        v = getattr(a, k, None)
        if v is not None:
            op[k] = v
    tug_send(a, [{"guide": a.guide, "ops": [op], "note": a.note or ""}])


def cmd_tug_delete(a):
    op = {"op": "delete"}
    op.update(addr(a))
    if a.count:
        op["count"] = a.count
    tug_send(a, [{"guide": a.guide, "ops": [op], "note": a.note or ""}])


def cmd_tug_move(a):
    """Move step(s) to another place in one atomic edit (insert the copy, then delete the original)."""
    k = max(1, a.count or 1)
    src, end = a.line, a.line + k - 1
    if (a.after_line is None) == (a.before_line is None):
        fail(["give exactly one of --after-line or --before-line (the target)"])
    tgt_after = a.after_line if a.after_line is not None else a.before_line - 1
    if src - 1 <= tgt_after <= end:
        fail(["the target is inside, or right next to, the steps being moved (nothing would change)"])
    shown = tug_get(a, "show", name=a.guide, **{"from": src, "to": end})["text"].splitlines()
    rows = [re.match(r"\s*(\d+)\s+(.*)", l) for l in shown]
    rows = [(int(m.group(1)), m.group(2)) for m in rows if m]
    if [n for n, _ in rows] != list(range(src, end + 1)):
        fail(["could not read steps %d to %d of %s" % (src, end, a.guide)])
    text = "\n".join(t for _, t in rows)
    del_line = src + k if tgt_after < src else src
    ops = [{"op": "insert", "text": text, "after_line": tgt_after}, {"op": "delete", "line": del_line, "count": k, "expect": rows[0][1][:30]}]
    tug_send(a, [{"guide": a.guide, "ops": ops, "note": a.note or "move steps %d-%d after step %d" % (src, end, tgt_after)}])


def cmd_tug_sub(a):
    op = {"op": "sub", "find": a.find, "replace": a.replace}
    op.update(addr(a))
    if a.all:
        op["all"] = True
    tug_send(a, [{"guide": a.guide, "ops": [op], "note": a.note or ""}])


def cmd_tug_set(a):
    text = sys.stdin.read() if a.file in (None, "-") else open(a.file, encoding="utf-8").read()
    tug_send(a, [{"guide": a.guide, "ops": [{"op": "set", "text": text.rstrip("\n")}], "note": a.note or ""}])


def cmd_tug_new(a):
    """Create a brand-new guide modelled on an existing one; optionally chain it after another guide. Steps come from --text, --file or stdin."""
    if a.text is not None:
        text = unescape(a.text)
    else:
        text = sys.stdin.read() if a.file in (None, "-") else open(a.file, encoding="utf-8").read()
    body = {"name": a.guide, "like": a.like, "text": text.rstrip("\n"), "note": a.note or ""}
    if a.after:
        body["after"] = a.after
    if a.next:
        body["next"] = a.next
    base = base_url(a)
    if is_local(base):
        code, raw = http(base + "/tug/create", json.dumps(body).encode())
    else:
        if size(body) > BUDGET:
            fail(["the guide is %d bytes; the public endpoint takes about %d per request. Create it with a few steps, then add the rest with `wowui tug insert --at end`." % (size(body), BUDGET)])
        code, raw = http("%s/tug/create?b=%s" % (base, enc(body)))
    res = json.loads(raw)
    if not res.get("ok"):
        fail(res.get("errors") or [json.dumps(res)])
    print(json.dumps(res, indent=2))


def cmd_tug_ops(a):
    raw = sys.stdin.read() if a.file in (None, "-") else open(a.file, encoding="utf-8").read()
    try:
        body = json.loads(raw)
    except ValueError as e:
        fail(["input is not valid JSON: %s" % e])
    tug_send(a, body["edits"] if isinstance(body, dict) and "edits" in body else (body if isinstance(body, list) else [body]))


def cmd_tug_history(a):
    print(json.dumps(tug_get(a, "history", name=a.guide), indent=2))


def cmd_tug_restore(a):
    tug_send(a, [{"guide": a.guide, "restore": a.version, "note": a.note or "restore " + a.version}])

# ---------------------------------------------------------------- align with Guidelime / Questie, pin urgent tasks
GUIDE_PREFIX = "TUGs The Ultimate (Leveling) Guides "


def read_feed(a):
    tok = os.environ.get("WOWUI_READ_TOKEN") or load_env().get("read_token")
    if not tok:
        fail(["set WOWUI_READ_TOKEN to the token in your private feed link (wowmentor links) to read the game feed"])
    root = base_url(a).split("/ui/")[0]
    code, body = http("%s/%s?%s" % (root, tok, nocache()))
    return body.decode("utf-8", "replace")


def feed_section(feed, name):
    m = re.search(r"^--- %s\b[^\n]*\n(.*?)(?=^--- |\Z)" % name, feed, re.S | re.M)
    return m.group(1) if m else ""


def live_guide_state(feed):
    """Parse the GUIDES section: current guide title, resolved step indexes, Questie completed ids, focus."""
    sec = feed_section(feed, "GUIDES")
    out = {"title": None, "resolved": set(), "completed": set(), "focus": None, "arrow": None}
    m = re.search(r"current guide: (.+)", sec)
    if m:
        out["title"] = m.group(1).strip()
    size = None
    ms = re.search(r"Guidelime guide steps: (\d+)", sec)
    if ms:
        size = int(ms.group(1))
    m = re.search(r"resolved step indexes[^:]*: (.+)", sec)
    if m and m.group(1).strip() != "none":
        for part in m.group(1).split(","):
            lo, _, hi = part.strip().partition("-")
            if lo.isdigit():
                out["resolved"].update(range(int(lo), int(hi or lo) + 1))
    if size:
        out["resolved"] = {i for i in out["resolved"] if i <= size}
    m = re.search(r"completed quest ids \(\d+\): ([\d,]*)", sec) or re.search(r"completed quest ids \(\d+\): ([\d,]*)", feed_section(feed, "GUIDES_DONE"))
    if m:
        out["completed"] = {int(x) for x in m.group(1).split(",") if x}
    m = re.search(r"focused quest: (\d+)", sec)
    if m:
        out["focus"] = int(m.group(1))
    m = re.search(r"arrow=(\w+)", sec)
    if m:
        out["arrow"] = m.group(1)
    return out


def tug_name_for_title(a, title):
    short = (title or "").replace(GUIDE_PREFIX, "", 1)
    for g in tug_get(a, "list")["guides"]:
        if g["title"] == short or g["name"].endswith("/" + short):
            return g["name"]
    return None


def cmd_align(a):
    """Cross-check the guides ahead of the player against the live quest log and Questie's completed list."""
    feed = read_feed(a)
    require_fresh(feed, ["GUIDES", "QUESTS"])
    require_fresh(feed, ["GUIDES_DONE"])
    st = live_guide_state(feed)
    qs = feed_section(feed, "QUESTS")
    log = {int(i): (s, t) for s, t, i in re.findall(r"\[(COMPLETE|in progress|failed)\] (.+?) \(L\d+\) #(\d+)", qs)}
    done = st["completed"] | {int(x) for x in (a.completed or "").split(",") if x.strip()}
    start = a.guide or tug_name_for_title(a, st["title"])
    if not start:
        fail(["could not tell the current guide; pass it: wowui align \"Alliance/9-11 Dun Morogh&Loch Modan\""])
    route = tug_get(a, "route", start=start)["route"]
    names = [r if isinstance(r, str) else r.get("name") for r in route][: a.ahead + 1] + [x.strip() for x in (a.also or "").split(",") if x.strip()]
    print("# current guide: %s | quest log: %d | Questie completed: %d | focused quest: %s | arrow: %s | checking: %s" % (start, len(log), len(done), st["focus"] or "none", st["arrow"], ", ".join(names)))
    try:     # where the guide wants him next versus where he physically is
        line = live_open_line(a, start, st, feed)
        t2 = tug_get(a, "show", name=start, **{"from": line, "to": line + 14})["text"] if line else ""
        gz = re.search(r"\[G\s*[\d.]+\s*,\s*[\d.]+\s*([^\]\d][^\]]*)\]", t2)
        here = _fast(feed)
        if gz and here and gz.group(1).strip().lower() not in here[3].lower() and here[3].lower() not in gz.group(1).strip().lower():
            print("DRIFT   Guidelime's next located step is in %s but he is in %s: he is off the guide (side trip?). Do not change his ticks; adjust the guide ahead or pin a step" % (gz.group(1).strip(), here[3]))
    except SystemExit:
        pass
    try:
        live_line = live_open_line(a, start, st, feed)
    except SystemExit:
        live_line = None
    tag, seen, n = re.compile(r"\[(QA|QC|QT|QS)(\d+)"), set(), 0
    for gi, g in enumerate(names):
        for ln in tug_get(a, "show", name=g)["text"].splitlines():
            m = re.match(r"\s*(\d+)\s+(.*)", ln)
            if not m:
                continue
            num, text = int(m.group(1)), m.group(2)
            resolved = gi == 0 and (num in st["resolved"] or (live_line is not None and num < live_line))      # behind the live step: he is past it
            for kind, qid in tag.findall(text):
                qid = int(qid); seen.add(qid)
                if resolved:
                    continue
                if kind == "QA" and qid in done:
                    n += 1; print("STALE   %s:%d accept of #%d already completed: %s" % (g, num, qid, text[:90]))
                elif kind == "QA" and qid in log:
                    n += 1; print("HAVE    %s:%d #%d already in your log: %s" % (g, num, qid, text[:90]))
                elif kind in ("QC", "QT") and qid in done:
                    n += 1; print("STALE   %s:%d %s #%d already turned in: %s" % (g, num, kind, qid, text[:90]))
    for qid, (s, t) in sorted(log.items()):
        if qid not in seen:
            hits = []
            try:    # a side-trip guide off the [NX] chain may still hand it in: search every guide before calling it missing
                exact = re.compile(r"\[(QT|QC)%d(?!\d)" % qid)    # [QT65 must not match [QT659
                for h in tug_get(a, "search", q="[QT%d" % qid).get("hits", []) + tug_get(a, "search", q="[QC%d" % qid).get("hits", []):
                    if exact.search(h.get("text", "")):
                        hits.append("%s:%d" % (h["guide"], h["line"]))
            except SystemExit:
                pass
            if hits:
                print("OFFCHAIN #%d %s [%s] is handled in a guide outside the checked chain: %s" % (qid, t, s, ", ".join(hits[:3])))
                continue
            n += 1; print("MISSING #%d %s [%s] is in your log but in none of the checked guides" % (qid, t, s))
    if st["focus"] and st["focus"] not in log:
        n += 1; print("FOCUS   Questie focus #%d is not in your log: wowui action unfocus_quest" % st["focus"])
    print("# %d finding(s). Edit only steps ahead of the player; `wowui tug show` before every edit." % n)


def live_open_line(a, guide, st, feed):
    """The step the player is really on, worked out from the quest log: Guidelime saves only skips and works completion out live, so
    the feed cannot say which step is current. The first unresolved step with a quest tag that is not yet done (accepted / objectives
    complete / handed in) is the live step; steps without quest tags are ignored."""
    log = _quest_log(feed)
    done = st["completed"]

    def tag_done(kind, qid):
        if kind == "QA":
            return qid in done or qid in log
        if kind == "QC":
            return qid in done or (qid in log and log[qid][0] == "COMPLETE")
        return qid in done
    first = first_open_line(a, guide, st["resolved"])
    if not first:
        return None
    for ln in tug_get(a, "show", name=guide, **{"from": first})["text"].splitlines():
        m = re.match(r"\s*(\d+)\s+(.*)", ln)
        if not m or int(m.group(1)) in st["resolved"]:
            continue
        tags = [(k, int(q)) for k, q in re.findall(r"\[(QA|QC|QT)(\d+)", m.group(2))]
        if tags and not all(tag_done(k, q) for k, q in tags):
            return int(m.group(1))
    return first


def first_open_line(a, guide, resolved):
    """The line a new top-of-list step must go before: the first step the player has not resolved yet."""
    lines = tug_get(a, "show", name=guide)["text"].splitlines()
    first = 1
    for ln in lines:
        m = re.match(r"\s*(\d+)\s+(.*)", ln)
        if m and re.match(r"\[(GA|N|NX|D|DA|DH)\b", m.group(2)):
            first = int(m.group(1)) + 1
    for ln in lines:
        m = re.match(r"\s*(\d+)\s+", ln)
        if m and int(m.group(1)) >= first and int(m.group(1)) not in resolved:
            return int(m.group(1))
    return None


def cmd_pin(a):
    """Put an urgent task at the top of what is left in the player's current guide AND on the overlay, so they agree."""
    feed = read_feed(a)
    st = live_guide_state(feed)
    guide = a.guide or tug_name_for_title(a, st["title"])
    if not guide:
        fail(["could not tell the current guide; pass --guide"])
    text = unescape(a.text)
    if a.go:
        text += " [G%s]" % a.go.replace(" ", "")
    line = first_open_line(a, guide, st["resolved"])
    if line is None:
        op = {"op": "insert", "text": text, "at": "end"}
    else:
        op = {"op": "insert", "text": text, "before_line": line}
    tug_send(a, [{"guide": guide, "ops": [op], "note": a.note or "pinned by the mentor: %s" % a.text[:60]}])
    if not a.no_overlay:
        ns = argparse.Namespace(**{**vars(a), "panel": a.panel, "text": re.sub(r"\[[^\]]*\]", "", a.text).strip()[:90], "id": a.id, "note": None, "priority": "high", "checklist": None})
        cmd_add_task(ns)
    print("pinned before line %s of %s; the player needs /reload to see it in Guidelime" % (line, guide))


def cmd_tug_status(a):
    print(json.dumps(tug_get(a, "status"), indent=2))


# ---------------------------------------------------------------- memory, brief, built-in panel
def mem_send(a, ops):
    base = base_url(a)
    if is_local(base):
        code, raw = http(base + "/memory/ops", json.dumps(ops).encode())
        res = json.loads(raw)
    else:
        code, raw = http("%s/memory/ops?b=%s" % (base, enc(ops)))
        res = json.loads(raw)
    if not res.get("ok"):
        fail(res.get("errors") or [json.dumps(res)])
    print(json.dumps(res))


def cmd_brief(a):
    code, body = http("%s/brief?%s" % (base_url(a), nocache()))
    sys.stdout.write(body.decode("utf-8", "replace"))


def cmd_mem_show(a):
    code, res = get_json(base_url(a), "memory")
    print("# summary:\n%s\n# notes:" % (res.get("summary") or "(empty)"))
    for n in res.get("notes", []):
        print("#%d %s%s  %s" % (n["id"], time.strftime("%m-%d %H:%M", time.localtime(n["t"])), (" [%s]" % n["tag"]) if n.get("tag") else "", n["text"]))


def cmd_mem_add(a):
    op = {"op": "add", "text": a.text}
    if a.tag:
        op["tag"] = a.tag
    mem_send(a, [op])


def cmd_mem_summary(a):
    mem_send(a, [{"op": "summary", "text": a.text}])


def cmd_mem_remove(a):
    mem_send(a, [{"op": "remove", "id": a.id}])


def cmd_mem_clear(a):
    mem_send(a, [{"op": "clear"}])


def cmd_builtin(a):
    run(a, {"op": "builtin", a.which: a.state == "on"})


# ---------------------------------------------------------------- rules, coach messages, events, session
def parse_value(raw):
    """--set key=value values: true/false, ints, floats, else the string."""
    low = raw.strip().lower()
    if low in ("true", "false"):
        return low == "true"
    for conv in (int, float):
        try:
            return conv(raw)
        except ValueError:
            pass
    return raw


def parse_sets(pairs):
    out = {}
    for item in pairs or []:
        if "=" not in item:
            fail(["--set needs key=value, got %r" % item])
        k, v = item.split("=", 1)
        out[k.strip()] = parse_value(v)
    return out


def slug(text, n=24):
    return re.sub(r"[^a-z0-9]+", "-", str(text).lower()).strip("-")[:n] or "x"


def _take(settings, allowed):
    unknown = sorted(set(settings) - set(allowed))
    if unknown:
        fail(["unknown --set key(s) %s (this preset accepts: %s)" % (", ".join(unknown), ", ".join(sorted(allowed)))])


COMMON_SET = ("id", "cooldown_s", "once", "enabled", "active_only", "defer_max_s", "text", "level", "sound", "toast", "chat", "title")


def preset_rule(name, st):
    """The five example rules of the design doc. Placeholders in text ({free} {pct} {count} {subzone} {name} {slot}) are filled in the
    game when the rule fires. Every text is yours to change with --set text=... . Level and XP are never shown."""
    st = dict(st)
    spec = {
        "bags-full": dict(keys=("n",), when=lambda s: {"type": "bags_free_lte", "n": s.get("n", 2)}, cooldown=300, level="warn",
                          text=lambda s: "Bags nearly full ({free} slots free). Sell the grey items at a vendor."),
        "durability": dict(keys=("pct",), when=lambda s: {"type": "durability_lte", "pct": s.get("pct", 20)}, cooldown=600, level="warn",
                           text=lambda s: "Your gear is at {pct}% durability. Visit a repair vendor soon."),
        "deaths": dict(keys=("count", "minutes"), when=lambda s: {"type": "deaths_in_subzone", "count": s.get("count", 2), "minutes": s.get("minutes", 10)},
                       cooldown=300, level="bad",
                       text=lambda s: "You have died {count} times in {subzone} in the last %s minutes. This area may be too hard right now: pick easier quests or find a group." % s.get("minutes", 10)),
        "buff": dict(keys=("name", "spell", "pet", "ooc"), when=None, cooldown=120, level="tip",
                     text=lambda s: "Buff missing: {name}. Cast it before the next fight."),
        "lower-rank": dict(keys=(), when=lambda s: {"type": "lower_rank_on_bar"}, cooldown=300, level="tip",
                           text=lambda s: "{name} on your bar is a lower rank than the one you know (slot {slot}). Drag the newest rank onto the bar."),
    }[name]
    _take(st, tuple(spec["keys"]) + COMMON_SET)
    if name == "buff":
        if "name" not in st and "spell" not in st:
            fail(["the buff preset needs --set name=<buff name> (or spell=<spell id>), e.g. --set name='Power Word: Fortitude'"])
        when = {"type": "buff_missing", "ooc": st.get("ooc", True)}
        for k in ("name", "spell", "pet"):
            if k in st:
                when[k] = st[k]
        default_id = "preset-buff-" + slug(st.get("name", st.get("spell")))
    else:
        when = spec["when"](st)
        default_id = "preset-" + name
    text = st.get("text") or spec["text"](st)
    acts = []
    if st.get("toast", True):
        t = {"do": "toast", "text": text, "level": st.get("level", spec["level"])}
        for k in ("sound", "title"):
            if k in st:
                t[k] = st[k]
        acts.append(t)
    if st.get("chat", True):
        acts.append({"do": "chat", "text": text})
    if not acts:
        fail(["toast=false and chat=false would leave the rule with nothing to do"])
    rule = {"id": st.get("id", default_id), "when": when, "then": acts, "cooldown_s": st.get("cooldown_s", spec["cooldown"])}
    for k in ("once", "enabled", "active_only", "defer_max_s"):
        if k in st:
            rule[k] = st[k]
    return rule


PRESET_NAMES = ("bags-full", "durability", "deaths", "buff", "lower-rank")


def cmd_rule_add(a):
    raw = a.json if a.json is not None else sys.stdin.read()
    try:
        data = json.loads(raw)
    except ValueError as e:
        fail(["rule JSON is not valid: %s" % e])
    rules = data if isinstance(data, list) else [data]
    if not rules or not all(isinstance(r, dict) for r in rules):
        fail(["pass one rule object or a list of them: {\"id\", \"when\": {\"type\"...}, \"then\": [{\"do\"...}]}"])
    run(a, [dict(r, op="rule") if r.get("op") in (None, "rule") else r for r in rules])


def cmd_rule_preset(a):
    run(a, dict(preset_rule(a.name, parse_sets(a.set)), op="rule"))


def cmd_rule_remove(a):
    run(a, {"op": "rule_remove", "id": a.id})


def cmd_rule_clear(a):
    run(a, {"op": "rules_clear"})


def cmd_rule_list(a):
    rules = current_doc(a).get("rules", [])
    print(json.dumps({"ok": True, "count": len(rules), "rules": rules}, indent=None if a.compact else 2))


def cmd_coach(a):
    if a.clear:
        return run(a, {"op": "inbox_clear", "keep": a.keep})
    if not a.text:
        fail(["coach: give the message text, or --clear to empty the inbox"])
    op = {"op": "coach_answer" if a.answer else "coach", "text": a.text, "chat": not a.no_chat, "toast": a.toast}
    if a.answer:
        op["id"] = a.answer
    for k in ("level", "sound"):
        if getattr(a, k) is not None:
            op[k] = getattr(a, k)
    run(a, op)


def get_ok(a, route):
    code, res = get_json(base_url(a), route)
    if code != 200 or not res.get("ok", True):
        fail(res.get("errors") or [json.dumps(res)[:300]])
    return res


def events_route(a, since=None):
    params = {"since": since, "types": a.types, "limit": a.limit, "wait": getattr(a, "wait", None)}
    q = urllib.parse.urlencode({k: v for k, v in params.items() if v is not None})
    return "events" + ("?" + q if q else "")


def cmd_events(a):
    if getattr(a, "wait", None):
        if a.since is None:
            fail(["--wait needs --since <eid> (the `next` of your last call)"])
        code, body = http("%s/%s%s%s" % (base_url(a), events_route(a, a.since), "&", nocache()), timeout=a.wait + 15)
        sys.stdout.write(body.decode("utf-8", "replace"))
        return
    if not a.follow:
        print(json.dumps(get_ok(a, events_route(a, a.since)), indent=None if a.compact else 2))
        return
    since = a.since if a.since is not None else get_ok(a, "events?limit=1")["last_eid"]
    deadline = time.time() + a.duration if a.duration else None
    try:
        while True:
            res = get_ok(a, events_route(a, since))
            for e in res["events"]:
                print(json.dumps(e), flush=True)
            since = res["next"]
            if deadline and time.time() >= deadline:
                return
            time.sleep(max(0.2, a.interval))
    except KeyboardInterrupt:
        return


def cmd_deaths(a):
    """His death history from the event stream: killer, place, level, what he was doing (events are kept in order; this reads them all)."""
    out, since = [], None
    for _ in range(40):
        res = get_ok(a, "events?types=death&limit=200" + ("&since=%s" % since if since is not None else ""))
        out += [e for e in res["events"] if e.get("type") == "death"]
        if not res["events"] or res["next"] == since:
            break
        since = res["next"]
    rows = []
    for e in out[-a.limit:]:
        d = e.get("data") or {}
        rows.append({"t": e.get("t"), "killer": d.get("killer"), "zone": d.get("zone"), "subzone": d.get("subzone"), "level": d.get("level"), "attackers": d.get("attackers"),
                     "last_hits": d.get("last_hits")})
    by = {}
    for r in rows:
        key = "%s / %s" % (r["zone"], r["subzone"])
        by[key] = by.get(key, 0) + 1
    print(json.dumps({"deaths": rows, "by_place": dict(sorted(by.items(), key=lambda x: -x[1])), "count": len(rows)}, indent=None if a.compact else 2, ensure_ascii=False))


def cmd_npcs(a):
    route = "npcs" + ("?" + urllib.parse.urlencode({"name": a.name}) if a.name else "")
    print(json.dumps(get_ok(a, route), indent=None if a.compact else 2))


def cmd_autosquares(a):
    """What the server's automatic Quests squares last did: map, quest set, rows, any error."""
    code, res = get_json(base_url(a), "autosquares")
    if code != 200:
        fail(res.get("errors") or [json.dumps(res)[:300]])
    print(json.dumps(res, indent=2, ensure_ascii=False))


def cmd_session(a):
    print(json.dumps(get_ok(a, "session"), indent=None if a.compact else 2))


def cmd_questions(a):
    print(json.dumps(get_ok(a, "coach/questions" + ("?all=1" if a.all else "")), indent=None if a.compact else 2))


def main():
    ap = argparse.ArgumentParser(prog="wowui", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--url", help="endpoint, e.g. https://host/ui/<secret> (default: $WOWUI_URL, else the config of WoW Mentor on this Mac)")
    ap.add_argument("--partial", action="store_true", help="for ops: apply the valid ones and list the rest under `rejected` instead of failing the whole batch")
    ap.add_argument("--op-id", dest="op_id", help="idempotency key for ops (default: a fresh uuid per invocation; retries reuse it, so nothing applies twice)")
    sub = ap.add_subparsers(dest="cmd", required=True, metavar="command")
    common = argparse.ArgumentParser(add_help=False)          # the same two flags after the sub-command: `wowui ops -f x.json --partial`
    common.add_argument("--partial", action="store_true", default=argparse.SUPPRESS, help=argparse.SUPPRESS)
    common.add_argument("--op-id", dest="op_id", default=argparse.SUPPRESS, help=argparse.SUPPRESS)
    OP_COMMANDS = {"panel", "plan", "add-task", "check", "remove", "text", "progress", "callout", "component", "toast", "say", "waypoint",
                   "action", "theme", "ops", "clear", "reset", "builtin", "coach", "watch", "verdict"}

    def add(name, fn, help_, style=False):
        p = sub.add_parser(name, help=help_, description=help_, parents=[common] if name in OP_COMMANDS else [])
        p.set_defaults(fn=fn)
        if style:
            add_style_flags(p)
        return p

    p = add("panel", cmd_panel, "create or restyle a panel (children untouched unless --extra has children)", style=True); p.add_argument("id")
    p = add("plan", cmd_plan, "one-shot panel with a checklist: wowui plan next --title 'Next steps' --task 'Turn in X' --task '!Kill 10 Y'", style=True)
    p.add_argument("id"); p.add_argument("--task", action="append", required=True, help="'Text', 'id::Text' or 'id::Text::note'; prefix ! high priority, ~ medium")
    p.add_argument("--intro"); p.add_argument("--progress", choices=["bags", "durability"]); p.add_argument("--callout")
    p.add_argument("--level", default="tip", choices=["info", "tip", "good", "warn", "bad"])
    p = add("add-task", cmd_add_task, "append a task to a panel's checklist"); p.add_argument("panel"); p.add_argument("text")
    p.add_argument("--id"); p.add_argument("--note"); p.add_argument("--priority", choices=["high", "med", "low"]); p.add_argument("--checklist")
    p = add("check", cmd_check, "tick (or --undo) a checklist item"); p.add_argument("panel"); p.add_argument("item"); p.add_argument("--undo", action="store_true")
    p = add("remove", cmd_remove, "remove a panel, or a child/item with --child/--item"); p.add_argument("panel"); p.add_argument("--child"); p.add_argument("--item")
    p = add("text", cmd_text, "add or update a text line in a panel"); p.add_argument("panel"); p.add_argument("text"); p.add_argument("--id")
    p.add_argument("--muted", action="store_true"); p.add_argument("--color"); p.add_argument("--size", type=float)
    p = add("progress", cmd_progress, "add or update a progress bar"); p.add_argument("panel"); p.add_argument("--bind", choices=["bags", "durability"])
    p.add_argument("--value", type=float); p.add_argument("--max", type=float); p.add_argument("--label"); p.add_argument("--id"); p.add_argument("--color")
    p = add("callout", cmd_callout, "add or update a highlighted note"); p.add_argument("panel"); p.add_argument("text")
    p.add_argument("--level", default="tip", choices=["info", "tip", "good", "warn", "bad"]); p.add_argument("--title"); p.add_argument("--id")
    p = add("component", cmd_component, "add or update any component from JSON (kv, timer, icon, row, divider...)"); p.add_argument("panel"); p.add_argument("json"); p.add_argument("--after")
    p = add("toast", cmd_toast, "show a short banner at the top of the screen"); p.add_argument("text"); p.add_argument("--title")
    p.add_argument("--level", default="info", choices=["info", "tip", "good", "warn", "bad"]); p.add_argument("--sound", choices=["none", "ping", "warning", "quest", "levelup", "ready"]); p.add_argument("--ttl", type=float)
    p = add("say", cmd_say, "print a 'Mentor:' line in the player's chat window"); p.add_argument("text"); p.add_argument("--sound", choices=["ping", "warning", "quest", "levelup", "ready"])
    p = add("waypoint", cmd_waypoint, "pin a map location (TomTom if installed, otherwise the native map pin)"); p.add_argument("id", nargs="?")
    p.add_argument("--map", type=int, help="uiMapID, e.g. 1429 Elwynn Forest"); p.add_argument("--x", type=float); p.add_argument("--y", type=float)
    p.add_argument("--title"); p.add_argument("--track", action="store_true", help="make it the active arrow"); p.add_argument("--clear", action="store_true")
    p.add_argument("--quest", type=int, help="also focus this quest in Questie's tracker (questID)")
    p = add("action", cmd_action, "one-shot client actions: flash, sound, chat, track_quest (focus in Questie), unfocus_quest, abandon_quest --quest ID (drop it from his log, only when he asked), guidelime --cmd skip|complete|toggle_window|arrow_tomtom|arrow_builtin|arrow_show|arrow_hide|open_guide"); p.add_argument("name", choices=["flash", "sound", "chat", "track_quest", "unfocus_quest", "guidelime", "speak", "tomtom_poi", "abandon_quest", "ui"])
    p.add_argument("--cmd", choices=["skip", "complete", "toggle_window", "arrow_tomtom", "arrow_builtin", "arrow_show", "arrow_hide", "open_guide", "skip_to", "refresh", "unskip", "skip_step", "complete_step", "restore", "rescue", "unstack"]); p.add_argument("--guide"); p.add_argument("--panel", help="with --cmd restore: the window to bring back"); p.add_argument("--step", type=int); p.add_argument("--on", choices=["true", "false"])
    p.add_argument("--text"); p.add_argument("--sound", choices=["none", "ping", "warning", "quest", "levelup", "ready"]); p.add_argument("--quest", type=int)
    p = add("theme", cmd_theme, "change global style tokens")
    for f in ("accent", "bg", "border", "text", "muted", "good", "warn", "bad", "font"):
        p.add_argument("--" + f)
    for f in ("bg_alpha", "border_alpha", "size", "padding", "gap"):
        p.add_argument("--" + f.replace("_", "-"), type=float, dest=f)
    p.add_argument("--shadow", choices=["on", "off"]); p.add_argument("--outline", choices=["on", "off"])
    p = add("ops", cmd_ops, "send raw ops JSON from a file or stdin (an op, a list, or {\"ops\": [...]})"); p.add_argument("-f", "--file")
    add("clear", cmd_simple("clear"), "remove all panels and waypoints")
    add("reset", cmd_simple("reset"), "remove everything including theme")
    p = add("state", cmd_state, "what is on the player's screen and what they did (ticked items, moved panels)"); p.add_argument("--compact", action="store_true")
    add("doc", cmd_doc, "print the full overlay document")
    add("schema", cmd_schema, "print every op, component and field (JSON)")
    add("guide", cmd_guide, "print the agent guide")
    add("example", cmd_example, "print an example set of ops")
    add("demo", cmd_demo, "send the example ops to the overlay")
    add("feed", cmd_feed, "print the live game text feed (needs the read token)")
    p = add("brief", cmd_brief, "RUN THIS FIRST after any context loss: your saved memory, what is on screen, guide status, trimmed game feed")
    mp = sub.add_parser("memory", help="your persistent notes (survive context resets): show | add | summary | remove | clear",
                        description="Keep what you decided and why. `wowui brief` prints it back after a context reset.")
    msub = mp.add_subparsers(dest="memcmd", required=True, metavar="memory-command")
    for nm, fn, hp in (("show", cmd_mem_show, "print summary and notes"), ("add", cmd_mem_add, "append a short note"),
                       ("summary", cmd_mem_summary, "replace the running summary (what the plan is and why)"),
                       ("remove", cmd_mem_remove, "delete a note by id"), ("clear", cmd_mem_clear, "forget everything")):
        q = msub.add_parser(nm, help=hp, description=hp)
        q.set_defaults(fn=fn)
        if nm == "add":
            q.add_argument("text"); q.add_argument("--tag")
        elif nm == "summary":
            q.add_argument("text")
        elif nm == "remove":
            q.add_argument("id", type=int)
    p = add("coach", cmd_coach, "send the player a message: shown in the coach inbox and chat (and a banner with --toast)"); p.add_argument("text", nargs="?", default=""); p.add_argument("--clear", action="store_true", help="empty the coach inbox (keeps the newest --keep messages)"); p.add_argument("--keep", type=int, default=0)
    p.add_argument("--toast", action="store_true", help="also show a banner"); p.add_argument("--no-chat", action="store_true", help="do not print a chat line")
    p.add_argument("--level", choices=["info", "tip", "good", "warn", "bad"]); p.add_argument("--sound", choices=["none", "ping", "warning", "quest", "levelup", "ready"])
    p.add_argument("--answer", metavar="QUESTION_ID", help="answer an open question the player asked with /coach (see `wowui questions`); closes it")
    rp = sub.add_parser("rule", help="rules that run instantly inside the game: add | preset | list | remove | clear",
                        description="A rule is {id, when:{type..}, then:[{do..}], cooldown_s, once, enabled}; the addon evaluates it locally, no polling. `wowui schema` lists every condition and action.")
    rsub = rp.add_subparsers(dest="rulecmd", required=True, metavar="rule-command")
    rcommon = [common]
    q = rsub.add_parser("add", help="add or replace a rule from JSON (--json or stdin)", parents=rcommon); q.set_defaults(fn=cmd_rule_add); q.add_argument("--json")
    q = rsub.add_parser("preset", help="one of: " + ", ".join(PRESET_NAMES), parents=rcommon, description="Ready-made rules. Tune with --set key=value (repeatable): id, cooldown_s, once, enabled, text, level, sound, toast, chat, plus n (bags-full), pct (durability), count and minutes (deaths), name/spell/pet/ooc (buff).")
    q.set_defaults(fn=cmd_rule_preset); q.add_argument("name", choices=PRESET_NAMES); q.add_argument("--set", action="append", metavar="KEY=VALUE")
    q = rsub.add_parser("list", help="rules currently loaded"); q.set_defaults(fn=cmd_rule_list); q.add_argument("--compact", action="store_true")
    q = rsub.add_parser("remove", help="remove a rule by id", parents=rcommon); q.set_defaults(fn=cmd_rule_remove); q.add_argument("id")
    q = rsub.add_parser("clear", help="remove every rule", parents=rcommon); q.set_defaults(fn=cmd_rule_clear)
    p = add("events", cmd_events, "structured game events (death, fight, quest_complete, bags_full...) in the order they happened")
    p.add_argument("--since", type=int, help="only events after this eid (the `next` of your last call); without it: the newest events (or, with --follow, only new ones)")
    p.add_argument("--types", help="comma list, e.g. death,fight"); p.add_argument("--limit", type=int, help="max events (default 100, max 500)")
    p.add_argument("--wait", type=int, help="long-poll: with --since, block up to this many seconds (max 25) until a new event arrives, then print it"); p.add_argument("--follow", action="store_true", help="keep polling and print one JSON event per line"); p.add_argument("--interval", type=float, default=2.0)
    p.add_argument("--duration", type=float, help="with --follow: stop after this many seconds"); p.add_argument("--compact", action="store_true")
    p = add("npcs", cmd_npcs, "NPCs the player has met (name, id, map, x, y, kind, count, last_seen)"); p.add_argument("--name"); p.add_argument("--compact", action="store_true")
    add("autosquares", cmd_autosquares, "status of the automatic Quests squares (the server rebuilds them on quest accept, turn-in and zone change)")
    p = add("session", cmd_session, "is the player in the game? state, foreground, last login/logout, bridge heartbeat"); p.add_argument("--compact", action="store_true")
    p = add("questions", cmd_questions, "open questions the player asked with /coach <text>"); p.add_argument("--all", action="store_true", help="include answered ones"); p.add_argument("--compact", action="store_true")
    p = add("builtin", cmd_builtin, "show or hide the built-in Character panel (me), or turn spoken advice on or off (voice: the game's text to speech, off by default, the player can override with /wfui voice)"); p.add_argument("which", choices=["me", "voice"]); p.add_argument("state", choices=["on", "off"])
    wp = sub.add_parser("wh", help="Wowhead Forever tooltip lookup for a quest, npc, item, spell, zone or item-set id the offline database lacks (cached, rate limited; see `wowui wh --help`)",
                        description="Looks an id up on Wowhead's open Forever tooltip endpoint through the server: name, level, plain tooltip text and, for npcs and objects, map coordinates (relative 0-100, the numbers /way takes). Answers are cached for a week. Use `wowui db` first: it is offline and instant.")
    wsub = wp.add_subparsers(dest="whcmd", required=True, metavar="wh-command")
    for nm in ("quest", "npc", "item", "spell", "zone", "item-set"):
        q = wsub.add_parser(nm, help="tooltip for a %s id" % nm); q.set_defaults(fn=cmd_wh); q.add_argument("id", type=int)
        q.add_argument("--raw", action="store_true", help="include Wowhead's raw JSON"); q.add_argument("--fresh", action="store_true", help="skip the cache"); q.add_argument("--text-only", action="store_true", dest="text_only", help="print only the tooltip text")
    wsub.add_parser("status", help="requests made this hour, cache size, last error").set_defaults(fn=cmd_wh)
    bp = sub.add_parser("whb", help="read Wowhead Forever list, search and entity pages through a visible Chrome window you open and approve (see `wowui whb --help`)",
                        description="Opens a dedicated Chrome window on THIS computer. If Wowhead shows a human check, complete it in that window yourself: the tool never solves it and stops with needs_human. Then `get` reads pages through the same window, slowly (2 s gap, 200 an hour), and caches the data they carry. Only with Wowhead's permission. For one id use `wowui wh` instead.")
    bsub = bp.add_subparsers(dest="whbcmd", required=True, metavar="whb-command")
    bsub.add_parser("start", help="open the Chrome window (its own profile)").set_defaults(fn=cmd_whb)
    bsub.add_parser("status", help="is it running, did Wowhead ask for a human check, pages read this hour").set_defaults(fn=cmd_whb)
    bsub.add_parser("stop", help="close the Chrome window").set_defaults(fn=cmd_whb)
    q = bsub.add_parser("get", help="read one page, e.g. /forever/quests/zone:33 or /forever/npc=227853"); q.set_defaults(fn=cmd_whb)
    q.add_argument("path"); q.add_argument("--fresh", action="store_true", help="skip the one week cache"); q.add_argument("--retry-now", action="store_true", dest="retry_now", help="try again after you completed a human check")
    q.add_argument("--html", help="also save the page's HTML to this file"); q.add_argument("--out", help="write the full extraction (all rows) to this JSON file"); q.add_argument("--max-rows", type=int, default=25, dest="max_rows", help="rows of each list shown here (default 25)")
    tp = sub.add_parser("tug", help="live-edit the Guidelime TUGs leveling guide on the player's Mac (see `wowui tug --help`)",
                        description="Read, search and edit the guide files. Edits are validated here, written to the player's files by the bridge with a backup, and the player is asked to /reload.")
    tsub = tp.add_subparsers(dest="tugcmd", required=True, metavar="tug-command")

    def tadd(name, fn, help_):
        p = tsub.add_parser(name, help=help_, description=help_)
        p.set_defaults(fn=fn)
        return p

    def addr_flags(p):
        p.add_argument("--line", type=int, help="1-based step number as printed by `tug show`")
        p.add_argument("--match", help="text that appears on exactly one step (use --nth if several)")
        p.add_argument("--nth", type=int); p.add_argument("--expect", help="text the step must contain (safety check)")

    p = tadd("list", cmd_tug_list, "list guides (name, lines, title, next guide)"); p.add_argument("--filter"); p.add_argument("--json", action="store_true")
    p = tadd("show", cmd_tug_show, "print a guide with step numbers"); p.add_argument("guide"); p.add_argument("--from", type=int, dest="frm"); p.add_argument("--to", type=int)
    p = tadd("search", cmd_tug_search, "find steps containing text across all guides"); p.add_argument("text"); p.add_argument("--guide")
    p = tadd("route", cmd_tug_route, "follow the [NX] chain from a guide"); p.add_argument("--start")
    p = tadd("replace", cmd_tug_replace, "replace one step (text may hold \\n for several steps)"); p.add_argument("guide"); addr_flags(p); p.add_argument("text"); p.add_argument("--note")
    p = tadd("insert", cmd_tug_insert, "insert step(s) after/before a step, or at start/end"); p.add_argument("guide"); p.add_argument("text")
    p.add_argument("--after-line", type=int); p.add_argument("--after-match"); p.add_argument("--before-line", type=int); p.add_argument("--before-match")
    p.add_argument("--at", choices=["start", "end"]); p.add_argument("--nth", type=int); p.add_argument("--note")
    p = tadd("delete", cmd_tug_delete, "delete a step (or --count of them)"); p.add_argument("guide"); addr_flags(p); p.add_argument("--count", type=int); p.add_argument("--note")
    p = tadd("move", cmd_tug_move, "move step(s) --line N [--count K] to --after-line M or --before-line M, atomically (use this to reorder)"); p.add_argument("guide")
    p.add_argument("--line", type=int, required=True); p.add_argument("--count", type=int); p.add_argument("--after-line", type=int); p.add_argument("--before-line", type=int); p.add_argument("--note")
    p = tadd("sub", cmd_tug_sub, "replace text inside a step (or everywhere with --all)"); p.add_argument("guide"); p.add_argument("find"); p.add_argument("replace")
    addr_flags(p); p.add_argument("--all", action="store_true"); p.add_argument("--note")
    p = tadd("set", cmd_tug_set, "replace the whole guide body from a file or stdin"); p.add_argument("guide"); p.add_argument("-f", "--file"); p.add_argument("--note")
    p = tadd("new", cmd_tug_new, "create a NEW guide file modelled on an existing one (same pack), optionally chained after a guide: --like GUIDE [--after GUIDE] [--text T | -f FILE | stdin]"); p.add_argument("guide", help='new name, e.g. "Alliance/36-37 City of Dalaran"'); p.add_argument("--like", required=True, help="an existing guide in the same pack"); p.add_argument("--after", help="a guide whose [NX] should point at the new one (the new one then points at its old next guide)"); p.add_argument("--next", help="title of the guide that should follow the new one, e.g. \"32-33 Stranglethorn Vale\" (default: the old next guide of --after)"); p.add_argument("--text"); p.add_argument("-f", "--file"); p.add_argument("--note")
    p = tadd("ops", cmd_tug_ops, "send raw edit JSON ({guide, ops:[...]} or {edits:[...]}) from a file or stdin"); p.add_argument("-f", "--file")
    p = tadd("history", cmd_tug_history, "list restore points for a guide"); p.add_argument("guide")
    p = tadd("restore", cmd_tug_restore, "restore a guide: orig (as first found) or a version id from `tug history`"); p.add_argument("guide"); p.add_argument("version"); p.add_argument("--note")
    p = add("watch", cmd_watch, "ask the game to report details, stats, vendor and AH prices and owned count for items (feed section ITEM_WATCH, up to 30)"); p.add_argument("ids", nargs="*")
    p.add_argument("--add", nargs="+"); p.add_argument("--remove", nargs="+"); p.add_argument("--clear", action="store_true"); p.add_argument("--spells", nargs="+", help="spell ids to report in SPELL_WATCH: known, cooldown, usable, in range of the target")
    p = add("combat", cmd_combat, "analyse WoWCombatLog: per-fight damage, DoT uptime, idle time, mana, and a rotation model for 1-4 targets (pack, boss, pvp); --watch tells the coach after each fight")
    p.add_argument("--file"); p.add_argument("--files", type=int, default=1, help="how many newest log files to read"); p.add_argument("--me", help="player GUID if it cannot be found")
    p.add_argument("--last", type=int); p.add_argument("--kind", help="pack1..pack4, boss, pvp"); p.add_argument("--brief", action="store_true"); p.add_argument("--model", action="store_true", help="include the rotation model tables")
    p.add_argument("--watch", action="store_true"); p.add_argument("--status", action="store_true", help="is the watcher alive, which log it reads, where the readable review is"); p.add_argument("--coach", action="store_true", help="with --watch: also post each verdict to the coach inbox"); p.add_argument("--every", type=float, default=5.0); p.add_argument("--panel", action="store_true", help="with --watch: keep the overlay panel `fights` up to date (text only)"); p.add_argument("--replay", action="store_true", help="with --watch: also report fights already in the log at start")
    p = add("points", cmd_points, "what to spend the next talent point and Legacy point on (--panel updates the `points` overlay panel, --watch repeats)")
    p.add_argument("--panel", action="store_true"); p.add_argument("--watch", action="store_true"); p.add_argument("--every", type=float, default=45.0)
    p.add_argument("--legacy-free", type=int, help="Legacy points you have free (the game does not report them to addons)"); p.add_argument("--legacy-spent", action="append", help="'Perk=rank', repeatable")
    p = add("guard", cmd_guard, "watch for game errors (Lua, Guidelime parse) and dead services: undo a broken guide edit, restart services, write incidents"); p.add_argument("--watch", action="store_true"); p.add_argument("--every", type=float, default=20.0)
    p = add("incidents", cmd_incidents, "what the guard caught and did (read this at the start of a session)"); p.add_argument("--hours", type=float, default=0); p.add_argument("--limit", type=int, default=50)
    p = add("context", cmd_context, "refresh the zone-dependent overlay text (here panel, Now line, skill numbers); --watch reacts to zone, quest and level changes"); p.add_argument("--watch", action="store_true"); p.add_argument("--every", type=float, default=5.0)
    p = add("addons", cmd_addons, "the player's other addons as data: list | data <addon> [--path a.b] | prices <item id or name>... | plan (profession plans)")
    p.add_argument("what"); p.add_argument("args", nargs="*"); p.add_argument("--path", default=""); p.add_argument("--depth", type=int, default=2); p.add_argument("--full", action="store_true")
    p = add("selftest", cmd_selftest, "end-to-end test of every trigger and watcher (injects harmless test events and times each reaction)")
    p = add("master", cmd_master, "one page with everything known right now: character, points, route, professions and costs, every addon, fight patterns, problems")
    p = add("facts", cmd_facts, "hard facts for planning: flight points he really knows, hearthstone, riding, gold; and how to read every data source")
    p = add("macsync", cmd_macsync, "two-Mac sync status (it runs by itself every 5 minutes)")
    p = add("insights", cmd_insights, "findings measured from his own stored fights: demon, curses, Fear, pull size, damage per mana"); p.add_argument("--backfill", action="store_true", help="read every combat log file into the store first"); p.add_argument("--panel", action="store_true"); p.add_argument("--json", action="store_true")
    p = add("kit", cmd_kit, "class kit check: spells not trained, demon grimoires not bought, spells never used (runs by itself at every new level)"); p.add_argument("--announce", action="store_true")
    p = add("review", cmd_review, "combo review: for each past fight the combo shown, what he pressed, what to change"); p.add_argument("--panel", action="store_true"); p.add_argument("--json", action="store_true"); p.add_argument("--limit", type=int, default=5)
    p = add("combos", cmd_combos, "the combo rows tuned from his own fights: current rows, the evidence, how much data each situation has, change history")
    p = add("verdict", cmd_verdict, "show a one-line opinion in an item's tooltip in the game (Mentor: keep for AH, about 3s); up to 40 items"); p.add_argument("item", nargs="?"); p.add_argument("--text"); p.add_argument("--remove", action="store_true"); p.add_argument("--clear", action="store_true")
    dp = add("db", cmd_db, "look up Forever quests, NPCs, items, trainers and chains from the offline game database (no web search needed)")
    dsub = dp.add_subparsers(dest="dbcmd", required=True, metavar="db-command")
    def dadd(name, help_, *flags):
        p = dsub.add_parser(name, help=help_, description=help_)
        p.set_defaults(fn=cmd_db)
        for f in flags:
            p.add_argument("--" + f.replace("_", "-") if f != "klass" else "--class", dest=f, help=f)
        return p
    dsub.add_parser("status", help="is the database loaded on the server, and which build").set_defaults(fn=cmd_db)
    for nm in ("quest", "npc", "item", "object", "chain"):
        dadd(nm, "%s by --id or --name (partial names match)" % nm, "id", "name")
    dadd("search", "find quests, NPCs, items and objects by name fragment", "q")
    dadd("find-quests", "quests in a zone for a level: --zone Elwynn --level 10 --class Warlock --race Human [--tol 3]", "zone", "level", "tol", "klass", "race")
    dadd("trainers", "trainers in a zone: --zone 'Stormwind City' --like warlock", "zone", "like")
    p = dadd("waypoint", "where is an NPC or a quest's start/finish: --npc NAME | --quest ID [--which start|finish] [--set] (set pins it with TomTom and focuses the quest)", "npc", "quest", "which")
    p.add_argument("--set", action="store_true"); p.add_argument("--wid", default="w1", help="waypoint id used with --set")
    dadd("spots", "where to find the creatures a quest wants (densest spawn clusters): --quest ID or --npc NAME", "quest", "npc")
    dadd("squares", "every creature or object in a map that holds an objective of his in-progress quests (full drop lists), plus droppers of --items; defaults to his map and quest log: [--map ID] [--quests 1,2] [--items 2674,3173]", "map", "quests", "items")
    dadd("drops", "drop chances (Tnny's Mob Loot: measured on Forever, else Classic estimates): --npc NAME|ID for what it drops, or --item NAME|ID [--map ID] for who drops it", "npc", "item", "map")
    dadd("rares", "rare and rare-elite creatures in a map with levels, spawn points and top drops; defaults to his map and level: [--map ID] [--level N]", "map", "level")
    dadd("boss", "dungeon and raid boss loot with drop chances (NeedRoll): --name 'Rhahk'Zor' or --name Deadmines, or --item NAME|ID for which bosses drop it", "name", "item")
    dadd("training", "spells a class can train with cost (names via `wowui watch --spells`): --class Warlock [--level N] [--from M]", "klass", "level", "frm")
    dadd("validate", "check a guide's quest ids, class/race gates and [G] coordinates: --guide NAME [--class Warlock --race Human]", "guide", "klass", "race")
    p = add("mark", cmd_mark, "put an icon over a unit as soon as it is in view: wowui mark ID --name 'Salma Saldean' [--npc 235] --icon quest|turnin|talk|skull|star|... ; --remove / --clear"); p.add_argument("id", nargs="?", default="x")
    p.add_argument("--name"); p.add_argument("--npc", type=int); p.add_argument("--icon", default="star", choices=["star", "circle", "diamond", "triangle", "moon", "square", "cross", "skull", "quest", "turnin", "talk"])
    p.add_argument("--text"); p.add_argument("--remove", action="store_true"); p.add_argument("--clear", action="store_true")
    p = add("step", cmd_step, "skip or complete one guide step by number: wowui step skip|complete GUIDE N (the guide must be the one loaded in the game)"); p.add_argument("what", choices=["skip", "complete"]); p.add_argument("guide"); p.add_argument("n", type=int)
    p = add("marks-auto", cmd_marks_auto, "mark every unit the next guide steps are about (quest givers, turn-ins, kill targets) from the Forever database"); p.add_argument("--guide"); p.add_argument("--steps", type=int, default=12)
    p = add("sync", cmd_sync, "catch Guidelime's position up with the quests he holds (dry run; --apply skips the steps before the first one about a quest in his log)"); p.add_argument("--apply", action="store_true"); p.add_argument("--max-skip", type=int, default=40)
    p = add("deaths", cmd_deaths, "his death history (killer, place, level) and a count per place, from the event stream"); p.add_argument("--limit", type=int, default=50); p.add_argument("--compact", action="store_true")
    p = add("section", cmd_section, "print feed sections by name (e.g. wowui section FAST PVP TALENTS_TRAITS): no raw feed link needed"); p.add_argument("names", nargs="+")
    p = add("verify", cmd_verify, "contradiction guard: Guidelime's next step vs overlay tasks, waypoint and Questie focus; run it before every message that names a next step")
    p = add("route", cmd_route, "order the quests in the log into stops (turn-ins first), nearest first; --set N pins the first N stops (the first one with the arrow and quest focus)"); p.add_argument("--set", type=int); p.add_argument("--only", help="comma list of quest ids")
    add("autopsy", cmd_autopsy, "everything about the latest death in one place (events, fight, position, pet, buffs, bags, durability)")
    add("debrief", cmd_debrief, "session summary data: events by type, deaths, fights, quests, professions and your lesson notes")
    p = add("align", cmd_align, "audit the guides ahead of the player against the live quest log and Questie's completed list (STALE / HAVE / MISSING / FOCUS)"); p.add_argument("guide", nargs="?", help="current guide (default: read from the game)")
    p.add_argument("--ahead", type=int, default=2, help="how many guides after it to check"); p.add_argument("--also", help="comma list of extra guides (side trips off the [NX] chain)"); p.add_argument("--completed", help="extra completed quest ids")
    p = add("pin", cmd_pin, "put an urgent task at the top of what is left in the current guide AND add it to the overlay panel, so they agree"); p.add_argument("text", help="a Guidelime step, e.g. 'Buy 2 Linen Cloth [AH]'")
    p.add_argument("--go", help="coordinates like '61.9,30.6Stormwind City' (adds [G..])"); p.add_argument("--guide"); p.add_argument("--panel", default="next"); p.add_argument("--id"); p.add_argument("--note"); p.add_argument("--no-overlay", action="store_true")
    tadd("status", cmd_tug_status, "pending/applied edits and whether the player still needs to /reload")
    a = ap.parse_args()
    a.fn(a)


if __name__ == "__main__":
    main()
