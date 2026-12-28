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

Test: tests/test_wf_radar.lua.
