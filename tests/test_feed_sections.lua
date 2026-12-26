-- WoWFeed section builders: READINESS pauses while dead or in flight, FLIGHTPATHS hides retired zzOLD nodes,
-- GUIDES does not list a skipped step twice. Runs under plain Lua; no game needed.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local w = W.installCoach()
W.loadAddon()
local API = WoWFeed_API
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end
local function sec(name) return table.concat(API.sections[name](), "\n") end

-- READINESS
local r = sec("readiness")
check(r:find("VERDICT: NOT READY") and r:find("pet"), "alive with no pet: not ready: " .. r)
w.ghost = true
r = sec("readiness")
check(r:find("VERDICT: PAUSED %(dead or a ghost") and not r:find("Pet:"), "ghost: paused: " .. r)
w.ghost = nil
_G.UnitOnTaxi = function() return true end
r = sec("readiness")
check(r:find("VERDICT: PAUSED %(in flight"), "taxi: paused: " .. r)
_G.UnitOnTaxi = nil

-- FLIGHTPATHS
WoWFeedDB = WoWFeedDB or {}
WoWFeedDB.taxi = { t = os.time(), zone = "Tanaris", nodes = { { n = "Gadgetzan, Tanaris", t = "CURRENT" }, { n = "zzOLDPowderfuse Port, Riverglades", t = "DISTANT" } } }
WoWFeedDB.taxiKnown = { ["Gadgetzan, Tanaris"] = true, ["zzOLDPowderfuse Port, Riverglades"] = true }
local f = sec("flightpaths")
check(f:find("Gadgetzan, Tanaris %[CURRENT%]") and not f:find("zzOLD"), "retired nodes hidden: " .. f)

-- GUIDES
GuidelimeData = { version = "6.0" }
GuidelimeDataChar = { currentGuide = "G", guideSize = { G = 10 }, progress = { G = { [1] = { completed = true, stepText = "A" }, [2] = { skip = true, stepText = "B" }, [3] = { skip = true, stepText = "C" } } } }
local g = sec("guides")
local count = select(2, g:gsub("%: C", ""))
check(count == 1, "skipped step listed once: " .. g)
check(g:find("step 1 done: A"), "done step shown: " .. g)

if fails > 0 then io.stderr:write(fails .. " failure(s)\n"); os.exit(1) end
io.write("feed sections ok\n")
