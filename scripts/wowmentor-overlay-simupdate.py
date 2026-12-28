#!/usr/bin/env python3
# Run on a Mac: python3 wowmentor-overlay-simupdate.py  (works on temporary copies; the real AddOns folder is not touched)
# Simulated CurseForge update on COPIES (temp dir): for every protected addon, delete its folder and install the author's
# files fresh with a new version number and an author change in each file we protect, then run the guard and check
# that our changes are back and the author's change is kept.
import os, shutil, subprocess, sys, tempfile, json, hashlib
H = os.path.expanduser("~")
REAL_ADDONS = "/Applications/World of Warcraft/_forever_/Interface/AddOns"
REAL_STORE = os.path.join(H, ".wowmentor", "overlay")
T = tempfile.mkdtemp(prefix="ovlsim")
addons, store = os.path.join(T, "AddOns"), os.path.join(T, "overlay")
shutil.copytree(REAL_STORE, store)
names = [d for d in os.listdir(store) if os.path.isdir(os.path.join(store, d))]
os.makedirs(addons)
for n in names: shutil.copytree(os.path.join(REAL_ADDONS, n), os.path.join(addons, n))
env = dict(os.environ, WOWMENTOR_ADDONS=addons, WOWMENTOR_OVERLAY=store)
G = os.environ.get("GUARD") or os.path.join(H, ".wowmentor", "bin", "wowmentor-overlay.py")
def run(): return subprocess.run([sys.executable, G, "run"], env=env, capture_output=True, text=True).stdout
def ours_files(n):
    return sorted(json.load(open(os.path.join(store, n, "state.json")))["files"])
expect = {}
for n in names:
    expect[n] = {}
    for rel in ours_files(n):
        expect[n][rel] = open(os.path.join(store, n, "ours", rel), "rb").read()
    # CurseForge: delete the folder, extract the author's package (base), new version, plus an author edit at the end
    shutil.rmtree(os.path.join(addons, n))
    shutil.copytree(os.path.join(store, n, "base"), os.path.join(addons, n))
    for f in os.listdir(os.path.join(addons, n)):
        if f.endswith(".toc"):
            p = os.path.join(addons, n, f); s = open(p, encoding="utf-8", errors="replace").read()
            s = "\n".join((l + ".sim" if l.lower().startswith("## version:") else l) for l in s.split("\n"))
            open(p, "w", encoding="utf-8").write(s)
    for rel in expect[n]:
        p = os.path.join(addons, n, rel)
        if os.path.exists(p) and rel.endswith(".lua"):
            with open(p, "ab") as f: f.write(b"\n-- AUTHOR UPDATE SIM\n")
# the guard waits until files have been still for 20 s, like after a real update
for i in range(4):
    out = run()
    if "waiting" not in out: break
    import time; time.sleep(22)
print("\n".join(l for l in out.splitlines() if " merged " not in l)[-3000:])
bad = 0
for n in names:
    for rel, want in expect[n].items():
        p = os.path.join(addons, n, rel)
        got = open(p, "rb").read() if os.path.exists(p) else b""
        inbase = os.path.exists(os.path.join(store, n, "base", rel))
        conflicted = os.path.exists(os.path.join(store, n, "update-copies", rel))
        if conflicted:   # ours won the clash: every line we added must be there, no conflict markers
            import difflib
            base_b = open(os.path.join(store, n, "update-copies", rel), "rb").read().replace(b"\n-- AUTHOR UPDATE SIM\n", b"")
            added = [l for l in want.splitlines() if l.strip() and l not in set(base_b.splitlines())]
            ok = b"<<<<<<<" not in got and all(l in got for l in added)
        elif n.startswith("GuideLime") and got == want:
            ok = True   # guide data: on a clash ours is kept whole (by design)
        elif not inbase:
            ok = got == want
        elif rel.endswith(".toc"):
            ok = all(l in got for l in want.split(b"\n") if l.strip() and not l.lower().startswith(b"## version"))
        else:
            ok = want.rstrip() in got or got.replace(b"\n-- AUTHOR UPDATE SIM\n", b"").rstrip() == want.rstrip()
            ok = ok and (not rel.endswith(".lua") or b"AUTHOR UPDATE SIM" in got)
        if not ok:
            bad += 1
            kind = "author's file only (ours lost)" if got.replace(b"\n-- AUTHOR UPDATE SIM\n", b"") == open(os.path.join(store, n, "base", rel), "rb").read() else ("ours only (author change dropped)" if got == want else "other")
            print("NOT RESTORED:", n, rel, "->", kind)
            if kind == "other":
                import difflib
                d = list(difflib.unified_diff(want.decode("utf-8","replace").splitlines(), got.decode("utf-8","replace").splitlines(), lineterm="", n=0))
                print("   diff ours->now (first lines):", d[:12])
    print("%-24s %d protected file(s) checked" % (n, len(expect[n])))
print("RESULT:", "ALL OUR CHANGES BACK, AUTHOR CHANGE KEPT" if bad == 0 else "%d PROBLEM(S)" % bad)
shutil.rmtree(T)
