#!/usr/bin/env python3
"""End-to-end verification of the Warlock PvP+PvE tooling (read-only).
Run: python3 ~/.wowmentor/warlock-kit/verify.py
Prints PASS / WARN / FAIL lines and an in-game checklist at the end. Exit code 0 if no FAIL.
"""
import json, os, subprocess, sys, time, glob

APP = os.path.expanduser("~/.wowmentor/app")
WOW = "/Applications/World of Warcraft/_forever_"
ADDONS = os.path.join(WOW, "Interface", "AddOns")
SV = os.path.join(WOW, "WTF", "Account", "NORLED", "SavedVariables")
KIT = os.path.expanduser("~/.wowmentor/warlock-kit")
AUDIT = os.path.expanduser("~/.wowmentor/audit")
WOWUI = os.path.join(APP, "wowui")
SENSE = os.path.expanduser("~/.wowmentor/sense")
sys.path.insert(0, APP)
sys.path.insert(0, SENSE)

RES = []


def rec(level, area, name, detail=""):
    RES.append((level, area, name, detail))


def run(*args, timeout=25):
    try:
        p = subprocess.run(["python3", WOWUI] + list(args), capture_output=True, text=True, timeout=timeout)
        return p.returncode, p.stdout, p.stderr
    except Exception as e:
        return 1, "", repr(e)


def jrun(*args, timeout=25):
    rc, out, err = run(*args, timeout=timeout)
    try:
        return rc, json.loads(out), err
    except Exception:
        return rc, None, (err or out)[:200]


def main():
    # ---------------- A. addons installed
    required = ["Auctionator", "AutoForever", "BagBrother", "Bagnon", "CraftersJournal", "DungeonNav", "ForeverBiS", "ForeverDR",
                "ForeverDungeonRoutes", "ForeverLevelingBiS", "GearPlanner", "Guidelime", "GuideLime_TUGs_Forever", "NeedRoll",
                "Questie", "QuestieDB", "QuestieTrace", "RareNet", "TnnysMobLoot", "TomTom", "Top1", "Warledger", "WarlordsForever",
                "WLRadarFeed", "WhatsTraining", "WhatsTraining_RecipeSources", "WoWFeed", "APIAudit", "WarlockKit", "WarlockSense",
                "Counterclock", "DBM-Core", "DBM-Raids-Forever", "DBM-Raids-Vanilla", "DBM-Azeroth", "ThreatClassic2", "Plater", "Details",
                "Leatrix_Plus", "Leatrix_Maps", "GTFO", "tullaCTC", "ForeverAuras", "ForeverCDM", "NameplateSpells", "SoundAlerter",
                "Warlock_Hud", "Spy", "BattleGroundEnemiesFixed", "PvPTabBinder", "ForeverTools", "ForeverTrinketMenu"]
    missing = [n for n in required if not os.path.isdir(os.path.join(ADDONS, n))]
    rec("FAIL" if missing else "PASS", "addons", "all %d addons present" % len(required), ("missing: " + ", ".join(missing)) if missing else "")
    non_slot = [d for d in os.listdir(ADDONS) if os.path.isdir(os.path.join(ADDONS, d)) and not d.startswith("WFSlot")]
    slots = [d for d in os.listdir(ADDONS) if d.startswith("WFSlot")]
    rec("PASS" if len(slots) >= 1001 else "WARN", "addons", "slot pool", "%d WFSlot folders, %d other addons" % (len(slots), len(non_slot)))
    # toc interface 16001 somewhere in each required folder?
    notoc = []
    for n in required:
        p = os.path.join(ADDONS, n)
        if not os.path.isdir(p):
            continue
        tocs = glob.glob(os.path.join(p, "*.toc"))
        if not tocs:
            notoc.append(n); continue
        ok = False
        for t in tocs:
            try:
                txt = open(t, encoding="utf-8", errors="replace").read(4000)
            except OSError:
                continue
            if "16001" in txt or "Forever" in os.path.basename(t) or "Camelot" in os.path.basename(t):
                ok = True; break
        if not ok:
            notoc.append(n)
    rec("WARN" if notoc else "PASS", "addons", "TOC interface 16001 / Forever TOC", ("check: " + ", ".join(notoc)) if notoc else "all good")

    # ---------------- B. SavedVariables
    try:
        from wowmentor.bridge import luasv
    except Exception as e:
        rec("FAIL", "savedvars", "luasv import", repr(e)); luasv = None
    if luasv:
        def sv(name):
            p = os.path.join(SV, name + ".lua")
            if not os.path.exists(p):
                return None, None
            try:
                return luasv.parse_file(p), os.path.getmtime(p)
            except Exception as e:
                return {"__err__": repr(e)}, os.path.getmtime(p)
        # SoundAlerter
        sa, mt = sv("SoundAlerter")
        if sa is None:
            rec("WARN", "savedvars", "SoundAlerter.lua", "not written yet (needs a /reload or logout since /sa changes)")
        else:
            prof = ((sa.get("SoundAlerterDB") or {}).get("profiles") or {}).get("Default") or {}
            cb = prof.get("castingBars") or {}
            cf = prof.get("castFeed") or {}
            rb = prof.get("resourceBar") or {}
            def on(v):
                return (v.get("enabled") if isinstance(v, dict) else v) == True
            good = on(cb.get("player")) and on(cb.get("target")) and on(cb.get("focus")) and cf.get("enabled") == True
            rec("PASS" if good else "WARN", "savedvars", "SoundAlerter HUD settings", "castingBars on=%s castFeed on=%s resourceBar health/mana=%s/%s" % (
                good, cf.get("enabled"), rb.get("healthEnabled"), rb.get("manaEnabled")))
            hear = [k for k in ("aruaApplied", "castStart", "castSuccess", "dSelfDebuff", "dEnemyDebuff", "interrupt", "chatalerts") if prof.get(k) is True]
            rec("PASS" if not hear else "WARN", "savedvars", "SoundAlerter hear categories", "all heard (defaults)" if not hear else "muted: " + ", ".join(hear))
            ch = prof.get("chatAreaChannels")
            rec("WARN" if ch is None else "PASS", "savedvars", "SoundAlerter chat channels",
                "defaults (PARTY+BATTLEGROUND on for spell alerts)" if ch is None else "customised")
            rec("PASS", "savedvars", "SoundAlerter alert scope",
                "all enemies in range (your wizard choice)" if (prof.get("enemyinrange") and not prof.get("myself")) else "target/focus")
        # WarlockSense
        ws, mt = sv("WarlockSense")
        if ws is None:
            rec("WARN", "savedvars", "WarlockSense.lua", "not written yet (needs a /reload or logout)")
        else:
            db = ws.get("WarlockSenseDB") or {}
            ld = db.get("last_dmg") or {}
            rec("PASS" if ld.get("lines") else "WARN", "savedvars", "WarlockSense dmg summary",
                "%d lines, t=%s" % (len(ld.get("lines") or []), time.strftime('%H:%M:%S', time.localtime(ld.get("t") or 0)) if ld.get("t") else "never"))
            ins = db.get("inspect") or {}
            rec("PASS" if ins else "WARN", "savedvars", "WarlockSense inspect cache", "%d player(s): %s" % (len(ins), ", ".join(list(ins)[:5])))
            sa_ring = db.get("sa") or {}
            n = len(sa_ring) if isinstance(sa_ring, (list, dict)) else 0
            rec("PASS" if n else "WARN", "savedvars", "WarlockSense SoundAlerter mirror", "%d alert(s) recorded" % n)
        # APIAudit
        aa, mt = sv("APIAudit")
        if aa is None:
            rec("FAIL", "savedvars", "APIAudit.lua", "missing")
        else:
            db = aa.get("APIAuditDB") or {}
            v2 = db.get("v2") or {}
            tags = list(v2.keys())
            rec("PASS" if "login" in tags else "WARN", "savedvars", "APIAudit v2 snapshots", ", ".join(tags) or "none")
            rec("PASS" if any(t.startswith("combat") for t in tags) else "WARN", "savedvars", "APIAudit in-combat snapshot",
                "combat1 present" if any(t.startswith("combat") for t in tags) else "run /apiaudit snap in a fight + /reload")
            death = db.get("death")
            recap = (death or {}).get("recap") or {}
            rec("PASS" if recap.get("ok") and recap.get("count", 0) > 0 else "WARN", "savedvars", "Death recap probe",
                "C_DeathRecap count=%s" % recap.get("count") if recap.get("ok") else "no death snapshot yet (needs a death + /reload)")
            if db.get("v2err"):
                newest = max([v.get("t", 0) for v in v2.values()] + [0])
                et = db.get("v2err", {}).get("t", 0)
                if et > newest:
                    rec("WARN", "savedvars", "APIAudit v2err (last error)", str(db.get("v2err"))[:160])
                else:
                    rec("PASS", "savedvars", "APIAudit v2err (fixed, stale error ignored)", "last error predates newest snapshot")

    # ---------------- C. live via wowui
    rc, sess, _ = jrun("session")
    live = bool(sess and sess.get("state") in ("in_world", "afk", "loading"))
    if sess:
        st = sess.get("state")
        rec("PASS" if st in ("in_world", "afk", "loading") else "WARN", "live", "session state", "%s (game feed age %ss)" % (st, sess.get("seconds_since_last_game_update")))
    else:
        rec("WARN", "live", "session", "wowui session unavailable (%s)" % rc)
    if live:
        rc, ab, _ = run("section", "ACTIONBARS")
        txt = ab or ""
        first = next((l for l in txt.splitlines() if "slots used" in l), "")
        n_mac = 0
        for tok in first.replace(",", " ").split():
            pass
        import re
        m = re.search(r"macros (\d+)", first)
        n_mac = int(m.group(1)) if m else 0
        rec("PASS" if n_mac > 0 else "WARN", "live", "macros placed on bars", first.strip() or "no ACTIONBARS section")
        for sec, want in (("dmg_meter", "after-combat damage summary"), ("sa_alert", "SoundAlerter alerts")):
            rc, o, _ = run("section", sec)
            ok = rc == 0 and "section not in the feed" not in (o or "")
            rec("PASS" if ok else "WARN", "live", "feed section " + sec, want + (" present" if ok else " empty so far"))
        rc, o, _ = run("section", "inspect_player")
        ok = rc == 0 and "section not in the feed" not in (o or "")
        rec("PASS" if ok else "WARN", "live", "feed section inspect_player", "present" if ok else "empty (target a player out of combat, /wsense scan, then reload)")
    else:
        rec("WARN", "live", "game feed", "game not live; live checks skipped")
    # rules
    rc, rl, _ = jrun("rule", "list")
    if rl:
        ids = [r.get("id") for r in rl.get("rules", [])]
        need = ["pvp-many", "pvp-priest", "pvp-shaman", "pvp-druid", "pvp-warrior", "pvp-warlock", "pvp-hunter", "shards_low"]
        miss = [i for i in need if i not in ids]
        rec("PASS" if not miss else "WARN", "live", "WoWFeed rules", "%d rules, %s" % (len(ids), "all 8 PvP/kit rules present" if not miss else "missing " + ", ".join(miss)))
    # addon registry
    rc, al, _ = jrun("addons", "list")
    if al:
        un = [a["addon"] for a in al.get("addons", []) if a.get("use", "").startswith("not classified")]
        rec("PASS" if not un else "WARN", "live", "mentor addon registry", "%d addons, unclassified: %s" % (len(al.get("addons", [])), ", ".join(un) or "none"))

    # ---------------- D. OCR sensor
    # Reads what the numbers job (WoWMentorNumbers.app) last logged instead of capturing the screen here: a capture from
    # this launchd job runs as bare python3.12, which macOS keeps flagging with its "bypass the private window picker" alert.
    nlog = os.path.expanduser("~/Library/Logs/WoWMentor/numbers.log")
    nums, at, mask = None, None, None
    try:
        with open(nlog, "rb") as f:
            f.seek(max(0, os.path.getsize(nlog) - 65536))
            for ln in f.read().decode("utf-8", "replace").splitlines():
                t, _, rest = ln.partition(" ")
                if rest.startswith("{"):
                    try:
                        nums, at = json.loads(rest), t
                    except ValueError:
                        pass
                elif rest.startswith("boxmask"):
                    mask = ln
    except OSError:
        pass
    if live:
        if nums is not None:
            age = time.time() - os.path.getmtime(nlog)
            ok = len(nums) >= 6 and nums.get("TGT") in ("0", "1") and "PHP" in nums and age < 120
            rec("PASS" if ok else "WARN", "sensor", "OCR numbers", "numbers job last read at %s (log %ds old) -> %s" % (at, age, json.dumps(nums)))
        else:
            rec("WARN", "sensor", "OCR numbers", "no reading in numbers.log yet")
    else:
        rec("WARN", "sensor", "OCR numbers", "skipped (game not live)")
    on = subprocess.run(["pgrep", "-f", "boxmask.py"], capture_output=True).returncode == 0
    rec("PASS" if on else "WARN", "sensor", "readout mask (boxmask)",
        ("running; last: " + (mask or "no state logged yet")) if on else "mask driver not running (numbers_auto starts it with WoW)")

    # ---------------- E. files
    files = ["full_plan.md", "AGENT_PLAYBOOK.md", "keybinds.md", "macros_pvp.txt", "macros_pve.txt", "macros_all.txt", "macros_src.py",
             "build_kits.py", "WarlockKit.lua", "wowfeed_rules.json", "apply_rules.py", "ADDON-INSTALL.md", "install_addons.py"]
    miss = [f for f in files if not os.path.exists(os.path.join(KIT, f))]
    rec("PASS" if not miss else "WARN", "files", "warlock-kit files", "all present" if not miss else "missing " + ", ".join(miss))
    af = ["data-ceiling.md", "deep-data-opportunities.md", "apiaudit-v2-findings.md", "soundalerter-audit.md", "manifest.json"]
    miss = [f for f in af if not os.path.exists(os.path.join(AUDIT, f))]
    rec("PASS" if not miss else "WARN", "files", "audit docs", "all present" if not miss else "missing " + ", ".join(miss))

    # ---------------- F. errors
    rc, out, _ = run("incidents", "--hours", "1", "--limit", "80")
    nerr = 0
    for l in (out or "").splitlines():
        l = l.strip()
        if not l.startswith("{"):
            continue
        try:
            e = json.loads(l)
        except Exception:
            continue
        if e.get("kind") == "addon_error":
            nerr += 1
    rec("PASS" if nerr == 0 else "WARN", "errors", "addon errors in the last hour", str(nerr))

    # ---------------- report
    order = {"FAIL": 0, "WARN": 1, "PASS": 2}
    counts = {"PASS": 0, "WARN": 0, "FAIL": 0}
    for lvl, area, name, detail in RES:
        counts[lvl] += 1
        print("%-4s [%-9s] %-42s %s" % (lvl, area, name, detail))
    print("\nTOTAL: %d PASS, %d WARN, %d FAIL" % (counts["PASS"], counts["WARN"], counts["FAIL"]))
    print("""
IN-GAME CHECK (type in chat; one line each)
  /wk                     -> 47 kit macros listed/installable; /wk list to count
  /wsense                 -> lines: last damage summary, inspected players, SoundAlerter hook active, digit readout on
  /wsense sa              -> last mirrored SoundAlerter alerts
  /wsense inspect         -> inspected player cache (spec/ilvl/talent string)
  /wsense digits on       -> ONE thin line under the top strip: THP TMP ABS CT PHP PMP TGT CAST TNM THR
                             (covered on screen by boxmask while the game is the front window: invisible while playing; OCR only)
  /apiaudit snap          -> in a fight (with target) + then /reload -> fills v2.combat* / death recap
  /sa probe               -> SoundAlerter: what the client lets it read
  /nps check              -> Nameplate Spells diagnostic
  /dbm  /plater  /details  /fa  /fcdm  /ccl (Counterclock)  /nps  /sa  -> each opens its window/options (confirm loaded)
  then /reload (flushes SoundAlerter/WarlockSense/APIAudit SavedVariables so verify.py can read them)
TERMINAL
  python3 ~/.wowmentor/sense/sense.py numbers --window WoW --every 1.5 --push   (leave running while playing)
  python3 ~/.wowmentor/warlock-kit/verify.py
""")
    return 0 if counts["FAIL"] == 0 else 1


if __name__ == "__main__":
    sys.exit(main())
