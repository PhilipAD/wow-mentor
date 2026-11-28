"""Applies the agent's guide edits to your real Guidelime guide files and keeps the server's cache of them current.

  scan   : every few seconds upload guides whose content changed (so the agent always reads what is on disk)
  apply  : fetch queued edits, re-validate against the real file, back it up, write it atomically, report back
  reload : once edits were applied, notice when the game reloads (the addon's uiboot id changes) and say so

Which files: every .lua file inside an addon folder named Guidelime_* (but not Guidelime itself) that registers a guide.
Backups live in <config>/data/guide-backups: `orig` is the file as WoW Mentor first found it, `versions` has a copy
before every agent edit. Nothing is ever deleted from your AddOns folder.
"""
import json, os, re, shutil, time, urllib.error, urllib.request

from . import localnet
from .. import host
from ..server import tugdoc

VERSION_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_-]{0,63}\Z")      # backup ids look like "12" or "12-prerestore" (\Z, not `$`: no trailing newline)
MAX_GUIDE_CHARS = 200_000                                     # the server refuses larger uploads; do not retry them every scan
ADDONS = ""
LOCAL = ""
BACKUPS = ""


def configure(addons_dir, local_url, backups_dir):
    global ADDONS, LOCAL, BACKUPS
    ADDONS, LOCAL, BACKUPS = addons_dir, local_url, backups_dir


def read(path):
    with open(path, newline="", encoding="utf-8", errors="replace") as f:
        return f.read()


def write_atomic(path, text):
    tmp = path + ".tmp"
    try:
        with open(tmp, "w", newline="", encoding="utf-8") as f:
            f.write(text)
            f.flush()
            os.fsync(f.fileno())
        host.get().fs.atomic_replace(tmp, path)
    except BaseException:
        try:
            os.remove(tmp)          # a full disk must not leave a half-written temp file next to the guide
        except OSError:
            pass
        raise


def discover(addons_dir):
    """{display name: absolute path} of every guide file in Guidelime guide packs."""
    files = []
    try:
        entries = sorted(os.listdir(addons_dir))
    except OSError:
        return {}
    for entry in entries:
        low = entry.lower()
        if not low.startswith("guidelime_"):      # a guide pack addon, e.g. GuideLime_TUGs_Forever (not Guidelime itself)
            continue
        root = os.path.join(addons_dir, entry)
        if os.path.islink(root):                  # never follow a link out of the AddOns folder
            continue
        for dirpath, _, names in os.walk(root):
            for f in names:
                if f.endswith(".lua"):
                    p = os.path.join(dirpath, f)
                    if os.path.islink(p):
                        continue
                    try:
                        with open(p, encoding="utf-8", errors="replace") as fh:
                            if "registerGuide(" in fh.read(400):
                                files.append(p)
                    except OSError:
                        pass
    if not files:
        return {}
    common = os.path.commonpath([os.path.dirname(p) for p in files]) if len(files) > 1 else os.path.dirname(files[0])
    return {os.path.relpath(p, common).replace(os.sep, "/")[:-4]: p for p in files}


class GuideSync(object):
    def __init__(self, secret, get_kv, game_age, log=print):
        self.base = "%s/ui/%s/tug" % (LOCAL, secret)
        self.get_kv, self.game_age, self.log = get_kv, game_age, log
        self.sent = {}                  # name -> content hash last uploaded
        self.too_big = set()
        self.pending_reload = False
        self.boot_at_edit = None
        self.live_acked = 0
        self.last_scan = 0.0
        self.files = {}
        self._rescan()

    # ---------------------------------------------------------------- http
    def _call(self, route, body=None, timeout=10):
        try:
            req = urllib.request.Request("%s/%s" % (self.base, route), json.dumps(body).encode() if body is not None else None,
                                         {"Content-Type": "application/json"}, method="POST" if body is not None else "GET")
            with localnet.urlopen(req, timeout=timeout) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            try:
                return json.loads(e.read())
            except Exception:
                return None
        except Exception:
            return None

    # ---------------------------------------------------------------- files
    def _rescan(self):
        self.files = discover(ADDONS)
        dirs = [os.path.dirname(p) for p in self.files.values()]
        self.common = (os.path.commonpath(dirs) if len(dirs) > 1 else dirs[0]) if dirs else ""
        try:
            for name, path in self.files.items():
                dst = os.path.join(BACKUPS, "orig", name + ".lua")
                if not os.path.exists(dst):          # the first time we see a file is the "orig" you can always go back to
                    os.makedirs(os.path.dirname(dst), exist_ok=True)
                    shutil.copyfile(path, dst)
        except OSError as e:
            self.log("guide backup failed: %r" % (e,))

    def path(self, name):
        return self.files[name]

    def versions(self, name):
        d = os.path.join(BACKUPS, "versions", name)
        out = [{"id": "orig", "label": "as first found"}]
        if os.path.isdir(d):
            for f in sorted(os.listdir(d))[-25:]:
                out.append({"id": f[:-4], "label": "before edit " + f[:-4]})
        return out

    def _backup(self, name, tag):
        d = os.path.join(BACKUPS, "versions", name)
        os.makedirs(d, exist_ok=True)
        shutil.copyfile(self.path(name), os.path.join(d, "%s.lua" % tag))

    # ---------------------------------------------------------------- loop
    def scan(self):
        self._rescan()
        for name in sorted(self.files):
            try:
                text = read(self.files[name])
            except OSError:
                continue
            if len(text) > MAX_GUIDE_CHARS:
                if name not in self.too_big:
                    self.too_big.add(name)
                    self.log("guide %s is larger than %d characters: the mentor cannot read or edit it" % (name, MAX_GUIDE_CHARS))
                continue
            h = tugdoc.sha(text)
            if self.sent.get(name) != h:
                r = self._call("file", {"name": name, "text": text, "versions": self.versions(name)})
                if r and r.get("ok"):
                    self.sent[name] = h

    # ---------------------------------------------------------------- new guides
    def _pack_of(self, path):
        """(pack folder, its .toc path) for a guide file: the nearest parent folder named Guidelime_* (never Guidelime itself)."""
        d = os.path.dirname(path)
        while True:
            if os.path.basename(d).lower().startswith("guidelime_") and os.path.dirname(d) and os.path.realpath(os.path.dirname(d)) == os.path.realpath(ADDONS):
                tocs = sorted(f for f in os.listdir(d) if f.lower().endswith(".toc"))
                own = [f for f in tocs if f.lower()[:-4] == os.path.basename(d).lower()]
                pick = own[0] if own else (tocs[0] if tocs else None)
                return d, (os.path.join(d, pick) if pick else None)
            parent = os.path.dirname(d)
            if parent == d:
                return None, None
            d = parent

    def _toc_add(self, toc, rel, after_rel):
        """Add `rel` (backslash path under the pack folder) to the .toc, after the line of `after_rel` if present, else at the end.
        Keeps the file's line endings and never removes a line. Returns the new text, or None when the entry is already listed."""
        raw = read(toc)
        eol = "\r\n" if "\r\n" in raw else "\n"
        lines = raw.split(eol)
        norm = lambda s: s.strip().replace("/", "\\").lower()
        if any(norm(l) == norm(rel) for l in lines):
            return None
        at = next((i + 1 for i, l in enumerate(lines) if norm(l) == norm(after_rel)), None)
        if at is None:
            at = len(lines)
            while at > 0 and not lines[at - 1].strip():
                at -= 1
        lines[at:at] = [rel]
        out = eol.join(lines)
        return out if out.endswith(eol) else out + eol

    def _apply_create(self, e):
        name, spec = e["guide"], e["create"]
        tugdoc.check_new_name(name)
        like = spec.get("like")
        if like not in self.files:
            raise tugdoc.TugError(["the model guide %r is not on disk any more" % like])
        text = spec.get("text")
        if not isinstance(text, str) or len(text) > tugdoc.MAX_FILE:
            raise tugdoc.TugError(["no guide text to write"])
        tugdoc.split_file(text)                                    # the Guidelime.registerGuide wrapper must be intact
        pack, toc = self._pack_of(self.files[like])
        if not pack or not toc:
            raise tugdoc.TugError(["the model guide is not in a Guidelime_* pack with a .toc file: cannot list a new guide"])
        path = os.path.normpath(os.path.join(self.common, *name.split("/"))) + ".lua"
        if os.path.commonpath([os.path.realpath(pack), os.path.realpath(os.path.dirname(path))]) != os.path.realpath(pack):
            raise tugdoc.TugError(["refusing to write outside the guide pack folder"])
        if not os.path.isdir(os.path.dirname(path)):
            raise tugdoc.TugError(["the folder %s does not exist: put the guide in an existing folder, such as the one of %s" % (os.path.dirname(name) or "(top)", like)])
        if os.path.lexists(path):
            raise tugdoc.TugError(["a file for %r already exists on disk" % name])
        rel = os.path.relpath(path, pack).replace(os.sep, "\\")
        new_toc = self._toc_add(toc, rel, os.path.relpath(self.files[like], pack).replace(os.sep, "\\"))
        if new_toc is not None:
            d = os.path.join(BACKUPS, "versions", "_toc")
            os.makedirs(d, exist_ok=True)
            shutil.copyfile(toc, os.path.join(d, "%d-%s" % (e["id"], os.path.basename(toc))))
        write_atomic(path, text)
        try:
            if new_toc is not None:
                write_atomic(toc, new_toc)
        except BaseException:
            try:
                os.remove(path)                                    # the only file ever removed: the one just written, so the pack stays consistent
            except OSError:
                pass
            raise
        self._rescan()
        self.sent[name] = tugdoc.sha(read(path))
        kv = self.get_kv()
        live = self.game_age() is not None and self.game_age() < 15 and kv is not None
        boot = kv.get("uiboot") if live else None
        self._call("applied", {"id": e["id"], "ok": True, "text": text, "versions": self.versions(name), "game_live": live, "boot": boot})
        self.pending_reload, self.boot_at_edit = True, boot
        self.log("guide %s created (%s) and listed in %s" % (name, os.path.basename(path), os.path.basename(toc)))

    def apply_pending(self):
        r = self._call("pending")
        if not r or not r.get("ok"):
            return
        failed_creates = set()
        for e in r["queue"]:
            name = e["guide"]
            if e.get("needs") in failed_creates:                         # the re-link of a guide whose new neighbour was not created
                self._call("applied", {"id": e["id"], "ok": False, "errors": ["skipped: the new guide was not created, so the chain was left as it was"]})
                self.log("guide edit %d skipped: the new guide it links to was not created" % e["id"])
                continue
            if e.get("create"):
                try:
                    self._apply_create(e)
                except tugdoc.TugError as err:
                    failed_creates.add(e["id"])
                    self._call("applied", {"id": e["id"], "ok": False, "errors": err.errors[:4]})
                    self.log("guide create %d failed: %s" % (e["id"], err))
                except Exception as err:
                    failed_creates.add(e["id"])
                    self._call("applied", {"id": e["id"], "ok": False, "errors": ["bridge error: %r" % (err,)]})
                continue
            try:
                if name not in self.files:
                    raise tugdoc.TugError(["guide %r is not on disk any more" % name])
                if e.get("restore"):
                    ver = str(e["restore"]["restore"])
                    if ver != "orig" and not VERSION_ID.fullmatch(ver):       # the id comes over the network: never let it leave the backup folder
                        raise tugdoc.TugError(["version %r is not a valid restore point id" % ver[:40]])
                    src = os.path.join(BACKUPS, "orig", name + ".lua") if ver == "orig" else os.path.join(BACKUPS, "versions", name, ver + ".lua")
                    if not os.path.exists(src):
                        raise tugdoc.TugError(["version %r not found on disk" % ver])
                    self._backup(name, "%d-prerestore" % e["id"])
                    new_text = read(src)
                else:
                    cur = read(self.path(name))
                    new_text, _, _, _ = tugdoc.apply_to_text(cur, e["ops"])
                    self._backup(name, "%d" % e["id"])
                write_atomic(self.path(name), new_text)
                self.sent[name] = tugdoc.sha(new_text)
                kv = self.get_kv()
                live = self.game_age() is not None and self.game_age() < 15 and kv is not None
                boot = kv.get("uiboot") if live else None
                self._call("applied", {"id": e["id"], "ok": True, "text": new_text, "versions": self.versions(name), "game_live": live, "boot": boot})
                self.pending_reload, self.boot_at_edit = True, boot
                self.log("guide edit %d applied to %s" % (e["id"], name))
            except tugdoc.TugError as err:
                self.sent.pop(name, None)          # the server's optimistic copy may be ahead of the real file: re-upload it
                self._call("applied", {"id": e["id"], "ok": False, "errors": err.errors[:4]})
                self.log("guide edit %d failed: %s" % (e["id"], err))
            except Exception as err:
                self.sent.pop(name, None)
                self._call("applied", {"id": e["id"], "ok": False, "errors": ["bridge error: %r" % (err,)]})

    def watch_live(self):
        """The addon puts the id of the last guide edit it registered with Guidelime (no /reload needed) in the KV line: tell the server."""
        kv = self.get_kv()
        try:
            gid = int((kv or {}).get("glive") or 0)
        except (TypeError, ValueError):
            return
        if gid and gid != self.live_acked and self.game_age() is not None and self.game_age() < 15:
            if self._call("live", {"id": gid}):
                self.live_acked = gid
                self.log("guide edits up to %d are live in the game (no reload needed)" % gid)

    def watch_reload(self):
        self.watch_live()
        if not self.pending_reload:
            return
        kv = self.get_kv()
        live = self.game_age() is not None and self.game_age() < 15 and kv is not None
        boot = kv.get("uiboot") if live else None
        if boot and boot != self.boot_at_edit:
            self._call("reloaded", {"boot": boot})
            self.pending_reload = False

    def resume_pending(self):
        """After a bridge restart: the server still holds an unanswered reload prompt. Pick it up so it clears at the next reload."""
        st = self._call("status")
        r = (st or {}).get("reload") or {}
        if r.get("needed"):
            self.pending_reload, self.boot_at_edit = True, r.get("boot")
            self.log("guidesync: resumed a pending reload prompt")

    def run(self):
        try:
            self.resume_pending()
        except Exception as e:
            self.log("guidesync resume error: %r" % (e,))
        while True:
            try:
                if time.time() - self.last_scan > 6:
                    self.last_scan = time.time()
                    self.scan()
                self.apply_pending()
                self.watch_reload()
            except Exception as e:
                self.log("guidesync error: %r" % (e,))
            time.sleep(2)
