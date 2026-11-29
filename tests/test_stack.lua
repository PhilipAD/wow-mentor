-- Stacked panels: join makes a tab group at the host's place, only the active one shows, leave separates, the host can leave too.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local function slurp(p) local f = assert(io.open(p)); local s = f:read("*a"); f:close(); return s end
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI = WoWFeedUI
local S = UI.state
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[{"id":"a","title":"Alpha","anchor":"TOPLEFT","x":10,"y":-10,"children":[{"type":"text","text":"x"}]},{"id":"b","title":"Beta: long","anchor":"TOPRIGHT","x":-10,"y":-10,"children":[{"type":"text","text":"y"}]},{"id":"c","title":"Gamma","children":[{"type":"text","text":"z"}]}]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
for i = 1, 10 do W.advance(0.1); W.runDriver(0.1) end
check(S.panels.a and S.panels.b and S.panels.c, "three panels")
check(UI.stackActive("a") and UI.stackActive("b"), "unstacked panels are all active")
check(UI.stackJoin("b", "a") == true, "b joins a")
check(UI.stackHost("b") == "a" and UI.stackHost("a") == "a", "a is the host")
check(UI.stackActive("b") and not UI.stackActive("a"), "the joined panel shows, the host hides")
check(UI.stackJoin("b", "a") == false, "joining the same stack again does nothing")
UI.stackJoin("c", "b")
check(WoWFeedDB.ui.stacks.a and #WoWFeedDB.ui.stacks.a.ids == 3, "three tabs in one stack")
UI.stackShow("a")
check(UI.stackActive("a") and not UI.stackActive("c"), "clicking a tab shows that panel")
for i = 1, 5 do W.advance(0.1); W.runDriver(0.1) end
local ok, e = pcall(UI.refreshStacks)
check(ok, "the tab strip builds: " .. tostring(e))
check(#S.errors == 0, "no errors: " .. table.concat(S.errors, " | "))
check(S.panels.a.shown and not S.panels.c.shown, "only the active panel is shown")
check(UI.stackLeave("a") == true, "the host can leave")
check(WoWFeedDB.ui.stacks.a == nil and WoWFeedDB.ui.stacks.b and #WoWFeedDB.ui.stacks.b.ids == 2, "the next panel becomes the host")
UI.stackLeave("c")
check(next(WoWFeedDB.ui.stacks) == nil, "a stack of one dissolves")
check(UI.stackActive("a") and UI.stackActive("b") and UI.stackActive("c"), "all separate again")
UI.stackJoin("b", "a"); check(UI.unstackAll() == 1 and next(WoWFeedDB.ui.stacks) == nil, "unstack all")
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("stack ok\n")
