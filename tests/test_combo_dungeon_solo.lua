-- Solo in a dungeon the game hides who a mob attacks (and whether he may attack it): two pulled mobs must both be listed.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 0, 0 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI = WoWFeedUI
local SECRET = setmetatable({}, { __tostring = function() return "secret" end })
issecretvalue = function(v) return v == SECRET end
local fighting = true
local units = { nameplate1 = "A", nameplate2 = "B", target = "A" }
UnitExists = function(u) if u:find("target$") and u ~= "target" then return SECRET end return units[u] ~= nil or (u == "player") end
UnitIsDead = function() return false end
UnitCanAttack = function() return SECRET end
UnitIsFriend = function() return false end
UnitInParty = function() return false end
UnitIsPlayer = function() return false end
UnitPlayerControlled = function() return false end
UnitIsUnit = function(a, b)
	if a == "player" or b == "player" and not a:find("target") then return a == b end
	if a:find("target") and a ~= "target" then return SECRET end      -- who the mob attacks: hidden
	if (a == "nameplate1" and b == "target") or (a == "target" and b == "nameplate1") then return true end
	return a == b
end
UnitAffectingCombat = function(u) if u == "player" then return fighting end return SECRET end
UnitName = function() return SECRET end
UnitGUID = function() return SECRET end
C_NamePlate = { GetNamePlateForUnit = function(u) if u == "nameplate1" or u == "target" then return "plate1" end if u == "nameplate2" then return "plate2" end end }
local t = UI.comboThreats()
assert(#t == 2, "both pulled mobs listed, got " .. #t)
fighting = false
t = UI.comboThreats()
assert(#t == 1, "out of combat only the target, got " .. #t)
io.stdout:write("combo dungeon solo ok\n")
