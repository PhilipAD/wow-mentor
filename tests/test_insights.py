import os, sys, tempfile, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import insights as I, kit as K


def fight(kind="pack1", seconds=30, dps=20, taken=100, deaths=0, kills=1, pet="Pet: Firebolt", curse=False, fear=False, start=0):
    sp = [{"spell": "Corruption", "casts": 2, "apps": 2, "damage": 300, "cost": 50, "cast_time": 0, "ticks": 6},
          {"spell": "Shadow Bolt", "casts": 3, "apps": 0, "damage": 300, "cost": 100, "cast_time": 2.5, "ticks": 0},
          {"spell": pet, "casts": 0, "apps": 0, "damage": 100, "cost": 0, "cast_time": 0, "ticks": 0}]
    if curse:
        sp.append({"spell": "Curse of Weakness", "casts": 1, "apps": 1, "damage": 0, "cost": 20, "cast_time": 0, "ticks": 0})
    if fear:
        sp.append({"spell": "Fear", "casts": 1, "apps": 1, "damage": 0, "cost": 30, "cast_time": 1.5, "ticks": 0})
    return {"damage": 600, "casts": 6, "start": start, "kind": kind, "seconds": seconds, "dps": dps, "total_dps": dps + 3, "taken": taken, "deaths": deaths, "kills": kills, "spells": sp,
            "taken_by": {"Gnoll": taken}, "max_mana": 1000, "mana_end": 600}


class InsightsTests(unittest.TestCase):
    def test_too_few_fights_says_so(self):
        f = I.findings([fight()] * 2)
        self.assertEqual(f[0]["key"], "more")

    def test_measured_findings_with_counts(self):
        fights = [fight(pet="Pet: Firebolt", taken=200) for _ in range(6)] + [fight(pet="Pet: Lash of Pain", taken=60, dps=30) for _ in range(6)]
        fights += [fight(curse=True, taken=40) for _ in range(5)]
        fights += [fight("pack2", fear=True, taken=90, kills=2) for _ in range(5)] + [fight("pack2", taken=300, deaths=1, kills=2) for _ in range(5)]
        by = {f["key"]: f for f in I.findings(fights)}
        self.assertIn("Corruption 3.0", by["mana"]["text"])
        self.assertIn("Shadow Bolt 1.0", by["mana"]["text"])
        self.assertIn("Succubus", by["pet"]["text"]); self.assertIn("Imp", by["pet"]["text"])
        self.assertIn("Other explanation", by["pet"]["text"])
        self.assertIn("With a curse you take 1.3 damage a second", by["curse"]["text"])
        self.assertIn("with Fear you take 3.0 a second and died in 0%, without Fear 10.0 and 100%", by["fear"]["text"])
        self.assertIn("pulls of 2", by["pull"]["text"])
        self.assertEqual(by["fear"]["strength"], "early signal")
        passing = dict(fight(taken=900, deaths=1), damage=0, casts=0)
        self.assertEqual(len([f for f in I.findings(fights + [passing] * 9) if f["key"] == "pet"][0]["text"].split(";")), 2, "being hit while running past is not counted as a fight")
        self.assertIn("early signal", I.render(fights))
        self.assertEqual(I.pet_of(fight(pet="Pet: Torment")), "Voidwalker")

    def test_usage_audit_is_silent_when_use_is_fine(self):
        good = [fight(curse=True) for _ in range(10)] + [fight("pack2", fear=True, curse=True, kills=2) for _ in range(10)]
        self.assertEqual(I.usage_audit(good, {"Curse of Weakness", "Fear", "Corruption"}), [], "nothing to say when spells are used when they fit")
        bad = [fight() for _ in range(10)] + [fight("pack2", kills=2) for _ in range(10)]
        u = {x["spell"]: x for x in I.usage_audit(bad, {"Curse of Weakness", "Fear", "Amplify Curse"})}
        self.assertEqual((u["Curse"]["used"], u["Curse"]["of"]), (0, 20))
        self.assertIn("Fear in 0 of 10 pulls of 2 or more", u["Fear"]["text"])
        self.assertIn("Amplify Curse", u)
        self.assertNotIn("Drain Life", u, "a spell he does not know is never suggested")
        self.assertEqual(I.usage_audit([fight() for _ in range(3)], {"Fear", "Curse of Weakness"}), [], "too few fights: no opinion")
        self.assertTrue(any(f["key"] == "usage:Curse" for f in I.findings(bad, {"Curse of Weakness"})))

    def test_combo_rows_evolve_only_on_clear_evidence(self):
        from wowmentor.agent import evolve as E
        def f(op, seconds, kills=1, deaths=0, kind="pack1"):
            return dict(fight(kind=kind, seconds=seconds, kills=kills, deaths=deaths), opener=op)
        slow = [f(["Bane of Agony", "Corruption", "Immolate"], 40) for _ in range(8)]
        fast = [f(["Corruption", "Bane of Agony", "Shadow Bolt"], 28) for _ in range(8)]
        rows, ev = E.propose(slow + fast)
        self.assertEqual(rows["one"]["seq"][:3], ["Corruption", "Bane of Agony", "Shadow Bolt"])
        self.assertIn("30% faster kills over 8 fights", rows["one"]["note"])
        self.assertEqual(ev[0]["n"], 8)
        self.assertEqual(E.propose(slow + fast[:4])[0], {}, "too few fights with the opening: no change")
        risky = [f(["Corruption", "Bane of Agony", "Shadow Bolt"], 28, deaths=1 if i < 3 else 0) for i in range(8)]
        self.assertEqual(E.propose(slow + risky)[0], {}, "faster but deadlier is not better")
        same = [f(["Corruption", "Bane of Agony", "Shadow Bolt"], 38) for _ in range(8)]
        self.assertEqual(E.propose(slow + same)[0], {}, "a small difference changes nothing")
        self.assertEqual(E.opening({"opener": ["Life Tap", "Corruption", "Corruption", "Fear", "Immolate"]}), ("Corruption", "Fear", "Immolate"))
        self.assertEqual(E.situation({"kind": "pvp", "enemy_spells": ["Frostbolt"]}, lambda s: "Mage"), "pvp:MAGE")
        self.assertEqual(E.coverage(slow)["one"]["fights"], 8)

    def test_kit(self):
        sk = "Spellbook tab: General\n  Attack #6603\nSpellbook tab: Affliction\n  Corruption #172 (Rank 1)\n  Curse of Tongues #1714 (Rank 1)\nSpellbook tab: Demonology\n  Summon Imp #688 (Summon)\n"
        known, ids = K.spellbook(sk)
        self.assertEqual((sorted(known), ids), (["Corruption", "Curse of Tongues", "Summon Imp"], {172, 1714, 688}))
        train = [{"level": 4, "spell": 172, "cost_copper": 100}, {"level": 28, "spell": 710, "cost_copper": 6000}, {"level": 24, "spell": 18867, "cost_copper": 4800, "requires": [17877]}, {"level": 30, "spell": 9, "cost_copper": 1},
                 {"level": 26, "spell": 1293818, "cost_copper": 8000, "requires": [1293817]}, {"level": 20, "spell": 18879, "cost_copper": 1, "requires": [1714]}]
        u = K.untrained(train, ids, 28)
        self.assertEqual([s["spell"] for s in u], [710, 18879], "known, talent-gated (Shadowburn, Forever Conflagrate) and higher-level spells are left out; a rank of a known talent spell stays")
        items = [{"id": 1, "name": "Grimoire of Seduction", "requiredLevel": 26}, {"id": 2, "name": "Grimoire of Soothing Kiss (Rank 1)", "requiredLevel": 22},
                 {"id": 3, "name": "Grimoire of Torment (Rank 3)", "requiredLevel": 30}, {"id": 4, "name": "Grimoire of Firebolt (Rank 2)", "requiredLevel": 8}]
        g = K.missing_grimoires(items, {4}, 28, "pet spells:\n  Soothing Kiss #6360 autocast=on")
        self.assertEqual([x["name"] for x in g], ["Seduction"], "learned, above his level, and already on the demon are left out")
        self.assertEqual(K.missing_grimoires(items, {4}, 28, "", {"Imp"}), [], "grimoires for demons he cannot summon are left out")
        self.assertEqual(K.learned_ids({16327: True, "SUC:16380": True, "x": True}), {16327, 16380})
        chain = [{"level": 24, "spell": 18867, "requires": [17877]}, {"level": 32, "spell": 18868, "requires": [18867]},
                 {"level": 38, "spell": 18879, "requires": [18265]}, {"level": 30, "spell": 2941, "requires": [1094]}, {"level": 20, "spell": 1094, "requires": []}]
        self.assertEqual([s["spell"] for s in K.untrained(chain, {18265}, 40)], [18879, 2941, 1094], "a talent rank 2 is gated through rank 1")
        ranked = K.untrained(chain, {18265}, 40)
        self.assertEqual([s["rank"] for s in ranked], [2, 2, 1], "the rank counts the chain below it, a talent rank 1 included")
        self.assertEqual(K.compose(ranked[:1], {18879: "Siphon Life"}, [], [])["train"], "Train now (1, about 0g 0s): Siphon Life (Rank 2).")
        self.assertEqual(K.unused(known, [fight()]), ["Curse of Tongues"])
        lines = K.compose(u[:1], {710: "Banish"}, g, ["Curse of Tongues"])
        self.assertEqual(lines["train"], "Train now (1, about 0g 60s): Banish.")
        self.assertIn("Seduction", lines["grimoires"])
        self.assertNotRegex(" ".join(lines.values()).lower(), r"\blevel\b|\bxp\b")

    def test_a_trial_opening_is_proposed_when_he_always_opens_the_same_way(self):
        from wowmentor.agent import evolve as EV
        same = [{"kind": "pack1", "damage": 500, "seconds": 20, "kills": 1, "opener": ["Bane of Agony", "Corruption", "Immolate"]} for _ in range(14)]
        tr = EV.experiments(same)
        self.assertEqual(tr["one"]["seq"][:3], ["Corruption", "Bane of Agony", "Immolate"])
        self.assertIn("Trial 1 of 6", tr["one"]["note"])
        tried = same + [{"kind": "pack1", "damage": 500, "seconds": 15, "kills": 1, "opener": ["Corruption", "Bane of Agony", "Immolate"]} for _ in range(6)]
        self.assertNotIn("one", EV.experiments(tried), "enough fights with the trial: the trial ends")
        rows, _ev = EV.propose(tried)
        self.assertEqual(rows["one"]["seq"][:2], ["Corruption", "Bane of Agony"], "and the faster opening becomes the row")
        self.assertEqual(EV.experiments(same[:5]), {})

    def test_combo_review_pages(self):
        from wowmentor.agent import review as RV
        base = {"start": 1795970000.0, "damage": 600, "seconds": 24, "kills": 1, "taken": 100, "targets": [{"name": "Gnoll"}]}
        good = dict(base, kind="pack1", opener=["Bane of Agony", "Corruption", "Immolate", "Shadow Bolt"],
                    spells=[{"spell": s, "casts": 1} for s in ("Bane of Agony", "Corruption", "Immolate", "Shadow Bolt")])
        p = RV.page(good)
        self.assertIn("One enemy: Gnoll", p["title"])
        self.assertIn("Followed the combo", p["text"])
        two = dict(base, kind="pack2", start=1795970100.0, opener=["Shadow Bolt", "Shadow Bolt"], spells=[{"spell": "Shadow Bolt", "casts": 4}])
        p = RV.page(two)
        self.assertIn("Fear the second enemy", p["text"])
        self.assertIn("Never cast: Corruption, Bane of Agony.", p["text"])
        self.assertNotIn("Immolate", p["text"].split("Should have")[1], "Immolate is optional for Affliction, never demanded")
        grp = RV.page(dict(two, party=2))
        self.assertNotIn("Fear", grp["text"].split("Should have")[1], "a group fight: the tank holds them, Fear is not asked for")
        hit = RV.page(dict(good, kind="pack1", taken=700, max_health=1430, start=1795970300.0))
        self.assertNotIn("Healthstone", hit["text"], "700 of 1,430 health is not 'a lot'")
        hit = RV.page(dict(good, kind="pack1", taken=900, max_health=1430, start=1795970300.0))
        self.assertIn("Took a lot. Healthstone not used.", hit["text"])
        pvp = dict(base, kind="pvp", start=1795970200.0, deaths=1, kills=0, enemy_spells=["Counterspell", "Fireball"], opener=["Shadow Bolt", "Corruption"],
                   spells=[{"spell": "Shadow Bolt", "casts": 2}, {"spell": "Corruption", "casts": 1}], enemy_casts={"Fireball": 3}, debuffs_on_me={"Polymorph": 1})
        from wowmentor.agent import combatknow as K
        p = RV.page(pvp, K.class_from_spells)
        self.assertIn("Player: Mage", p["title"]); self.assertIn("died", p["title"])
        self.assertIn("Counterspell", p["text"]); self.assertIn("Fireball x3", p["text"])
        p = RV.page(good, rows={"one": {"seq": ["Corruption", "Bane of Agony", "Immolate"], "note": "Trial 1 of 6"}})
        self.assertIn("Combo shown (trial)", p["text"]); self.assertIn("Order: open Corruption, then Bane of Agony", p["text"])
        pgs = RV.pages([good, two, pvp], K.class_from_spells)
        self.assertEqual(len(pgs), 3)
        self.assertIn("Followed the combo in 1 of 3 fights", RV.summary(pgs))
        self.assertRegex(RV.summary(pgs), r"Most common miss: (Corruption|Bane of Agony|Fear) never cast \(\d fights?\)")
        self.assertNotRegex(" ".join(x["text"] for x in pgs), "\u2014|\u2013")

    def test_kill_time_table_and_its_measured_accuracy(self):
        from wowmentor.agent import evolve as EV
        mk = lambda nm, s, i: {"kind": "pack1", "kills": 1, "seconds": s, "start": 1000 + i, "targets": [{"name": nm}]}
        fs = [mk("Deer", 6, i) for i in range(5)] + [mk("Giant", 40 + i, 10 + i) for i in range(5)] + [mk("Once", 15, 30)]
        t = EV.ttk_table(fs)
        self.assertEqual(t["names"]["Deer"], 6); self.assertEqual(t["names"]["Giant"], 42); self.assertNotIn("Once", t["names"])
        acc = EV.ttk_accuracy(fs)
        self.assertGreaterEqual(acc["class_right"], 0.9)
        self.assertIsNone(EV.ttk_table(fs[:3]))

    def test_cast_rate_and_group_rank_findings(self):
        fs = [{"kind": "pack1", "damage": 500, "seconds": 30, "kills": 1, "cpm": 10, "dps": 17, "start": 1000 + i, "spells": [], "targets": [], "deaths": 0, "casts": 5} for i in range(6)]
        fs += [{"kind": "pack1", "damage": 900, "seconds": 30, "kills": 1, "cpm": 25, "dps": 30, "start": 2000 + i, "spells": [], "targets": [], "deaths": 0, "casts": 9} for i in range(6)]
        rk = [{"rank": 3, "of": 5, "share": 18, "dps": 24.0, "top": "Antara Warrior 41.0 | Op Priest 28.0 | Doom* WARLOCK 24.0 | Fox WARLOCK 30.5 | Bonk Hunter 10.0"} for _ in range(4)]
        rows = {r["key"]: r["text"] for r in I.findings(fs, ranks=rk)}
        self.assertIn("under 14 casts a minute 17 DPS", rows["castrate"]); self.assertIn("22 or more 30 DPS", rows["castrate"])
        self.assertIn("#3.0 on average", rows["rank"]); self.assertIn("best player in those fights averaged 41.0", rows["rank"])
        self.assertIn("Fox", rows["rank"]); self.assertIn("30.5", rows["rank"])
        self.assertEqual(I.parse_top("A B Warlock 3.5 | C* MAGE 4")[1]["me"], True)
        self.assertIsNone(I.rank_summary(rk[:2]), "fewer than 3 fights: no claim")

    def test_start_mana_finding(self):
        mk = lambda ms, dps, i: {"kind": "pack1", "damage": 500, "seconds": 30, "kills": 1, "cpm": 20, "dps": dps, "start": 100 + i, "spells": [], "targets": [], "deaths": 0, "casts": 5, "mana_start": ms, "max_mana": 1500}
        fs = [mk(900, 20, i) for i in range(6)] + [mk(1500, 33, 10 + i) for i in range(6)]
        rows = {r["key"]: r["text"] for r in I.findings(fs)}
        self.assertIn("started 50% of your fights under 85% mana (20 DPS) against 33 DPS", rows["startmana"])

    def test_targets_and_dungeon_report(self):
        mk = lambda i, rank, dps, casts, idle: {"t": 1000 + i * 60, "rank": rank, "of": 5, "share": 20, "dps": dps, "secs": 30, "fight_secs": 30, "casts": casts, "idle": idle,
                                                "top": "Jack HUNTER 57.0 | Maho Ru WARLOCK 42.0 | Doom* WARLOCK %s" % dps}
        old = [mk(i, 4, 30.0, 6, 6) for i in range(10)]
        new = [mk(10 + i, 2, 45.0, 12, 1) for i in range(10)]
        ts = {t["key"]: t for t in I.targets(old + new)}
        self.assertEqual(ts["casts"]["now"], 24.0); self.assertTrue(ts["casts"]["ok"]); self.assertTrue(ts["casts"]["better"])
        self.assertEqual(ts["idle"]["now"], 1.0); self.assertTrue(ts["idle"]["ok"]); self.assertTrue(ts["idle"]["better"])
        self.assertEqual(ts["rank"]["now"], 2.0); self.assertTrue(ts["rank"]["ok"])
        txt = I.targets_text(old)
        self.assertIn("Casts a minute: 12.0", txt); self.assertIn("#ff5a36", txt); self.assertNotIn("better", txt)
        self.assertEqual(I.targets(old[:2]), [])
        rep = I.dungeon_report(old, 0, 10 ** 9, "Blackfathom Deeps")
        self.assertIn("Blackfathom Deeps done: 10 group fights, average rank #4.0, 30 DPS", rep)
        self.assertIn("Top: Jack (Hunter) 57, you were at 53%", rep); self.assertIn("Idle 60s (20% of the fighting)", rep); self.assertIn("Biggest fix: the idle time", rep)
        self.assertIsNone(I.dungeon_report(old, 0, 1001))

    def test_scorecard_line(self):
        from wowmentor.agent import wowui as WU
        d = {"rank": 3, "of": 5, "share": 18, "dps": 24.0, "secs": 40, "fight_secs": 40, "casts": 8, "idle": 9, "top": "Jack HUNTER 60.0 | Maho Ru WARLOCK 44.0 | Doom* WARLOCK 24.0"}
        line = WU.rank_line(d)
        self.assertIn("#3 of 5", line); self.assertIn("casts 12 a minute", line); self.assertIn("idle 9s", line); self.assertIn("Fix: you stood idle 9s", line)
        d2 = dict(d, idle=1, casts=11)
        self.assertIn("Fix: 16 casts a minute", WU.rank_line(d2))
        d3 = dict(d, idle=0, casts=30)
        self.assertNotIn("Fix:", WU.rank_line(dict(d3, dps=50.0, top="Jack HUNTER 52.0 | Doom* WARLOCK 50.0")))
        self.assertIn("(you led)", WU.rank_line(dict(d3, dps=70.0, rank=1, top="Doom* WARLOCK 70.0 | Jack HUNTER 52.0")))


if __name__ == "__main__":
    unittest.main()
