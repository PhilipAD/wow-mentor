import base64, hashlib, json, os, socket, struct, sys, tempfile, threading, unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import whbrowser as B

GOOD = """<html><head><title>Quests in Wetlands - Forever - Wowhead</title></head><body>wowhead
<script>
new Listview({template: 'quest', id: 'quests', name: 'Quests', data: [{id:101,name:"Young Crocolisk Skins",level:22},{id:102,name:'It\\'s "Fine"',level:23,},]});
g_quests[101] = {name_enus: "Young Crocolisk Skins", reqlevel: 18};
$.extend(g_quests[95646], {"category":16732,"id":95646,"level":31,"name":"Horrors in the Highland","reqlevel":24,"xp":3150});
new Mapper({"parent":"x","objectives":{"11":{"zone":"Wetlands","levels":[[{"type":1,"point":"start","name":"Rethiel","coord":[56.2,40.4]}]]}}});
WH.Gatherer.addData(3, 1795560267, {"5": {"name_enus": "Wrack"}});
new ShowOnMap({zone: 33, alliancequests: [{name: "Pix", coords: [[28.4, 75.8]]}]});
</script>""" + "x" * 31000 + "</body></html>"
CHALLENGE_PAGE = "<html><head><title>Human Verification</title></head><body><script src='https://x.awswaf.com/challenge.js'></script></body></html>"
GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


class FakeChrome(object):
    """HTTP /json/* plus a websocket endpoint that speaks the few CDP calls whbrowser uses."""
    def __init__(self):
        self.html = GOOD
        self.loads = 0
        self.sock = socket.socket()
        self.sock.bind(("127.0.0.1", 0))
        self.sock.listen(5)
        self.port = self.sock.getsockname()[1]
        threading.Thread(target=self.loop, daemon=True).start()

    def loop(self):
        while True:
            try:
                c, _ = self.sock.accept()
            except OSError:
                return
            threading.Thread(target=self.serve, args=(c,), daemon=True).start()

    def serve(self, c):
        try:
            buf = b""
            while b"\r\n\r\n" not in buf:
                d = c.recv(4096)
                if not d:
                    return
                buf += d
            head = buf.split(b"\r\n\r\n")[0].decode()
            line = head.split("\r\n")[0]
            path = line.split(" ")[1]
            if path == "/json/version":
                self.http(c, {"webSocketDebuggerUrl": "ws://127.0.0.1:%d/devtools/browser/x" % self.port})
            elif path == "/json/list":
                self.http(c, [{"type": "page", "title": "t", "url": "https://www.wowhead.com/forever",
                               "webSocketDebuggerUrl": "ws://127.0.0.1:%d/devtools/page/1" % self.port}])
            elif "Upgrade: websocket" in head:
                key = [l.split(": ")[1] for l in head.split("\r\n") if l.lower().startswith("sec-websocket-key")][0]
                acc = base64.b64encode(hashlib.sha1((key + GUID).encode()).digest()).decode()
                c.sendall(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n" % acc).encode())
                self.cdp(c)
        except OSError:
            pass
        finally:
            c.close()

    def http(self, c, obj):
        body = json.dumps(obj).encode()
        c.sendall(b"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)

    def read(self, c):
        def need(n):
            out = b""
            while len(out) < n:
                d = c.recv(n - len(out))
                if not d:
                    raise OSError
                out += d
            return out
        b1, b2 = need(2)
        ln = b2 & 0x7F
        if ln == 126:
            ln = struct.unpack(">H", need(2))[0]
        elif ln == 127:
            ln = struct.unpack(">Q", need(8))[0]
        key = need(4)
        data = bytes(b ^ key[i % 4] for i, b in enumerate(need(ln)))
        return json.loads(data)

    def cdp(self, c):
        while True:
            m = self.read(c)
            res = {}
            if m["method"] == "Runtime.evaluate":
                res = {"result": {"type": "string", "value": self.html}}
            c.sendall(B.ws_frame(json.dumps({"id": m["id"], "result": res}), mask=False))
            if m["method"] == "Page.navigate":
                self.loads += 1
                c.sendall(B.ws_frame(json.dumps({"method": "Page.loadEventFired", "params": {}}), mask=False))

    def close(self):
        self.sock.close()


class WhBrowserTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="wowmentor-whb-")
        self.old = os.environ.get("WOWMENTOR_HOME")
        os.environ["WOWMENTOR_HOME"] = self.tmp
        self.chrome = FakeChrome()
        self.slept = []
        self.sleep = lambda s: self.slept.append(s)

    def tearDown(self):
        self.chrome.close()
        if self.old is None:
            os.environ.pop("WOWMENTOR_HOME", None)
        else:
            os.environ["WOWMENTOR_HOME"] = self.old

    def get(self, path="/forever/quests/zone:33", **kw):
        return B.get(path, port=self.chrome.port, sleep=self.sleep, **kw)

    def test_frames_roundtrip(self):
        for n in (0, 5, 125, 126, 70000):
            f = B.ws_frame("a" * n, mask=False)
            self.assertEqual(f[0], 0x81)
            self.assertEqual(f[-n:] if n else b"", b"a" * n)
        self.assertNotEqual(B.ws_frame("hello")[6:], b"hello", "client frames are masked")

    def test_extract(self):
        x = B.extract(GOOD)
        self.assertEqual(x["title"], "Quests in Wetlands - Forever - Wowhead")
        lv = x["listviews"][0]
        self.assertEqual((lv["id"], lv["template"], lv["count"]), ("quests", "quest", 2))
        self.assertEqual(lv["rows"][0]["name"], "Young Crocolisk Skins")
        self.assertEqual([(e["id"], e["data"].get("reqlevel")) for e in x["entities"]], [(101, 18), (95646, 24)], "both `= {` and `, {` forms")
        self.assertEqual(x["entities"][1]["data"]["name"], "Horrors in the Highland")
        self.assertEqual(x["maps"][0]["objectives"]["11"]["levels"][0][0]["coord"], [56.2, 40.4])
        self.assertEqual(x["gatherer"][0]["data"]["5"]["name_enus"], "Wrack")
        self.assertEqual(x["maps"][1]["zone"], 33, "maps come in page order")
        self.assertEqual(B.extract("<html>nothing</html>")["listviews"], [])

    def test_paths_are_restricted(self):
        for ok in ("/forever/quests", "/forever/items/quality:4/slot:17", "/forever/npc=227853", "/search?q=destiny"):
            self.assertEqual(B.check_path(ok), ok)
        for bad in ("/", "/forever/../account", "https://evil.example/forever", "/api/x", "forever/quests", "/forever/a\nb", "/login", "/forever/<script>"):
            with self.assertRaises(B.WhError, msg=bad):
                B.check_path(bad)

    def test_get_reads_caches_and_paces(self):
        r = self.get()
        self.assertEqual((r["cached"], r["listviews"][0]["count"]), (False, 2))
        self.assertEqual(self.chrome.loads, 1)
        self.assertTrue(self.get()["cached"])
        self.assertEqual(self.chrome.loads, 1, "the second read came from the cache")
        self.get("/forever/quests/zone:34")
        self.assertTrue(self.slept and self.slept[-1] >= 0, self.slept)
        self.assertEqual(self.chrome.loads, 2)
        self.assertEqual(B.status(self.chrome.port)["pages_last_hour"], 2)
        out = os.path.join(self.tmp, "p.html")
        self.get("/forever/quests/zone:33", fresh=True, save_html=out)
        with open(out, encoding="utf-8") as fh:
            self.assertIn("Listview", fh.read())

    def test_a_challenge_stops_the_tool_and_waits_for_a_human(self):
        self.chrome.html = CHALLENGE_PAGE
        with self.assertRaises(B.WhError) as cm:
            self.get("/forever/items")
        self.assertTrue(cm.exception.extra["needs_human"])
        self.assertIn("complete it there yourself", cm.exception.msg)
        n = self.chrome.loads
        with self.assertRaises(B.WhError) as cm:                                  # nothing more is requested during the cooldown
            self.get("/forever/items")
        self.assertTrue(cm.exception.extra.get("cooldown"))
        self.assertEqual(self.chrome.loads, n)
        self.chrome.html = GOOD                                                   # the human completed the check
        self.assertEqual(self.get("/forever/items", retry_now=True)["ok"], True)
        self.assertIsNone(B.status(self.chrome.port)["cooldown_until"], "a page came through: the cooldown is cleared")

    def test_limits_and_not_running(self):
        old = B.PER_HOUR
        B.PER_HOUR = 2
        try:
            self.get("/forever/a1")
            self.get("/forever/a2")
            with self.assertRaises(B.WhError) as cm:
                self.get("/forever/a3")
            self.assertIn("limit", cm.exception.msg)
        finally:
            B.PER_HOUR = old
        with self.assertRaises(B.WhError) as cm:
            B.get("/forever/zzz", port=1, sleep=self.sleep)
        self.assertIn("not running", cm.exception.msg)

    def test_websocket_must_be_local(self):
        with self.assertRaises(B.WhError):
            B.WS("ws://203.0.113.9:9222/devtools/page/1")


if __name__ == "__main__":
    unittest.main()
