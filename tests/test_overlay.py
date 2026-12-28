"""The overlay keeps our changes to other people's addons on top of their updates."""
import importlib.util, json, os, shutil, tempfile, time, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "scripts", "wowmentor-overlay.py")


def load(addons, store):
    os.environ["WOWMENTOR_ADDONS"], os.environ["WOWMENTOR_OVERLAY"] = addons, store
    spec = importlib.util.spec_from_file_location("overlay_under_test", SCRIPT)
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    m.SETTLE = 0
    m.WOWUI = "/nonexistent"
    return m


def put(root, rel, text):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "w") as f:
        f.write(text)


def get(root, rel):
    with open(os.path.join(root, rel)) as f:
        return f.read()


GUIDE = "".join("step %d\n" % i for i in range(1, 41))
TOC = "## Version: 1.0\nGuides\\A.lua\nGuides\\B.lua\nGuides\\C.lua\n"


class OverlayTest(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.mkdtemp()
        self.addons, self.store, self.pristine = (os.path.join(self.t, n) for n in ("AddOns", "store", "pristine"))
        self.a = os.path.join(self.addons, "Pack")
        for root in (self.a, self.pristine):
            put(root, "Pack.toc", TOC)
            put(root, "Guides/A.lua", GUIDE)
            for n in "BCDEFGH":
                put(root, "Guides/%s.lua" % n, "author %s\n" % n)
        # our changes: one guide step, an added guide, and its load-list line
        put(self.a, "Guides/A.lua", GUIDE.replace("step 30\n", "step 30 (our fix)\n"))
        put(self.a, "Guides/Ours.lua", "our own guide\n")
        put(self.a, "Pack.toc", TOC + "Guides\\Ours.lua\n")
        self.m = load(self.addons, self.store)
        self.m.main(["seed", "Pack", "--base", self.pristine, "--kind", "data"])

    def tearDown(self):
        shutil.rmtree(self.t)

    def run_overlay(self):
        time.sleep(0.02)
        self.m.main(["run"])
        with open(os.path.join(self.store, "status.json")) as f:
            return [tuple(r) for r in json.load(f)["report"]]

    def update(self, version="2.0", a_text=None, toc_extra=""):
        """The author's updater replaces every shipped file (our own file is left alone, as CurseForge does)."""
        time.sleep(0.02)
        put(self.a, "Pack.toc", TOC.replace("1.0", version) + toc_extra)
        put(self.a, "Guides/A.lua", a_text if a_text is not None else GUIDE)
        for n in "BCDEFGH":
            put(self.a, "Guides/%s.lua" % n, "author %s v%s\n" % (n, version))

    def test_seed_protects_only_our_changes(self):
        st = json.load(open(os.path.join(self.store, "Pack", "state.json"), encoding="utf-8"))
        self.assertEqual(sorted(st["files"]), ["Guides/A.lua", "Guides/Ours.lua", "Pack.toc"])

    def test_update_merges_our_changes_back(self):
        self.update(a_text="intro\n" + GUIDE.replace("step 2\n", "step 2 (author fix)\n"),
                    toc_extra="Guides\\New.lua\n")
        rep = self.run_overlay()
        a = get(self.a, "Guides/A.lua")
        self.assertIn("step 30 (our fix)", a)
        self.assertIn("step 2 (author fix)", a)
        self.assertTrue(a.startswith("intro\n"))
        toc = get(self.a, "Pack.toc")
        self.assertIn("## Version: 2.0", toc)
        self.assertIn("Guides\\Ours.lua", toc)
        self.assertIn("Guides\\New.lua", toc)
        self.assertEqual(get(self.a, "Guides/Ours.lua"), "our own guide\n")
        self.assertEqual(get(self.a, "Guides/B.lua"), "author B v2.0\n")
        self.assertIn(("Pack", "merged", "Guides/A.lua"), rep)

    def test_conflict_in_a_guide_keeps_ours(self):
        self.update(a_text=GUIDE.replace("step 30\n", "step 30 (author rewrite)\n"))
        rep = self.run_overlay()
        self.assertIn("step 30 (our fix)", get(self.a, "Guides/A.lua"))
        self.assertIn(("Pack", "CONFLICT-kept-ours", "Guides/A.lua"), rep)

    def test_conflict_in_code_keeps_ours_and_the_authors_other_changes(self):
        st_path = os.path.join(self.store, "Pack", "state.json")
        st = json.load(open(st_path)); st["kind"] = "code"; json.dump(st, open(st_path, "w"))
        self.update(a_text=GUIDE.replace("step 30\n", "step 30 (author rewrite)\n").replace("step 1\n", "step 1 (author)\n"))
        rep = self.run_overlay()
        text = get(self.a, "Guides/A.lua")
        self.assertIn("step 30 (our fix)", text)                 # ours won the clash
        self.assertNotIn("<<<<<<<", text)
        self.assertIn("step 1 (author)", text)                   # the author's other change kept
        self.assertIn(("Pack", "CONFLICT-ours-won", "Guides/A.lua"), rep)
        self.assertIn("step 30 (author rewrite)", get(os.path.join(self.store, "Pack", "update-copies"), "Guides/A.lua"))
        rep = self.run_overlay()                                  # and it stays that way on the next run
        self.assertEqual(text, get(self.a, "Guides/A.lua"))

    def test_later_edits_become_ours_and_survive(self):
        self.run_overlay()
        time.sleep(0.02)
        put(self.a, "Guides/A.lua", get(self.a, "Guides/A.lua").replace("step 10\n", "step 10 (bridge edit)\n"))
        put(self.a, "Guides/B.lua", "author B, our edit\n")
        rep = self.run_overlay()
        self.assertIn(("Pack", "recorded", "Guides/A.lua"), rep)
        self.assertIn(("Pack", "recorded", "Guides/B.lua"), rep)
        self.update()
        self.run_overlay()
        a = get(self.a, "Guides/A.lua")
        self.assertIn("step 10 (bridge edit)", a)
        self.assertIn("step 30 (our fix)", a)

    def test_reinstall_of_same_version_restores_ours(self):
        time.sleep(0.02)
        put(self.a, "Guides/A.lua", GUIDE)          # one file put back to the author's copy (a repair)
        rep = self.run_overlay()
        self.assertIn("step 30 (our fix)", get(self.a, "Guides/A.lua"))
        self.assertIn(("Pack", "restored", "Guides/A.lua"), rep)

    def test_mass_rewrite_without_a_new_version_is_an_update(self):
        self.update(version="1.0", a_text=GUIDE.replace("step 2\n", "step 2 (author fix)\n"))
        rep = self.run_overlay()
        a = get(self.a, "Guides/A.lua")
        self.assertIn("step 30 (our fix)", a)
        self.assertIn("step 2 (author fix)", a)
        self.assertIn(("Pack", "merged", "Guides/A.lua"), rep)

    def test_merge_copied_from_the_other_mac_keeps_the_merge_base(self):
        # the other Mac already merged the update; the sync brings its result (our change included) here
        self.update(a_text=GUIDE.replace("step 2\n", "step 2 (author fix)\n").replace("step 30\n", "step 30 (our fix)\n"))
        put(self.a, "Pack.toc", TOC.replace("1.0", "2.0") + "Guides\\Ours.lua\n")
        self.run_overlay()
        # the next real update must still merge our change in (the base must not have become our version)
        self.update(version="3.0", a_text=GUIDE.replace("step 2\n", "step 2 (author fix)\n").replace("step 5\n", "step 5 (v3)\n"))
        self.run_overlay()
        a = get(self.a, "Guides/A.lua")
        self.assertIn("step 30 (our fix)", a)
        self.assertIn("step 5 (v3)", a)
        self.assertIn("Guides\\Ours.lua", get(self.a, "Pack.toc"))

    def test_waits_while_files_are_still_changing(self):
        self.m.SETTLE = 3600
        self.update()
        rep = self.run_overlay()
        self.assertEqual(rep, [("Pack", "waiting", "files still changing")])
        self.assertNotIn("our fix", get(self.a, "Guides/A.lua"))
        self.m.SETTLE = 0
        self.run_overlay()
        self.assertIn("step 30 (our fix)", get(self.a, "Guides/A.lua"))

    def test_touched_but_unchanged_files_are_not_an_update(self):
        time.sleep(0.02)
        for n in "BCDEFGH":                          # rewritten with the same bytes (metadata-only change)
            put(self.a, "Guides/%s.lua" % n, "author %s\n" % n)
        self.assertEqual(self.run_overlay(), [])

    def test_nothing_changes_when_nothing_happened(self):
        before = {r: get(self.a, r) for r in ("Guides/A.lua", "Pack.toc", "Guides/B.lua")}
        self.assertEqual(self.run_overlay(), [])
        self.assertEqual(before, {r: get(self.a, r) for r in before})


if __name__ == "__main__":
    unittest.main()
