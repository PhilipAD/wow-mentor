"""Read Wowhead Forever pages through a real, visible Chrome window that YOU open and approve (`wowui whb`).

Wowhead's list, entity and search pages sit behind a bot challenge. This tool does not solve it and never tries to: it opens a dedicated
Chrome profile on your computer, and if Wowhead shows a challenge it stops and says `needs_human`, so you complete it in that window
yourself. After that it reads pages one at a time through the same window (navigate, read the page's own embedded data, close nothing),
slowly (a minimum gap and an hourly cap), and caches what it found. Use it only with Wowhead's permission; it is meant for a player's own
mentor, not for copying the site. For single ids prefer `wowui wh` (Wowhead's open tooltip endpoint through the server, no browser).

How it talks to Chrome: Chrome's remote-debugging port on 127.0.0.1 and a tiny standard-library WebSocket client (no Playwright, no
downloads). Only /forever/... and /search pages on www.wowhead.com can be requested. Pure stdlib; Python 3.9+.
"""
import base64, hashlib, json, os, random, re, shutil, socket, struct, subprocess, sys, time, urllib.error, urllib.request

HOST = "www.wowhead.com"
PORT = 9223
MIN_GAP = 2.0                   # seconds between two page loads (a little random jitter is added)
PER_HOUR = 200
COOLDOWN = 600                  # after a challenge or a refusal nothing more is requested for this long unless `get --retry-now`
CACHE_TTL = 7 * 86400
MAX_HTML = 8_000_000
ALLOWED = re.compile(r"^/(forever(/[A-Za-z0-9_:=.,;%/ '&+-]*)?|search\?[A-Za-z0-9_:=.,;%/ '&+-]*)\Z")
CHALLENGE = ("awswaf", "aws-waf", "gokuprops", "challenge.js", "human verification", "confirm you are human", "verify you are human")


class WhError(Exception):
    def __init__(self, msg, **extra):
        super().__init__(msg)
        self.msg, self.extra = msg, extra


# ---------------------------------------------------------------- paths and state
def home():
    h = os.environ.get("WOWMENTOR_HOME")
    if h:
        return os.path.abspath(os.path.expanduser(h))
    if sys.platform == "win32":
        return os.path.join(os.environ.get("APPDATA") or os.path.expanduser("~"), "WoWMentor")
    return os.path.expanduser("~/.config/wowmentor")


def state_path():
    return os.path.join(home(), "data", "whb_state.json")


def cache_dir():
    d = os.path.join(home(), "data", "wh_pages")
    os.makedirs(d, exist_ok=True)
    return d


def profile_dir():
    return os.path.join(home(), "wh-chrome-profile")


def load_state():
    try:
        with open(state_path(), encoding="utf-8") as f:
            d = json.load(f)
            return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def save_state(st):
    os.makedirs(os.path.dirname(state_path()), exist_ok=True)
    tmp = state_path() + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(st, f)
    os.replace(tmp, state_path())


# ---------------------------------------------------------------- minimal websocket client (client frames are masked, RFC 6455)
def ws_frame(payload, opcode=1, mask=True):
    data = payload.encode("utf-8") if isinstance(payload, str) else payload
    head = bytes([0x80 | opcode])
    n = len(data)
    m = 0x80 if mask else 0
    if n < 126:
        head += bytes([m | n])
    elif n < 65536:
        head += bytes([m | 126]) + struct.pack(">H", n)
    else:
        head += bytes([m | 127]) + struct.pack(">Q", n)
    if mask:
        key = os.urandom(4)
        data = bytes(b ^ key[i % 4] for i, b in enumerate(data))
        return head + key + data
    return head + data


class WS(object):
    def __init__(self, url, timeout=30):
        m = re.match(r"^ws://([^/:]+):(\d+)(/.*)$", url)
        if not m or m.group(1) not in ("127.0.0.1", "localhost"):
            raise WhError("refusing a websocket address that is not on this computer: %s" % url[:60])
        self.sock = socket.create_connection((m.group(1), int(m.group(2))), timeout=timeout)
        self.sock.settimeout(timeout)
        key = base64.b64encode(os.urandom(16)).decode()
        self.sock.sendall(("GET %s HTTP/1.1\r\nHost: %s:%s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\n"
                           "Sec-WebSocket-Version: 13\r\n\r\n" % (m.group(3), m.group(1), m.group(2), key)).encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            chunk = self.sock.recv(4096)
            if not chunk:
                raise WhError("the browser closed the connection")
            buf += chunk
        head, _, self.buf = buf.partition(b"\r\n\r\n")
        if b" 101 " not in head.split(b"\r\n")[0]:
            raise WhError("the browser refused the debugging connection: %s" % head.split(b"\r\n")[0][:60].decode("latin1"))

    def _need(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise WhError("the browser closed the connection")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def send(self, text):
        self.sock.sendall(ws_frame(text))

    def recv(self):
        """The next complete text message (answers pings, joins fragments); None when the peer closes."""
        parts = []
        while True:
            b1, b2 = self._need(2)
            op, ln = b1 & 0x0F, b2 & 0x7F
            if ln == 126:
                ln = struct.unpack(">H", self._need(2))[0]
            elif ln == 127:
                ln = struct.unpack(">Q", self._need(8))[0]
            if ln > 64_000_000:
                raise WhError("message from the browser is too large")
            key = self._need(4) if b2 & 0x80 else None
            data = self._need(ln)
            if key:
                data = bytes(b ^ key[i % 4] for i, b in enumerate(data))
            if op == 8:
                return None
            if op == 9:
                self.sock.sendall(ws_frame(data, 10))
                continue
            if op == 10:
                continue
            parts.append(data)
            if b1 & 0x80:
                return b"".join(parts).decode("utf-8", "replace")

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass


class CDP(object):
    def __init__(self, ws):
        self.ws, self.n = ws, 0

    def call(self, method, params=None, wait_event=None, timeout=30):
        self.n += 1
        mid = self.n
        self.ws.send(json.dumps({"id": mid, "method": method, "params": params or {}}))
        deadline, got_event, result = time.time() + timeout, wait_event is None, None
        self.ws.sock.settimeout(timeout)
        while True:
            if time.time() > deadline:
                raise WhError("timed out waiting for the browser (%s)" % method)
            msg = self.ws.recv()
            if msg is None:
                raise WhError("the browser closed the connection")
            try:
                d = json.loads(msg)
            except ValueError:
                continue
            if d.get("id") == mid:
                if "error" in d:
                    raise WhError("browser error in %s: %s" % (method, str(d["error"])[:120]))
                result = d.get("result", {})
                if got_event:
                    return result
            elif wait_event and d.get("method") == wait_event:
                got_event = True
                if result is not None:
                    return result


# ---------------------------------------------------------------- browser control
def _get_json(url, timeout=5):
    req = urllib.request.Request(url, headers={"User-Agent": "wow-mentor-whb"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def chrome_binary():
    cands = ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "/usr/bin/google-chrome", "/usr/bin/chromium",
             os.path.expandvars(r"%ProgramFiles%\Google\Chrome\Application\chrome.exe"),
             os.path.expandvars(r"%ProgramFiles(x86)%\Google\Chrome\Application\chrome.exe"),
             os.path.expandvars(r"%LocalAppData%\Google\Chrome\Application\chrome.exe")]
    return next((c for c in cands if os.path.exists(c)), None) or shutil.which("google-chrome") or shutil.which("chromium")


def tabs(port=PORT):
    return [t for t in _get_json("http://127.0.0.1:%d/json/list" % port) if t.get("type") == "page"]


def is_up(port=PORT):
    try:
        _get_json("http://127.0.0.1:%d/json/version" % port, timeout=2)
        return True
    except (OSError, ValueError, urllib.error.URLError):
        return False


def start(port=PORT, url="https://%s/forever" % HOST):
    """Open the dedicated, visible Chrome window (its own profile, so your normal Chrome is untouched)."""
    if is_up(port):
        return {"ok": True, "already_running": True, "port": port}
    exe = chrome_binary()
    if not exe:
        raise WhError("Chrome was not found: install Google Chrome")
    os.makedirs(profile_dir(), exist_ok=True)
    args = [exe, "--user-data-dir=" + profile_dir(), "--remote-debugging-port=%d" % port, "--remote-debugging-address=127.0.0.1",
            "--no-first-run", "--no-default-browser-check", "--new-window", url]
    subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True)
    for _ in range(40):
        if is_up(port):
            return {"ok": True, "started": True, "port": port, "profile": profile_dir(),
                    "next": "A Chrome window opened on this computer. If Wowhead shows a human check, complete it there yourself, then run `wowui whb status`."}
        time.sleep(0.5)
    raise WhError("Chrome did not open its debugging port; close any Chrome that uses %s and try again" % profile_dir())


def stop(port=PORT):
    if not is_up(port):
        return {"ok": True, "was_running": False}
    t = _get_json("http://127.0.0.1:%d/json/version" % port)
    ws = WS(t["webSocketDebuggerUrl"])
    try:
        CDP(ws).call("Browser.close", timeout=5)
    except WhError:
        pass
    finally:
        ws.close()
    return {"ok": True, "was_running": True}


# ---------------------------------------------------------------- page reading
def check_path(path):
    if not isinstance(path, str) or not path.startswith("/") or ".." in path or not ALLOWED.match(path):
        raise WhError("only /forever/... pages and /search?... on %s can be read (got %r)" % (HOST, str(path)[:60]))
    return path


def looks_like_challenge(html):
    low = (html or "")[:60000].lower()
    return any(m in low for m in CHALLENGE) and ("wowhead" not in low or len(html) < 30000)


def _balanced(text, i):
    """Index just past the {...} or [...] value that starts at text[i], respecting strings; None if it never closes."""
    open_, close = text[i], {"{": "}", "[": "]"}.get(text[i])
    if not close:
        return None
    depth, j, n, quote = 0, i, len(text), None
    while j < n:
        c = text[j]
        if quote:
            if c == "\\":
                j += 1
            elif c == quote:
                quote = None
        elif c in "\"'":
            quote = c
        elif c == open_:
            depth += 1
        elif c == close:
            depth -= 1
            if depth == 0:
                return j + 1
        j += 1
    return None


def _js_to_json(s):
    """JavaScript object/array literal -> JSON text: single-quoted strings, unquoted keys and trailing commas (what Wowhead pages embed)."""
    out, i, n = [], 0, len(s)
    simple = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f", "/": "/", "\\": "\\", "'": "'", '"': '"', "0": "\0"}
    while i < n:
        c = s[i]
        if c in "\"'":
            q, j, buf = c, i + 1, []
            while j < n and s[j] != q:
                if s[j] == "\\" and j + 1 < n:
                    e = s[j + 1]
                    if e == "u" and re.match(r"[0-9a-fA-F]{4}", s[j + 2:j + 6]):
                        buf.append(chr(int(s[j + 2:j + 6], 16)))
                        j += 6
                        continue
                    buf.append(simple.get(e, e))
                    j += 2
                    continue
                buf.append(s[j])
                j += 1
            out.append(json.dumps("".join(buf), ensure_ascii=False))
            i = j + 1
        elif c.isalpha() or c in "_$":
            j = i
            while j < n and (s[j].isalnum() or s[j] in "_$"):
                j += 1
            word, k = s[i:j], j
            while k < n and s[k] in " \t\r\n":
                k += 1
            if k < n and s[k] == ":":
                out.append(json.dumps(word))
            elif word in ("true", "false", "null"):
                out.append(word)
            elif word == "undefined":
                out.append("null")
            else:
                out.append(json.dumps(word))
            i = j
        elif c == ",":
            k = i + 1
            while k < n and s[k] in " \t\r\n":
                k += 1
            if k < n and s[k] in "}]":
                i += 1
                continue
            out.append(c)
            i += 1
        else:
            out.append(c)
            i += 1
    return "".join(out)


def _loads(s):
    try:
        return json.loads(s)
    except ValueError:
        pass
    try:
        return json.loads(_js_to_json(s))
    except ValueError:
        return None


def extract(html):
    """What a Wowhead page carries as data: its title, list views (rows), entity objects (g_<type>[id] = {...}), Gatherer data and map pins."""
    out = {"title": None, "listviews": [], "entities": [], "gatherer": [], "maps": []}
    m = re.search(r"<title>(.*?)</title>", html, re.S | re.I)
    if m:
        out["title"] = re.sub(r"\s+", " ", m.group(1)).strip()
    for m in re.finditer(r"new Listview\(\s*\{", html):
        end = _balanced(html, m.end() - 1)
        if not end:
            continue
        body = html[m.end() - 1:end]
        data = None
        dm = re.search(r"[\"']?data[\"']?\s*:\s*\[", body)
        if dm:
            e2 = _balanced(body, dm.end() - 1)
            data = _loads(body[dm.end() - 1:e2]) if e2 else None
        idm = re.search(r"[\"']?id[\"']?\s*:\s*[\"']([\w-]+)[\"']", body)
        tm = re.search(r"[\"']?template[\"']?\s*:\s*[\"']([\w-]+)[\"']", body)
        if isinstance(data, list):
            out["listviews"].append({"id": idm.group(1) if idm else None, "template": tm.group(1) if tm else None, "count": len(data), "rows": data})
    for m in re.finditer(r"\bg_([a-z_]+)\[(\d+)\]\s*[=,]\s*\{", html):       # `g_quests[1] = {...}` and `$.extend(g_quests[1], {...})`
        end = _balanced(html, m.end() - 1)
        obj = _loads(html[m.end() - 1:end]) if end else None
        if isinstance(obj, dict):
            out["entities"].append({"type": m.group(1), "id": int(m.group(2)), "data": obj})
    for m in re.finditer(r"WH\.Gatherer\.addData\(\s*(\d+)\s*,\s*(\d+)\s*,\s*\{", html):
        end = _balanced(html, m.end() - 1)
        obj = _loads(html[m.end() - 1:end]) if end else None
        if isinstance(obj, dict):
            out["gatherer"].append({"type": int(m.group(1)), "build": int(m.group(2)), "data": obj})
    for m in re.finditer(r"new (?:ShowOnMap|ShowonMap|Mapper)\(\s*\{", html):
        end = _balanced(html, m.end() - 1)
        obj = _loads(html[m.end() - 1:end]) if end else None
        if isinstance(obj, dict):
            out["maps"].append(obj)
    return out


def _cache_file(path):
    return os.path.join(cache_dir(), hashlib.sha1(path.encode()).hexdigest()[:20] + ".json")


def status(port=PORT):
    st = load_state()
    now = time.time()
    recent = [t for t in st.get("loads", []) if now - t < 3600]
    out = {"ok": True, "running": is_up(port), "port": port, "pages_last_hour": len(recent), "limit_per_hour": PER_HOUR,
           "min_gap_s": MIN_GAP, "cooldown_until": st.get("cooldown_until") if st.get("cooldown_until", 0) > now else None,
           "last_challenge": st.get("last_challenge"), "profile": profile_dir()}
    if out["running"]:
        try:
            ts = tabs(port)
            out["tabs"] = [{"title": t.get("title", "")[:80], "url": t.get("url", "")[:120]} for t in ts][:5]
            out["needs_human"] = any(looks_like_challenge(t.get("title", "")) for t in ts)
        except (OSError, ValueError, urllib.error.URLError):
            pass
    return out


def get(path, port=PORT, fresh=False, retry_now=False, save_html=None, sleep=time.sleep, clock=time.time):
    """Read one page. Returns the extraction (cached for a week). Raises WhError with needs_human=True when Wowhead shows a challenge."""
    check_path(path)
    cf = _cache_file(path)
    if not fresh:
        try:
            with open(cf, encoding="utf-8") as f:
                c = json.load(f)
            if clock() - c.get("t", 0) < CACHE_TTL and not save_html:
                return dict(c["result"], cached=True)
        except (OSError, ValueError, KeyError):
            pass
    st = load_state()
    now = clock()
    if st.get("cooldown_until", 0) > now and not retry_now:
        raise WhError("paused after a refusal or a challenge until %s; fix it in the browser window, then use --retry-now" % time.strftime("%H:%M:%S", time.localtime(st["cooldown_until"])),
                      needs_human=bool(st.get("last_challenge")), cooldown=True)
    st["loads"] = [t for t in st.get("loads", []) if now - t < 3600]
    if len(st["loads"]) >= PER_HOUR:
        raise WhError("limit of %d pages per hour reached" % PER_HOUR)
    if not is_up(port):
        raise WhError("the browser is not running: `wowui whb start` first")
    gap = MIN_GAP + random.uniform(0, 0.8) - (now - (st["loads"][-1] if st["loads"] else 0))
    if gap > 0:
        sleep(gap)
    st["loads"].append(clock())
    save_state(st)
    ts = tabs(port)
    if not ts:
        raise WhError("no browser tab is open")
    ws = WS(ts[0]["webSocketDebuggerUrl"], timeout=45)
    try:
        cdp = CDP(ws)
        cdp.call("Page.enable")
        cdp.call("Page.navigate", {"url": "https://%s%s" % (HOST, path)}, wait_event="Page.loadEventFired", timeout=45)
        sleep(1.0)
        r = cdp.call("Runtime.evaluate", {"expression": "document.documentElement.outerHTML", "returnByValue": True}, timeout=30)
        html = (r.get("result") or {}).get("value") or ""
    finally:
        ws.close()
    if len(html) > MAX_HTML:
        raise WhError("page is larger than %d bytes" % MAX_HTML)
    if looks_like_challenge(html):
        st = load_state()
        st["cooldown_until"], st["last_challenge"] = clock() + COOLDOWN, time.strftime("%Y-%m-%d %H:%M:%S")
        save_state(st)
        raise WhError("Wowhead is showing a human check in the browser window: complete it there yourself, then run `wowui whb get %s --retry-now`" % path,
                      needs_human=True)
    if save_html:
        with open(save_html, "w", encoding="utf-8") as f:
            f.write(html)
    st = load_state()
    if st.pop("cooldown_until", None) is not None:            # a page came through, so the human check was completed
        save_state(st)
    result = {"ok": True, "path": path, "bytes": len(html), "cached": False}
    result.update(extract(html))
    with open(cf, "w", encoding="utf-8") as f:
        json.dump({"t": clock(), "result": result}, f)
    return result
