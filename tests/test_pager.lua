-- pager component: shows one page, < and > flip pages, the index stays in range.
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
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[{"id":"f","title":"Fights","children":[{"type":"pager","id":"last","pages":[{"title":"newest","text":"Keep Corruption up"},{"title":"older","text":"two"},{"title":"oldest","text":"three"}]}]}]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
for i = 1, 6 do W.advance(0.1); W.runDriver(0.1) end
local P = S.panels.f
check(P and P.data and #S.errors == 0, "pager panel laid out without errors: " .. table.concat(S.errors, " | "))
local function clickable()
	local out = {}
	for i = 1, P.n.rows do local r = P.rows[i]; if r.scripts and r.scripts.OnClick then out[#out + 1] = r end end
	return out
end
local c = clickable()
check(#c == 1, "on the first page only > is clickable, got " .. #c)
c[1].scripts.OnClick(c[1])
check(P.page.last == 2 and P.dirty, "> moves to page 2")
for i = 1, 3 do W.advance(0.1); W.runDriver(0.1) end
check(#clickable() == 2, "in the middle both arrows work")
P.page.last = 99; P.dirty = true
for i = 1, 3 do W.advance(0.1); W.runDriver(0.1) end
check(#clickable() == 1 and #S.errors == 0, "an out of range page is clamped to the last one")
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("pager ok\n")
