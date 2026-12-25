import os, sys, tempfile, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import guard as G

LISTING = """Alliance/23-24 Ashenvale                       47 lines  [23-24 Ashenvale] -> 27-28 Ashenvale
Alliance/27-28 Ashenvale                       60 lines  [27-28 Ashenvale] -> 28-29 BFD
Alliance/11-14 Darkshore                       63 lines  [11-14 Darkshore] -> 14-15 Westfall
"""


class GuardTests(unittest.TestCase):
    def test_error_text_to_guide(self):
        t = 'Parsing guide "Ashenvale": zone not found in code [G21.8.56.9Stormwind] in line'
        self.assertEqual(G.guide_title_from_error(t), "Ashenvale")
        self.assertIsNone(G.guide_title_from_error("some other error"))
        self.assertEqual(G.find_guides(LISTING, "Ashenvale"), ["Alliance/23-24 Ashenvale", "Alliance/27-28 Ashenvale"])

    def test_only_a_very_recent_edit_is_undone(self):
        self.assertEqual(G.pick_revert([("A", 1080), ("B", 900)], 1080), ("A", 1080))
        self.assertIsNone(G.pick_revert([("A", 1000)], 1080), "an old edit is not blamed")
        self.assertIsNone(G.pick_revert([("A", None)], 1080))
        self.assertEqual(G.newest_edit([{"id": "orig"}, {"id": "107"}, {"id": "1080"}, {"id": "13"}]), 1080)

    def test_incidents_roundtrip_and_dead_services(self):
        G.HOME = tempfile.mkdtemp()
        G.incident("addon_error", "x" * 500, "recorded", {"eid": 7})
        r = G.read_incidents()
        self.assertEqual((len(r), r[0]["eid"], len(r[0]["text"])), (1, 7, 300))
        up = "123\t0\tcom.wowmentor.bridge\n-\t0\tdev.wowfeed.tunnel\n456\t0\tdev.wowmentor.points\n"
        self.assertEqual(G.dead_services(up), ["dev.wowfeed.tunnel"], "labels not installed on this Mac are never restarted")
        self.assertEqual(G.dead_services("-\t-15\tdev.wowmentor.points\n99\t0\tdev.wowfeed.bridge\n"), ["dev.wowmentor.points"])


if __name__ == "__main__":
    unittest.main()
