-- The range ruler counts live enemy nameplates each spell reaches; friendly, dead and secret answers are not counted.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 0, 0 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local plates = {   -- yards, hostile, dead
	nameplate1 = { 8, true, false }, nameplate2 = { 15, true, false }, nameplate3 = { 25, true, false },
	nameplate4 = { 5, false, false }, nameplate5 = { 9, true, true },
}
UnitExists = function(u) return plates[u] ~= nil end
UnitCanAttack = function(_, u) return plates[u] and plates[u][2] or false end
UnitIsDead = function(u) return plates[u] and plates[u][3] or false end
local RANGES = { ["Howl of Terror"] = 10, Fear = 20, Corruption = 30 }
local howlKnown = false
C_Spell = C_Spell or {}
C_Spell.IsSpellInRange = function(spell, u)
	if spell == "Howl of Terror" and not howlKnown then return nil end
	return plates[u][1] <= RANGES[spell]
end
CheckInteractDistance = function(u, i) return i == 3 and plates[u][1] <= 10 end
local n, seen = WoWFeedUI.nearbyCounts()
assert(seen == 3, "3 live hostile plates, got " .. tostring(seen))
assert(n[1] == 1 and n[2] == 2 and n[3] == 3, ("howl/fear/dots = %d/%d/%d"):format(n[1], n[2], n[3]))
howlKnown = true
n = WoWFeedUI.nearbyCounts()
assert(n[1] == 1, "learned Howl uses its own range")
io.stdout:write("range nearby ok\n")
