# WarlordsForever 1.7.2: radar fixes (WoWMentor)

Changes on top of the installed WarlordsForever (both Macs; kept through updates by the overlay guard).
changes.diff is against the copy that was installed before this change.

- Enemies.lua: a nameplate was read once, when it appeared. A player still loading in reads as "Unknown" (or without a
  faction), so they were dropped, or listed as "Unknown" for good, until their plate went and came back. Now an
  "Unknown" name is not recorded, and every second enemy players' plates that are not on the list yet are read again,
  the way Spy does.
- Radar.lua: each row shows how far away the enemy is, a number in yards before "in view" / "30s" / "via ...".
  The number comes from WoW Feed's range estimate (WoWFeedUI.rangeNow: nameplate size checked against the game's range
  checks) when WoW Feed is loaded, else the game's 10/11/28-yard checks. "30+" means farther than every check. Out of
  view the row keeps the last known number; guildmates' and combat-log sightings show their own distance.
- Radar.lua: with "Extend nameplate range" on, two more game settings are set (old values restored when it is off):
  nameplatePlayerMaxDistance raised to 60 (players have their own plate distance limit), and nameplateShowOffscreen on
  ("the nameplate is always shown if owner is in combat with player or player's group member"), so enemies fighting you
  or your group stay in view and keep a live distance while you look away. An idle enemy behind the camera still has no
  nameplate, so their row still greys out: the game gives addons nothing for them.
- Also: nameplateMaxVerticalDistance and nameplateMaxVerticalDistanceAtMaxRange set to 0 (Forever beta 5 stopped showing
  plates for non-target units far above or below you; Blizzard: "a value of 0 disables the check"), and
  nameplateTargetBehindMaxDistance raised from 0.1 to 60 (your target's plate stays while they are behind the camera).

Test: tests/test_wf_radar.lua.

## 28 Dec 2026: combat-log file feed removed
The far-sightings feed (WLRadarFeed, written by the radarwatch helper) and the switching of combat logging off and on every
6 s are gone. The game reads an addon's TOC metadata only at login and /reload, so the feed never updated during play, and
feeding combat-log data back into the game was the highest Blizzard-rules risk we ran. The radarwatch job is stopped on both
Macs (its plist and the WLRadarFeed folder are in ~/.wowmentor/backup).
