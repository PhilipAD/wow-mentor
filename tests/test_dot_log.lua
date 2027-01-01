-- the DoT log kept in the saved file: casts, misses, what stands ahead of Bane of Agony
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stdout:write("FAIL: " .. m .. "\n") end end
local function log() return (WoWFeedDB.ui and WoWFeedDB.ui.dotLog) or {} end
local function last() return log()[#log()] or "" end
WoWFeedCoach = nil                                            -- the event channel may be dead: the log must not need it
local G = "Creature-0-1-2-3-4-00ABCDEF"
local function combo(seq) return { title = "One enemy", seq = seq, states = UI.comboStates(seq, G), main = { guid = G } } end
-- a cast followed to the end
W.combat = true; UI.comboCast("Bane of Agony", G)
for _, dt in ipairs({ 0.6, 2.6, 7, 10 }) do W.clock = W.clock + dt; UI.dotWatchStep(combo({ "Bane of Agony", "Corruption" })) end
check(#log() == 1 and last():find("| cast | Bane of Agony cast on", 1, true), "cast saved without the event channel: " .. last())
check(last():find("+0.5s: slot 1, state up", 1, true) and last():find("+20s: slot 1, state up", 1, true) and last():find("ABCDEF", 1, true) and last():find("row Bane of Agony > Corruption", 1, true), "all checks, enemy and row: " .. last())
-- what stands ahead of Agony: once per change, nothing while it is first
UI.dotOrderStep(combo({ "Bane of Agony", "Corruption" })); check(#log() == 1, "Agony first: no line")
for _ = 1, 5 do UI.dotOrderStep(combo({ "Shadow Bolt", "Bane of Agony", "Corruption" })) end
check(#log() == 2 and last():find("ahead of Agony | Shadow Bolt | row", 1, true), "one line for Shadow Bolt ahead: " .. last())
UI.dotOrderStep(combo({ "Corruption", "Shoot" })); check(#log() == 2, "no Agony in the row: no line")
UI.dotOrderStep(nil); check(#log() == 2, "no row: no line")
-- misses: a real one, and one that was ignored
UnitExists = function(u) return u == "target" or u == "player" end
UnitGUID = function(u) return u == "target" and G or nil end
UI.comboCast("Corruption", G); W.clock = W.clock + 0.4
check(UI.comboCombatText("target", "MISS", 0) == false and last():find("miss ignored | MISS", 1, true), "ignored miss saved: " .. last())
check(UI.comboCombatText("target", "RESIST", 32) == true and last():find("| miss | Corruption: RESIST", 1, true) and last():find("0.4s after the cast", 1, true), "miss saved: " .. last())
-- /reload in the middle of a cast
local n = #log()
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGOUT and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGOUT") end end
check(#log() == n + 1 and last():find("cast, unfinished | Corruption", 1, true), "unfinished cast saved at reload: " .. last())
-- hidden ids never end up in the file, and never break it
local secret = {}
issecretvalue = function(v) return v == secret or v == "SECRET-GUID-123456" end
check(not UI.keyTail("SECRET-GUID-123456"):find("123456", 1, true), "a hidden id is not written")
issecretvalue = nil
-- bounded, and a damaged file is replaced
for i = 1, 400 do UI.dotLog("cast", "x" .. i) end
check(#log() == UI.DOTLOG_MAX and last():find("x400", 1, true), "bounded, newest kept")
WoWFeedDB.ui.dotLog = "broken"; UI.dotLog("cast", "y"); check(type(log()) == "table" and #log() == 1, "a damaged log starts again")
if fails > 0 then io.stdout:write(fails .. " failed\n"); os.exit(1) end
io.stdout:write("dot log ok\n")
