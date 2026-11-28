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
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("error watch ok\n")
