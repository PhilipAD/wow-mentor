-- Who the combo window lists, across the situations met in play (open world, values visible).
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 0, 0 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end
-- world: mobs by nameplate; each { name, target = unit it attacks or nil, combat, dead, player, friend }
local M, myTarget, playerCombat, party = {}, nil, true, false
local function mob(u) return M[u] end
local function resolve(u)          -- "nameplate2target" -> what nameplate2 attacks
	if u == "target" then return myTarget end
	local base = u:match("^(.-)target$")
	if base and base ~= "" then
		local m = (base == "target") and mob(myTarget or "") or mob(base)
		return m and m.target or nil
	end
	return u
end
UnitExists = function(u)
	if u == "player" or u == "pet" then return true end
	if u == "party1" then return party end
	local r = resolve(u)
	if r == "player" or r == "pet" or r == "party1" then return true end
	return r ~= nil and M[r] ~= nil
end
UnitIsDead = function(u) local m = mob(resolve(u) or ""); return m and m.dead or false end
UnitCanAttack = function(_, u) local m = mob(resolve(u) or ""); return m ~= nil and not m.friend end
UnitIsFriend = function(_, u) local m = mob(resolve(u) or ""); return m and m.friend or false end
UnitInParty = function() return false end
UnitIsPlayer = function(u) local m = mob(resolve(u) or ""); return m and m.player or false end
UnitPlayerControlled = function() return false end
UnitIsUnit = function(a, b) return resolve(a) == resolve(b) and resolve(a) ~= nil end
UnitAffectingCombat = function(u) if u == "player" then return playerCombat end local m = mob(resolve(u) or ""); return m and m.combat or false end
UnitName = function(u) if u == "party1" then return "Tank" end local m = mob(resolve(u) or ""); return m and m.name end
UnitGUID = function(u) local r = resolve(u); return r and M[r] and ("Creature-0-0-0-0-1-" .. r) or nil end
UnitClassification = function() return "normal" end
UnitLevel = function() return 38 end
local function names() local t = {}; for _, i in ipairs(UI.comboThreats()) do t[#t + 1] = i.name end; table.sort(t); return table.concat(t, ",") end
local function regen(e) for _, f in ipairs(W.frames) do if f.events[e] and f.scripts.OnEvent then pcall(f.scripts.OnEvent, f, e) end end end

-- 1. two mobs on him, one targeted
regen("PLAYER_REGEN_DISABLED")
M = { nameplate1 = { name = "Wolf", target = "player", combat = true }, nameplate2 = { name = "Bear", target = "player", combat = true },
	nameplate3 = { name = "Idle Boar", combat = false } }
myTarget = "nameplate1"
check(names() == "Bear,Wolf", "1. both attackers, not the idle boar: " .. names())
-- 2. the Bear is Feared: no target any more, still fighting -> stays
M.nameplate2.target = nil
check(names() == "Bear,Wolf", "2. Feared mob stays listed: " .. names())
-- 3. it turns on the demon
M.nameplate2.target = "pet"
check(names() == "Bear,Wolf", "3. mob on the demon listed: " .. names())
-- 4. a third mob carries his DoT but attacks someone else
M.nameplate4 = { name = "Spider", target = "nameplate9", combat = true }
S.myDots = S.myDots or {}; S.myDots["Creature-0-0-0-0-1-nameplate4"] = { Corruption = { at = 0 } }
check(names() == "Bear,Spider,Wolf", "4. mob with his DoT listed: " .. names())
-- 5. the Wolf dies, the Bear evades (leaves combat)
M.nameplate1.dead = true; M.nameplate2.combat = false
check(names() == "Spider", "5. dead and evaded mobs drop: " .. names())
-- 6. fight over: nothing from it is kept
S.myDots = {}; playerCombat = false; regen("PLAYER_REGEN_ENABLED"); myTarget = nil
M = { nameplate1 = { name = "Wolf", combat = false } }
check(names() == "", "6. after the fight, idle mobs are not listed: " .. names())
-- 7. in a group: a mob on the tank is listed
party = true; playerCombat = true; regen("PLAYER_REGEN_DISABLED")
M = { nameplate1 = { name = "Ogre", target = "party1", combat = true } }
check(names() == "Ogre", "7. mob on a party member listed: " .. names())
-- 8. an enemy player in view, not fighting: listed after the fight rows (idle)
party = false; M = { nameplate1 = { name = "Rogue", player = true, combat = false } }
check(names() == "Rogue", "8. idle enemy player shown: " .. names())
-- 9. a friendly mob is never listed
M = { nameplate1 = { name = "Guard", friend = true, combat = true, target = "player" } }
check(names() == "", "9. friendly never listed: " .. names())
if fails > 0 then os.exit(1) end
io.stdout:write("combo scenarios ok\n")
