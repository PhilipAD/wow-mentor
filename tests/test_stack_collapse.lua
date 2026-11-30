-- Minimising (the - button) a window that is in a stack must leave the window and its tabs on screen.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI = WoWFeedUI
local S = UI.state
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[{"id":"a","title":"Alpha","anchor":"LEFT","x":10,"y":0,"children":[{"type":"text","text":"x"}]},{"id":"b","title":"Beta","anchor":"LEFT","x":300,"y":0,"children":[{"type":"text","text":"y"}]},{"id":"c","title":"Gamma","anchor":"RIGHT","x":-10,"y":0,"visibility":{"idleFade":40},"children":[{"type":"text","text":"z"}]}]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
for i = 1, 10 do W.advance(0.1); W.runDriver(0.1) end
UI.stackJoin("b", "a"); UI.stackJoin("c", "a")
for i = 1, 10 do W.advance(0.1); W.runDriver(0.1) end
local act = S.panels.c
check(act.shown, "the active tab shows before minimising")
-- minimise the active one
act.header.scripts.OnClick(act.header)
for i = 1, 10 do W.advance(0.1); W.runDriver(0.1) end
check(S.errors[1] == nil, "no errors: " .. table.concat(S.errors, " | "))
check(act.shown and act.frame:IsShown(), "minimised, the window is still there (shown=" .. tostring(act.shown) .. ")")
check(act.alpha and act.alpha > 0.2, "and visible, alpha " .. tostring(act.alpha))
local strip = S.strips and S.strips.a
check(strip and strip:IsShown() and strip.count == 3, "the tabs stay")
-- the idle fade then runs over a minimised stack: still there
for i = 1, 600 do W.advance(0.1); W.runDriver(0.1) end
check(act.shown and (act.alpha or 0) > 0.2, "after the idle fade the minimised window can still be found, alpha " .. tostring(act.alpha))
-- minimise a panel that is not the active one (the host): switching to it still shows it
UI.stackShow("a")
for i = 1, 10 do W.advance(0.1); W.runDriver(0.1) end
S.panels.a.header.scripts.OnClick(S.panels.a.header)
for i = 1, 10 do W.advance(0.1); W.runDriver(0.1) end
check(S.panels.a.shown, "the host minimised is still shown")
-- expand it again with one click
S.panels.a.header.scripts.OnClick(S.panels.a.header)
for i = 1, 10 do W.advance(0.1); W.runDriver(0.1) end
check(S.panels.a.shown and S.panels.a.height > 40, "and expands again: height " .. tostring(S.panels.a.height))
-- the status report the mentor reads must build with minimised windows and stacks
local okd, errd = pcall(function() SlashCmdList.WFUI("dump") end)
check(okd, "the status dump builds: " .. tostring(errd))
for i = 1, 40 do W.advance(1); W.runTickers() end
check(S.errors[1] == nil, "no errors after a while: " .. table.concat(S.errors, " | "))
-- a stack whose active window is hidden by its own context rule shows anyway, and a stack that vanished is brought back
S.panels.c.data.visibility = { ctx = { "nowhere" }, minLevel = 99 }
UI.stackShow("c")
for i = 1, 12 do W.advance(0.1); W.runDriver(0.1) end
check(S.panels.c.shown and (S.panels.c.alpha or 0) > 0.2, "a stacked window ignores context and level rules: shown=" .. tostring(S.panels.c.shown))
S.panels.c.forceShow = nil
S.hidden = false
local P = S.panels.c; P.shown = false; P.alpha = 0
for i = 1, 6 do UI.stackWatch() end
check(P.forceShow == true, "the watchdog forces a vanished stack back")
SlashCmdList.WFUI("rescue")
check(S.errors[1] == nil, "rescue builds no errors: " .. table.concat(S.errors, " | "))
-- restoring one window: back at the agent's position, expanded, in front of its stack
UI.stackJoin("b", "a"); UI.stackShow("a")
WoWFeedDB.ui.user.b = WoWFeedDB.ui.user.b or { done = {}, seen = {} }
WoWFeedDB.ui.user.b.collapsed = true; WoWFeedDB.ui.user.a = WoWFeedDB.ui.user.a or { done = {}, seen = {} }; WoWFeedDB.ui.user.a.pos = { "BOTTOMLEFT", "BOTTOMLEFT", 341, 0 }
local okr, why = UI.restorePanel("b")
check(okr == true, "restore works: " .. tostring(why))
check(WoWFeedDB.ui.user.a.pos and WoWFeedDB.ui.user.a.pos[1] == "CENTER" and WoWFeedDB.ui.user.a.pos[3] == 0 and WoWFeedDB.ui.user.a.pos[4] == 0 and not WoWFeedDB.ui.user.b.collapsed, "the stack is put in the middle of the screen and expanded")
check(UI.stackActive("b"), "the restored window is the one in front")
for i = 1, 8 do W.advance(0.1); W.runDriver(0.1) end
check(S.panels.b.shown, "and it is on screen")
check(select(1, UI.restorePanel("nope")) == false, "an unknown window is refused")
-- the same through the mentor's action
S.panels.b.forceShow = nil
local sw = S.panels.b
WoWFeedDB.ui.user.b.collapsed = true
-- (runAction is internal: the slash command shares UI.restorePanel)
SlashCmdList.WFUI("restore b"); check(not WoWFeedDB.ui.user.b.collapsed, "/wfui restore b")
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("stack collapse ok\n")
