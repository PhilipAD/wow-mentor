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
        two = X.gear_lines("[14] Trinket2: (empty)\n[16] MainHand: Illusionary Rod #7713 | quality 3 | ilvl 39 | Weapon Staves | durability 80/100\n"
                           "[17] SecondaryHand: (empty)\nEMPTY SLOTS: Trinket2, SecondaryHand")
        self.assertEqual(two["wand"].split(".")[0], "Empty slots: Trinket2", "a staff fills the off hand")

    def test_guide_gaps(self):
        log = X.log_quests("[COMPLETE] Messenger to Darkshire (L18) #146\n[in progress] Morganth (L27) #249")
        self.assertEqual(log, [(146, "Messenger to Darkshire", True), (249, "Morganth", False)])
        self.assertEqual(X.guide_gaps(log, {249}), [(146, "Messenger to Darkshire", True)])

    def test_live_addons_pvp_and_ah(self):
        live = X.live_addons("warledger honor=120 honor_cap=25000 rank=1 wishlist=0\nwarlords kills=3 deaths=2 killing_blows=1\nwarlords killed_by=Tax Evasion class=ROGUE deaths=2\ncraftersjournal scan_t=1000 scan_fail_t=0\nnow=5000")
        self.assertEqual(live["warledger"]["honor"], "120")
        self.assertEqual(live["killed_by"], [{"name": "Tax Evasion", "class": "Rogue", "deaths": 2}])
        files = {"totals": {"kills": 1, "deaths": 1}, "honor": 5, "honor_cap": 25000, "rank": 0, "killed_by": [],
                 "warlock_gear": [{"name": "Bracers", "honor": 4500, "marks": 0, "vendor": "Biggins", "requires": ["Requires Level 55"]}]}
        c = {x["id"]: x["text"] for x in X.pvp_components(live, files, lambda cls: "Key: Death Coil" if cls == "Rogue" else None)}
        self.assertEqual(c["honor"], "Honor 120 of 25000, rank 1. Player kills 3, deaths 2.")
        self.assertIn("Tax Evasion (Rogue), 2 times. Key: Death Coil", c["nemesis"])
        self.assertIn("4380 honor to go", c["gear"])
        self.assertIn("Wearable from level 55", c["gear"])
        ties = {"totals": {}, "killed_by": [{"name": "A", "class": "Druid", "deaths": 1}], "died_to_class": {"Rogue": 9, "Mage": 7},
                "warlock_gear": []}
        c2 = {x["id"]: x["text"] for x in X.pvp_components({"killed_by": []}, ties, lambda cls: "Key: Death Coil" if cls == "Rogue" else None)}
        self.assertEqual(c2["nemesis"], "Most deaths to Rogues: 9. Key: Death Coil")
        self.assertNotRegex(" ".join(c.values()).lower().replace("requires level 55", ""), r"\bxp\b|\u2014|\u2013")
        # the muted line plans the next rank reward within the rank his level allows (rank 3 below 40, 7 below 60)
        self.assertIn("Rank 2 unlocks the Greater Insignia", c["how"])
        self.assertIn("1650 Rank Points to go: about 11 battleground wins", c["how"])
        g = {x["id"]: x["text"] for x in X.pvp_components({"warledger": {"rank": "1", "rank_points": "1600"}}, {}, None, level=38)}
        self.assertIn("50 Rank Points to go: about 1 battleground win (", g["how"])
        self.assertEqual(X.rank_goal_line(3, 2800, 38), "Rank 3 is the most your level allows (rank 3 until 40). Bank honor (cap 25,000) for the blue set at 55.")
        self.assertIn("Rank 4 unlocks the Premier Master Sergeant's Insignia necklace", X.rank_goal_line(3, 2800, 45))
        self.assertIn("Usable from level 55", X.rank_goal_line(3, 2800, 45))
        self.assertIn("Rank 8 unlocks the epic wrist and belt seals", X.rank_goal_line(7, 8400, 60))
        self.assertEqual(X.rank_goal_line(14, 24750, 60), "Rank 14 reached.")
        old = {x["id"]: x for x in X.ah_components(100 * 86400, 86 * 86400, 7200, ["Engineering 46/75: Bolts, AH mats about 1s 70c a craft"])}
        self.assertEqual(old["do"]["level"], "warn")
        self.assertIn("14 days old", old["do"]["text"])
        self.assertIn("2 hours", old["auc"]["text"])
        fresh = X.ah_components(100 * 86400, 100 * 86400 - 3600, None, [])
        self.assertEqual(fresh[0]["level"], "good")

    def test_skill_numbers_refresh_and_zone_parse(self):
        self.assertEqual(X.refresh_skills("Alchemy 53/150: buy herbs. Engineering 46/75.", {"Alchemy": (61, 150)}), "Alchemy 61/150: buy herbs. Engineering 46/75.")
        self.assertEqual(X.zone_of("Position: map=1440 (Ashenvale) x=1 y=2\nZone: Ashenvale | Subzone: Maestra's Post"), "Ashenvale")
        self.assertEqual(X.map_of("Position: map=1440 (Ashenvale)"), 1440)
        self.assertIn("Nothing in your quest log", X.here_components("X", {}, {}, None, [], 1)[0]["text"])


if __name__ == "__main__":
    unittest.main()
