-- 29 Dec 2026 death to a level 33 Undead Warlock: started at 61% health, no Demon Armor, no demon, no shard; his demon hit too.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI = WoWFeedUI
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
local KNOWN = {}
for _, n in ipairs({ "Bane of Agony", "Corruption", "Fear", "Curse of Tongues", "Drain Life", "Siphon Life", "Wrack", "Howl of Terror", "Searing Pain",
	"Demon Armor", "Summon Imp", "Summon Voidwalker", "Summon Felhunter", "Banish", "Shadow Ward", "Life Tap" }) do KNOWN[n] = 1 end
C_Spell.GetSpellInfo = function(name) return KNOWN[name] and { name = name } or nil end
local function seq(r) return table.concat(r.seq, ">") end
local function idx(r, n) for i, x in ipairs(r.seq) do if x == n then return i end end end
local lock = { name = "Deathcoil Debby", player = true, class = "WARLOCK", race = "Scourge", guid = "w", level = 33, idle = true }
local pet = { name = "Bronanda", playerPet = true, demon = true, guid = "pp", idle = true }

-- out of combat, the state he was in: not ready, armor and the Imp first, health and Banish named, Undead note
local r = UI.comboFor({ lock, pet }, nil, { level = 40, shards = 0, hp = 0.61, armor = false, pet = false })
check(r.notReady and r.title:find("^Not ready!"), "not ready: " .. r.title)
check(r.seq[1] == "Demon Armor" and r.seq[2] == "Summon Imp", "armor, then the Imp (no shard): " .. seq(r))
check(#r.seq <= 6, "row fits 6: " .. seq(r))
check(r.note:find("61%", 1, true) and r.note:find("Banish his Bronanda", 1, true) and r.note:find("585", 1, true), "note names health, Banish and Blood Pact: " .. r.note)
check(r.note:find("Will of the Forsaken", 1, true), "Undead note")
-- with a shard, against a caster: the Felhunter
r = UI.comboFor({ lock }, nil, { level = 40, shards = 2, hp = 1, armor = false, pet = false })
check(idx(r, "Summon Felhunter") == 2, "caster: Felhunter with a shard: " .. seq(r))
-- against a rogue with a shard: the Voidwalker
r = UI.comboFor({ { name = "R", player = true, class = "ROGUE", guid = "r", level = 38, idle = true } }, nil, { level = 40, shards = 2, hp = 1, armor = true, pet = false })
check(r.seq[1] == "Summon Voidwalker", "melee: Voidwalker: " .. seq(r))
-- ready: no prep, normal title
r = UI.comboFor({ lock }, "Imp", { level = 40, shards = 1, hp = 0.95, armor = true, pet = true })
check(not r.notReady and r.title == "Player nearby: Warlock" and r.seq[1] ~= "Demon Armor", "ready: plain row: " .. r.title .. " " .. seq(r))
-- unknown state (game hid it): nothing added
r = UI.comboFor({ lock }, "Imp", { level = 40 })
check(not r.notReady, "unknown state adds nothing")
-- in the fight: his demon on me gets Banish on its own row
local lockF = { name = "Deathcoil Debby", player = true, class = "WARLOCK", race = "Scourge", guid = "w", level = 33, isTarget = true }
local petF = { name = "Bronanda", playerPet = true, demon = true, guid = "pp", onMe = true }
r = UI.comboFor({ lockF, petF }, nil, { level = 40, shards = 0 })
local ob
for _, o in ipairs(r.others) do if o.name == "Bronanda" then ob = o end end
check(ob and ob.action == "Banish" and #ob.seq == 1, "his demon: Banish only: " .. tostring(ob and ob.action))
check(r.banish == "Bronanda", "banish recorded")
-- a hunter's beast is not a demon: no Banish
r = UI.comboFor({ lockF, { name = "Wolf", playerPet = true, guid = "wf", onMe = true } }, nil, { level = 40, shards = 0 })
for _, o in ipairs(r.others) do check(o.action ~= "Banish", "no Banish on a beast") end
-- Banish not learned: no Banish
KNOWN.Banish = nil
r = UI.comboFor({ lockF, petF }, nil, { level = 40, shards = 0 })
for _, o in ipairs(r.others) do check(o.action ~= "Banish", "no Banish when not learned") end
if fails > 0 then os.exit(1) end
io.stdout:write("pvp prep ok\n")
