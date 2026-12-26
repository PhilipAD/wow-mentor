import os, sys, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import combatlog as C

ME, MN = "Player-1-AAA", '"Me-Realm"'
MF, HF = "0x511", "0x10a48"


def adv(info, power=800, maxp=1000, cost=0, hp=500, maxhp=1000):
    return "%s,0000,%d,%d,0,0,0,0,0,0,0,%d,%d,%d,0,0,0,0,40" % (info, hp, maxhp, power, maxp, cost)


def line(sec, ms, body):
    return "11/28 20:15:%02d.%03d-5  %s" % (sec, ms, body)


def fight(guid, name, start, n=6):
    L = []
    t = start
    L.append(line(t, 0, 'SPELL_CAST_START,%s,%s,%s,0x0,0000,nil,0x80000000,0x80000000,686,"Shadow Bolt",0x20' % (ME, MN, MF)))
    L.append(line(t, 500, 'SPELL_CAST_SUCCESS,%s,%s,%s,0x0,%s,"%s",%s,0x0,686,"Shadow Bolt",0x20,%s' % (ME, MN, MF, guid, name, HF, adv(ME, 800, 1000, 25))))
    L.append(line(t, 600, 'SPELL_DAMAGE,%s,%s,%s,0x0,%s,"%s",%s,0x0,686,"Shadow Bolt",0x20,%s,100,100,0,32,0,0,0,nil,nil,nil' % (ME, MN, MF, guid, name, HF, adv(guid))))
    L.append(line(t + 1, 0, 'SPELL_CAST_SUCCESS,%s,%s,%s,0x0,%s,"%s",%s,0x0,172,"Corruption",0x20,%s' % (ME, MN, MF, guid, name, HF, adv(ME, 775, 1000, 30))))
    L.append(line(t + 1, 100, 'SPELL_AURA_APPLIED,%s,%s,%s,0x0,%s,"%s",%s,0x0,172,"Corruption",0x20,DEBUFF' % (ME, MN, MF, guid, name, HF)))
    for k in range(4):
        L.append(line(t + 3 + 3 * k, 0, 'SPELL_PERIODIC_DAMAGE,%s,%s,%s,0x0,%s,"%s",%s,0x0,172,"Corruption",0x20,%s,40,40,0,32,0,0,0,nil,nil,nil' % (ME, MN, MF, guid, name, HF, adv(guid))))
    L.append(line(t + 14, 0, 'SPELL_AURA_REMOVED,%s,%s,%s,0x0,%s,"%s",%s,0x0,172,"Corruption",0x20,DEBUFF' % (ME, MN, MF, guid, name, HF)))
    L.append(line(t + 14, 200, 'PARTY_KILL,%s,%s,%s,0x0,%s,"%s",%s,0x0' % (ME, MN, MF, guid, name, HF)))
    return L


class CombatLogTests(unittest.TestCase):
    def test_fight_summary(self):
        L = ["11/28 20:00:00.000-5  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.15.0"]
        L += fight("Creature-0-1-2-3-100-0001", "Murloc", 10) + fight("Player-9-ZZZ", "Rogue", 40)
        r = C.analyse(L, year=2026)
        self.assertEqual(r["me"], ME)
        self.assertEqual(len(r["fights"]), 2)
        f = r["fights"][0]
        self.assertEqual((f["kind"], f["damage"], f["kills"]), ("pack1", 260, 1))
        self.assertEqual(r["fights"][1]["kind"], "pvp")
        sp = {s["spell"]: s for s in f["spells"]}
        self.assertEqual(sp["Shadow Bolt"]["cast_time"], 0.5)
        self.assertEqual(sp["Shadow Bolt"]["cost"], 25)
        self.assertEqual(sp["Corruption"]["ticks"], 4)
        self.assertEqual(sp["Corruption"]["dot_len"], 12.9)
        self.assertGreater(f["dot_uptime"]["Corruption"], 0.9)
        self.assertEqual((f["mana_start"], f["max_mana"]), (800.0, 1000.0))

    def test_model_prefers_dots_on_more_targets(self):
        book = {"Shadow Bolt": {"kind": "direct", "cast": 2.5, "cost": 25.0, "direct": 100.0, "n": 9},
                "Corruption": {"kind": "dot", "cast": 0.0, "cost": 30.0, "direct": 0.0, "dur": 12.0, "ticks": 4, "tick_dmg": 40.0, "n": 9}}
        one = C.simulate(book, "dotsall", 40, 1)
        flat = C.simulate(book, "filler", 40, 1)
        self.assertGreater(one["damage"], flat["damage"])
        four = C.simulate(book, "dotsall", 40, 4)
        self.assertGreater(four["damage"], C.simulate(book, "dots1", 40, 4)["damage"])
        self.assertLessEqual(C.simulate(book, "dotsall", 40, 1, mana=100)["mana"], 100)
        self.assertIsNotNone(C.simulate(book, "dotsall", 40, 1, mana=100)["oom_at"])

    def test_wrack_pulls_dot_ticks_into_a_short_fight(self):
        base = {"Corruption": {"kind": "dot", "cast": 0.0, "cost": 30.0, "direct": 0.0, "dur": 18.0, "ticks": 6, "tick_dmg": 60.0, "n": 9},
                "Shadow Bolt": {"kind": "direct", "cast": 2.5, "cost": 40.0, "direct": 100.0, "n": 9}}
        wr = dict(base, Wrack={"kind": "direct", "cast": 6.0, "cost": 50.0, "direct": 516.0, "channel": True, "n": 5})
        a = C.simulate(wr, "dots1", 12, 1)
        b = C.simulate(dict(wr, Wrack=dict(wr["Wrack"], channel=False)), "dots1", 12, 1)
        self.assertGreater(a["damage"], b["damage"])

    def test_rotation_and_advice(self):
        L = fight("Creature-0-1-2-3-100-0001", "Murloc", 10)
        res = C.analyse(L, year=2026)
        rot = C.rotation(res["fights"])
        self.assertTrue(rot["ok"])
        self.assertEqual({s["targets"] for s in rot["scenarios"]}, {1, 2, 3, 4})
        self.assertIsInstance(C.advice(res["fights"], rot), list)
        self.assertFalse(C.rotation([])["ok"])

    def test_real_client_format(self):
        """Forever 1.60.1: 4-digit fraction, 4-digit year, advanced block of 19 fields although ADVANCED_LOG_ENABLED is 0, DAMAGE_SHIELD has a spell."""
        me = "Player-6946-0120B1B3"
        a = ",".join([me, "0000000000000000", "498", "629", "71", "0", "861", "0", "0", "0", "1", "0", "0", "0", "-9161.16", "-2787.82", "1433", "0.17", "20"])
        L = ['11/28/2026 22:01:42.3220  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1,PROJECT_ID,18',
             '11/28/2026 22:08:21.7820  SPELL_CAST_SUCCESS,%s,"Doom",0x511,0x80000000,Creature-0-1-2-3-5-0001,"Tarantula",0x10a48,0x80000000,686,"Shadow Bolt",0x20,%s' % (me, a),
             '11/28/2026 22:08:21.9820  SPELL_DAMAGE,%s,"Doom",0x511,0x80000000,Creature-0-1-2-3-5-0001,"Tarantula",0x10a48,0x80000000,686,"Shadow Bolt",0x20,%s,79,79,-1,32,0,0,0,nil,nil,nil' % (me, a),
             '11/28/2026 22:08:21.9820  SPELL_DAMAGE_LANDED,%s,"Doom",0x511,0x80000000,Creature-0-1-2-3-5-0001,"Tarantula",0x10a48,0x80000000,686,"Shadow Bolt",0x20,%s,79,79,-1,32,0,0,0,nil,nil,nil' % (me, a),
             '11/28/2026 22:08:23.7880  DAMAGE_SHIELD,%s,"Doom",0x511,0x80000000,Creature-0-1-2-3-5-0001,"Tarantula",0x10a48,0x80000000,8316,"Fire Shield",0x4,%s,7,7,-1,4,0,0,0,nil,nil,nil' % (me, a)]
        f = C.analyse(L)["fights"][0]
        self.assertEqual(f["damage"], 86, "the _LANDED twin is not counted twice")
        self.assertEqual({s["spell"] for s in f["spells"]}, {"Shadow Bolt", "Fire Shield"})

    def test_reference_knowledge(self):
        from wowmentor.agent import combatknow as K
        self.assertEqual(K.class_from_spells(["Frostbolt", "Counterspell", "Fireball"]), "Mage")
        self.assertIsNone(K.class_from_spells(["Nothing"]))
        self.assertIn("unfavored", K.matchup_tip("Priest"))
        # Forever-only class spells name the class too, and the matchup lines stay short enough for the PvP panel
        self.assertEqual(K.class_from_spells(["Spearing Strike", "Mortal Strike"]), "Warrior")
        self.assertEqual(K.class_from_spells(["Penance"]), "Priest")
        self.assertEqual(K.class_from_spells(["Riptide"]), "Shaman")
        self.assertTrue(all(len(m[2]) <= 125 for m in K.MATCHUPS.values()), [len(m[2]) for m in K.MATCHUPS.values()])
        self.assertIn("cannot remove", K.MATCHUPS["Paladin"][2])
        L = ["11/28 20:00:00.000-5  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1"] + fight("Player-9-ZZZ", "Mage", 10)
        r = C.analyse(L, year=2026)
        f = r["fights"][0]
        f["enemy_spells"] = ["Frostbolt", "Polymorph"]
        tips = C.advice([f])
        self.assertTrue(any(t.startswith("Mage: rated even") for t in tips), tips)
        self.assertTrue(any("Wowhead" in t or "wowfdb" in t for t in tips))

    def test_death_text(self):
        d = {"t": 1795914665, "killer": {"name": "Saltspittle Muckdweller", "elite": False}, "zone": "Ashenvale", "subzone": "Lake Falathim", "attackers": 2,
             "last_hits": [{"amount": 37, "source": "Saltspittle Muckdweller", "spell": "Throw"}, {"amount": 25, "source": "Saltspittle Warrior", "spell": "Melee"},
                           {"amount": 29, "source": "Saltspittle Puddlejumper", "spell": "Melee"}]}
        t = C.death_text(d)
        self.assertIn("at Lake Falathim to Saltspittle Muckdweller", t)
        self.assertIn("3 were on you", t, "three different attackers in the last hits beat the reported count")
        self.assertIn("Throw for 37", t)
        self.assertIn("Two were on you", C.death_text({"killer": {"name": "X"}, "attackers": 2}))
        self.assertIn("elite", C.death_text({"killer": {"name": "X", "elite": True}}))
        pv = C.death_text({"killer": {"name": "Xakras"}, "attackers": 1, "last_hits": [{"amount": 60, "source": "Xakras", "spell": "Scorch"}, {"amount": 24, "source": "Xakras", "spell": "Ignite"}]})
        self.assertIn("(Mage)", pv)
        self.assertIn("DoTs before Counterspell", pv)

    def test_fight_pages(self):
        from wowmentor.agent import wowui as W
        L = ["11/28 20:00:00.000-5  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1"] + fight("Creature-0-1-2-3-100-0001", "Murloc", 10)
        f = C.analyse(L, year=2026)["fights"][0]
        pg = W.fight_page(C, f)
        self.assertIn("pack of 1 vs Murloc", pg["title"])
        lines = pg["text"].split("\n")
        self.assertRegex(lines[0], r"^\d+ DPS   \d+s   cast \d+%   took \d+")
        self.assertIn("[c=#f5c518]Do better[/c]", lines)
        self.assertIn("[c=#f5c518]DoTs up[/c]", lines)
        self.assertTrue(all(len(l) <= 80 for l in lines), "short lines only")
        import tempfile
        sp = os.path.join(tempfile.mkdtemp(), "pages.jsonl")
        self.assertEqual(len(W.fight_pages_store(C, [f], None, sp)), 1)
        f2 = dict(f, start=f["start"] + 500)
        pages = W.fight_pages_store(C, [f2], None, sp)
        self.assertEqual(len(pages), 2, "earlier fights stay even when the log no longer has them")
        self.assertEqual(len(W.fight_pages_store(C, [f, f2], None, sp)), 2, "a fight is stored once")
        self.assertEqual(sum(1 for _ in open(sp)), 2)
        W.combat_home = lambda: os.path.dirname(sp)
        ops = W.combat_panel_ops(C, [f])
        pager = [o for o in ops if o.get("component", {}).get("type") == "pager"][0]
        self.assertEqual(len(pager["component"]["pages"]), 1)

    def test_patterns_across_fights(self):
        def f(kind="pack1", seconds=30, dps=20, deaths=0, up=0.6, spells=None, active=100, kills=1):
            sp = spells or [{"spell": "Corruption", "ticks": 5, "casts": 2, "damage": 100}, {"spell": "Immolate", "ticks": 5, "casts": 2, "damage": 100},
                            {"spell": "Shadow Bolt", "ticks": 0, "casts": 4, "damage": 300}]
            return {"kind": kind, "seconds": seconds, "dps": dps, "deaths": deaths, "dot_uptime": {"Corruption": up, "Immolate": 0.3, "Fear": 0.1}, "spells": sp, "active_pct": active, "damage": 400, "kills": kills}
        self.assertEqual(C.patterns([f()] * 3), [], "too few fights: no patterns")
        fights = [f() for _ in range(6)] + [f("pack4", deaths=1), f("pack3", deaths=1), f("pack4")]
        p = C.patterns(fights)
        self.assertTrue(p[0].startswith("2 of your 2 deaths came with 3 or more mobs"), p)
        self.assertTrue(any("Corruption is up only 60% on average" in x for x in p), p)
        self.assertFalse(any("Immolate is up" in x for x in p), "Immolate is optional for Affliction: its uptime is not judged")
        self.assertTrue(any("3 of 3 fights with 3 or more mobs you used no area spell" in x for x in p), p)
        self.assertFalse(any("Fear is up" in x for x in p), "Fear is not a damage over time spell")
        short = [f(seconds=8, spells=[{"spell": "Bane of Agony", "ticks": 2, "casts": 1, "damage": 10}]) for _ in range(5)]
        self.assertTrue(any("5 of 5 short single fights" in x for x in C.patterns(short)))

    def test_curses_are_taught(self):
        def f(curse):
            sp = [{"spell": "Bane of Agony", "ticks": 5, "casts": 1, "apps": 1, "damage": 100}]
            if curse:
                sp.append({"spell": "Curse of Weakness", "ticks": 0, "casts": 1, "apps": 1, "damage": 0})
            return {"kind": "pack1", "seconds": 40, "dps": 20, "deaths": 0, "dot_uptime": {}, "spells": sp, "active_pct": 100, "damage": 400, "kills": 1, "casts": 5, "idle_s": 0}
        fights = [f(False) for _ in range(5)]
        self.assertTrue(any("No curse in 5 of 5 longer fights" in p and "Curse of Weakness (20 mana)" in p for p in C.patterns(fights)), C.patterns(fights))
        self.assertFalse(any("No curse" in p for p in C.patterns([f(True) for _ in range(5)])))
        from wowmentor.agent import wowui as W
        self.assertTrue(any("No curse cast" in x for x in W.fight_fixes(C, f(False))))
        self.assertFalse(any("No curse cast" in x for x in W.fight_fixes(C, f(True))))

    def test_enemy_activity_is_captured(self):
        E = "Player-9-ZZZ"
        L = ["11/28 20:00:00.000-5  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1"] + fight(E, "Mage", 10)
        hf = "0x548"
        L.insert(4, line(11, 500, 'SPELL_CAST_START,%s,"Mage-R",%s,0x0,0000,nil,0x80000000,0x80000000,133,"Fireball",0x4' % (E, hf)))
        L.insert(5, line(12, 0, 'SPELL_CAST_SUCCESS,%s,"Mage-R",%s,0x0,%s,%s,%s,0x0,2139,"Counterspell",0x40,%s' % (E, hf, ME, MN, MF, adv(E))))
        L.insert(6, line(12, 100, 'SPELL_AURA_APPLIED,%s,"Mage-R",%s,0x0,%s,%s,%s,0x0,118,"Polymorph",0x40,DEBUFF' % (E, hf, ME, MN, MF)))
        L.insert(7, line(12, 200, 'SPELL_AURA_APPLIED,%s,"Mage-R",%s,0x0,%s,"Mage-R",%s,0x0,11426,"Ice Barrier",0x10,BUFF' % (E, hf, E, hf)))
        f = C.analyse(L, year=2026)["fights"][0]
        self.assertEqual(f["enemy_casts"].get("Counterspell"), 1)
        self.assertEqual(f["enemy_casts"].get("Fireball"), 1)
        self.assertEqual(f["debuffs_on_me"], {"Polymorph": 1})
        self.assertEqual(f["enemy_buffs"], {"Ice Barrier": 1})
        self.assertIn("Counterspell", f["enemy_spells"])
        self.assertEqual(f["opener"][:2], ["Shadow Bolt", "Corruption"])
        from wowmentor.agent import insights as I
        rows = {r["key"]: r["text"] for r in I.findings([dict(f, kind="pvp")] * 1 + [])}
        self.assertTrue(any(k.startswith("enemy:Mage") and "Counterspell" in v and "Polymorph" in v and "Ice Barrier" in v for k, v in rows.items()), rows)

    def test_idle_counts_every_gap_start_and_end(self):
        G, N = "Creature-0-1-2-3-100-0009", "Boar"
        def cast(sec, sid, spell):
            return line(sec, 0, 'SPELL_CAST_SUCCESS,%s,%s,%s,0x0,%s,"%s",%s,0x0,%d,"%s",0x20,%s' % (ME, MN, MF, G, N, HF, sid, spell, adv(ME, 800, 1000, 30, 900, 1430)))
        def hit(sec, amt=50):
            return line(sec, 0, 'SPELL_PERIODIC_DAMAGE,%s,%s,%s,0x0,%s,"%s",%s,0x0,172,"Corruption",0x20,%s,%d,%d,0,32,0,0,0,nil,nil,nil' % (ME, MN, MF, G, N, HF, adv(G), amt, amt))
        L = ["11/28 20:00:00.000-5  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1"]
        # Corruption at 0, nothing for 5 s while it ticks (gap under 6 s keeps one fight), Drain Life (a 5 s channel) at 5, ticks to 13
        L += [cast(10, 172, "Corruption"), hit(11), hit(13), cast(15, 689, "Drain Life"), hit(17), hit(19), hit(23)]
        f = C.analyse(L, year=2026)["fights"][0]
        # 10 -> 15: 1.5 s GCD needed, 3.5 idle; Drain Life busy 15 -> 20; tail 20 -> 23: 3 idle
        self.assertAlmostEqual(f["idle_s"], 6.5, places=1)
        self.assertEqual(f["active_pct"], round(100 * (1 - 6.5 / 13)))
        self.assertEqual(f["max_health"], 1430)
        self.assertEqual(f["party"], 0)

    def test_passive_fights_are_dropped_and_party_is_seen(self):
        G, N = "Creature-0-1-2-3-100-0010", "Raptor"
        swing = lambda sec: line(sec, 0, 'SWING_DAMAGE,%s,"%s",%s,0x0,%s,%s,%s,0x0,%s,40,40,0,1,0,0,0,nil,nil,nil' % (G, N, HF, ME, MN, MF, adv(G)))
        L = ["11/28 20:00:00.000-5  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1", swing(1), swing(3), swing(5)]
        self.assertEqual(C.analyse(L, year=2026)["fights"], [], "hit while running past, no cast, no damage, alive: not a fight")
        P = "Player-1-BBB"
        L2 = ["11/28 20:00:00.000-5  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1"] + fight(G, N, 10)
        L2.insert(4, line(11, 300, 'SPELL_DAMAGE,%s,"Tank-R",0x512,0x0,%s,"%s",%s,0x0,23922,"Shield Slam",0x1,%s,200,200,0,1,0,0,0,nil,nil,nil' % (P, G, N, HF, adv(G))))
        self.assertEqual(C.analyse(L2, year=2026)["fights"][0]["party"], 1)

    def test_mana_into_weak_spells_is_a_pattern(self):
        def f(i):
            return {"kind": "pack1", "seconds": 30, "dps": 30, "deaths": 0, "dot_uptime": {}, "active_pct": 95, "damage": 900, "kills": 1, "idle_s": 1,
                    "spells": [{"spell": "Bane of Agony", "ticks": 8, "casts": 1, "damage": 260, "cost": 100, "cast_time": 0},
                               {"spell": "Immolate", "ticks": 5, "casts": 2, "damage": 240, "cost": 100, "cast_time": 2.0},
                               {"spell": "Shadow Bolt", "ticks": 0, "casts": 2, "damage": 240, "cost": 100, "cast_time": 2.5}]}
        p = C.patterns([f(i) for i in range(6)])
        self.assertTrue(any(x.startswith("Immolate and Shadow Bolt took 80% of your mana at 1.2 damage per mana; Bane of Agony gives 2.6") for x in p), p)

    def test_bad_lines_are_ignored(self):
        r = C.analyse(["", "garbage", "11/28 99:99:99.000-5  X,1", "11/28 20:00:00.000-5  SPELL_DAMAGE,1"], year=2026)
        self.assertEqual(r["fights"], [])


if __name__ == "__main__":
    unittest.main()
