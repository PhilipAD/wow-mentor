package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
local got = {}
WoWFeedCoach = { event = function(k, d) got[#got + 1] = d.text end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end
S.comboMainKey = "Creature-0-1-2"
UI.comboCast("Bane of Agony", "n:Other")
UI.comboLeft("Bane of Agony", "Creature-0-1-2")
check(#got == 1 and got[1]:find("filed under another key", 1, true) and got[1]:find("cast key name, row key Creature", 1, true), "mismatch traced: " .. tostring(got[1]))
UI.comboLeft("Bane of Agony", "Creature-0-1-2")
check(#got == 1, "once per cast")
UI.comboCast("Corruption", "Creature-0-1-2")
UI.comboLeft("Corruption", "Creature-0-1-2")
check(#got == 1, "no trace when it is up")
if fails > 0 then os.exit(1) end
io.stdout:write("dot trace ok\n")
