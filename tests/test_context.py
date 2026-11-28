import os, sys, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import context as X

ROUTE = """ 1. #1275   Researching the Corruption         objective (item from F Ashenvale 13.5,12.2 (map 1440)  <- here
 2. #240    Return to Jitters                  turn-in                Duskwood 18.4,56.4 (map 1431)
 3. #157    Deliver the Thread                 turn-in                Duskwood 28.1,31.5 (map 1431)
 4. #146    Messenger to Darkshire             turn-in                Redridge Mountains 24.9,44.5 (map 1433)"""
SQ = {"quests": [{"name": "Researching the Corruption", "nothing_here": False, "kill": [], "objects": [],
                  "items": [{"name": "Corrupted Brain Stem", "droppedHereBy": [{"name": "Fallenroot Satyr", "pct": 80}, {"name": "Tide Priestess", "pct": 10}], "objectsHere": []}]},
                 {"name": "The Night Watch", "nothing_here": True}]}
RARES = {"rares": [{"name": "Eck'alom", "level": [27, 27], "spawns": [[52.8, 70.0]]}, {"name": "Old Boss", "level": [50, 50], "spawns": []}]}


class ContextTests(unittest.TestCase):
    def test_here_panel_follows_the_zone(self):
        stops = X.parse_route(ROUTE)
        self.assertEqual([s["zone"] for s in stops], ["Ashenvale", "Duskwood", "Duskwood", "Redridge Mountains"])
        comps = {c["id"]: c["text"] for c in X.here_components("Ashenvale", SQ, RARES, 27, stops, 1440)}
        self.assertIn("Corrupted Brain Stem from Fallenroot Satyr", comps["kills"])
        self.assertIn("Most waiting hand-ins: Duskwood (2)", comps["cook"])
        self.assertIn("Eck'alom at 52.8,70.0", comps["fa"])
        self.assertNotIn("Old Boss", comps["fa"], "rares far from his level are left out")
        self.assertEqual(X.now_line(stops, 1440), "Now: finish Researching the Corruption here. Then hand in Return to Jitters in Duskwood.")
        text = " ".join(comps.values()) + X.now_line(stops, 1440)
        self.assertNotRegex(text.lower(), r"\blevel\b|\bxp\b|—|–")

    def test_next_and_gear(self):
        stops = X.parse_route(ROUTE)
        items = X.next_tasks(stops, 1440)
        self.assertEqual(items[0]["text"], "Finish Researching the Corruption")
        self.assertEqual(items[1]["text"], "Hand in Return to Jitters (Duskwood)")
        self.assertEqual(items[-1]["id"], "ready")
        g = X.gear_lines("[01] Head: (empty)\n[16] MainHand: Staff #1 | q\n[18] Ranged: Wand #2 | q\nEMPTY SLOTS: Head, Tabard")
        self.assertEqual(g["wand"].split(".")[0], "Empty slots: Head")
        self.assertIn("Staff is your weapon, Wand is your wand", g["weapon"])

    def test_guide_gaps(self):
        log = X.log_quests("[COMPLETE] Messenger to Darkshire (L18) #146\n[in progress] Morganth (L27) #249")
        self.assertEqual(log, [(146, "Messenger to Darkshire", True), (249, "Morganth", False)])
        self.assertEqual(X.guide_gaps(log, {249}), [(146, "Messenger to Darkshire", True)])

    def test_skill_numbers_refresh_and_zone_parse(self):
        self.assertEqual(X.refresh_skills("Alchemy 53/150: buy herbs. Engineering 46/75.", {"Alchemy": (61, 150)}), "Alchemy 61/150: buy herbs. Engineering 46/75.")
        self.assertEqual(X.zone_of("Position: map=1440 (Ashenvale) x=1 y=2\nZone: Ashenvale | Subzone: Maestra's Post"), "Ashenvale")
        self.assertEqual(X.map_of("Position: map=1440 (Ashenvale)"), 1440)
        self.assertIn("Nothing in your quest log", X.here_components("X", {}, {}, None, [], 1)[0]["text"])


if __name__ == "__main__":
    unittest.main()
