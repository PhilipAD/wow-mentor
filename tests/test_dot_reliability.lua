-- 1 Jan 2027: DoTs (any of them) stopped showing as up while still ticking. 30 live dot_watch recordings: every record the game had
-- shown once in combat ("seen", 3 of 3) was wiped within 3 sec; every other record (27 of 27) was right.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stdout:write("FAIL: " .. m .. "\n") end end
local function fire(e, ...) for _, f in ipairs(W.frames) do if f.events[e] and f.scripts.OnEvent then f.scripts.OnEvent(f, e, ...) end end end
local function shown(left, dur) AuraUtil = { FindAuraByName = function(n) return n, nil, nil, nil, dur, GetTime() + left end } end
local function hidden() AuraUtil = { FindAuraByName = function() return nil end } end
local function reset() S.myDots = {}; S.keyAlias = {}; S.tgtKey = nil; S.comboMainKey = nil; S.lastMiss = nil end
local LEN = { ["Bane of Agony"] = 24, ["Corruption"] = 18, ["Siphon Life"] = 30, ["Immolate"] = 15, ["Curse of Tongues"] = 30 }

-- 1. the recorded failure, for every DoT: shown for a moment in combat, then hidden
for nm, len in pairs(LEN) do
	reset(); W.combat = true; UI.comboCast(nm, "Creature-1")
	shown(len, len); UI.comboLeft(nm, "Creature-1", "target")
	hidden(); W.clock = W.clock + 3
	check(UI.comboLeft(nm, "Creature-1", "target") > len - 4, nm .. ": seen once in combat, then hidden, stays up")
	W.clock = W.clock + len
	check(UI.comboLeft(nm, "Creature-1", "target") == 0, nm .. ": still runs out on time")
end
-- 2. out of combat the game answers truthfully: gone for a full second means gone, one odd answer does not
reset(); W.combat = false; UI.comboCast("Corruption", "Creature-1"); shown(18, 18); UI.comboLeft("Corruption", "Creature-1", "target")
hidden(); W.clock = W.clock + 2
check(UI.comboLeft("Corruption", "Creature-1", "target") > 0, "one missing answer is not the end")
W.clock = W.clock + 1.2
check(UI.comboLeft("Corruption", "Creature-1", "target") == 0, "gone for over a second out of combat: ended")
-- 3. a DoT the window never saw cast (after a /reload) is kept once the game has shown it
reset(); W.combat = true; shown(14, 24); UI.comboLeft("Bane of Agony", "Creature-1", "target")
hidden(); W.clock = W.clock + 4
local l = UI.comboLeft("Bane of Agony", "Creature-1", "target")
check(l > 9 and l < 11, "shown with 14 sec left, hidden 4 sec later: about 10 left, got " .. tostring(l))
-- 4. the newest record wins when one enemy has two
reset(); UI.comboCast("Corruption", "Creature-1"); W.clock = W.clock + 12
local plate = {}
UI.comboCast("Corruption", plate); S.keyAlias["Creature-1"] = plate; S.keyAlias[plate] = "Creature-1"
check(UI.comboLeft("Corruption", "Creature-1", nil) > 17, "newest of the two records")
-- 5. instant cast, then Tab before the game confirms it: it belongs to the enemy it was cast at
reset(); AuraUtil = nil
local tgt = "Creature-A"
UnitExists = function(u) return u == "target" or u == "player" or u == "focus" end
UnitGUID = function(u) if u == "target" then return tgt elseif u == "focus" then return "Creature-F" end end
UnitName = function(u) return ({ target = "Mob " .. tgt:sub(-1), focus = "Mob F" })[u] or "Tester" end
C_Spell.GetSpellInfo = function(x) return { name = (x == 980 or x == "Bane of Agony") and "Bane of Agony" or "Corruption" } end
fire("UNIT_SPELLCAST_SENT", "player", "Mob A", "cast-1", 980)
tgt = "Creature-B"; fire("PLAYER_TARGET_CHANGED")
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 980)
check(S.myDots["Creature-A"] and S.myDots["Creature-A"]["Bane of Agony"], "filed on A, where it was cast")
check(not (S.myDots["Creature-B"] and S.myDots["Creature-B"]["Bane of Agony"]), "not on B")
-- Shift-click casts on the focus
fire("UNIT_SPELLCAST_SENT", "player", "Mob F", "cast-2", 172); fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-2", 172)
check(S.myDots["Creature-F"] and S.myDots["Creature-F"].Corruption, "a focus cast is filed on the focus")
-- a macro that sends two spells at once: both are remembered
tgt = "Creature-D"
fire("UNIT_SPELLCAST_SENT", "player", "Mob D", "cast-5", 980); fire("UNIT_SPELLCAST_SENT", "player", "Mob D", "cast-6", 172); tgt = "Creature-E"
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-5", 980); fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-6", 172)
check(S.myDots["Creature-D"] and S.myDots["Creature-D"]["Bane of Agony"] and S.myDots["Creature-D"].Corruption and not S.myDots["Creature-E"], "two spells in flight")
-- a cast the game never confirmed must not decide a later one
fire("UNIT_SPELLCAST_SENT", "player", "Mob B", "cast-3", 172); tgt = "Creature-C"; fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-4", 172)
check(S.myDots["Creature-C"] and S.myDots["Creature-C"].Corruption, "unknown cast id: the target right now")
-- 6. a nameplate frame reused for another enemy carries nothing over, also when the game gives no frame at removal
reset(); local P = {}
S.keyAlias[P] = "Creature-1"; S.keyAlias["Creature-1"] = P; UI.comboCast("Corruption", "Creature-1")
C_NamePlate = { GetNamePlateForUnit = function() return nil end }
fire("NAME_PLATE_UNIT_REMOVED", "nameplate3")
C_NamePlate = { GetNamePlateForUnit = function(u) if u == "nameplate3" then return P end end }
fire("NAME_PLATE_UNIT_ADDED", "nameplate3")
check(UI.comboLeft("Corruption", P, nil) == 0, "the new enemy on a reused plate does not inherit Corruption")
check(UI.comboLeft("Corruption", "Creature-1", nil) > 0, "the first enemy keeps his")
-- 7. order: Agony before every other DoT, Amplify Curse right before it
if UI.agonyFirst then
	local function o(...) return table.concat(UI.agonyFirst({ ... }), ">") end
	check(o("Corruption", "Bane of Agony", "Drain Life") == "Bane of Agony>Corruption>Drain Life", "one enemy")
	check(o("Corruption", "Siphon Life", "Immolate", "Amplify Curse", "Bane of Agony") == "Amplify Curse>Bane of Agony>Corruption>Siphon Life>Immolate", "with Amplify Curse")
	check(o("Howl of Terror", "Fear", "Corruption", "Bane of Agony") == "Howl of Terror>Fear>Bane of Agony>Corruption", "crowd control stays ahead")
	check(o("Corruption", "Shoot") == "Corruption>Shoot", "no Agony in the row: unchanged")
else check(false, "no order rule") end
if fails > 0 then io.stdout:write(fails .. " failed\n"); os.exit(1) end
io.stdout:write("dot reliability ok\n")
