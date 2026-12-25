import os, sys, tempfile, time, unittest
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
from wowmentor.agent import addons as A

CB = bytes([0xa1, 0x43]) + b"236" + bytes([0xa2, 0x41]) + b"m" + bytes([0x19, 0x01, 0xf4, 0x41]) + b"h" + bytes([0xa1, 0x44]) + b"2523" + bytes([0x19, 0x01, 0xe0])


class AddonsTests(unittest.TestCase):
    def wow(self):
        w = tempfile.mkdtemp()
        sv = os.path.join(w, "WTF", "Account", "ACC", "SavedVariables")
        os.makedirs(sv)
        os.makedirs(os.path.join(w, "Interface", "AddOns", "Auctionator"))
        os.makedirs(os.path.join(w, "Interface", "AddOns", "Mystery"))
        os.makedirs(os.path.join(w, "Interface", "AddOns", "WFSlot001"))
        esc = CB.replace(b"\\", b"\\\\").replace(b'"', b'\\"')
        with open(os.path.join(sv, "Auctionator.lua"), "wb") as f:
            f.write(b'AUCTIONATOR_SAVEDVARS = {\n["TimeOfLastBrowseScan"] = %d,\n}\nAUCTIONATOR_PRICE_DATABASE = {\n["__dbversion"] = 8,\n["Realm"] = "' % int(time.time() - 100) + esc + b'",\n}\nAUCTIONATOR_POSTING_HISTORY = {\n}\n')
        with open(os.path.join(sv, "CraftersJournal.lua"), "w") as f:
            f.write('CraftersJournalDB = {\n["scans"] = {\n["R"] = {\n["time"] = %d,\n["items"] = {\n[236] = {\n["minUnit"] = 900,\n},\n[765] = {\n["minUnit"] = 42,\n},\n},\n},\n},\n}\n' % int(time.time() - 86400 * 10))
        return w

    def test_lua_string_and_cbor(self):
        self.assertEqual(A.lua_string_bytes(b'X = "\\"a\\\\b\\n\\65\xb9"', 4), b'"a\\b\nA\xb9')
        self.assertEqual(A.cbor(CB)[0], {"236": {"m": 500, "h": {"2523": 480}}})

    def test_prices_merge_newest_wins(self):
        w = self.wow()
        pr = A.prices(w)
        self.assertEqual(pr["items"][236]["min"], 500, "Auctionator is newer than the old scan")
        self.assertEqual(pr["items"][236]["source"], "Auctionator")
        self.assertEqual(pr["items"][765]["source"], "CraftersJournal")
        self.assertGreater(pr["items"][765]["age_s"], 86400 * 9)
        self.assertEqual(A.gold(12345), "1g 23s 45c")

    def test_inventory_and_dig(self):
        w = self.wow()
        inv = {r["addon"]: r for r in A.inventory(w)}
        self.assertEqual(sorted(inv), ["Auctionator", "Mystery"])
        self.assertIn("not classified", inv["Mystery"]["use"])
        self.assertEqual(inv["Auctionator"]["data_files"], 1)
        sv = A.load_sv("CraftersJournal", w)
        self.assertEqual(A.dig(sv, "CraftersJournalDB.scans.R.items.765.minUnit"), 42)
        self.assertIsNone(A.dig(sv, "CraftersJournalDB.nope.x"))
        # the character played most recently wins over an alt's older file
        import time as _t
        mine = os.path.join(w, "WTF", "Account", "ACC", "Realm", "Main", "SavedVariables"); alt = os.path.join(w, "WTF", "Account", "ACC", "Realm", "Alt", "SavedVariables")
        for d in (mine, alt):
            os.makedirs(d, exist_ok=True)
        for d, body in ((alt, "WT_LearnedPetAbilities = {\n}\n"), (mine, "WT_LearnedPetAbilities = {\n[16327] = true,\n}\n")):
            with open(os.path.join(d, "WhatsTraining.lua"), "w") as fh:
                fh.write(body)
        os.utime(os.path.join(alt, "WhatsTraining.lua"), (_t.time() - 86400, _t.time() - 86400))
        self.assertEqual(A.load_sv("WhatsTraining", w)["WT_LearnedPetAbilities"], {16327: True})
        self.assertEqual(A.shape({"a": {"b": {"c": 1}}}, 1), {"a": "{1 keys}"})


class TypedViewsTests(unittest.TestCase):
    def test_pvp_bank_digest(self):
        w = AddonsTests().wow()
        sv = os.path.join(w, "WTF", "Account", "ACC", "SavedVariables")
        with open(os.path.join(sv, "WarlordsForever.lua"), "w") as f:
            f.write('WarlordsForeverCharDB = {\n["totals"] = {\n["kills"] = 1,\n["deaths"] = 2,\n},\n["players"] = {\n["P1"] = {\n["name"] = "Tax",\n["class"] = "ROGUE",\n["deaths"] = 2,\n["level"] = 28,\n},\n},\n["log"] = {\n{\n["kind"] = "death",\n["class"] = "ROGUE",\n["t"] = 5,\n},\n},\n}\n')
        with open(os.path.join(sv, "BagBrother.lua"), "w") as f:
            f.write('BrotherBags = {\n["forever"] = {\n["Me"] = {\n[6] = {\n["name"] = "Tab 1",\n["bankType"] = 0,\n["items"] = {\n"2836;2",\n"5387::::::::27:1490::11",\n},\n},\n[0] = {\n["items"] = {\n"2836;3",\n},\n},\n["money"] = 78034,\n},\n},\n}\n')
        v = A.pvp(w)
        self.assertEqual((v["totals"]["deaths"], v["killed_by"][0]["name"], v["died_to_class"]), (2, "Tax", {"Rogue": 1}))
        b = A.bank(w)
        self.assertEqual(b["items"][2836], {"bank": 2, "bags": 3})
        self.assertEqual(b["items"][5387]["bank"], 1)
        d = A.digest(w)
        self.assertIn("Killed 2 time(s) by Tax (Rogue)", d)
        self.assertIn("A full scan is needed", d)
        self.assertGreater(A.newest_sv_mtime(w), 0)


if __name__ == "__main__":
    unittest.main()
