-- The tidy-up switches the listed addons off once per account (never again after), only addons that exist, and undo turns them on.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local enabled = { ["DBM-Midnight"] = 2, ForeverAuras = 2, QuestieTrace = 2, Details_Streamer = 0, Plater = 2 }
C_AddOns = {
	GetAddOnInfo = function(n) if enabled[n] ~= nil then return n, n end end,
	GetAddOnEnableState = function(n) return enabled[n] end,
	DisableAddOn = function(n) enabled[n] = 0 end,
	EnableAddOn = function(n) enabled[n] = 2 end,
}
UnitName = function() return "Me" end
local printed = {}
print = function(s) printed[#printed + 1] = s end
WoWFeedDB = {}
dofile("wowmentor/addon/WoWFeed/Tidy.lua")
local function login() for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end; W.advance(10); W.runTimers() end
login()
assert(enabled["DBM-Midnight"] == 0 and enabled.ForeverAuras == 0 and enabled.QuestieTrace == 0, "listed addons switched off")
assert(enabled.Plater == 2, "unlisted addons untouched")
assert(WoWFeedDB.tidyApplied == 1, "applied once is remembered")
assert(table.concat(printed, " "):find("DBM%-Midnight"), "the player is told what was switched off")
enabled.ForeverAuras = 2                -- the player turns one back on by hand: the next login must not undo that
login()
assert(enabled.ForeverAuras == 2, "never applied twice")
WoWFeedTidy.undo()
assert(enabled["DBM-Midnight"] == 2 and enabled.QuestieTrace == 2, "undo switches them back on")
io.stdout:write("wowfeed tidy ok\n")
