-- WarlockSense's number line reads the target's cast AND channel name straight from the API.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local casting, channel = nil, nil
UnitCastingInfo = function() if casting then return casting, "", 0 end end
UnitChannelInfo = function() if channel then return channel, "", 0 end end
UnitHealth = function() return 1 end; UnitPower = function() return 1 end; UnitGetTotalAbsorbs = function() return 0 end
UnitSpellTargetName = function() return nil end; UnitExists = function() return true end
UnitDetailedThreatSituation = function() end
TargetFrame = { name = { GetText = function() return "Bob" end } }
local shown
local realCreate = CreateFrame
CreateFrame = function(...)
	local f = realCreate(...)
	f.CreateTexture = function() return { SetAllPoints = function() end, SetColorTexture = function() end } end
	f.CreateFontString = function() return setmetatable({ SetFormattedText = function(_, fmt, ...) shown = string.format(fmt, ...) end }, { __index = function() return function() end end }) end
	return f
end
WarlockSenseDB = { digits = true }
dofile("scripts/warlock-kit/addons/WarlockSense.lua")
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
for _ = 1, 3 do W.advance(1); W.runTimers(); W.runTickers() end
assert(WarlockSenseDB.inspect, "inspect table made at login")
channel = "Drain Life"; for _ = 1, 2 do W.advance(1); W.runTickers(); W.runTimers() end
assert(shown and shown:find("CAST Drain Life TNM"), "channel shown: " .. tostring(shown))
channel, casting = nil, "Shadow Bolt"; for _ = 1, 2 do W.advance(1); W.runTickers(); W.runTimers() end
assert(shown:find("CAST Shadow Bolt TNM"), "cast shown: " .. tostring(shown))
casting = nil; for _ = 1, 2 do W.advance(1); W.runTickers(); W.runTimers() end
assert(shown:find("CAST %- TNM"), "nothing cast: " .. tostring(shown))
io.stdout:write("warlocksense cast ok\n")
