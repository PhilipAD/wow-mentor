-- Errors become "addon_error" events: Lua errors and Guidelime parse errors, once per text, never a secret value.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local w = W.installCoach()
W.loadAddon()
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end
local C = WoWFeedCoach
local seen = {}
C.event = function(t, d) seen[#seen + 1] = { t = t, d = d } end
C.reportError("guidelime", 'Parsing guide "Ashenvale": zone not found in code [G21.8.56.9Stormwind]')
C.reportError("guidelime", 'Parsing guide "Ashenvale": zone not found in code [G21.8.56.9Stormwind]')
C.reportError("lua", "Interface/AddOns/X/Y.lua:12: attempt to index nil")
check(#seen == 2, "the same text is reported once")
check(seen[1].t == "addon_error" and seen[1].d.source == "guidelime", "event type and source")
check(seen[2].d.text:find("attempt to index nil", 1, true), "lua error text kept")
-- the game's error handler is wrapped: an error from any addon is reported and still passed on
local passed
seen = {}
local handler = function(msg) passed = msg end
geterrorhandler = function() return handler end
seterrorhandler = function(fn) handler = fn end
C.S.errorsHooked = nil
C.hookErrors()
handler("Interface/AddOns/Other/Core.lua:5: boom")
check(passed == "Interface/AddOns/Other/Core.lua:5: boom", "the original handler still runs")
check(#seen == 1 and seen[1].d.source == "lua" and seen[1].d.text:find("boom", 1, true), "the error became an addon_error event")
-- a blocked action is reported with the addon and the function
seen = {}
W.fire("ADDON_ACTION_BLOCKED", "WoWFeed", "TargetUnit()")
check(#seen == 1 and seen[1].d.source == "blocked" and seen[1].d.text:find("WoWFeed -> TargetUnit()", 1, true), "blocked action reported: " .. tostring(seen[1] and seen[1].d.text))
-- opening the auction house raises window_open auction
seen = {}
W.fire("AUCTION_HOUSE_SHOW")
local got
for _, e in ipairs(seen) do if e.t == "window_open" and e.d.window == "auction" then got = true end end
check(got, "AUCTION_HOUSE_SHOW raises window_open auction")
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("error watch ok\n")
