#!/usr/bin/env python3
"""Keep every addon the same on both Macs (run by wowmentor-sync.sh on each Mac, every 5 minutes).

  wowmentor-addon-mirror.py user@peer ssh-key

Per addon folder, a signature (every file's path, size and modification time) is kept from the last run, on both
Macs (whichever ran last writes both copies). An addon that
changed on one Mac since then (CurseForge or another updater, a guard merge, a hand edit, a new install) is copied whole
to the other Mac (rsync -a --delete inside that addon's folder only). An addon removed on one Mac since the last run is
moved out of the other Mac's AddOns folder into ~/.wowmentor/backup/removed-addons/ (never deleted). If both Macs changed
the same addon, the one with the newest file wins. An addon whose files changed in the last minute is left for the next
run (an updater may be mid-copy). The update guard's record for a protected addon is copied to the peer when the peer
has none, so our changes are re-applied after an update there too.

Not touched here: the addons wowmentor-sync.sh already syncs file by file (guide pack, WoWFeed, ...), WoWFeed's
generated WFSlot* data addons and WLRadarFeed (each Mac's own helpers write them).
"""
import hashlib, json, os, shlex, subprocess, sys, time

ADDONS = os.environ.get("WOWMENTOR_ADDONS", "/Applications/World of Warcraft/_forever_/Interface/AddOns")
HOME = os.path.expanduser("~")
STATE = os.path.join(HOME, ".wowmentor", "addon-mirror.json")
REMOVED = os.path.join(HOME, ".wowmentor", "backup", "removed-addons")
OVERLAY = os.path.join(HOME, ".wowmentor", "overlay")
SKIP = {"GuideLime_TUGs_Forever", "WoWFeed", "DungeonNav", "ForeverDungeonRoutes", "ForeverLevelingBiS", "GearPlanner",
        "Top1", "WLRadarFeed"}
SKIP_PREFIX = ("WFSlot", ".")
EXCL = ["--exclude", ".DS_Store", "--exclude", "*.bak", "--exclude", "*.bak-*"]
SETTLE = 60

# Runs on both Macs (here, and on the peer through ssh): addon name -> [signature, newest mtime, newest ctime]
LISTER = r'''
import hashlib, json, os, sys
root = sys.argv[1]; out = {}
for n in sorted(os.listdir(root)):
    d = os.path.join(root, n)
    if not os.path.isdir(d):
        continue
    h = hashlib.md5(); mt = ct = 0.0
    for dp, dirs, fs in os.walk(d):
        dirs.sort()
        for f in sorted(fs):
            if f == ".DS_Store" or ".bak" in f:
                continue
            p = os.path.join(dp, f)
            try:
                st = os.lstat(p)
            except OSError:
                continue
            h.update(("%s|%d|%d\n" % (os.path.relpath(p, d), st.st_size, int(st.st_mtime))).encode("utf-8", "replace"))
            mt = max(mt, st.st_mtime); ct = max(ct, st.st_ctime)
    out[n] = [h.hexdigest(), mt, ct]
print(json.dumps(out))
'''


def log(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S ") + "addon-mirror: " + msg, flush=True)


class Peer:
    def __init__(self, peer, key):
        self.peer = peer
        self.ssh = ["ssh", "-i", key, "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8"]

    def run(self, cmd, inp=None):
        return subprocess.run(self.ssh + [self.peer, cmd], input=inp, capture_output=True, text=True, timeout=600)

    def rpath(self, *parts):
        # rsync's remote side splits on spaces: escape them (the path is the same on both Macs)
        return self.peer + ":" + os.path.join(*parts).replace(" ", "\\ ")

    def listing(self):
        r = self.run("/usr/bin/python3 - %s" % shlex.quote(ADDONS), LISTER)
        if r.returncode != 0:
            raise RuntimeError("peer listing failed: " + r.stderr.strip()[:300])
        return json.loads(r.stdout)

    def rsync(self, src, dst):
        r = subprocess.run(["rsync", "-a", "--delete"] + EXCL + ["-e", " ".join(shlex.quote(x) for x in self.ssh), src, dst],
                           capture_output=True, text=True, timeout=1800)
        if r.returncode != 0:
            raise RuntimeError(r.stderr.strip()[:300])


def local_listing():
    r = subprocess.run([sys.executable, "-c", LISTER, ADDONS], capture_output=True, text=True)
    return json.loads(r.stdout)


def skipped(n):
    return n in SKIP or n.startswith(SKIP_PREFIX)


def plan(here, there, last, now):
    """[(action, addon)] with action in push, pull, remove-here, remove-there, record. Pure: easy to test."""
    acts = []
    for n in sorted(set(here) | set(there) | set(last)):
        if skipped(n):
            continue
        h, t, l = here.get(n), there.get(n), last.get(n)
        if h and t:
            if h[0] == t[0]:
                if l != h[0]:
                    acts.append(("record", n))
                continue
            hc, tc = h[0] != l, t[0] != l
            if hc and tc:
                src = "push" if h[1] >= t[1] else "pull"
            elif hc:
                src = "push"
            elif tc:
                src = "pull"
            else:
                continue
            busy = h if src == "push" else t
            if now - busy[2] < SETTLE:
                continue
            acts.append((src, n))
        elif h:                                   # only here
            if l is not None and h[0] == l:       # it was on both and the peer removed it
                acts.append(("remove-here", n))
            elif now - h[2] >= SETTLE:
                acts.append(("push", n))
        elif t:
            if l is not None and t[0] == l:
                acts.append(("remove-there", n))
            elif now - t[2] >= SETTLE:
                acts.append(("pull", n))
        else:
            acts.append(("forget", n))
    return acts


def main(argv):
    if len(argv) < 3:
        print(__doc__); return 2
    peer = Peer(argv[1], argv[2])
    # the record of the last agreed state is shared: both Macs keep a copy and the newer one counts
    try:
        mine = json.load(open(STATE))
    except (OSError, ValueError):
        mine = {}
    try:
        r = peer.run("cat ~/.wowmentor/addon-mirror.json")
        theirs_state = json.loads(r.stdout) if r.returncode == 0 and r.stdout.strip() else {}
    except (ValueError, subprocess.SubprocessError):
        theirs_state = {}
    last = max((mine, theirs_state), key=lambda d: d.get("t", 0)).get("sig", {})
    if not os.path.isdir(ADDONS):
        log("no AddOns folder here; nothing to do"); return 0
    here, there = local_listing(), peer.listing()
    # a wiped or missing AddOns folder on one side must not empty the other
    if last and (len([n for n in here if not skipped(n)]) < 0.5 * len(last) or
                 len([n for n in there if not skipped(n)]) < 0.5 * len(last)):
        log("one Mac has far fewer addons than last time (here %d, peer %d, before %d): not mirroring removals or copies this run"
            % (len(here), len(there), len(last)))
        return 1
    now = time.time()
    sig = dict(last)
    fail = 0
    for act, n in plan(here, there, last, now):
        try:
            if act == "push":
                peer.rsync(os.path.join(ADDONS, n) + "/", peer.rpath(ADDONS, n) + "/")
                sig[n] = here[n][0]
            elif act == "pull":
                peer.rsync(peer.rpath(ADDONS, n) + "/", os.path.join(ADDONS, n) + "/")
                sig[n] = there[n][0]
            elif act == "remove-here":
                os.makedirs(REMOVED, exist_ok=True)
                os.rename(os.path.join(ADDONS, n), os.path.join(REMOVED, "%s-%s" % (n, time.strftime("%Y%m%d%H%M%S"))))
                sig.pop(n, None)
            elif act == "remove-there":
                r = peer.run("mkdir -p ~/.wowmentor/backup/removed-addons && mv %s ~/.wowmentor/backup/removed-addons/%s"
                             % (shlex.quote(os.path.join(ADDONS, n)), shlex.quote("%s-%s" % (n, time.strftime("%Y%m%d%H%M%S")))))
                if r.returncode != 0:
                    raise RuntimeError(r.stderr.strip()[:300])
                sig.pop(n, None)
            elif act == "record":
                sig[n] = here[n][0]
                continue
            elif act == "forget":
                sig.pop(n, None)
                continue
            log("%s %s" % (act, n))
        except Exception as e:                     # one addon must not stop the rest
            fail = 1
            log("FAILED %s %s: %s" % (act, n, e))
    # the update guard: an addon protected here but not on the peer gets our record there
    if os.path.isdir(OVERLAY):
        r = peer.run("ls ~/.wowmentor/overlay 2>/dev/null")
        theirs = set(r.stdout.split()) if r.returncode == 0 else None
        if theirs is not None:
            for n in sorted(os.listdir(OVERLAY)):
                if os.path.isfile(os.path.join(OVERLAY, n, "state.json")) and n not in theirs and n in there:
                    try:
                        peer.run("mkdir -p ~/.wowmentor/overlay")
                        subprocess.run(["rsync", "-a", "-e", " ".join(shlex.quote(x) for x in peer.ssh),
                                        os.path.join(OVERLAY, n), peer.peer + ":.wowmentor/overlay/"], check=True,
                                       capture_output=True, timeout=600)
                        log("guard record copied to the peer: %s" % n)
                    except Exception as e:
                        fail = 1
                        log("FAILED guard record %s: %s" % (n, e))
    data = json.dumps({"t": time.time(), "sig": sig})
    tmp = STATE + ".tmp"
    with open(tmp, "w") as f:
        f.write(data)
    os.replace(tmp, STATE)
    r = peer.run("cat > ~/.wowmentor/addon-mirror.json.tmp && mv ~/.wowmentor/addon-mirror.json.tmp ~/.wowmentor/addon-mirror.json", data)
    if r.returncode != 0:
        log("could not share the record with the peer: " + r.stderr.strip()[:200])
    return fail


if __name__ == "__main__":
    sys.exit(main(sys.argv))
