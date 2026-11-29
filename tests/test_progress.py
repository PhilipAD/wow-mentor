import os, sys, tempfile, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import progress as P, insights as I


def s(t, xp, money, zone="Ashenvale", level=28, xpmax=40000):
    return {"t": t, "level": level, "xp": xp, "xpmax": xpmax, "money": money, "zone": zone, "guide": "27-28 Ashenvale"}


class ProgressTests(unittest.TestCase):
    def test_sample_and_record(self):
        feed = {"SUMMARY": "KV afk=0 level=28 xp=4725 xpmax=41400 money_copper=84933 x=1", "FAST": "Position: map=1 instanceID=0\nZone: Ashenvale | Subzone: x", "GUIDES": "Guidelime 6 | current guide: TUGs Guides 27-28 Ashenvale"}
        smp = P.sample(lambda n: feed.get(n), now=1000)
        self.assertEqual((smp["level"], smp["xp"], smp["money"], smp["zone"], smp["guide"]), (28, 4725, 84933, "Ashenvale", "27-28 Ashenvale"))
        self.assertIsNone(P.sample(lambda n: ""))
        p = os.path.join(tempfile.mkdtemp(), "p.jsonl")
        self.assertTrue(P.record(smp, p))
        self.assertFalse(P.record(dict(smp, t=1060), p), "nothing changed within 5 minutes: not written again")
        self.assertTrue(P.record(dict(smp, t=1060, xp=5000), p))
        self.assertEqual(len(P.load(p)), 2)

    def test_rates_only_count_time_played_and_split_gold(self):
        S = [s(0, 1000, 5000), s(600, 1000, 5000)]                      # a 10 minute break: ignored
        S += [s(600 + 60 * i, 1000 + 500 * i, 5000 + 100 * i) for i in range(1, 31)]          # 30 min: 500 xp and 1s a minute
        S += [s(2460, 16000, 2000)]                                     # trainer: 60s spent, no xp
        S += [s(2520, 38000, 2000), s(2580, 2000, 2300, level=29, xpmax=42000)]             # level up across samples: 2000 left + 2000 into the next
        r = P.rates(S, now=2600)
        o = r["overall"]
        self.assertAlmostEqual(o["min"], 33.0, delta=0.2)
        self.assertEqual(o["xp"], 500 * 29 + 500 + 22000 + 4000)
        self.assertEqual(o["spent"], 6000)
        self.assertEqual(o["earned"], 3000 + 300)
        self.assertGreater(o["xp_h"], 60000)

    def test_findings_text(self):
        S = [s(60 * i, 1000 + 300 * i, 5000 + 50 * i, zone="Ashenvale" if i < 30 else "Duskwood") for i in range(61)]
        lv = "zone pace: Redridge Mountains 8089 xp/h over 456 min, 20 deaths; Duskwood 10811 xp/h over 141 min, 6\ndeaths; Ashenvale 5251 xp/h over 242 min, 14 deaths\nquests timed: 75"
        self.assertEqual(P.zone_pace(lv)[1], ("Duskwood", 10811, 141, 6))
        f = {k: t for k, t, m, w in P.findings(S, lv, now=3700, xp_to_level=9000)}
        self.assertIn("XP per hour while playing: 18,000 over 60 minutes sampled", f["xp"])
        self.assertIn("about 30 minutes of play away", f["xp"])
        self.assertIn("Fastest so far: Duskwood", f["pace"])
        self.assertIn("earned 30s an hour", f["gold"])
        rows = I.findings([], None, P.findings(S, lv, now=3700))
        self.assertTrue(any(r["key"] == "xp" for r in rows), "progress findings show even before any fight is stored")


if __name__ == "__main__":
    unittest.main()
