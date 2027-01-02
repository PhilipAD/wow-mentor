-- Demon and escape row + the class plan, drawn in the real combo window; then the secure buttons and the plan texts.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
local traces = {}
local watches = {}
WoWFeedCoach = { event = function(k, d) if k == "dot_trace" then traces[#traces + 1] = d.text elseif k == "dot_watch" then watches[#watches + 1] = d.text end end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local lock, touched, sec = false, 0, {}
InCombatLockdown = function() return lock end
local real0 = CreateFrame
CreateFrame = function(k, n, p, t) local f = real0(k, n, p, t); if t == "SecureActionButtonTemplate" and tostring(n):find("^WoWFeedCast%d") then f.attr = {}; f.SetAttribute = function(s, a, v) if lock then touched = touched + 1 end; s.attr[a] = v end; sec[#sec + 1] = f end; return f end
dofile("wowmentor/addon/WoWFeed/PvPCoach.lua"); dofile("wowmentor/addon/WoWFeed/ComboCast.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local _, BUILTINS = debug.getupvalue(UI.registerBuiltin, 1)
local spec; for _, b in ipairs(BUILTINS) do if b.id == "sys-combo" then spec = b end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
local KNOWN = {}
for _, n in ipairs({ "Bane of Agony", "Corruption", "Siphon Life", "Wrack", "Drain Life", "Curse of Tongues", "Fear", "Shoot", "Life Tap", "Shadow Bolt", "Will to Survive", "Shadow Ward", "Perception", "Summon Voidwalker", "Summon Felhunter" }) do KNOWN[n] = 1 end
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
		if n.castSlot and n.castSlot <= 21 then out[n.castSlot] = n end
		for _, c in ipairs(n.children or n) do walk(c) end
		for _, c in ipairs(n.kids or {}) do walk(c) end
	end
	walk(data)
	return out
end
local fam, bar = "Felhunter", { "PET_ACTION_ATTACK", "Devour Magic", "Spell Lock" }
UnitCreatureFamily = function() return fam end
UnitExists = function(u) return u == "target" or u == "player" or (u == "pet" and fam ~= nil) end
local auto = {}
GetPetActionInfo = function(i) return bar[i], nil, false, false, bar[i] ~= nil, auto[bar[i]] or false end
local pcd = 0
GetPetActionCooldown = function(i) if bar[i] == "Spell Lock" and pcd > 0 then return GetTime(), pcd end return 0, 0 end
local loc, auras = nil, {}
C_LossOfControl = { GetActiveLossOfControlData = function() return loc end }
AuraUtil = { FindAuraByName = function(n, u) return auras[u .. ":" .. n] end }
GetInventoryItemLink = function() return nil end
local function names() local r, o = row(), {}; for i = 17, 21 do o[#o + 1] = r[i] and r[i].castAs or "-" end return table.concat(o, ","), r end
local s, r = names()
assert(s == "Will to Survive,Shadow Ward,Perception,Spell Lock,Devour off you", s)
assert(S.castSeq[20] == "Spell Lock" and not r[20].glow, "named for the buttons, quiet with nothing to do")
-- states
loc = { locType = "STUN", displayText = "Hammer of Justice" }; _, r = names()
assert(r[17].glow and r[21].glow, "stun: Will to Survive; a magic stun: Devour too")
loc = { locType = "FEAR", displayText = "Psychic Scream" }; _, r = names()
assert(not r[17].glow and r[21].glow, "a fear: never Will to Survive, Devour it")
local h = UI.comboNow({ unit = "target" }); assert(not (h and h.spell == "Will to Survive"), "fear in PvE: no Will to Survive hint")
loc = { locType = "STUN" }; h = UI.comboNow({ unit = "target" }); assert(h and h.spell == "Will to Survive", "stun in PvE: hint")
loc = { locType = "STUN", displayText = "Cheap Shot" }
local c = UI.toolCells({ main = { class = "ROGUE", player = true, unit = "target" } }, true); assert(c[1].badge == "!" and c[1].tip:find("Kidney", 1, true), "Cheap Shot: hold it")
loc = nil
local cast = { target = "Polymorph" }
UnitCastingInfo = function(u) if cast[u] then return cast[u], nil, 136071, 1, 2, false, "x", nil, 118, 77 end end; UnitChannelInfo = function() end
c = UI.toolCells({ main = { unit = "target" } }, true); assert(c[4].glow and c[4].tip:find("Polymorph", 1, true), "Spell Lock lit on a cast")
pcd = 30; c = UI.toolCells({ main = {} }, true); assert(c[4].dim and c[4].badge == "30" and not c[4].glow, "Spell Lock on cooldown"); pcd = 0
-- automatic on the pet bar: no button, no advice; Devour off him stays (the demon never does that by itself)
auras["target:Ice Barrier"] = true
local foe = { player = true, class = "MAGE", unit = "target" }
local function said() local h = UI.pvpNow(foe) or {}; local o = tostring(h.text); for _, x in ipairs(h.also or {}) do o = o .. "|" .. tostring(x.text) end return o end
assert(said():find("take his Ice Barrier", 1, true), "Devour by hand: says so")
auto = { ["Devour Magic"] = true, ["Spell Lock"] = true }; s = names()
assert(s == "Will to Survive,Shadow Ward,Perception,Devour off you,-", "automatic ones gone: " .. s)
assert(not said():find("Devour", 1, true), "automatic Devour: no advice to press it: " .. said())
for _, cl in ipairs({ "MAGE", "PRIEST", "PALADIN", "DRUID" }) do for _, x in ipairs(UI.pvpPlan(cl)) do
	for _, bad in ipairs({ "Devour Ice", "Devour Shield", "Devour Blessing", "Devour Rejuv", "Spell Lock" }) do assert(not x.text:find(bad, 1, true), cl .. ": " .. x.text) end end end
auto, auras = {}, {}; names()
-- not learned: no button (his Felhunter has never cast Spell Lock)
-- the secure buttons: a pull with the row off screen keeps them, for the demon he has then; frozen in the fight
local function icon(x) local i = W.newStub("texture"); i.GetCenter = function() return x, 300 end; i.GetSize = function() return 26, 26 end; i.shown = true; return i end
names(); S.castTex = {}; for i = 17, 21 do S.castTex[i] = icon(i * 30) end
UI.castSync()
assert(sec[20].attr.type == "macro" and sec[20].attr.macrotext:find("Spell Lock", 1, true), "Spell Lock button is a macro")
assert(sec[21].attr.macrotext == "/cast [@player] Devour Magic" and sec[17].attr.type == "spell" and sec[17].attr.spell == "Will to Survive" and sec[17].attr.macrotext == nil, "who they go on")
fam, bar = "Voidwalker", { "Torment", "Sacrifice", "Suffering" }; S.castSeq = {}
for _, t in pairs(S.castTex) do t.IsVisible = function() return false end end
local ev; for _, f in ipairs(W.frames) do if f.events.PLAYER_REGEN_DISABLED and f.events.PLAYER_REGEN_ENABLED and f.scripts.OnUpdate then ev = ev or f; if f ~= ev then f.scripts.OnEvent(f, "PLAYER_REGEN_DISABLED") end end end
ev.scripts.OnEvent(ev, "PLAYER_REGEN_DISABLED")
assert(S.toolLock and S.toolLock[4] == "Sacrifice" and not sec[21].shown and sec[20].attr.macrotext == "/cast Sacrifice", "swapped demon: aimed at the one out now: " .. tostring(S.toolLock and S.toolLock[4]))
lock = true; touched = 0; fam = nil
loc = { locType = "STUN" }; s, r = names(); assert(s == "Will to Survive,Shadow Ward,Perception,Sacrifice,-" and r[20].dim and not r[20].glow, "demon gone: same places, dim: " .. s)
assert(touched == 0, "nothing secure touched in the fight")
-- plans
lock = false; loc = nil; W.combat = false; fam = "Felhunter"; bar = { "Devour Magic" }
UnitAffectingCombat = function() return false end
for _, cl in ipairs({ "ROGUE", "WARRIOR", "HUNTER", "MAGE", "PRIEST", "WARLOCK", "SHAMAN", "DRUID", "PALADIN" }) do
	for _, f in ipairs({ "Felhunter", "Voidwalker", "Imp" }) do
		fam = f; for _, fight in ipairs({ false, true }) do UnitAffectingCombat = function() return fight end
			local p, n = UI.pvpPlan(cl), 0
			assert(#p == 3, cl .. " three steps"); for _, x in ipairs(p) do if x.now then n = n + 1 end; assert(#x.text < 240, cl .. " " .. x.name .. " too long: " .. #x.text); assert(f == "Felhunter" or not x.text:find("Devour", 1, true) or x.text:find("cannot take", 1, true), cl .. ": Devour without a Felhunter: " .. x.text) end
			assert(n == 1, cl .. " one step is now")
		end
	end
end
UnitAffectingCombat = function() return false end; fam = "Imp"
assert(UI.pvpPlan("ROGUE")[1].text:find("Best demon: Voidwalker", 1, true), "names the demon to bring")
local res = UI.comboFor({ { name = "M", player = true, class = "MAGE", guid = "m", level = 40, isTarget = true } }, "Imp", { level = 41 })
assert(res.plan and #res.plan == 3, "plan reaches the window")
fam = "Felhunter"; UnitAffectingCombat = function() return true end; lock = true; S.combatAt = GetTime()
assert(UI.pvpPlan("MAGE")[1].now and not UI.pvpPlan("MAGE")[2].now, "first seconds: the opener")
S.combatAt = GetTime() - 10; assert(UI.pvpPlan("MAGE")[2].now and UI.pvpPlan("MAGE")[2].name == "Then", "later: the pressure step"); lock = false
assert(UI.combatSince() == nil, "nil outside a fight")
fam = "Felhunter"; bar = { "Devour Magic", "Spell Lock" }; cast = {}; pcd = 0
-- the real window, drawn, with the fight's values hidden: gold frames that follow health, the cast's picture, the "casting" words
local function boom() error("a hidden value was used", 2) end
local function H() return setmetatable({}, { __eq = boom, __lt = boom, __le = boom, __add = boom, __sub = boom, __div = boom, __concat = boom, __len = boom, __index = boom, __tostring = boom, __call = boom }) end
issecretvalue = function(v) return type(v) == "table" and getmetatable(v) ~= nil and getmetatable(v).__concat == boom end
UnitCastingInfo = function(u) if u == "target" then return H(), H(), H(), H(), H(), false, H(), H(), H(), 5 end end
UnitHealth = function() return H() end; UnitHealthMax = function() return H() end
local kind = "MAGE"
UnitIsPlayer = function(u) return u == "target" end; UnitClass = function(u) if u == "target" then return "X", kind end return "Warlock", "WARLOCK" end
UnitAffectingCombat = function() return true end; lock = true; S.castLock, S.toolLock = { "Corruption" }, nil
for k in pairs(loc or {}) do loc[k] = nil end; loc = nil
local painted, real = 0, UI.castPaint
UI.castPaint = function(...) local r = real(...); if r then painted = painted + 1 end return r end
local function draw() S.castTex = {}; painted = 0; W.texts = {}; UI.refreshBuiltin(); S.panels["sys-combo"].dirty = true; for _, f in ipairs(W.frames) do if f.scripts.OnUpdate then pcall(f.scripts.OnUpdate, f, 1) end end; return table.concat(W.texts, "\n") end
local said2 = draw()
assert(#S.errors == 0, tostring(S.errors[1])); assert(painted >= 1, "the cast's picture is drawn: " .. painted); assert(S.castTex[17] and S.castTex[20] and S.castTex[21], "row drawn")
assert(said2:find("He is casting: Spell Lock", 1, true), "the hint says he is casting")
fam, bar = "Voidwalker", { "Sacrifice" }; draw()
local P, n = S.panels["sys-combo"], 0
for _, e in ipairs(P.hpList) do if (e.unit == "player" and e.thr == 0.40 and e.mode == "below" and not e.power) or (e.unit == "pet" and e.thr == 0.20) then n = n + 1 end end
assert(n == 2, "Sacrifice's two health frames are live: " .. n)
-- immune: wait, not "recast it"
S.lastMiss = { spell = "Corruption", key = UI.unitKey("target"), at = GetTime(), kind = "IMMUNE" }; UnitCastingInfo = function() end; fam = nil
assert(draw():find("Immune: stop spending", 1, true), "immune says wait")
io.stdout:write("tools ok\n")
