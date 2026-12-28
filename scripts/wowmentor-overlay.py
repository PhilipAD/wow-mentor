#!/usr/bin/env python3
"""Keep our changes to other people's addons on top of their updates (CurseForge or any other updater).

For each protected addon the store (~/.wowmentor/overlay/<Addon>/) holds:
  base/  the author's files as last installed (all of them, so any later local edit can be seen)
  ours/  our version of every file we changed or added
  state.json  the author's version string, and the hash of each base and ours file

Every run (launchd, every 30 s):
  * no update  -> files we edit later (guide edits by the bridge, hand edits) become ours automatically;
                  a file put back to the author's copy without a new version (a repair or reinstall) gets ours back.
  * an update  -> (the .toc version changed, or most files were rewritten at once) each of our files is merged
                  three-way with the new author file: base = the old author file, ours, theirs = the new one.
                  Clean -> written. Conflict -> data addons (guide packs) keep ours, so Guidelime's saved step
                  positions stay right; code addons get the merge with ours winning each clashing block (the
                  author's other changes kept; the author's new file saved under update-copies/). Both are reported.
Nothing is ever deleted from the AddOns folder. Each write is atomic.

  wowmentor-overlay.py seed <Addon> --base <dir with the author's untouched files> [--kind data|code]
  wowmentor-overlay.py run [--quiet]
  wowmentor-overlay.py status
  wowmentor-overlay.py forget <Addon> <relative path>     (stop protecting one file: the author's copy wins next update)
"""
import argparse, fcntl, fnmatch, hashlib, json, os, shutil, subprocess, sys, tempfile, time

HOME = os.path.expanduser("~")
ADDONS = os.environ.get("WOWMENTOR_ADDONS", "/Applications/World of Warcraft/_forever_/Interface/AddOns")
STORE = os.environ.get("WOWMENTOR_OVERLAY", os.path.join(HOME, ".wowmentor", "overlay"))
WOWUI = os.path.join(HOME, ".wowmentor", "app", "wowui")
SKIP = ("*.bak*", "*.tmp", ".DS_Store", "*.orig", "*.rej")
MASS = 0.3            # share of an addon's files rewritten since the last run that counts as an update
MASS_MIN = 5
SETTLE = 20           # seconds an addon's files must be still before we look (an updater or the sync may be mid-copy)


def log(msg):
    line = time.strftime("%Y-%m-%d %H:%M:%S ") + msg
    print(line)
    try:
        with open(os.path.join(STORE, "overlay.log"), "a", encoding="utf-8") as f:
            f.write(line + "\n")
    except OSError:
        pass


def md5(path):
    try:
        with open(path, "rb") as f:
            return hashlib.md5(f.read()).hexdigest()
    except OSError:
        return None


def files_of(root):
    out = {}
    for d, dirs, fs in os.walk(root):
        dirs[:] = [x for x in dirs if not x.startswith(".")]
        for f in fs:
            if any(fnmatch.fnmatch(f, p) for p in SKIP):
                continue
            p = os.path.join(d, f)
            out[os.path.relpath(p, root).replace(os.sep, "/")] = p
    return out


def toc_version(addon_dir, name):
    for f in (name + ".toc",) + tuple(x for x in sorted(os.listdir(addon_dir)) if x.endswith(".toc")):
        p = os.path.join(addon_dir, f)
        if os.path.isfile(p):
            with open(p, encoding="utf-8", errors="replace") as fh:
                for line in fh:
                    if line.lower().startswith("## version:"):
                        return line.split(":", 1)[1].strip()
    return None


def write_atomic(dst, data):
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(dst), prefix=".ovl")
    try:
        with os.fdopen(fd, "wb") as f:
            f.write(data)
        os.replace(tmp, dst)
    except BaseException:
        if os.path.exists(tmp):
            os.remove(tmp)
        raise


def read(p):
    with open(p, "rb") as f:
        return f.read()


def ctime(p):
    try:
        return os.stat(p).st_ctime          # set by every write or rename; a copy cannot carry it over like mtime
    except OSError:
        return 0


def merge3(ours, base, theirs, union=False, favor_ours=False):
    """(merged bytes, clean?) using git merge-file. A conflict returns clean=False; with union=True (load lists)
    both sides' lines are kept instead, which is always right for a .toc file list. favor_ours=True settles each
    clashing block in our favour and still takes every other change of the author's (git merge-file --ours)."""
    with tempfile.TemporaryDirectory() as t:
        po, pb, pt = (os.path.join(t, n) for n in ("ours", "base", "theirs"))
        for p, b in ((po, ours), (pb, base), (pt, theirs)):
            with open(p, "wb") as f:
                f.write(b)
        r = subprocess.run(["git", "merge-file", "-p"] + (["--union"] if union else []) + (["--ours"] if favor_ours else []) +
                           ["-L", "ours", "-L", "base", "-L", "update", po, pb, pt],
                           stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if r.returncode < 0 or r.returncode > 127:
            raise RuntimeError("git merge-file failed: %s" % r.stderr.decode(errors="replace"))
        return r.stdout, r.returncode == 0


class Addon:
    def __init__(self, name):
        self.name = name
        self.dir = os.path.join(ADDONS, name)
        self.store = os.path.join(STORE, name)
        self.state_path = os.path.join(self.store, "state.json")
        self.state = {}
        if os.path.exists(self.state_path):
            with open(self.state_path, encoding="utf-8") as f:
                self.state = json.load(f)

    def save(self):
        self.state["checked"] = time.time()
        write_atomic(self.state_path, json.dumps(self.state, indent=1, sort_keys=True).encode())

    def bpath(self, rel):
        return os.path.join(self.store, "base", rel)

    def opath(self, rel):
        return os.path.join(self.store, "ours", rel)

    # ------------------------------------------------------------ seed
    def seed(self, base_dir, kind):
        if not os.path.isdir(self.dir):
            raise SystemExit("no addon folder %s" % self.dir)
        shutil.rmtree(self.store, ignore_errors=True)
        base, cur = files_of(base_dir), files_of(self.dir)
        files = {}
        for rel, p in base.items():
            write_atomic(self.bpath(rel), read(p))
        for rel, p in cur.items():
            h, bh = md5(p), md5(base[rel]) if rel in base else None
            if h != bh:
                write_atomic(self.opath(rel), read(p))
                files[rel] = {"ours": h, "base": bh}
        self.state = {"kind": kind, "version": toc_version(self.dir, self.name), "files": files,
                      "base": {rel: md5(p) for rel, p in base.items()}, "seen": time.time()}
        self.save()
        log("%s: seeded, version %s, protecting %d file(s)" % (self.name, self.state["version"], len(files)))

    # ------------------------------------------------------------ run
    def updated(self, cur):
        """The author's update arrived: a new version string, or most files rewritten since the last run."""
        v = toc_version(self.dir, self.name)
        if v != self.state.get("version"):
            return True, "version %s -> %s" % (self.state.get("version"), v)
        seen = self.state.get("seen", 0)
        fresh = [r for r, p in cur.items() if ctime(p) > seen]   # cheap filter; contents decide (macOS touches metadata)
        files, base = self.state.get("files", {}), self.state.get("base", {})
        theirs = []
        for r in fresh:
            h = md5(cur[r])
            if h != base.get(r) and h != files.get(r, {}).get("ours"):
                theirs.append(r)
        if len(theirs) >= MASS_MIN and len(theirs) >= MASS * max(1, len(cur)):
            return True, "%d of %d files rewritten (same version %s)" % (len(theirs), len(cur), v)
        return False, ""

    def run(self, report):
        if not self.state:
            return
        if not os.path.isdir(self.dir):
            report.append((self.name, "missing", "the addon folder is gone; nothing to do"))
            return
        cur = files_of(self.dir)
        newest = max([ctime(p) for p in cur.values()] + [ctime(self.dir)])
        if time.time() - newest < SETTLE:
            report.append((self.name, "waiting", "files still changing"))
            return
        upd, why = self.updated(cur)
        if upd:
            self.apply_update(cur, why, report)
        else:
            self.steady(cur, report)
        self.state["seen"] = time.time()
        self.save()

    def steady(self, cur, report):
        files, base = self.state["files"], self.state["base"]
        for rel, f in list(files.items()):
            h = md5(cur[rel]) if rel in cur else None
            if h == f["ours"]:
                continue
            if h is None or h == f.get("base"):
                write_atomic(os.path.join(self.dir, rel), read(self.opath(rel)))
                report.append((self.name, "restored", rel))
            else:                                               # edited here since (bridge guide edit, hand edit): keep it
                write_atomic(self.opath(rel), read(cur[rel]))
                f["ours"] = h
                report.append((self.name, "recorded", rel))
        for rel, p in cur.items():                              # first edit of a file, or a file we added
            if rel in files:
                continue
            h = md5(p)
            if h != base.get(rel):
                write_atomic(self.opath(rel), read(p))
                files[rel] = {"ours": h, "base": base.get(rel)}
                report.append((self.name, "recorded", rel))

    def apply_update(self, cur, why, report):
        files = self.state["files"]
        kind = self.state.get("kind", "code")
        log("%s: update detected (%s)" % (self.name, why))
        new_base = {rel: read(p) for rel, p in cur.items()}       # the author's new files, before we touch anything
        for rel, f in list(files.items()):
            ours = read(self.opath(rel))
            theirs = new_base.get(rel)
            old = read(self.bpath(rel)) if f.get("base") else None
            dst = os.path.join(self.dir, rel)
            if theirs is not None and hashlib.md5(theirs).hexdigest() == f["ours"]:
                report.append((self.name, "same", rel))   # already ours (copied from the other Mac): base unchanged
                if old is not None:
                    new_base[rel] = old
                continue
            if theirs is None or old is None or hashlib.md5(theirs).hexdigest() == f.get("base"):
                write_atomic(dst, ours)                            # the author did not change it (or it is ours alone)
                report.append((self.name, "reapplied", rel))
                f["base"] = hashlib.md5(theirs).hexdigest() if theirs is not None else None
                continue
            merged, clean = merge3(ours, old, theirs, union=rel.lower().endswith(".toc"))
            if clean and merged == theirs:
                # the incoming file already carries our changes (the other Mac merged it and the sync brought it
                # here, or the author took our change): keep it, and keep the old author copy as the merge base
                write_atomic(self.opath(rel), merged)
                f["ours"] = hashlib.md5(merged).hexdigest()
                new_base[rel] = old
                report.append((self.name, "same", rel))
                continue
            if clean:
                write_atomic(dst, merged)
                write_atomic(self.opath(rel), merged)
                f["ours"] = hashlib.md5(merged).hexdigest()
                report.append((self.name, "merged", rel))
            elif kind == "data":
                write_atomic(dst, ours)
                report.append((self.name, "CONFLICT-kept-ours", rel))
            else:
                # code: our change must survive every update. Where our lines and the author's new lines clash, ours
                # win; the author's other changes in the file are kept. The author's new file is saved next to the
                # store (update-copies/) so it can be looked at, and the alert says so.
                won, _ = merge3(ours, old, theirs, favor_ours=True)
                write_atomic(dst, won)
                write_atomic(self.opath(rel), won)
                write_atomic(os.path.join(self.store, "update-copies", rel), theirs)
                f["ours"] = hashlib.md5(won).hexdigest()
                f["pending"] = True
                report.append((self.name, "CONFLICT-ours-won", rel))
            f["base"] = hashlib.md5(theirs).hexdigest()
        shutil.rmtree(os.path.join(self.store, "base"), ignore_errors=True)
        for rel, b in new_base.items():
            write_atomic(self.bpath(rel), b)
        self.state["base"] = {rel: hashlib.md5(b).hexdigest() for rel, b in new_base.items()}
        self.state["version"] = toc_version(self.dir, self.name)
        self.state["updated"] = time.time()


def protected():
    try:
        return sorted(d for d in os.listdir(STORE) if os.path.exists(os.path.join(STORE, d, "state.json")))
    except OSError:
        return []


def alert(report):
    bad = [r for r in report if r[1].startswith("CONFLICT")]
    changed = [r for r in report if r[1] in ("reapplied", "merged", "restored") or r[1].startswith("CONFLICT")]
    if not changed:
        return
    names = sorted({r[0] for r in changed})
    if bad:
        msg = "Addon update: our changes kept, %d file(s) need a look (%s). /reload when ready." % (
            len(bad), ", ".join(sorted({r[0] for r in bad})))
    else:
        msg = "Addon update: our changes are back on top in %s. /reload to load them." % ", ".join(names)
    try:
        if os.path.exists(WOWUI):
            subprocess.run([WOWUI, "toast", "--title", "Addon update", "--level", "warn" if bad else "good", msg], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20)
    except Exception:
        pass
    log("ALERT " + msg)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    sub = ap.add_subparsers(dest="cmd")
    s = sub.add_parser("seed"); s.add_argument("addon"); s.add_argument("--base", required=True)
    s.add_argument("--kind", choices=("data", "code"), default="code")
    r = sub.add_parser("run"); r.add_argument("--quiet", action="store_true")
    sub.add_parser("status")
    fg = sub.add_parser("forget"); fg.add_argument("addon"); fg.add_argument("path")
    a = ap.parse_args(argv)
    os.makedirs(STORE, exist_ok=True)
    with open(os.path.join(STORE, ".lock"), "w") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        if a.cmd == "seed":
            Addon(a.addon).seed(a.base, a.kind)
        elif a.cmd == "forget":
            ad = Addon(a.addon)
            ad.state.get("files", {}).pop(a.path, None)
            try:
                os.remove(ad.opath(a.path))                 # no stale copy of ours left behind to mislead anyone
            except OSError:
                pass
            ad.save()
            log("%s: no longer protecting %s" % (a.addon, a.path))
        elif a.cmd == "status":
            for n in protected():
                st = Addon(n).state
                pend = [r for r, f in st.get("files", {}).items() if f.get("pending")]
                print("%-24s version %-10s protecting %3d file(s)%s" % (n, st.get("version"), len(st.get("files", {})),
                      ("  PENDING: " + ", ".join(pend)) if pend else ""))
        else:
            report = []
            for n in protected():
                try:
                    Addon(n).run(report)
                except Exception as e:                       # one broken addon must not stop the others
                    report.append((n, "ERROR", repr(e)))
            for r in report:
                if not (getattr(a, "quiet", False) and r[1] in ("recorded", "same", "waiting")):
                    log("%s: %s %s" % r)
            alert(report)
            status = {"t": time.time(), "report": report}
            write_atomic(os.path.join(STORE, "status.json"), json.dumps(status, indent=1).encode())
            return 1 if any(r[1] == "ERROR" for r in report) else 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
