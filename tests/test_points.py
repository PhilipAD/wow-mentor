import os, sys, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import points as P

TAL = "  Amplify Curse #1 rank 1/1\n  Pandemic #2 rank 3/3\n  Fel Concentration #3 rank 3/3\n  Improved Life Tap #4 rank 1/2\n  Improved Corruption #5 rank 5/5\n  Suppression #6 rank 4/5\nHasUnspentTalentPoints: false"


class PointsTests(unittest.TestCase):
    def test_next_talents_follow_the_plan_and_gates(self):
        t = P.parse_talents(TAL)
        self.assertEqual(t["spent"], 17)
        picks = P.next_talents(t["ranks"], t["spent"], 5)
        self.assertEqual([p[0] for p in picks], ["Improved Life Tap", "Improved Drains", "Improved Drains", "Siphon Life", "Improved Drains"])
        self.assertEqual(picks[1][1:], (3, 1), "shows the final rank of the talent")
        # Siphon Life is never offered before 20 points are spent
        self.assertNotIn("Siphon Life", [p[0] for p in P.next_talents(t["ranks"], 17, 2)])

    def test_compose_text_has_no_level_or_xp(self):
        lines = P.compose(TAL, "  Alchemy: 53/150\n  Engineering: 46/75\n", {"free": 0, "spent": {"Thrill of Adventure": 1}})
        text = " ".join(lines.values())
        self.assertIn("Improved Life Tap", lines["talent"])
        self.assertIn("Talented (1 of 5)", lines["legacy"])
        self.assertIn("Experienced Warlock at 45", lines["legacy"])
        self.assertIn("Alchemy 150 (now 53)", lines["legacy"])
        self.assertNotRegex(text.lower(), r"\blevel\b|\bxp\b|—|–")
        self.assertIn("Spend on", P.compose(TAL, "", {"free": 1, "spent": {}})["legacy"])

    def test_live_27_points_go_to_shadow_mastery_then_wrack(self):
        live = ("  Soul Siphon #17804 rank 3/3\n  Siphon Life #18265 rank 1/1\n  Nightfall #18094 rank 2/2\n  Amplify Curse #18288 rank 1/1\n"
                "  Pandemic #427712 rank 3/3\n  Fel Concentration #17783 rank 3/3\n  Improved Drains #403511 rank 3/3\n"
                "  Improved Life Tap #18182 rank 2/2\n  Improved Corruption #17810 rank 5/5\n  Suppression #18174 rank 4/5\nHasUnspentTalentPoints: true")
        t = P.parse_talents(live)
        self.assertEqual(t["spent"], 27)
        picks = [p[0] for p in P.next_talents(t["ranks"], t["spent"], 6)]
        self.assertEqual(picks, ["Shadow Mastery", "Shadow Mastery", "Shadow Mastery", "Wrack", "Shadow Mastery", "Shadow Mastery"])
        self.assertNotIn("Curse of Exhaustion", " ".join(P.compose(live, "", {"free": 0, "spent": {}}).values()))
        self.assertIn("Shadow Mastery (1 of 5)", P.compose(live, "", {"free": 0, "spent": {}})["talent"])

    def test_live_29_points_take_wrack_as_the_31st_point(self):
        live = ("  Shadow Mastery #18271 rank 1/5\n  Soul Siphon #17804 rank 3/3\n  Siphon Life #18265 rank 1/1\n  Curse of Exhaustion #18223 rank 1/1\n"
                "  Nightfall #18094 rank 2/2\n  Amplify Curse #18288 rank 1/1\n  Pandemic #427712 rank 3/3\n  Fel Concentration #17783 rank 3/3\n"
                "  Improved Drains #403511 rank 3/3\n  Improved Life Tap #18182 rank 2/2\n  Improved Corruption #17810 rank 5/5\n  Suppression #18174 rank 4/5\n"
                "HasUnspentTalentPoints: false")
        t = P.parse_talents(live)
        self.assertEqual(t["spent"], 29)
        self.assertEqual([p[0] for p in P.next_talents(t["ranks"], t["spent"], 3)], ["Shadow Mastery", "Wrack", "Shadow Mastery"])
        self.assertIn("Then: Wrack (1 of 1)", P.compose(live, "", {"free": 0, "spent": {}})["then"])

    def test_legacy_plan_after_the_first_thrill_point(self):
        self.assertEqual(P.next_legacy({"free": 0, "spent": {}}), ("Thrill of Adventure", 1, 3))
        self.assertEqual(P.next_legacy({"free": 0, "spent": {"Thrill of Adventure": 1, "Talented": 5}}), ("Thrill of Adventure", 2, 3))

    def test_no_talents_read_never_restarts_the_plan(self):
        lines = P.compose("", "", {"free": 0, "spent": {}})
        self.assertIn("not read from the game yet", lines["talent"])
        self.assertNotIn("Improved Corruption", lines["talent"])
        self.assertEqual(lines["then"], "")

    def test_unspent_point_is_flagged(self):
        lines = P.compose(TAL.replace("false", "true"), "", {"free": 0, "spent": {}})
        self.assertTrue(lines["talent"].startswith("Talent point to spend now"))


if __name__ == "__main__":
    unittest.main()
