import base64, gzip, hashlib, json, os, sqlite3, sys, tempfile, unittest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from wowmentor.data import build
from wowmentor.server.gamedb import GameDB


def make_db(path):
    c = sqlite3.connect(path)
    c.executescript(build.SCHEMA)
    c.execute("INSERT INTO zone VALUES(12,'Elwynn Forest',1429,NULL)")
    c.execute("INSERT INTO sort VALUES(-61,'WARLOCK')")
    q = {"name": "Surena Caledon", "questLevel": 10, "requiredLevel": 10, "requiredClasses": 256, "requiredRaces": 1, "startedBy": [[6122]], "finishedBy": [[6122]],
         "nextQuestInChain": 1689, "zoneOrSort": -61}
    c.execute("INSERT INTO quest VALUES(1688,'Surena Caledon',10,10,NULL,-61,1,256,'[6122]','[6122]','[]','[]','[]',1689,NULL,0,?)", (json.dumps(q),))
    c.execute("INSERT INTO quest VALUES(1689,'The Binding',10,10,NULL,-61,1,256,'[6122]','[6122]','[1688]','[]','[]',NULL,NULL,0,?)", (json.dumps({"name": "The Binding"}),))
    c.execute("INSERT INTO npc VALUES(6122,'Gakin the Darkbinder','Warlock Trainer',20,20,18,12,?)", (json.dumps({"name": "Gakin", "questStarts": [1688], "questEnds": [1688]}),))
    c.execute("INSERT INTO spawn VALUES('npc',6122,12,1429,39.2,85.2)")
    c.execute("INSERT INTO meta VALUES('fingerprint','1:1')")
    c.commit(); c.close()


class GameDbTests(unittest.TestCase):
    def setUp(self):
        self.d = tempfile.mkdtemp()
        make_db(os.path.join(self.d, "forever.sqlite"))
        self.g = GameDB(self.d, lambda n: ("g", "[QA1688] x [G39.5,85 Elwynn Forest]\n[QA424242] y\n[QT1688] z [G5,5 Elwynn Forest]"))

    def get(self, route, **q):
        return self.g.handle("GET", "db/" + route, {k: [str(v)] for k, v in q.items()}, None)

    def test_quest_npc_chain_waypoint(self):
        code, r = self.get("quest", id=1688)
        self.assertEqual(code, 200)
        self.assertEqual(r["quests"][0]["finishedBy"]["npcs"][0]["name"], "Gakin the Darkbinder")
        self.assertEqual(r["quests"][0]["classes"], ["Warlock"])
        self.assertEqual(self.get("npc", name="Gakin")[1]["npcs"][0]["startsQuests"][0]["id"], 1688)
        self.assertEqual([x["id"] for x in self.get("chain", id=1689)[1]["mustCompleteBefore"]], [1688])
        w = self.get("waypoint", quest=1688, which="finish")[1]
        self.assertEqual((w["first"]["uiMapId"], w["first"]["x"]), (1429, 39.2))
        self.assertEqual(self.get("trainers", zone="Elwynn Forest", like="warlock")[1]["count"], 1)
        self.assertEqual(self.get("find_quests", zone="-61")[0], 400)           # a sort id is not a zone name

    def test_validate_flags_unknown_wrong_class_and_far(self):
        r = self.get("validate", guide="g", **{"class": "Mage"})[1]
        kinds = sorted(i["kind"] for i in r["issues"])
        self.assertEqual(kinds, ["FAR_FROM_NPC", "UNKNOWN_QUEST", "WRONG_CLASS", "WRONG_CLASS"])

    def test_missing_db_and_bad_requests(self):
        g = GameDB(tempfile.mkdtemp())
        self.assertEqual(g.handle("GET", "db/quest", {"id": ["1"]}, None)[0], 503)
        self.assertEqual(g.handle("GET", "db/nope", {}, None)[0], 404)
        self.assertEqual(self.get("quest")[0], 400)

    def test_chunked_upload_swaps_the_file(self):
        src = os.path.join(self.d, "new.sqlite")
        make_db(src)
        blob = gzip.compress(open(src, "rb").read())
        sha = hashlib.sha256(blob).hexdigest()
        parts = [blob[i:i + 700] for i in range(0, len(blob), 700)]
        g = GameDB(tempfile.mkdtemp())
        for i, p in enumerate(parts):
            code, r = g.handle("POST", "db/upload", {}, {"sha": sha, "part": i, "of": len(parts), "data": base64.b64encode(p).decode()})
            self.assertEqual(code, 200, r)
        self.assertTrue(r["complete"])
        self.assertTrue(g.status()["present"])
        code, r = g.handle("POST", "db/upload", {}, {"sha": "bad", "part": 0, "of": 1, "data": base64.b64encode(b"x").decode()})
        self.assertEqual(code, 400)


if __name__ == "__main__":
    unittest.main()


class WatchOpTests(unittest.TestCase):
    def test_watch_op_replace_add_remove_and_limits(self):
        from wowmentor.server import uidoc
        d = uidoc.Doc()
        self.assertTrue(uidoc.apply_ops(d, {"op": "watch", "items": [2589, 2592, 2589]})["ok"] if isinstance(uidoc.apply_ops(d, {"op": "watch", "items": [2589, 2592, 2589]}), dict) else True)
        self.assertEqual(d.watch, [2589, 2592])
        uidoc.apply_ops(d, {"op": "watch", "add": [4306], "remove": [2589]})
        self.assertEqual(d.watch, [2592, 4306])
        with self.assertRaises(Exception):
            uidoc.apply_ops(d, {"op": "watch", "items": ["x"]})
        with self.assertRaises(Exception):
            uidoc.apply_ops(d, {"op": "watch", "items": list(range(1, 40))})
        self.assertIn("watch", d.to_dict())


class ValidateTagTests(unittest.TestCase):
    def test_step_tagged_for_other_class_is_skipped_and_trainers_match_stems(self):
        d = tempfile.mkdtemp()
        make_db(os.path.join(d, "forever.sqlite"))
        g = GameDB(d, lambda n: ("g", "[QA1688][A Hunter,Dwarf] x\n[QA1688][A Warlock,Human] y"))
        code, r = g.handle("GET", "db/validate", {"guide": ["g"], "class": ["Mage"], "race": ["Human"]}, None)
        self.assertEqual([i["line"] for i in r["issues"] if i["kind"] == "WRONG_CLASS"], [2])   # line 1 is tagged Hunter,Dwarf: skipped; line 2 applies to a Human Mage but the quest is Warlock-only
        code, r = g.handle("GET", "db/validate", {"guide": ["g"], "class": ["Warlock"], "race": ["Human"]}, None)
        self.assertEqual(r["issues"], [])
        code, r = g.handle("GET", "db/trainers", {"zone": ["Elwynn Forest"], "like": ["warlockxx"]}, None)
        self.assertEqual(r["count"], 1)                    # 'warlockxx' -> stem 'warlo'
        code, r = g.handle("GET", "db/trainers", {"zone": ["Elwynn Forest"], "like": ["nothing"]}, None)
        self.assertEqual(r["count"], 0)
        self.assertIn("hint", r)


class RouteTests(unittest.TestCase):
    def test_route_orders_stops_and_reports_unknown(self):
        d = tempfile.mkdtemp()
        make_db(os.path.join(d, "forever.sqlite"))
        c = sqlite3.connect(os.path.join(d, "forever.sqlite"))
        c.execute("INSERT INTO npc VALUES(7000,'Kobold Miner','',5,6,0,12,'{}')")
        c.execute("INSERT INTO spawn VALUES('npc',7000,12,1429,10.0,10.0)")
        q = {"name": "Candles", "questLevel": 5, "objectives": {"1": [[7000, "Kobold Miner slain"]]}}
        c.execute("INSERT INTO quest VALUES(2000,'Candles',5,3,NULL,12,0,0,'[6122]','[6122]','[]','[]','[]',NULL,NULL,0,?)", (json.dumps(q),))
        c.commit(); c.close()
        g = GameDB(d)
        code, r = g.handle("GET", "db/route", {"quests": ["1688,2000,999999"], "done": ["1688"], "map": ["1429"], "x": ["11"], "y": ["11"]}, None)
        self.assertEqual(code, 200, r)
        kinds = {s["quest"]: s["kind"] for s in r["stops"]}
        self.assertEqual(kinds[1688], "turn-in")
        self.assertTrue(kinds[2000].startswith("objective"))
        self.assertEqual(r["stops"][0]["quest"], 2000)             # the kobold at 10,10 is nearer to 11,11 than Gakin at 39,85
        self.assertEqual(r["no_location_known"], [999999])

    def test_unfinished_quest_without_objective_place_is_not_a_turn_in(self):
        # an escort (Stinky's Escape): in progress, no kill/object/item objective with a place. It used to be listed as a hand-in.
        d = tempfile.mkdtemp()
        make_db(os.path.join(d, "forever.sqlite"))
        c = sqlite3.connect(os.path.join(d, "forever.sqlite"))
        c.execute("INSERT INTO quest VALUES(2001,'Escort',5,3,NULL,12,0,0,'[6122]','[6122]','[]','[]','[]',NULL,NULL,0,?)", (json.dumps({"name": "Escort", "questLevel": 5}),))
        c.commit(); c.close()
        g = GameDB(d)
        code, r = g.handle("GET", "db/route", {"quests": ["2001"], "done": [""]}, None)
        self.assertEqual(code, 200, r)
        self.assertTrue(r["stops"][0]["kind"].startswith("objective"), r["stops"][0])
        code, r = g.handle("GET", "db/route", {"quests": ["2001"], "done": ["2001"]}, None)
        self.assertEqual(r["stops"][0]["kind"], "turn-in")


class SpotsTrainingTests(unittest.TestCase):
    def test_spots_clusters_and_training_costs(self):
        d = tempfile.mkdtemp()
        make_db(os.path.join(d, "forever.sqlite"))
        c = sqlite3.connect(os.path.join(d, "forever.sqlite"))
        c.execute("INSERT INTO npc VALUES(7000,'Kobold Miner','',5,6,0,12,'{}')")
        for x, y in ((7, 7), (8, 8), (9, 7), (60, 60)):
            c.execute("INSERT INTO spawn VALUES('npc',7000,12,1429,?,?)", (x, y))
        q = {"name": "Candles", "questLevel": 5, "objectives": {"1": [[7000, "Kobold Miner slain"]]}}
        c.execute("INSERT INTO quest VALUES(2000,'Candles',5,3,NULL,12,0,0,'[6122]','[6122]','[]','[]','[]',NULL,NULL,0,?)", (json.dumps(q),))
        for lv, sp, cost, req in ((4, 172, 100, "[]"), (6, 695, 100, "[686]"), (10, 696, 300, "[687]")):
            c.execute("INSERT INTO training VALUES('WARLOCK',?,?,?,?)", (lv, sp, cost, req))
        c.commit(); c.close()
        g = GameDB(d)
        code, r = g.handle("GET", "db/spots", {"quest": ["2000"]}, None)
        self.assertEqual(code, 200, r)
        top = r["creatures"][0]["clusters"][0]
        self.assertEqual((top["spawn_points"], top["uiMapId"]), (3, 1429))
        code, r = g.handle("GET", "db/training", {"class": ["warlock"], "level": ["8"]}, None)
        self.assertEqual((r["count"], r["total_cost_copper"]), (2, 200))
        self.assertEqual(r["spells"][1]["requires"], [686])
        code, r = g.handle("GET", "db/training", {"class": ["warlock"], "from": ["4"], "level": ["10"]}, None)
        self.assertEqual([s["spell"] for s in r["spells"]], [695, 696])


class SquaresTests(unittest.TestCase):
    def test_squares_lists_every_local_holder(self):
        d = tempfile.mkdtemp()
        make_db(os.path.join(d, "forever.sqlite"))
        c = sqlite3.connect(os.path.join(d, "forever.sqlite"))
        for nid, name in ((8001, "Moonstalker Sire"), (8002, "Moonstalker Matriarch"), (8003, "Moonstalker"), (8004, "Far Sire")):
            c.execute("INSERT INTO npc VALUES(?,?,'',17,18,0,12,'{}')", (nid, name))
        for nid, n, mp in ((8001, 3, 1439), (8002, 2, 1439), (8003, 5, 1439), (8004, 4, 1440)):
            for i in range(n):
                c.execute("INSERT INTO spawn VALUES('npc',?,148,?,?,?)", (nid, mp, 40 + i, 80))
        c.execute("INSERT INTO item VALUES(9001,'Fine Pelt',15,0,12,0,NULL,?)", (json.dumps({"npcDrops": [8004, 8002, 8001]}),))
        c.execute("INSERT INTO item VALUES(9002,'Meat',10,0,7,8,NULL,?)", (json.dumps({"npcDrops": [8003]}),))
        q = {"name": "A Lost Master", "objectives": {"3": [[9001, "Fine Pelt"]]}}
        c.execute("INSERT INTO quest VALUES(986,'A Lost Master',20,15,NULL,148,0,0,'[]','[]','[]','[]','[]',NULL,NULL,0,?)", (json.dumps(q),))
        c.commit(); c.close()
        g = GameDB(d)
        code, r = g.handle("GET", "db/squares", {"map": ["1439"], "quests": ["986"], "items": ["9002"]}, None)
        self.assertEqual(code, 200, r)
        holders = [x["name"] for x in r["quests"][0]["items"][0]["droppedHereBy"]]
        self.assertEqual(holders, ["Moonstalker Sire", "Moonstalker Matriarch"])     # both droppers in the map, most spawns first; not the one elsewhere
        self.assertFalse(r["quests"][0]["nothing_here"])
        self.assertEqual(r["items"][0]["droppedHereBy"][0]["name"], "Moonstalker")
        self.assertEqual(g.handle("GET", "db/squares", {"quests": ["986"]}, None)[0], 400)


class AddonLootTests(unittest.TestCase):
    def addons(self):
        a = tempfile.mkdtemp()
        os.makedirs(os.path.join(a, "TnnysMobLoot")); os.makedirs(os.path.join(a, "NeedRoll", "Data", "Dungeons"))
        open(os.path.join(a, "TnnysMobLoot", "ForeverData.lua"), "w").write(
            'TnnysMobLoot_Forever = {\nnpc = {\n[2069]={"Moonstalker","5134:50.5:20:40,5413:12:5:40"},\n},\nfrom = {}\n}\n')
        open(os.path.join(a, "TnnysMobLoot", "StarterData.lua"), "w").write(
            'TnnysMobLoot_Starter = {\nnpc={\n[2069]={"5134:55.97,5413:20:q,818:0.1","",0,"Moonstalker",14,15,1},\n[2235]={"2674:38.46","",0,"Reef Crawler",15,17,1},\n},\nfrom={}\n}\n')
        open(os.path.join(a, "NeedRoll", "Data", "Dungeons", "Deadmines.lua"), "w").write(
            'ns.Data:Register({\n    id = "DEADMINES",\n    name = "The Deadmines",\n    category = "DUNGEON",\n    levelRange = { 17, 26 },\n    encounters = {\n'
            '        { id = "RHAHKZOR", name = "Rhahk\'Zor", loot = {\n            { itemID = 872, dropRate = 0.0491 },\n            { itemID = 10400 },\n        } },\n'
            '        { id = "SNEED", name = "Sneed", npc = 643, loot = {\n            { itemID = 5195, dropRate = 0.12 },\n        } },\n    },\n})\n')
        return a

    def test_parsers(self):
        a = self.addons()
        rows = build.drop_rows(a)
        self.assertIn((2069, 5134, 50.5, 40, "forever", 0), rows)
        self.assertIn((2069, 5413, 20.0, None, "classic", 1), rows)                   # quest item kept
        self.assertNotIn(818, [r[1] for r in rows])                                   # rare classic world drop left out
        b = build.boss_rows(a)
        self.assertIn(("DEADMINES", "The Deadmines", "DUNGEON", "17-26", "Rhahk'Zor", None, 872, 0.0491), b)
        self.assertIn(("DEADMINES", "The Deadmines", "DUNGEON", "17-26", "Sneed", 643, 5195, 0.12), b)
        self.assertEqual(len(b), 3)

    def test_recipe_parser(self):
        a = self.addons()
        os.makedirs(os.path.join(a, "NeedRoll", "Data", "Professions"))
        open(os.path.join(a, "NeedRoll", "Data", "Professions", "Cooking.lua"), "w").write(
            'ns.Data:Register({\n    id = "COOKING",\n    name = "Cooking",\n    encounters = {\n'
            '        { id = "S2544", name = "Crab Cake", spellID = 2544, skill = { 75, 115, 135, 155 }, learned = "Trainer", loot = {\n'
            '            { itemID = 2683 },\n        }, reagents = {\n            { itemID = 2674, count = 1 },\n            { itemID = 2678, count = 1 },\n        } },\n'
            '        { id = "S1", name = "Broken", spellID = 1, loot = { } },\n    },\n})\n')
        rows = build.recipe_rows(a)
        self.assertEqual(rows, [("Cooking", 2544, "Crab Cake", 2683, 75, 115, 135, 155, "Trainer", json.dumps([[2674, 1], [2678, 1]]))])

    def test_routes_prefer_forever_rates(self):
        d = tempfile.mkdtemp()
        make_db(os.path.join(d, "forever.sqlite"))
        c = sqlite3.connect(os.path.join(d, "forever.sqlite"))
        c.execute("INSERT INTO npc VALUES(2069,'Moonstalker','',14,15,0,148,'{}')")
        c.execute("INSERT INTO item VALUES(5134,'Small Furry Paw',10,0,15,0,NULL,'{}')")
        c.executemany("INSERT INTO drop_rate VALUES(?,?,?,?,?,?)", build.drop_rows(self.addons()))
        c.executemany("INSERT INTO boss_loot VALUES(?,?,?,?,?,?,?,?)", build.boss_rows(self.addons()))
        c.commit(); c.close()
        g = GameDB(d)
        code, r = g.handle("GET", "db/drops", {"npc": ["Moonstalker"]}, None)
        self.assertEqual(code, 200, r)
        paw = [x for x in r["npcs"][0]["drops"] if x["item"] == 5134][0]
        self.assertEqual((paw["pct"], paw["source"], paw["kills"]), (50.5, "forever", 40))   # measured beats the estimate
        code, r = g.handle("GET", "db/boss", {"name": ["Deadmines"]}, None)
        self.assertEqual((code, r["count"]), (200, 3))
        self.assertEqual([x["pct"] for x in r["loot"] if x["item"] == 872], [4.91])
        self.assertEqual(g.handle("GET", "db/drops", {}, None)[0], 400)
