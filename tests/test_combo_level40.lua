-- Level 40 spellbook (29 Dec 2026: Wrack, Howl of Terror learned): every situation row uses them where they pay.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
local KNOWN = {}
for _, n in ipairs({ "Bane of Agony", "Corruption", "Immolate", "Shadow Bolt", "Fear", "Curse of Weakness", "Curse of Tongues", "Curse of the Elements",
	"Amplify Curse", "Drain Life", "Rain of Fire", "Drain Soul", "Siphon Life", "Wrack", "Howl of Terror", "Searing Pain", "Life Tap", "Shoot", "Will to Survive" }) do KNOWN[n] = 1 end
C_Spell.GetSpellInfo = function(name) return KNOWN[name] and { name = name } or nil end
local function seq(r) return table.concat(r.seq, ">") end
local function has(r, n) for _, x in ipairs(r.seq) do if x == n then return true end end return false end
local function idx(r, n) for i, x in ipairs(r.seq) do if x == n then return i end end end
local me = { level = 40, shards = 3 }

-- one ordinary mob: DoTs, Siphon Life, Wrack before Drain Life, within 6 slots
local r = UI.comboFor({ { name = "Gnoll", guid = "a", level = 39 } }, "Voidwalker", me)
check(has(r, "Wrack") and has(r, "Siphon Life") and has(r, "Drain Life"), "one mob: Wrack, Siphon Life, Drain Life: " .. seq(r))
check(idx(r, "Wrack") > idx(r, "Corruption") and idx(r, "Wrack") > idx(r, "Bane of Agony") and idx(r, "Wrack") > idx(r, "Siphon Life"), "Wrack after the three DoTs: " .. seq(r))
check(#r.seq <= 7, "row fits")
-- elite: long row trimmed by priority, Wrack kept; Amplify Curse, when ready, has the place of Drain Life (which lights up below the row at low health)
r = UI.comboFor({ { name = "Ogre", elite = true, guid = "e", level = 41 } }, "Voidwalker", me)
check(has(r, "Wrack") and has(r, "Amplify Curse") and #r.seq <= 7, "elite keeps Wrack and Amplify Curse within the row: " .. seq(r))
-- three on him: Howl first; no Wrack (several enemies)
r = UI.comboFor({ { name = "A", guid = "a" }, { name = "B", guid = "b", onMe = true }, { name = "C", guid = "c", onMe = true } }, "Voidwalker", me)
check(r.seq[1] == "Howl of Terror" and not has(r, "Wrack"), "three: Howl first, no Wrack: " .. seq(r))
-- four or more
r = UI.comboFor({ { name = "A", guid = "a" }, { name = "B", guid = "b" }, { name = "C", guid = "c" }, { name = "D", guid = "d" } }, "Voidwalker", me)
check(r.seq[1] == "Howl of Terror", "four: Howl first: " .. seq(r))
-- dungeon: no Fear, no Howl
r = UI.comboFor({ { name = "A", guid = "a" }, { name = "B", guid = "b" }, { name = "C", guid = "c" } }, "Voidwalker", { level = 40, shards = 3, instance = true })
check(not has(r, "Howl of Terror") and not has(r, "Fear"), "dungeon: no Howl or Fear: " .. seq(r))
-- two players: Howl first
r = UI.comboFor({ { name = "P1", player = true, class = "MAGE", guid = "p1" }, { name = "P2", player = true, class = "ROGUE", guid = "p2" } }, "Voidwalker", me)
check(r.seq[1] == "Howl of Terror", "two players: Howl first: " .. seq(r))
-- PvP: Wrack only where nobody can interrupt it
for _, cls in ipairs({ "HUNTER", "PALADIN", "DRUID" }) do
	r = UI.comboFor({ { name = "X", player = true, class = cls, guid = cls, level = 40 } }, "Voidwalker", me)
	check(has(r, "Wrack") and #r.seq <= 6, cls .. ": Wrack in the row: " .. seq(r))
end
for _, cls in ipairs({ "MAGE", "ROGUE", "WARRIOR", "SHAMAN", "PRIEST", "WARLOCK" }) do
	r = UI.comboFor({ { name = "X", player = true, class = cls, guid = cls, level = 40 } }, "Voidwalker", me)
	check(not has(r, "Wrack"), cls .. ": no Wrack into an interrupt: " .. seq(r))
end
-- a short fight (his own kill times say so): no Wrack
S.combos = { ttk = { names = { Rabbit = 4 } } }
r = UI.comboFor({ { name = "Rabbit", guid = "r", level = 30 } }, "Voidwalker", me)
check(not has(r, "Wrack"), "short fight: no Wrack: " .. seq(r))
S.combos = nil
-- no Wrack known (respecced): nothing changes
KNOWN.Wrack = nil
r = UI.comboFor({ { name = "Gnoll", guid = "a", level = 39 } }, "Voidwalker", me)
check(not has(r, "Wrack"), "without the talent: no Wrack")
if fails > 0 then os.exit(1) end
io.stdout:write("combo level 40 ok\n")
