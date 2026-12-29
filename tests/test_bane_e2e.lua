-- End to end: the game's own SUCCEEDED event for Bane of Agony on the target, then the drawn combo row.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
local traces = {}
local watches = {}
WoWFeedCoach = { event = function(k, d) if k == "dot_trace" then traces[#traces + 1] = d.text elseif k == "dot_watch" then watches[#watches + 1] = d.text end end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local _, BUILTINS = debug.getupvalue(UI.registerBuiltin, 1)
local spec; for _, b in ipairs(BUILTINS) do if b.id == "sys-combo" then spec = b end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
local KNOWN = {}
for _, n in ipairs({ "Bane of Agony", "Corruption", "Siphon Life", "Wrack", "Drain Life", "Curse of Tongues", "Fear", "Shoot", "Life Tap" }) do KNOWN[n] = 1 end
local IDS = { [11711] = "Bane of Agony", [7648] = "Corruption" }
C_Spell.GetSpellInfo = function(x) if type(x) == "number" then return IDS[x] and { name = IDS[x], spellID = x } end return KNOWN[x] and { name = x } or nil end
-- one mob targeted, outdoors, ids visible
UnitExists = function(u) return u == "target" or u == "player" end
UnitGUID = function(u) if u == "target" then return "Creature-0-1-2-3-4" end end
UnitCanAttack = function(a, b) return b == "target" end
UnitIsDead = function() return false end
UnitName = function(u) if u == "target" then return "Razorfen Thornweaver" end return "Tester" end
UnitIsPlayer = function() return false end
UnitPlayerControlled = function() return false end
UnitClassification = function() return "elite" end
UnitCreatureType = function() return "Humanoid" end
UnitIsUnit = function(a, b) return a == b end
UnitHealth = function() return 100 end; UnitHealthMax = function() return 100 end
UnitLevel = function(u) return u == "target" and 34 or 40 end
W.combat = true
local function fire(e, ...) for _, f in ipairs(W.frames) do if f.events[e] and f.scripts.OnEvent then f.scripts.OnEvent(f, e, ...) end end end
local function row()
	local data = spec.build()
	local out = {}
	local function walk(n) if type(n) ~= "table" then return end
		if n.castSlot and n.castSlot <= 6 then out[n.castSlot] = n end
		for _, c in ipairs(n.children or n) do walk(c) end
		for _, c in ipairs(n.kids or {}) do walk(c) end
	end
	walk(data)
	return out
end
local before = row()
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-guid", 11711)
W.clock = W.clock + 1
local after = row()
local seq, bane = {}, nil
for i = 1, 6 do if after[i] then local nm = S.castSeq[i]; seq[#seq + 1] = nm .. (after[i].dim and "(dim)" or ""); if nm == "Bane of Agony" then bane = after[i] end end end
io.stdout:write("row: " .. table.concat(seq, " > ") .. "\n")
io.stdout:write("myDots keys: "); for k, g in pairs(S.myDots) do io.stdout:write(tostring(k) .. "{"); for sp in pairs(g) do io.stdout:write(sp .. ",") end io.stdout:write("} ") end io.stdout:write("\n")
io.stdout:write("traces: " .. table.concat(traces, " || ") .. "\n")
if not (bane and bane.dim) then io.stderr:write("FAIL: Bane not dimmed after its cast\n"); os.exit(1) end
for _ = 1, 25 do W.clock = W.clock + 1; row() end
io.stdout:write("watch: " .. tostring(watches[1]) .. "\n")
if not (watches[1] and watches[1]:find("+0.5s: slot 1, state up", 1, true) and watches[1]:find("+20s: slot 1, state up", 1, true)) then io.stderr:write("FAIL: watch\n"); os.exit(1) end
io.stdout:write("bane e2e ok\n")
