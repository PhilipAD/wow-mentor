-- WoWFeed listens to aura and cast events for the player only (RegisterUnitEvent), and only events that can change bags,
-- quests, recipes, prices... rebuild the slow sections; in combat those wait for the 15-tick schedule.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local unitEvents, plainEvents = {}, {}
local realCreate = CreateFrame
CreateFrame = function(...)
	local f = realCreate(...)
	local re, rue = f.RegisterEvent, f.RegisterUnitEvent
	f.RegisterEvent = function(self, e) plainEvents[e] = true; return re(self, e) end
	f.RegisterUnitEvent = function(self, e, u) unitEvents[e] = u; return rue(self, e, u) end
	return f
end
dofile("wowmentor/addon/WoWFeed/JSON.lua")
local ok, err = pcall(dofile, "wowmentor/addon/WoWFeed/WoWFeed.lua")
assert(ok, "WoWFeed.lua loads: " .. tostring(err))
assert(unitEvents.UNIT_AURA == "player", "UNIT_AURA for the player only")
assert(unitEvents.UNIT_SPELLCAST_SUCCEEDED == "player", "UNIT_SPELLCAST_SUCCEEDED for the player only")
assert(not plainEvents.UNIT_AURA and not plainEvents.UNIT_SPELLCAST_SUCCEEDED, "not registered for every unit")
local src = io.open("wowmentor/addon/WoWFeed/WoWFeed.lua"):read("*a")
assert(src:find("fastOnly%[e%]"), "fast-only events do not rebuild the slow sections")
assert(src:find("dirty%.slow and not tb%(try%(InCombatLockdown%)%)"), "slow rebuilds wait in combat")
io.stdout:write("wowfeed events ok\n")
