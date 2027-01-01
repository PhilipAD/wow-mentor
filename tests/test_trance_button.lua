-- The drawn combo window: Shadow Bolt always sits in slot 10, dim; a Shadow Trance proc in a fight lights it, with the seconds left.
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
for _, n in ipairs({ "Bane of Agony", "Corruption", "Siphon Life", "Wrack", "Drain Life", "Curse of Tongues", "Fear", "Shoot", "Life Tap", "Shadow Bolt" }) do KNOWN[n] = 1 end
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
		if n.castSlot and n.castSlot <= 16 then out[n.castSlot] = n end
		for _, c in ipairs(n.children or n) do walk(c) end
		for _, c in ipairs(n.kids or {}) do walk(c) end
	end
	walk(data)
	return out
end
local b = row()[10]
assert(b and b.castAs == "Shadow Bolt" and S.castSeq[10] == "Shadow Bolt" and b.dim and not b.glow, "no proc: there, dim")
assert(row()[9] == nil or row()[9].castAs ~= "Shadow Bolt", "one button only")
-- the fight: the row is frozen, the proc is seen through the alert
InCombatLockdown = function() return true end
S.castLock = { "Bane of Agony", "Corruption", "Drain Life" }
local up = true
UI.tranceUp = function() return up end; UI.tranceLeft = function() return 7 end
local data = row()
b = data[10]
assert(b and not b.dim and b.glow and b.badge == "7", "proc: lit, seconds shown")
assert(S.castSeq[14] ~= "Shadow Bolt" and S.castSeq[1] == "Bane of Agony", "no 'from your own bars' line, the row keeps its places")
fire("UNIT_SPELLCAST_SUCCEEDED", "player", "g", 11711)
S.myDots["Creature-0-1-2-3-4"] = S.myDots["Creature-0-1-2-3-4"] or {}
local left = UI.comboLeft
UI.comboLeft = function(n, ...) if n == "Fear" then return 8 end return left(n, ...) end
b = row()[10]; assert(b.glow == "#ff3b30" and b.tip:find("hold it", 1, true), "feared target: red, hold")
UI.comboLeft = left; up = false
b = row()[10]; assert(b.dim and not b.glow, "over: dim again")
io.stdout:write("trance button ok\n")
