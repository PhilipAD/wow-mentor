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
        self.assertIn("Thrill of Adventure (2 of 3)", lines["legacy"])
        self.assertIn("Alchemy 150 (now 53)", lines["legacy"])
        self.assertNotRegex(text.lower(), r"\blevel\b|\bxp\b|—|–")
        self.assertIn("Spend on", P.compose(TAL, "", {"free": 1, "spent": {}})["legacy"])

    def test_unspent_point_is_flagged(self):
        lines = P.compose(TAL.replace("false", "true"), "", {"free": 0, "spent": {}})
        self.assertTrue(lines["talent"].startswith("Talent point to spend now"))


if __name__ == "__main__":
    unittest.main()
