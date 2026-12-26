-- Range ruler: the matchup zones cover 0-40 yd without gaps (the ruler has 6 zone textures), and in combat the interact-distance
-- check is asked about enemies only (for any other unit the game blocks it: ADDON_ACTION_BLOCKED).
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
max, min = max or math.max, min or math.min        -- WoW globals Range.lua uses
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
dofile("wowmentor/addon/WoWFeed/Range.lua")
local UI = WoWFeedUI
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end

for class, zones in pairs(UI.RANGE_ZONES) do
	check(#zones <= 6, class .. ": at most 6 zones")
	check(zones[1][1] == 0 and zones[#zones][2] == 40, class .. ": 0 to 40 yd")
	for i = 2, #zones do check(zones[i][1] == zones[i - 1][2], class .. ": no gap before zone " .. i) end
	for _, z in ipairs(zones) do check(({ red = 1, gold = 1, green = 1 })[z[3]] and ({ out = 1, ["in"] = 1, hold = 1 })[z[4]], class .. ": colour and move word") end
end
check(UI.rangeZoneAt(UI.rangeZones("WARRIOR"), 9)[5]:find("Intimidating Shout %(10%)"), "Intimidating Shout reaches 10 yd")
check(UI.rangeZoneAt(UI.rangeZones("HUNTER"), 6)[5]:find("dead zone"), "hunter dead zone is 5-8 yd")
check(UI.rangeZoneAt(UI.rangeZones("HUNTER"), 3)[3] ~= "green", "inside 5 yd the hunter can melee")

-- interact-distance checks in combat: enemies only
local asked = {}
CheckInteractDistance = function(u, idx) asked[#asked + 1] = u; return true end
UnitExists = function() return true end
local foe = false
UnitCanAttack = function() return foe end
InCombatLockdown = function() return true end
UI.rangeNow("target")
check(#asked == 0, "in combat a friendly unit is not range-checked: " .. #asked)
foe = true
UI.rangeNow("target")
check(#asked > 0, "an enemy is range-checked in combat")
InCombatLockdown = function() return false end
foe, asked = false, {}
UI.rangeNow("target")
check(#asked > 0, "out of combat any unit is range-checked")

if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("range ok\n")
