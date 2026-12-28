#!/bin/bash
# Two-Mac sync for WoW Mentor. Runs on each Mac every few minutes (launchd). Newest file wins, both ways.
#   usage: wowmentor-sync.sh user@peer-address
# What moves: the mentor code, the mentor's notes, the guide pack, the WoWFeed, DungeonNav, ForeverDungeonRoutes,
# ForeverLevelingBiS and GearPlanner addons, and WTF/Account (every addon's saved data,
# macros, bindings, per-character settings). What never moves: machine settings (Config.wtf), secrets (config.json), logs.
# Safety: saved data is never written into a Mac while WoW is running there (the game would overwrite it and the addons would not
# see it), and a daily copy of the local WTF/Account is kept before anything is pulled into it. Deleted files are not removed on the peer.
PEER="$1"
[ -n "$PEER" ] || { echo "usage: $0 user@peer"; exit 2; }
KEY="$HOME/.ssh/id_ed25519_wowsync"
W="/Applications/World of Warcraft/_forever_"
RW="/Applications/World\\ of\\ Warcraft/_forever_"
SSH="ssh -i $KEY -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=8"
LOGDIR="$HOME/Library/Logs/WoWMentor"; mkdir -p "$LOGDIR" "$HOME/.wowmentor/backup"
LOG="$LOGDIR/sync.log"; STATUS="$HOME/.wowmentor/sync-status.json"
say() { echo "$(date '+%Y-%m-%d %H:%M:%S') $*" >> "$LOG"; }
status() { printf '{"t": %s, "ok": %s, "peer": "%s", "note": "%s"}\n' "$(date +%s)" "$1" "$PEER" "$2" > "$STATUS"; }
LOCK="$HOME/.wowmentor/sync.lock"
if ! mkdir "$LOCK" 2>/dev/null; then
  [ -n "$(find "$LOCK" -maxdepth 0 -mmin +15 2>/dev/null)" ] && rmdir "$LOCK" 2>/dev/null
  exit 0
fi
trap 'rmdir "$LOCK" 2>/dev/null' EXIT
wow_here() { pgrep -f "World of Warcraft.app/Contents/MacOS/World of Warcraft" >/dev/null 2>&1; }
if ! $SSH "$PEER" true 2>/dev/null; then status false "peer not reachable (asleep or offline); will retry"; exit 0; fi
PEER_WOW=$($SSH "$PEER" 'pgrep -f "World of Warcraft.app/Contents/MacOS/World of Warcraft" >/dev/null 2>&1 && echo 1 || echo 0' 2>/dev/null)
HERE_WOW=0; wow_here && HERE_WOW=1
EX=(--exclude '*.bak' --exclude '*.bak-*' --exclude '__pycache__' --exclude '.DS_Store' --exclude 'combat-heartbeat' --exclude 'selftest-death' --exclude 'context-last.json' --exclude 'price-nudge')
n=0; fail=0
both() { # local dir, remote dir (escaped): push newer, then pull newer
  rsync -a -u -e "$SSH" "${EX[@]}" "$1/" "$PEER:$2/" >> "$LOG" 2>&1 || fail=1
  rsync -a -u -e "$SSH" "${EX[@]}" "$PEER:$2/" "$1/" >> "$LOG" 2>&1 || fail=1
  n=$((n+1))
}
both "$HOME/.wowmentor/app" ".wowmentor/app"
both "$HOME/.wowmentor/coach" ".wowmentor/coach"
if [ -d "$W/Interface/AddOns" ]; then
  both "$W/Interface/AddOns/GuideLime_TUGs_Forever" "$RW/Interface/AddOns/GuideLime_TUGs_Forever"
  both "$W/Interface/AddOns/WoWFeed" "$RW/Interface/AddOns/WoWFeed"
  both "$W/Interface/AddOns/DungeonNav" "$RW/Interface/AddOns/DungeonNav"
  both "$W/Interface/AddOns/ForeverDungeonRoutes" "$RW/Interface/AddOns/ForeverDungeonRoutes"
  both "$W/Interface/AddOns/ForeverLevelingBiS" "$RW/Interface/AddOns/ForeverLevelingBiS"
  both "$W/Interface/AddOns/GearPlanner" "$RW/Interface/AddOns/GearPlanner"
  both "$W/Interface/AddOns/Top1" "$RW/Interface/AddOns/Top1"
  # every other addon: copied whole to the Mac that has the older copy; removals mirrored (wowmentor-addon-mirror.py)
  /usr/bin/python3 "$HOME/.wowmentor/bin/wowmentor-addon-mirror.py" "$PEER" "$KEY" >> "$LOG" 2>&1 || fail=1
  # saved data: only into a Mac where the game is closed
  if [ "$PEER_WOW" = "0" ]; then
    rsync -a -u -e "$SSH" "${EX[@]}" "$W/WTF/Account/" "$PEER:$RW/WTF/Account/" >> "$LOG" 2>&1 || fail=1
  fi
  if [ "$HERE_WOW" = "0" ]; then
    B="$HOME/.wowmentor/backup/wtf-account-$(date +%Y%m%d).tgz"
    [ -f "$B" ] || { (cd "$W/WTF" && tar czf "$B" Account 2>/dev/null); ls -t "$HOME/.wowmentor/backup"/wtf-account-*.tgz 2>/dev/null | tail -n +6 | xargs rm -f 2>/dev/null; }
    rsync -a -u -e "$SSH" "${EX[@]}" "$PEER:$RW/WTF/Account/" "$W/WTF/Account/" >> "$LOG" 2>&1 || fail=1
  fi
fi
if [ "$fail" = "0" ]; then
  status true "synced; game here: $HERE_WOW, game on peer: $PEER_WOW"
else
  say "sync finished with errors (see above)"; status false "some files failed; see sync.log"
fi
