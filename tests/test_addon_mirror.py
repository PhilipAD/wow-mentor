import importlib.util, os, unittest
SCRIPT = os.path.join(os.path.dirname(__file__), "..", "scripts", "wowmentor-addon-mirror.py")
spec = importlib.util.spec_from_file_location("mirror", SCRIPT); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
NOW = 10000.0
def e(sig, age=999): return [sig, NOW - age, NOW - age]

class Plan(unittest.TestCase):
    def test_same_on_both_does_nothing(self):
        self.assertEqual(m.plan({"A": e("x")}, {"A": e("x")}, {"A": "x"}, NOW), [])
    def test_first_run_records_equal_addons(self):
        self.assertEqual(m.plan({"A": e("x")}, {"A": e("x")}, {}, NOW), [("record", "A")])
    def test_update_on_peer_is_pulled(self):
        self.assertEqual(m.plan({"A": e("x")}, {"A": e("y")}, {"A": "x"}, NOW), [("pull", "A")])
    def test_update_here_is_pushed(self):
        self.assertEqual(m.plan({"A": e("y")}, {"A": e("x")}, {"A": "x"}, NOW), [("push", "A")])
    def test_both_changed_newest_wins(self):
        self.assertEqual(m.plan({"A": e("y", 500)}, {"A": e("z", 900)}, {"A": "x"}, NOW), [("push", "A")])
    def test_still_changing_waits(self):
        self.assertEqual(m.plan({"A": e("x")}, {"A": e("y", 5)}, {"A": "x"}, NOW), [])
    def test_new_addon_copied_over(self):
        self.assertEqual(m.plan({}, {"New": e("n")}, {}, NOW), [("pull", "New")])
        self.assertEqual(m.plan({"New": e("n")}, {}, {}, NOW), [("push", "New")])
    def test_removed_on_peer_is_removed_here(self):
        self.assertEqual(m.plan({"Old": e("o")}, {}, {"Old": "o"}, NOW), [("remove-here", "Old")])
        self.assertEqual(m.plan({}, {"Old": e("o")}, {"Old": "o"}, NOW), [("remove-there", "Old")])
    def test_removed_on_one_but_changed_on_other_is_kept(self):
        self.assertEqual(m.plan({"Old": e("p")}, {}, {"Old": "o"}, NOW), [("push", "Old")])
    def test_synced_and_generated_addons_are_left_alone(self):
        here = {"WoWFeed": e("a"), "WFSlot12": e("a"), "WLRadarFeed": e("a"), "GuideLime_TUGs_Forever": e("a")}
        self.assertEqual(m.plan(here, {}, {}, NOW), [])

if __name__ == "__main__":
    unittest.main()
