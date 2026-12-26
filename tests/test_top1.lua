-- top1 addon: reset times, hand ticks that clear themselves at the reset, quest/lockout/cooldown detection, events, goal groups, the window.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local OS = os; os = nil  -- WoW has no os library; the addon must not need it
date, time = nil, nil
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end

local NOW = 1798257600                                  -- 2026-12-26 04:00:00 UTC (a Saturday)
local clock = NOW
GetServerTime = function() return clock end
local secsToDaily
GetQuestResetTime = function() return secsToDaily end
C_DateAndTime = {}
local flagged = {}
C_QuestLog = { IsQuestFlaggedCompleted = function(id) return flagged[id] == true end }
local saved = {}
GetNumSavedInstances = function() return #saved end
GetSavedInstanceInfo = function(i) local s = saved[i]; return s.name, 1, s.reset, 1, true, false, 0, true, 40 end
UnitLevel = function() return 38 end
Minimap = W.newStub("frame"); Minimap.GetCenter = function() return 100, 100 end
GameTooltip = W.newStub("frame")
UISpecialFrames = {}
C_Map = { GetMapInfo = function(id) if id == 1429 then return { name = "Elwynn Forest", mapType = 3 } end end }

dofile("wowmentor/addon/Top1/Top1Data.lua")
Top1Data = {
	updated = "test",
	resets = { daily_utc_hour = 3, weekly_wday = 3, weekly_utc_hour = 3, confirmed = true },
	items = {
		{ id = "d1", name = "Daily quest", cadence = "daily", goal = "gold", prio = 2, quests = { 100 } },
		{ id = "w1", name = "Field of Honor", cadence = "weekly", goal = "pvp-rank", prio = 1, quests = {}, contrib = "+500 RP" },
		{ id = "w2", name = "Weekly lowbie", cadence = "weekly", goal = "pvp-rank", prio = 2, minlevel = 60 },
		{ id = "e1", name = "Darkmoon Faire", cadence = "event", cat = "event", windows = { { from = "2027-01-03", to = "2027-01-09" }, { from = "2026-12-20", to = "2026-12-31" } },
			zone = "Elwynn Forest", x = 41.8, y = 69.6, npc = "Silas" },
		{ id = "l1", name = "Onyxia", cadence = "lockout", goal = "pve-gear", instance = "Onyxia's Lair" },
		{ id = "m1", name = "Monthly", cadence = "monthly", cat = "legacy" },
	},
}
dofile("wowmentor/addon/Top1/Top1.lua")
local T = Top1
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end

-- resets from the data when the game gives nothing: daily 03:00 UTC is 23 h away at 04:00
check(T.nextDaily(NOW) - NOW == 23 * 3600, "daily reset from the data hour: " .. (T.nextDaily(NOW) - NOW))
-- weekly: Tuesday 03:00 UTC; from Saturday 04:00 that is 2 days 23 hours
check(T.nextWeekly(NOW) - NOW == 2 * 86400 + 23 * 3600, "weekly reset Tuesday 03:00: " .. (T.nextWeekly(NOW) - NOW))
check(OS.date("!%w %H", T.nextWeekly(NOW)) == "2 03", "the weekly reset lands on a Tuesday at 03: " .. OS.date("!%w %H", T.nextWeekly(NOW)))
-- the game's own countdown wins
secsToDaily = 3600
check(T.nextDaily(NOW) == NOW + 3600, "GetQuestResetTime is used when the game gives it")

-- quest detection and a hand tick that clears at the reset
local d1 = T.byId("d1")
check(T.state(d1, NOW) == "todo", "daily not done yet")
flagged[100] = true
check(T.state(d1, NOW) == "done", "daily done once its quest is flagged")
flagged[100] = nil
local w1 = T.byId("w1")
T.toggle("w1", NOW)
check(T.state(w1, NOW) == "done", "hand tick marks the weekly done")
clock = NOW + 3 * 86400                                       -- past Tuesday's reset
check(T.state(w1, clock) == "todo", "the hand tick clears itself after the weekly reset")
clock = NOW

-- level gate
check(T.state(T.byId("w2"), NOW) == "locked", "level 60 item is locked at 38")

-- events: the running window wins over a later one
local e1 = T.byId("e1")
local st, txt = T.state(e1, NOW)
check(st == "todo" and txt:find("Ends in"), "Darkmoon Faire on now (20-31 Dec): " .. tostring(st) .. " " .. tostring(txt))
st, txt = T.state(e1, OS.time({ year = 2027, month = 1, day = 1, hour = 12 }))
check(st == "soon" and txt:find("Starts in"), "between windows it says when the next starts: " .. tostring(txt))
check(T.state(e1, OS.time({ year = 2027, month = 2, day = 1, hour = 12 })) == "over", "after the last window it is over")

-- lockouts
local l1 = T.byId("l1")
check(T.state(l1, NOW) == "todo", "no lockout yet")
saved[1] = { name = "Onyxia's Lair", reset = 4 * 86400 }
st, txt = T.state(l1, NOW)
check(st == "done" and txt:find("Saved"), "saved lockout shows as done: " .. tostring(txt))
saved = {}

-- goal groups: PvP rank first, with a header that counts its done and open lines
local L = T.list("all", NOW)
check(L[1].header and L[1].header.key == "pvp-rank", "the first group is PvP rank: " .. tostring(L[1].header and L[1].header.key))
check(L[2].item and L[2].item.id == "w1" and L[3].item.id == "w2", "done before locked inside a goal: " .. tostring(L[2].item and L[2].item.id))
local seen = {}
for _, e in ipairs(L) do if e.header then seen[#seen + 1] = e.header.key end end
check(table.concat(seen, ",") == "pvp-rank,pve-gear,legacy,gold,fun", "goal order follows his goals: " .. table.concat(seen, ","))
check(L[1].total == 1 and L[1].done == 1, "header counts open plus done (the hand tick from above), not locked: " .. L[1].done .. "/" .. L[1].total)
-- folding a goal hides its lines
T.db().folded["pvp-rank"] = true
L = T.list("all", NOW)
check(L[1].header and L[1].folded and L[2].header, "a folded goal shows only its header")
T.db().folded["pvp-rank"] = nil

-- the window builds and draws without errors; the detail pane names the goal and how it helps
local ok, err = pcall(function() T.build():Show(); T.ui.selected = "w1"; T.refresh() end)
check(ok, "window builds and refreshes: " .. tostring(err))
local body = T.detailText(w1, NOW)
check(body:find("PvP rank") and body:find("%+500 RP"), "detail names the goal and the contribution")

-- waypoint through TomTom with the zone's map id
local okw, how = T.waypoint(e1)
check(okw and how == "TomTom" and W.wp and W.wp[1] == 1429 and math.abs(W.wp[2] - 0.418) < 1e-6, "waypoint set on Elwynn Forest 41.8,69.6")
check(T.dur(90061) == "1d 1h" and T.dur(3700) == "1h 1m", "durations read well")

-- a recipe cooldown stays locked until the spell is learned; cooldowns show on the Daily tab
Top1Data.items[#Top1Data.items + 1] = { id = "c1", name = "Transmute", cadence = "cooldown", goal = "gold", spell = 17187, learn = true, cooldown_h = 47 }
IsPlayerSpell = function() return false end
check(T.state(T.byId("c1"), clock) == "locked", "unlearned recipe is locked")
IsPlayerSpell = function() return true end
check(T.state(T.byId("c1"), clock) == "todo", "learned recipe is ready")
T.toggle("c1", clock); check(T.state(T.byId("c1"), clock) == "done", "used it now")
check(T.state(T.byId("c1"), clock + 48 * 3600) == "todo", "ready again after its cooldown")
local inDaily = false; for _, e in ipairs(T.list("daily", clock)) do if e.item and e.item.id == "c1" then inDaily = true end end
check(inDaily, "cooldowns are on the Daily tab")
-- calendar maths: known UTC epochs, both ways
check(T.utcEpoch(2026, 12, 26, 4) == 1798257600, "utc epoch")
local y, m, d = T.civilFromEpoch(1798257600); check(y == 2026 and m == 12 and d == 26, "civil from epoch")
check(T.utcEpoch(2027, 3, 1) - T.utcEpoch(2027, 2, 28) == 86400, "no leap day in 2027")
check(T.utcEpoch(2028, 3, 1) - T.utcEpoch(2028, 2, 28) == 2 * 86400, "leap day in 2028")
-- the 1 s refresh keeps the details scroll position for the same line, and resets it for a new one
do
	local d = T.ui.detail
	if d and d.scroll then
		local pos = 0
		d.scroll.SetVerticalScroll = function(_, v) pos = v end
		d.scroll.GetVerticalScroll = function() return pos end
		d.scroll.GetHeight = function() return 100 end
		d.body.GetStringHeight = function() return 400 end
		T.ui.selected = "w1"; T.refresh(); d.scroll:SetVerticalScroll(120)
		T.refresh(); check(pos == 120, "refresh keeps the scroll position: " .. tostring(pos))
		T.ui.selected = "w2"; T.refresh(); check(pos == 0, "a new line starts at the top")
	end
end
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("top1 ok\n")
