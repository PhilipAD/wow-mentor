import os, shutil, sys, tempfile, unittest
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from helpers import RunningServer, jhttp
from wowmentor.bridge import guidesync as G
from wowmentor.server import tugdoc

FIX = os.path.join(os.path.dirname(os.path.abspath(__file__)), "fixtures", "guides")


class GuideSyncTests(unittest.TestCase):
    def setUp(self):
        self.s = RunningServer()
        self.tmp = tempfile.mkdtemp(prefix="wowmentor-gs-")
        self.addons = os.path.join(self.tmp, "AddOns")
        pack = os.path.join(self.addons, "Guidelime_SamplePack", "Guides", "Zones")
        os.makedirs(pack)
        for f in os.listdir(FIX):
            shutil.copyfile(os.path.join(FIX, f), os.path.join(pack, f))
        os.makedirs(os.path.join(self.addons, "Guidelime"))                # the Guidelime addon itself is not a pack
        with open(os.path.join(self.addons, "Guidelime", "x.lua"), "w") as fh:
            fh.write("Guidelime.registerGuide(")
        G.configure(self.addons, self.s.base, os.path.join(self.tmp, "backups"))
        self.state = {"kv": {"uiboot": "100"}, "age": 1.0}
        self.gs = G.GuideSync(self.s.cfg["ui_secret"], lambda: self.state["kv"], lambda: self.state["age"], log=lambda m: None)

    def tearDown(self):
        self.s.close()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_discovery_names(self):
        self.assertEqual(sorted(self.gs.files), ["Sample 1-3 Start Zone", "Sample 3-5 Next Zone"])

    def test_full_edit_cycle(self):
        gs, ui = self.gs, self.s.ui
        gs.scan()
        self.assertEqual(jhttp(ui + "/tug/status")[1]["guides"], 2)
        path = gs.path("Sample 1-3 Start Zone")
        before = G.read(path)
        code, r = jhttp(ui + "/tug/ops", {"guide": "start zone", "note": "tip", "ops": [{"op": "insert", "after_match": "Learn your Level 2", "text": "Mentor tip [A Warlock]"}]})
        self.assertEqual(code, 200, r)
        gs.apply_pending()
        after = G.read(path)
        self.assertIn("Mentor tip [A Warlock]", after)
        self.assertEqual(after.count("\r\n"), after.count("\n"), "line endings kept")
        self.assertEqual(jhttp(ui + "/tug/status")[1]["reload"]["needed"], True)
        self.assertEqual(G.read(os.path.join(self.tmp, "backups", "orig", "Sample 1-3 Start Zone.lua")), before)
        # a second edit made against a stale server cache is re-checked against the real file and refused
        G.write_atomic(path, after.replace("Mentor tip", "Hand edit"))
        jhttp(ui + "/tug/ops", {"guide": "start zone", "ops": [{"op": "replace", "match": "Mentor tip", "text": "x"}]})
        gs.apply_pending()
        self.assertFalse(jhttp(ui + "/tug/status")[1]["recent"][-1]["ok"])
        self.assertIn("Hand edit", G.read(path))
        # restore to orig
        gs.scan()
        jhttp(ui + "/tug/ops", {"guide": "start zone", "restore": "orig"})
        gs.apply_pending()
        self.assertEqual(G.read(path), before)
        # reload detection clears the notice
        self.state["kv"] = {"uiboot": "100"}
        gs.watch_reload()
        self.assertTrue(gs.pending_reload)
        self.state["kv"] = {"uiboot": "101"}
        gs.watch_reload()
        self.assertFalse(gs.pending_reload)
        panels = [p["id"] for p in jhttp(ui + "/state?t=1")[1]["doc"]["panels"]]
        self.assertNotIn("tug-reload", panels)

    def _make_toc(self):
        pack = os.path.join(self.addons, "Guidelime_SamplePack")
        toc = os.path.join(pack, "Guidelime_SamplePack.toc")
        with open(toc, "w", newline="") as f:
            f.write("## Title: Sample\r\n## Dependencies: Guidelime\r\n\r\nGuides\\Zones\\Sample 1-3 Start Zone.lua\r\nGuides\\Zones\\Sample 3-5 Next Zone.lua\r\n")
        return toc

    def test_create_guide_cycle(self):
        gs, ui = self.gs, self.s.ui
        toc = self._make_toc()
        gs.scan()
        code, r = jhttp(ui + "/tug/create", {"name": "Sample 2-3 Extra", "like": "start zone", "after": "Sample 1-3 Start Zone", "note": "new", "text": "Accept: [QA7]\nTurnIn: [QT7]"})
        self.assertEqual(code, 200, r)
        self.assertEqual([q["guide"] for q in r["queued"]], ["Sample 2-3 Extra", "Sample 1-3 Start Zone"])
        # the server cache already knows the new guide and the new chain, so the next edits can be planned at once
        self.assertEqual([g["name"] for g in jhttp(ui + "/tug/route?start=Sample%201-3%20Start%20Zone")[1]["route"]], ["Sample 1-3 Start Zone", "Sample 2-3 Extra", "Sample 3-5 Next Zone"])
        gs.apply_pending()
        newp = os.path.join(self.addons, "Guidelime_SamplePack", "Guides", "Zones", "Sample 2-3 Extra.lua")
        text = G.read(newp)
        self.assertIn("[NSample 2-3 Extra]", text)
        self.assertIn("[NXSample 3-5 Next Zone]", text)
        self.assertIn("Accept: [QA7]", text)
        self.assertEqual(text.count("\r\n"), text.count("\n"), "line endings follow the model guide")
        self.assertIn("[NXSample 2-3 Extra]", G.read(gs.path("Sample 1-3 Start Zone")))
        tocs = G.read(toc).split("\r\n")
        self.assertEqual(tocs[tocs.index("Guides\\Zones\\Sample 1-3 Start Zone.lua") + 1], "Guides\\Zones\\Sample 2-3 Extra.lua", "listed right after the model guide")
        self.assertEqual(len([l for l in tocs if l]), 5, "nothing else in the .toc changed")
        self.assertTrue(os.listdir(os.path.join(self.tmp, "backups", "versions", "_toc")), "the .toc is backed up before it changes")
        st = jhttp(ui + "/tug/status")[1]
        self.assertTrue(all(x["ok"] for x in st["recent"][-2:]), st)
        self.assertIn("Sample 2-3 Extra", gs.files)
        reload = jhttp(ui + "/tug/status")[1]["reload"]
        self.assertEqual(reload["created"], ["Sample 2-3 Extra"], "the reload prompt can name the new guide")
        # asking again, or for a bad name, is refused before anything is queued
        self.assertEqual(jhttp(ui + "/tug/create", {"name": "sample 2-3 extra", "like": "start zone", "text": "x"})[0], 400)
        for bad in ("../Evil", "a/../b", "", "bad.lua"):
            self.assertEqual(jhttp(ui + "/tug/create", {"name": bad, "like": "start zone", "text": "Accept: [QA1]"})[0], 400, bad)
        self.assertEqual(jhttp(ui + "/tug/create", {"name": "Other", "like": "no such guide", "text": "Accept: [QA1]"})[0], 400)

    def test_create_guide_failures_leave_the_pack_alone(self):
        gs, ui = self.gs, self.s.ui
        gs.scan()
        # no .toc in the pack: refused, nothing written
        code, r = jhttp(ui + "/tug/create", {"name": "No Toc", "like": "start zone", "text": "Accept: [QA1]"})
        self.assertEqual(code, 200, r)
        gs.apply_pending()
        self.assertFalse(jhttp(ui + "/tug/status")[1]["recent"][-1]["ok"])
        zones = os.path.join(self.addons, "Guidelime_SamplePack", "Guides", "Zones")
        self.assertEqual(sorted(os.listdir(zones)), ["Sample 1-3 Start Zone.lua", "Sample 3-5 Next Zone.lua"])
        # a folder that does not exist is refused (no folders are created), and so is an existing file
        self._make_toc()
        jhttp(ui + "/tug/create", {"name": "Nowhere/Deep", "like": "start zone", "text": "Accept: [QA1]"})
        gs.apply_pending()
        self.assertFalse(jhttp(ui + "/tug/status")[1]["recent"][-1]["ok"])
        self.assertFalse(os.path.exists(os.path.join(zones, "Nowhere")))
        G.write_atomic(os.path.join(zones, "Taken.lua"), "Guidelime.registerGuide(\n[[\n[NTaken]\n]], \"Sample Pack\")")
        self.assertEqual(jhttp(ui + "/tug/create", {"name": "Fresh", "like": "start zone", "text": "Accept: [QA1]"})[0], 200)
        gs.apply_pending()
        self.assertTrue(os.path.exists(os.path.join(zones, "Fresh.lua")))

    def test_failed_create_cancels_the_relink_and_leaves_no_phantom(self):
        gs, ui = self.gs, self.s.ui
        gs.scan()                                           # no .toc in this pack: the create must fail
        start = G.read(gs.path("Sample 1-3 Start Zone"))
        code, r = jhttp(ui + "/tug/create", {"name": "Sample 2-3 Extra", "like": "start zone", "after": "Sample 1-3 Start Zone", "text": "Accept: [QA7]"})
        self.assertEqual(code, 200, r)
        names = lambda: [g["name"] for g in jhttp(ui + "/tug/list")[1]["guides"]]
        self.assertIn("Sample 2-3 Extra", names(), "planned optimistically until the bridge answers")
        gs.apply_pending()
        recent = jhttp(ui + "/tug/status")[1]["recent"][-2:]
        self.assertEqual([x["ok"] for x in recent], [False, False], recent)
        self.assertIn("not created", recent[-1]["errors"][0])
        self.assertEqual(G.read(gs.path("Sample 1-3 Start Zone")), start, "the real guide file was never touched")
        self.assertNotIn("Sample 2-3 Extra", names(), "no phantom guide is kept in the server cache")
        route = [g["name"] for g in jhttp(ui + "/tug/route?start=Sample%201-3%20Start%20Zone")[1]["route"]]
        self.assertEqual(route, ["Sample 1-3 Start Zone", "Sample 3-5 Next Zone"], "the chain is back as it was")
        # with a .toc the same request now works (a failed name can be reused)
        self._make_toc()
        self.assertEqual(jhttp(ui + "/tug/create", {"name": "Sample 2-3 Extra", "like": "start zone", "after": "Sample 1-3 Start Zone", "text": "Accept: [QA7]"})[0], 200)
        gs.apply_pending()
        self.assertTrue(all(x["ok"] for x in jhttp(ui + "/tug/status")[1]["recent"][-2:]))
        self.assertIn("[NXSample 2-3 Extra]", G.read(gs.path("Sample 1-3 Start Zone")))

    def test_explicit_next_and_no_self_link(self):
        gs, ui = self.gs, self.s.ui
        self._make_toc()
        gs.scan()
        code, r = jhttp(ui + "/tug/create", {"name": "Sample 2-3 Extra", "like": "start zone", "next": "Sample 3-5 Next Zone", "text": "Accept: [QA7]"})
        self.assertEqual(code, 200, r)
        self.assertEqual(len(r["queued"]), 1, "no --after: no other guide is touched")
        gs.apply_pending()
        self.assertIn("[NXSample 3-5 Next Zone]", G.read(gs.path("Sample 2-3 Extra")))
        self.assertIn("[NXSample 3-5 Next Zone]", G.read(gs.path("Sample 1-3 Start Zone")), "the other guide still points where it did")
        code, r = jhttp(ui + "/tug/create", {"name": "Sample Loop", "like": "start zone", "next": "Sample Loop", "text": "Accept: [QA7]"})
        self.assertEqual(code, 400)
        self.assertIn("itself", str(r))
        for bad in ("a]b", "x" * 90):
            self.assertEqual(jhttp(ui + "/tug/create", {"name": "Sample N", "like": "start zone", "next": bad, "text": "Accept: [QA7]"})[0], 400, bad)


if __name__ == "__main__":
    unittest.main()
