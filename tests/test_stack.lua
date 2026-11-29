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
local strip = S.strips and S.strips.a
check(strip and strip.count == 3, "one icon per stacked panel, all visible: " .. tostring(strip and strip.count))
check(strip and strip.tabs[2] and strip.tabs[2].label == "Beta: long", "the tooltip names the panel")
check(UI.stackLeave("a") == true, "the host can leave")
check(WoWFeedDB.ui.stacks.a == nil and WoWFeedDB.ui.stacks.b and #WoWFeedDB.ui.stacks.b.ids == 2, "the next panel becomes the host")
UI.stackLeave("c")
check(next(WoWFeedDB.ui.stacks) == nil, "a stack of one dissolves")
check(UI.stackActive("a") and UI.stackActive("b") and UI.stackActive("c"), "all separate again")
UI.stackJoin("b", "a"); check(UI.unstackAll() == 1 and next(WoWFeedDB.ui.stacks) == nil, "unstack all")
-- tabs never run past the window: a window of tabs plus two arrows
local f, l, arrows = UI.tabWindow({ 60, 70, 50 }, 300, 0)
check(f == 1 and l == 3 and arrows == false, "all tabs fit: no arrows")
f, l, arrows = UI.tabWindow({ 70, 80, 50, 50, 50, 90 }, 250, 0)
check(arrows == true and f == 1 and l == 3, "overflow: the first tabs that fit, got " .. f .. "-" .. l)
f, l = UI.tabWindow({ 70, 80, 50, 50, 50, 90 }, 250, 0, 6)
check(l == 6 and f > 1, "the active tab is brought into view, got " .. f .. "-" .. l)
f, l = UI.tabWindow({ 70, 80, 50, 50, 50, 90 }, 250, 99)
check(l == 6, "scrolling right stops at the last tab")
f, l = UI.tabWindow({ 70, 80, 50, 50, 50, 90 }, 250, -5)
check(f == 1, "scrolling left stops at the first tab")
local used = 0; for i = f, l do used = used + ({ 70, 80, 50, 50, 50, 90 })[i] + 2 end
check(used - 2 <= 250 - 32, "visible tabs fit inside the window beside the arrows")
-- a panel tied to a window: picking it in a stack shows it; the window opening brings it forward and closing returns the earlier one
S.panels.c.data.visibility = { window = "auction" }
UI.stackJoin("b", "a"); UI.stackJoin("c", "a"); UI.stackShow("a")
for i = 1, 5 do W.advance(0.1); W.runDriver(0.1) end
check(S.panels.a.shown, "a shows")
UI.stackShow("c")
for i = 1, 8 do W.advance(0.1); W.runDriver(0.1) end
check(S.panels.c.shown, "a window panel picked in a stack is shown, the stack does not vanish")
UI.stackShow("a")
UI.stackWindow("auction", true)
check(UI.stackActive("c"), "opening the window brings its panel forward")
UI.stackWindow("auction", false)
check(UI.stackActive("a"), "closing the window returns the earlier panel")
UI.unstackAll()
-- inline spell icons in panel text
local t1 = UI.addIcons("Keep Corruption and Improved Corruption up, then Fear. Feared mobs run.")
check(t1:find("|T135:0|t Corruption and", 1, true), "a spell name gets its icon: " .. t1)
check(t1:find("|T135:0|t Improved Corruption", 1, true) and not t1:find("Improved |T", 1, true), "the longest name wins")
check(t1:find("|T135:0|t Fear%.") and t1:find(" Feared mobs", 1, true), "whole words only")
check(UI.addIcons("nothing here") == "nothing here", "plain text is untouched")
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("stack ok\n")
