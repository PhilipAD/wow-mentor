# Changelog

- Combo window (built in the game, instant): spell icons for the situation in front of the player (one mob, elite, 2, 3, 4 or more, a player by class), an action icon beside every other enemy on him or his demon (Fear or Seduction on one, Corruption on the rest), and out of combat reminders for buff, demon, Healthstone and Soul Shard. `/wfui combo off` hides it.

- `wowui insights`: findings measured from the player's own stored fights (fights.jsonl keeps every fight with its numbers): kills per minute and death rate by pull size, damage per mana and per second of casting by spell, demon comparison, curses, Fear, the mobs that hurt most, mana. Each finding carries its count and is marked early below 15 fights a side. The combat watcher recomputes after every fight and shows the top three on the Fights panel.
- `wowui kit`: spells not trained, demon grimoires not bought, spells never used; runs by itself at every new level and tells the coach.

- Gear upgrades at the auction house: a built-in panel shown only there rates every item in Crafter's Journal's newest scan with Forever Leveling BiS (`ForeverLevelingBiS_API.GetGain`) and lists the best upgrade per slot with its lowest price, or none.

- Live addon data: the addon reads Warledger, Warlords Forever, RareNet, Crafter's Journal, NeedRoll and Leveling BiS from memory into an ADDONS feed section (read only, no /reload needed). New `visibility.window` (auction, merchant, trainer, bank, mail): a panel that shows only while that window is open. New panels kept current by the context watcher: `ah` (scan steps, price ages, what to buy) and `pvp` (honor, kill log, who killed you with the matchup key, first PvP item).

- Stacked overlay panels: drop a panel on another panel's title and they become one window with tabs; click a tab to show that panel, drag a tab away to separate it. `/wfui unstack` separates everything.

- `wowui context --watch` (launchd service): when the zone, the quest log or the level changes (and every 10 minutes) it rebuilds the `here` panel (title, kill list from the database, hand-ins, rares), the playbook Now line and the skill numbers in `crafts`, refreshes unit marks, and logs a zone_entered incident so the mentor re-researches the zone next session.

- Error guard: the addon reports Lua errors and Guidelime guide parse errors as `addon_error` events; `wowui guard --watch` (a launchd service) records them as incidents (`wowui incidents`), undoes a guide edit that made a guide fail to parse, and restarts dead services. The tug linter now rejects a wrong zone name in `[G x,y Zone]`.

- Mentor chat tab: Mentor chat lines now go to their own chat tab named "Mentor" (made once, out of combat; right-click the tab to move it to its own window). `/wfui mentortab off` returns them to the main window.

- `wowui points`: reads your talent ranks from the feed and shows the next talent points (Wrack path, with the 20 and 30 point gates) and the next Legacy point on the `points` overlay panel; `--watch` keeps it current. Legacy points are not visible to addons, so their state is a small file set with `--legacy-free` and `--legacy-spent`.

- Combat log review: `wowui combat` reads WoWCombatLog*.txt, splits fights (pack 1-4, boss, pvp), reports damage by spell, DoT uptime, idle time, mana, deaths, and a rotation model for 1-4 targets built from the player's own numbers (including Wrack speeding up DoTs). `--watch --coach` tells the coach after each fight. The addon switches /combatlog on at login.

**What this is for:** what changed in each release. **Who it is for:** players deciding whether to update, and contributors. The format is based on Keep a Changelog; version numbers follow Semantic Versioning.

## Unreleased

### The reload panel names new guides; armor buff wording

- The "Guide changed: type /reload" panel now says when the mentor added a new guide: it is available after the reload, and the game loads it by itself from the next full start (a `/reload` does not re-read the guide pack's file list). `tug status` shows the names in `reload.created`.
- The debrief hint says "Demon Armor from level 20, else Demon Skin" instead of only Demon Skin.

### Wowhead pages through a window you approve

- `wowui whb start|status|get|stop` reads Wowhead Forever list, search and entity pages (for example `/forever/quests/zone:33`, `/forever/npc=227853`) through a dedicated, visible Chrome window on your own computer, using Chrome's local debugging port and a small standard-library WebSocket client (no Playwright, no downloads). It extracts what the page embeds: list-view rows, `g_<type>[id]` entity objects, Gatherer data and map pins.
- It never solves Wowhead's human check: when one appears it stops with `needs_human` and pauses for ten minutes, you complete the check in the window yourself, then `get ... --retry-now`. Pages are read at least 2 s apart, at most 200 an hour, only on `/forever/...` and `/search`, and cached for a week. It is meant to be used with Wowhead's permission.

### Wowhead Forever tooltip lookups

- `wowui wh quest|npc|item|spell|zone|item-set <id>` asks the server to fetch Wowhead's open Forever tooltip (`nether.wowhead.com/forever/tooltip/<type>/<id>`) and returns the name, level, plain tooltip text and, for NPCs and objects, map coordinates. For ids the offline database lacks, such as quests added in a hotfix. Answers are cached for a week (a missing id for a day), requests are limited to one every 0.6 s and 120 an hour, redirects are never followed, and a cached copy is served when Wowhead is unreachable. `wowui wh status` shows the usage. Only that one open endpoint is used; nothing behind Wowhead's bot protection is touched. `WOWMENTOR_WH_OFF=1` switches it off and `WOWMENTOR_WH_KEY` sends an API key if Wowhead ever issues one. See PRIVACY.md.

### The mentor can create new guides

- `wowui tug new "Alliance/36-37 City of Dalaran" --like "Alliance/32-33 Excavation Site" --after "Alliance/32-33 Stranglethorn Vale"` creates a brand-new Guidelime guide, not just edits to existing ones. It is modelled on an existing guide (same pack, same file wrapper, same line endings), gets its `[GA]`, `[N]`, `[NX]` and `[D]` headers built for it, and the guide named in `--after` is re-linked so the leveling chain runs through the new guide.
- The bridge writes the new file next to the model guide, adds one line to the pack's `.toc` (after the model guide's line, with a backup in `guide-backups/versions/_toc`), and the running game registers the guide live, like an edit. The `.toc` line is what makes the game load it at the next full game start (a `/reload` does not re-read the `.toc`).
- `--next TITLE` says which guide should follow the new one (default: the old next guide of `--after`); a guide that would point at itself is refused. If the new guide cannot be written, the re-link of the `--after` guide is cancelled too, and the server drops the planned guide from its cache, so a failed create never leaves a broken chain.
- Safety: the name is checked (letters, digits, spaces and `& , ' _ -`, at most four folders, no `.` or `..`), the file must land inside the guide pack folder, no folder is ever created, an existing file is never overwritten, and if the `.toc` cannot be written the new file is removed again. Nothing else in the `.toc` changes.

### Bigger agent memory

- The mentor's memory holds 2000 notes (was 200) of up to 1200 characters (was 1000) and a running summary of up to 12000 characters (was 6000). When the note list is full the oldest note moves to an archive (up to 20000 kept, read with `GET memory?archive=1`) instead of being deleted, and `memory show` reports how many are archived.

### Faster overlay updates

- The game now checks for new overlay documents every 2 s while the agent is working (for 90 s after each change) and every 15 s when idle, down from 6 s and 30 s. This client never re-reads the doorbell file or plays the sound doorbell (sound off), so polling is the only inbound channel; each poll uses one of 1000 slots, refilled by `/reload`. The bridge also writes the new document 60 slots ahead of the game's reported slot (was 8), because that report lags a few seconds and the game outran the window. Measured by screen capture: 2 to 5 s while active, 14 to 17 s after a quiet spell. `wowui state` reports `applied_rev` 20 to 40 s late, so trust the screen, not that number.

### OFFCHAIN matches whole quest ids

- `wowui align` OFFCHAIN no longer treats `[QT659` as a hand-in for quest 65.

### Off-chain quests and honest step indexes

- `wowui align` no longer reports a logged quest as MISSING when a guide outside the `[NX]` chain hands it in; it prints OFFCHAIN with the guide and line.
- GUIDES lists skipped steps with their text, and the docs now say step indexes are Guidelime's own, not `tug show` line numbers.

### align uses the live step; kill-or-talk marks

- `wowui align` only checks the steps from the live step on (steps behind him are no longer flagged STALE).
- `marks-auto` includes the database's "kill or talk" objectives (skulls for kobolds, miners, Defias and so on).
- Freshness guards allow QUESTS 300 s, GUIDES 120 s, GUIDES_DONE 400 s. `MARKS` also prints the state of the last icon that was shown.

### Rule text placeholders

- Fixed a chat line that showed "Missing: {missing}": `readiness_changed` and `returned_active` events did not fill their placeholders (`{missing}`, `{ready}`, `{away_s}`, `{away_min}`), and placeholders with an underscore were never filled.

### Live step, per-step commands, hostile marks

- `verify`, `sync` and `marks-auto` work out the player's live guide step from the quest log (Guidelime saves only skips), and marks-auto skips quests already done. `sync` skips only between Guidelime's own step and the live one.
- `wowui step skip|complete GUIDE N` for one step; `GUIDES` shows "Last guide action"; completed quest ids moved to a small `GUIDES_DONE` section so `GUIDES` arrives faster.
- Marks keep their icon when the game hides a unit's name (it goes secret in combat) instead of hiding it; `MARKS` prints a sample of the icon frame state and an unreadable count.

### Marks diagnostics, unskip, fresh-data guard

- `MARKS` prints a debug line (plates scanned, matched, shown, parent, last error); icons fall back to a screen-parented frame if a nameplate refuses a child; enemy nameplates are switched on (and restored) while kill-target marks exist.
- `guidelime --cmd unskip --step N` un-skips a step skipped by mistake.
- `verify`, `align`, `sync` and `marks-auto` refuse to run when GUIDES (or QUESTS) is missing or older than 90 s, since they take 2 to 3 minutes to return after a /reload.

### One arrow, a guide that matches reality, unit marks

- Why two arrows appeared: TomTom's "closest quest objective" feature (poi.setClosest) draws its own arrow to the focused quest next to Guidelime's. New action `tomtom_poi {on}` turns it off; arrow source switches (`arrow_tomtom`, `arrow_builtin`, `arrow_show`, `arrow_hide`) now apply at once without a /reload.
- `open_guide` now switches the Guidelime guide live (no /reload) and the new `refresh` command re-loads the current guide and ticks what the quest log shows done. `wowui sync` also recommends the nearby guide that holds the quests he has when the loaded one does not.
- `wowui sync` finds the first guide step about a quest he holds and, with `--apply`, marks the steps before it skipped (new `skip_to` Guidelime action), so Guidelime's step, arrow and focus match where he really is.
- Unit marks: `wowui mark` and `wowui marks-auto` put an icon (quest giver, turn-in, kill target, raid icons) over the units the next guide steps are about, the moment they get a nameplate. New feed section `MARKS`.

### Agent tooling round 2

- `wowui tug move` reorders steps in one atomic edit; `wowui tug route` defaults to the guide loaded in the game; `wowui deaths` lists his deaths with a count per place.
- `wowui verify` flags a next step gated to another race or class (HIDDEN_NEXT_STEP); `wowui align` prints a DRIFT line when he is not where the guide expects.
- `zone_changed` rules take `skill` and `skill_lt` (only while a skill is below a number). Memory summary limit is now 6000 characters and notes 1000. The skill page documents `WOWUI_READ_TOKEN`.

### AFK-aware rules and finer ticks

- Rules take `active_only` (and `defer_max_s`): while the player is AFK or on a loading screen the rule is held, then runs when they are active again if it still applies. The RULES section shows how many are held.
- New events and rule conditions: `returned_active` (back from AFK, with `{away_s}`; optional `min_away_s`) and `readiness_changed` (the READINESS verdict flipped, with `{missing}`).
- Checklist items can tick on a group of quests: `auto: {type: quest_group, quests: [ids], mode: all|any}`.

### Guides, quest focus and arrows

- New `GUIDES` feed section: live Guidelime progress and options, Questie's focused quest and completed ids, and the TomTom arrow.
- Waypoints take `quest` (focus it in Questie); new actions `unfocus_quest` and `guidelime` (skip, complete, arrow source, show or hide the arrow, open a guide).
- `wowui align` audits guides against the live quest log; `wowui pin` puts an urgent step before the first unresolved guide step and on the overlay.
- Offline Forever game database: quests (including Forever-only ids), NPCs with coordinates, items, objects, trainers, chains and a guide validator, served as `wowui db ...` (the bridge builds it from QuestieDB and uploads it).
- `wowui watch` + `ITEM_WATCH`, `MERCHANT`, `FLIGHTPATHS` feed sections; recipes now survive a reload; rule condition `pet_missing`.
- Guide edit replies carry a `tick_impact` block and warn when an edit would shift or drop the player's ticks; events accept `wait=` (long-poll).
- Reload prompt: resumes after a bridge restart, never waits longer than 5 minutes behind a long edit run.
- The "Guide changed: type /reload" prompt now waits for the agent to finish a batch of edits (`WOWMENTOR_RELOAD_QUIET_S`, default 45 s).

### Windows support

- Windows 10 (2004 or newer) and 11 now work. Install with one PowerShell line (`install.ps1`) or by double-clicking `Install-WoWMentor.cmd`. No admin needed.
- The bridge reads the top rows of the WoW window itself (no permission prompt). WoW must be in Windowed or Windowed (Fullscreen) mode.
- The strip-hiding bar is a click-through window that is left out of screen capture, so it never feeds back into what the bridge reads.
- Starts at sign-in through a per-user Run entry. Settings in `%APPDATA%\WoWMentor`, logs in `%LOCALAPPDATA%\WoWMentor\logs`. Details: `docs/WINDOWS.md`.
- Internals: macOS-only code moved behind a small per-OS layer (`wowmentor/host`). CI now also runs the full test suite on Windows.

## 1.0.0 (first public release)

The first release. Everything below is new.

### Install and run (macOS)

- One-line installer (`install.sh`) and a double-click installer (`Install WoW Mentor.command`). Safe to run again to update. Needs Python 3.9 or newer and offers Apple's Command Line Tools if Python is missing.
- `wowmentor setup` finds the WoW Forever folder, installs the addon, creates 1001 empty load-on-demand "slot" addons, builds two small helpers (a launcher app that macOS can list under Screen Recording, and a bar that hides the data strip on screen), writes launchd services for the server and the bridge, and opens the Screen Recording settings.
- `wowmentor doctor` checks the whole chain and prints a fix under every problem. Other commands: `status`, `links`, `prompt`, `share on|off|status`, `profile`, `start`, `stop`, `restart`, `logs`, `rotate-secrets`, `update`, `uninstall [--purge]`.
- Private links with long random secrets, stored in a file only your user can read. `rotate-secrets` replaces them.
- `wowmentor share on` makes the links work from anywhere through a free Cloudflare quick tunnel.
- A profile file (`wowmentor profile`) that is added to the AI's instructions.
- No dependencies: Python standard library only, plain Lua.

### Seeing the game

- The WoWFeed addon writes game data as a hairline strip of coloured squares along the top edge of the game window. The bridge reads the picture of the WoW window only, read-only and without ever sending input, decodes it, and keeps a live text snapshot. Nothing is written to disk.
- The strip codec is adapted from chelinho139/wow-ai (MIT). See `NOTICE`.
- Health, power and target health are measured from three status bars, because the game hides exact values from addons in combat.
- The feed covers position and state, vitals, stats, equipment (with empty slots and durability), bags and vendor value, quests, talents (including the trait system), skills and the spellbook, professions and recipes, PvP, reputation, currencies, buffs and debuffs with time left, group, nearby nameplates, cooldowns, social, system and more. See `docs/FEED.md`.
- Derived session numbers: XP per hour, time to next level, gold per hour, honorable kills per hour.
- Read-only look at what BagBrother, Questie and Guidelime saved to disk.
- Other players' chat is left out of the feed by default (`include_chat` in the config turns it on).

### Drawing on the screen

- An overlay of panels, checklists, progress bars, key/value lists, callouts, timers, icons, rows, toasts, waypoints (using TomTom when installed), chat lines, sounds and quest tracking. Mouse clicks pass through panels except on checklist items; panels dim in combat and can fade when idle. Players can move, hide, scale and reset panels (`/wfui`).
- A built-in character panel (professions, skills, empty gear slots, durability, bags) written by the addon itself.
- The overlay document is validated by the server before it reaches the game: unknown fields, bad colours, oversize text and too many items are refused with a message that names the problem. Operations are all-or-nothing, can be retried safely (`opId`), and can be applied partially (`partial`).
- Updates reach the game while it runs, through the slot addons, with a boot slot that restores the newest overlay after a `/reload`. One full restart of WoW is needed after the first install.
- What the player does (ticks an item, moves or collapses a panel) is reported back to the AI.
- Level and XP are never shown on the overlay.

### Connecting an AI

- A briefing page (`/skill`) that tells an agent how to mentor, and a one-command prompt to paste (`wowmentor links`).
- `wowui`, a dependency-free command for agents: panels, tasks, ticking, text, progress bars, callouts, components, toasts, chat lines, waypoints, themes, raw operations, state, schema, guide and example.
- Persistent notes for the agent (`wowui memory`) and `wowui brief`, which rebuilds its context after a reset.
- Writes by GET (`/ops?b=<base64>`) for tools that can only fetch web addresses.
- Live editing of Guidelime guides (`wowui tug`): list, show, search, replace, insert, delete, substitute, history and restore, with validation, atomic writes, and a backup before every change.

### Instant coaching: rules, events, presence (new in 1.0.0)

- **Rules** that run inside the game, with no polling: bags nearly full, durability low, repeated deaths in a subzone, a missing buff, a lower spell rank on the action bar, level up, zone change, loot, equipment, elite targets and more. Conditions can be combined (`all` / `any`). Actions: toast, chat line, tick an item, waypoint, change panel text, sound, flash. Five ready-made presets: `wowui rule preset bags-full|durability|deaths|buff|lower-rank`. See `docs/RULES.md`.
- **Events** reported from the game: login, logout, level up, death (with a best-guess killer), spell learned, quest ready and turned in, items looted and equipped, zone changes, vendor, trainer, reward and loot windows, bag and durability warnings, fights (casts, wasted damage-over-time spells), NPCs met, rule firings, acknowledgements. Served with `GET .../events?since=` and `wowui events`, also through a read-only feed-link twin.
- **Presence**: `in_world`, `loading`, `afk`, `logged_out`, `game_closed`, whether WoW is the front window, and a heartbeat from the Mac helper. Available as `SESSION_STATE`, `wowui session`, and as events.
- **Webhook**: `wowmentor webhook set|off|status|test` sends batched events to your URL, signed with HMAC-SHA256 if you set a secret, with debounce, retries and a queue.
- **Coach inbox**: `wowui coach` messages shown in chat, as banners and in a small panel; the player can ask with `/coach <question>` and the AI answers with `wowui coach --answer`.
- **Checklist auto-complete** (quest done, spell known, skill level, item in bags, zone) and **waypoints that clear themselves** when you arrive.
- New feed sections: `ACTIONBARS`, `PET`, `TARGET`, `FIGHTS`, `DEATHS`, `ITEMS` (with binding and soulbound state), `REWARDS`, `TRAINER`, `NPCS`, `RULES`, `COACH_INBOX`, `COACH_QUESTIONS`, `SESSION_ADDON`, `SESSION_STATE`, `EVENTS_TAIL`, and richer `AURAS`.
- `wowui npcs` (NPCs the player met, with where the player stood), `wowui questions`.
- `wowmentor server-url` to push the snapshot to a server running on another machine (advanced).
- Doctor rows for the game session, the webhook and a remote server.

### Documentation and project

- README, quickstart, FAQ, troubleshooting (every doctor message), how it works, agent guide, privacy, security policy, feed and rules references, and a researched report on what the Forever client does and does not allow addons to do (`docs/FOREVER-API.md`).
- MIT license, `NOTICE` with third-party credits, contributing guide, issue and pull request templates.
- GitHub Actions: Python tests on Ubuntu and macOS with Python 3.9 and 3.12, Lua 5.1 tests and syntax checks, ShellCheck, an installer test on macOS, a package build check, and a documentation link and command check; a release workflow that attaches the source archive, sdist and wheel to a tagged release. Dependabot for GitHub Actions.

### Known limits

- macOS only. Forever client only (interface 16001).
- The game hides many values in combat and in instances; those appear as `unknown`. The killer in a death is a best guess. See `docs/FOREVER-API.md`.
- WoW must be fully restarted once after the first install so it discovers the slot addons.
- Guide edits take effect after `/reload`.
- Not independently reviewed for security. See `SECURITY.md`.
- Unofficial: not affiliated with or endorsed by Blizzard Entertainment.
