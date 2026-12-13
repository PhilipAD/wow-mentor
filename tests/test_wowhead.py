import json, os, subprocess, sys, tempfile, threading, unittest
from http.server import BaseHTTPRequestHandler, HTTPServer

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from helpers import RunningServer, jhttp
from wowmentor.server import wowhead as W

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
QUEST = {"name": "Horrors in the Highland", "tooltip": "<table><tr><td><b class=\"q\">Horrors in the Highland</b></td><th>Level 31</th></tr></table>"
         "<table><tr><td><br />Kill a Highland Horror &amp; bring its root core.<br /><br />Requirements:<br /> - Horrible Rootcore</td></tr></table>"}
NPC = {"name": "Pix Xizzix", "tooltip": "<b>Pix Xizzix</b><br>Level 60", "map": {"zone": 33, "coords": {"0": [[28.4, 75.8], [29.0, 76.0]]}}}


class Fake(object):
    """fetch(url) -> (status, json); records the urls."""
    def __init__(self, table):
        self.table, self.urls = table, []

    def __call__(self, url):
        self.urls.append(url)
        v = self.table.get(url.rsplit("/tooltip/", 1)[1])
        if isinstance(v, Exception):
            raise v
        return (200, v) if v is not None else (404, None)


class WowheadUnitTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="wowmentor-wh-")
        self.now = [1000.0]
        self.slept = []
        self.fake = Fake({"quest/95646": QUEST, "npc/227853": NPC})
        self.wh = W.Wowhead(self.tmp, fetch=self.fake, clock=lambda: self.now[0], sleep=lambda s: (self.slept.append(s), self.now.__setitem__(0, self.now[0] + s)))
        os.environ.pop("WOWMENTOR_WH_OFF", None)

    def test_text_and_coords(self):
        self.assertEqual(W.plain("<b>A</b><br />B &amp; C<br /><br /><br /><br />D"), "A\nB & C\n\nD")
        code, r = self.wh.tooltip("quest", 95646)
        self.assertEqual((code, r["name"], r["level"], r["cached"]), (200, "Horrors in the Highland", 31, False))
        self.assertIn("Kill a Highland Horror & bring its root core.", r["text"])
        self.assertNotIn("<", r["text"])
        code, n = self.wh.tooltip("npc", 227853)
        self.assertEqual(n["coords"], {"zone": 33, "points": [{"x": 28.4, "y": 75.8}, {"x": 29.0, "y": 76.0}]})
        self.assertNotIn("coords", r)
        self.assertIsNone(W.coords_of({"map": {"coords": {"0": [["x", 1]]}}}))
        self.assertIn("raw", self.wh.tooltip("quest", 95646, raw=True)[1])

    def test_cache_negative_cache_and_fresh(self):
        self.wh.tooltip("quest", 95646)
        code, r = self.wh.tooltip("quest", 95646)
        self.assertEqual((code, r["cached"]), (200, True))
        self.assertEqual(len(self.fake.urls), 1, "second lookup came from the cache")
        self.wh.tooltip("quest", 95646, fresh=True)
        self.assertEqual(len(self.fake.urls), 2)
        self.assertEqual(self.wh.tooltip("quest", 1)[0], 404)
        self.assertEqual(self.wh.tooltip("quest", 1)[0], 404)
        self.assertEqual(len(self.fake.urls), 3, "a missing id is remembered")
        self.now[0] += W.NEG_TTL + 1
        self.wh.tooltip("quest", 1)
        self.assertEqual(len(self.fake.urls), 4)
        # the cache survives a restart
        again = W.Wowhead(self.tmp, fetch=self.fake, clock=lambda: self.now[0], sleep=lambda s: None)
        self.assertTrue(again.tooltip("npc", 227853)[1]["cached"] if "npc/227853" in again.cache else True)
        n = len(self.fake.urls)
        again.tooltip("quest", 95646)
        self.assertEqual(len(self.fake.urls), n, "disk cache reused")

    def test_rate_limits_and_validation(self):
        self.wh.tooltip("quest", 95646)
        self.wh.tooltip("npc", 227853)
        self.assertTrue(self.slept and self.slept[0] > 0, "a minimum gap is kept between network requests")
        for bad in (("bogus", 1), ("quest", 0), ("quest", 10 ** 8), ("quest", "5"), ("quest", -3)):
            self.assertEqual(self.wh.tooltip(*bad)[0], 400, bad)
        wh = W.Wowhead(self.tmp + "x", fetch=Fake({}), clock=lambda: self.now[0], sleep=lambda s: self.now.__setitem__(0, self.now[0] + 0.01))
        os.makedirs(self.tmp + "x", exist_ok=True)
        codes = [wh.tooltip("item", i)[0] for i in range(1, W.PER_HOUR + 5)]
        self.assertEqual(codes[:W.PER_HOUR], [404] * W.PER_HOUR)
        self.assertEqual(set(codes[W.PER_HOUR:]), {429}, "past the hourly limit nothing more is sent")
        self.assertEqual(wh.status()["requests_last_hour"], W.PER_HOUR)

    def test_failures_are_answers_and_stale_cache_survives(self):
        self.wh.tooltip("quest", 95646)
        self.fake.table["quest/95646"] = OSError("down")
        code, r = self.wh.tooltip("quest", 95646, fresh=True)
        self.assertEqual((code, r.get("stale")), (200, True), "a cached copy is better than an error")
        code, r = self.wh.tooltip("quest", 5)
        self.assertEqual(code, 404)
        self.fake.table["quest/6"] = OSError("down")
        code, r = self.wh.tooltip("quest", 6)
        self.assertEqual((code, r["ok"]), (502, False))
        self.assertNotIn("down", json.dumps(r), "no internal detail leaks")
        self.assertIn("quest/6", self.wh.status()["last_error"])
        os.environ["WOWMENTOR_WH_OFF"] = "1"
        try:
            self.assertEqual(self.wh.tooltip("quest", 95646)[0], 503)
        finally:
            os.environ.pop("WOWMENTOR_WH_OFF", None)


class _Handler(BaseHTTPRequestHandler):
    seen = []

    def do_GET(self):
        _Handler.seen.append((self.path, self.headers.get("User-Agent"), self.headers.get("X-Api-Key")))
        body = {"/forever/tooltip/quest/95646": QUEST, "/forever/tooltip/npc/227853": NPC}.get(self.path)
        if self.path == "/forever/tooltip/quest/7":
            self.send_response(302); self.send_header("Location", "http://127.0.0.1:1/x"); self.end_headers(); return
        data = json.dumps(body or {}).encode()
        self.send_response(200 if body else 404)
        self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(data))); self.end_headers()
        self.wfile.write(data)

    def log_message(self, *a):
        pass


class WowheadServerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fake = HTTPServer(("127.0.0.1", 0), _Handler)
        threading.Thread(target=cls.fake.serve_forever, daemon=True).start()
        cls.env = {k: os.environ.get(k) for k in ("WOWMENTOR_WH_BASE", "WOWMENTOR_WH_KEY", "WOWMENTOR_WH_OFF")}
        os.environ["WOWMENTOR_WH_BASE"] = "http://127.0.0.1:%d/forever" % cls.fake.server_address[1]
        os.environ["WOWMENTOR_WH_KEY"] = "test-key"
        os.environ.pop("WOWMENTOR_WH_OFF", None)
        cls.s = RunningServer()

    @classmethod
    def tearDownClass(cls):
        cls.s.close()
        cls.fake.shutdown(); cls.fake.server_close()
        for k, v in cls.env.items():
            os.environ.pop(k, None) if v is None else os.environ.__setitem__(k, v)

    def test_route_cache_and_polite_headers(self):
        code, r = jhttp(self.s.ui + "/wh/tooltip?type=npc&id=227853")
        self.assertEqual(code, 200, r)
        self.assertEqual(r["coords"]["zone"], 33)
        path, ua, key = [x for x in _Handler.seen if x[0].endswith("npc/227853")][0]
        self.assertTrue(ua.startswith("wow-mentor/"), ua)
        self.assertEqual(key, "test-key")
        n = len(_Handler.seen)
        self.assertTrue(jhttp(self.s.ui + "/wh/tooltip?type=npc&id=227853")[1]["cached"])
        self.assertEqual(len(_Handler.seen), n)
        self.assertEqual(jhttp(self.s.ui + "/wh/tooltip?type=quest&id=nope")[0], 400)
        self.assertEqual(jhttp(self.s.ui + "/wh/tooltip?type=quest&id=4040404")[0], 404)
        code, r = jhttp(self.s.ui + "/wh/tooltip?type=quest&id=7")
        self.assertEqual(code, 502, "a redirect is never followed")
        self.assertEqual(jhttp(self.s.ui + "/wh/status")[1]["cached"] >= 1, True)
        self.assertEqual(jhttp(self.s.ui + "/wh/nothing")[0], 404)
        self.assertEqual(jhttp(self.s.base + "/wh/tooltip?type=npc&id=227853")[0] in (401, 403, 404), True, "needs the secret path")

    def test_cli(self):
        env = dict(os.environ, WOWUI_URL=self.s.ui, PYTHONPATH=ROOT)
        run = lambda *a: subprocess.run([sys.executable, "-m", "wowmentor.agent", "wh"] + list(a), capture_output=True, text=True, env=env, cwd=ROOT, timeout=60)
        r = run("quest", "95646")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(json.loads(r.stdout)["name"], "Horrors in the Highland")
        r = run("quest", "95646", "--text-only")
        self.assertIn("Horrible Rootcore", r.stdout)
        self.assertNotEqual(run("quest", "4040404").returncode, 0)
        self.assertEqual(json.loads(run("status").stdout)["ok"], True)


if __name__ == "__main__":
    unittest.main()
