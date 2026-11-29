import os, sys, tempfile, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import facts as F

FP = """Nodes seen when the map was last opened (1h ago, from Ashenvale).
  Auberdine, Darkshore [REACHABLE]
  Astranaar, Ashenvale [CURRENT]
  Ratchet, The Barrens [DISTANT]
  zzOLDPowderfuse Port, Riverglades [DISTANT]
"""


class FactsTests(unittest.TestCase):
    def test_distant_is_not_known_and_continents_are_remembered(self):
        p = os.path.join(tempfile.mkdtemp(), "fk.json")
        fp = F.flight_points(FP, p)
        self.assertIn("Astranaar, Ashenvale", fp["known"])
        self.assertIn("Darkshire, Duskwood", fp["known"], "the other continent is remembered")
        self.assertIn("Ratchet, The Barrens", fp["not_known"])
        self.assertNotIn("Ratchet, The Barrens", fp["known"])
        self.assertFalse(any("zzOLD" in x for x in fp["known"] + fp["not_known"]))
        fp2 = F.flight_points("  Ratchet, The Barrens [CURRENT]\n", p)
        self.assertIn("Ratchet, The Barrens", fp2["known"], "a discovered point moves to known")
        self.assertIn("Auberdine, Darkshore", fp2["known"], "and nothing is forgotten")

    def test_guide_text_check(self):
        k = F.SEED_KNOWN
        self.assertEqual(F.check_text("Fly to [F Booty Bay] (about 4 minutes)", k), ["Booty Bay"])
        self.assertEqual(F.check_text("Fly to [F Darkshire], later Fly to [F Ashenvale]", k), [])
        self.assertEqual(F.check_text("Fly from Astranaar to Auberdine and take the boat", k), [])
        self.assertEqual(F.check_text("Fly to Ratchet", k), ["Ratchet"])
        self.assertEqual(F.check_text("Run to [G1,2Ashenvale]", k), [])

    def test_render_has_facts_and_source_notes(self):
        feed = "--- FAST (updated 4s ago) ---\nZone: Duskwood | Subzone: x\n--- FLIGHTPATHS (updated 900s ago) ---\n" + FP + "--- SYSTEM (updated 5s ago) ---\nBind location: Stormwind City\n--- MISC (updated 9s ago) ---\nHearthstone cooldown: 994s left\n"
        import re
        def sec(n):
            m = re.search(r"^--- %s [^\n]*\n(.*?)(?=^--- |\Z)" % n, feed, re.M | re.S)
            return m.group(1) if m else ""
        os.environ["HOME"] = tempfile.mkdtemp()
        txt = F.render(feed, sec)
        self.assertIn("Hearthstone is bound to: Stormwind City", txt)
        self.assertIn("Hearthstone: 994s left", txt)
        self.assertIn("DISTANT = NOT discovered", txt)
        self.assertIn("FLIGHTPATHS [saved at the last flight master visit | updated 900s ago]", txt)


if __name__ == "__main__":
    unittest.main()
