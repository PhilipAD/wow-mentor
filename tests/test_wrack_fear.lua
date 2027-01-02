-- 2 Jan 2027: Wrack is held while his own Fear is on that enemy, and comes back the moment the Fear is seen to end. Drawn window, in a
-- fight, row frozen, enemy debuffs / cast names / health hidden: a hidden value raises on any use, like the game's own.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub"); W.install()
local function boom() error("a hidden value was used", 2) end
local function H() return setmetatable({}, { __eq = boom, __lt = boom, __le = boom, __add = boom, __sub = boom, __div = boom, __mul = boom, __concat = boom, __len = boom, __index = boom, __tostring = boom, __call = boom }) end
issecretvalue = function(v) return type(v) == "table" and getmetatable(v) ~= nil and getmetatable(v).__concat == boom end
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
WoWFeedCoach = { event = function() end }
Enum = Enum or {}; Enum.SpellDiminishCategory = { Root = 0, Stun = 2, Disorient = 5 }
dofile("wowmentor/addon/WoWFeed/UI.lua"); dofile("wowmentor/addon/WoWFeed/PvPCoach.lua"); dofile("wowmentor/addon/WoWFeed/ComboCast.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local _, BUILTINS = debug.getupvalue(UI.registerBuiltin, 1)
local spec; for _, b in ipairs(BUILTINS) do if b.id == "sys-combo" then spec = b end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[]}' }; W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
local KNOWN, RANK = {}, 6213
for _, n in ipairs({ "Bane of Agony", "Corruption", "Siphon Life", "Wrack", "Drain Life", "Curse of Tongues", "Curse of Weakness", "Fear", "Shoot", "Life Tap", "Shadow Bolt", "Searing Pain" }) do KNOWN[n] = true end
C_Spell.GetSpellInfo = function(x) if x == "Fear" then return { name = x, spellID = RANK } end return KNOWN[x] and { name = x } or nil end
local T = { guid = "Player-1-A", class = "HUNTER", player = true }
UnitExists = function(u) if u == "targettarget" then return T.aim == true end return u == "target" or u == "player" end
UnitGUID = function(u) if u == "target" then return T.guid end end
UnitCanAttack = function(_, b) return b == "target" end; UnitIsDead = function() return false end
UnitName = function(u) return u == "target" and "Foe" or "Tester" end
UnitIsPlayer = function(u) return u == "target" and T.player end; UnitPlayerControlled = UnitIsPlayer
UnitClass = function(u) if u == "target" then return T.class, T.class end return "Warlock", "WARLOCK" end
UnitClassification = function() return "normal" end; UnitCreatureType = function() return "Humanoid" end
UnitIsUnit = function(a, b) return a == b end
UnitHealth = function() return H() end; UnitHealthMax = function() return 100 end
UnitLevel = function() return 42 end
UnitCastingInfo = function(u) if u == "target" and T.cast then return H(), H(), H(), H(), H(), false, H(), H(), H(), 1 end end
UnitChannelInfo = function() end
AuraUtil = { FindAuraByName = function() return nil end }          -- in a fight the game answers "not there"
InCombatLockdown = function() return true end; UnitAffectingCombat = function() return true end; W.combat = true
local function wrack()
	local data, hit, text = spec.build(), nil, {}
	local function walk(n) if type(n) ~= "table" then return end
		if n.castSlot and S.castSeq[n.castSlot] == "Wrack" and n.castSlot <= 6 then hit = n end
		if type(n.text) == "string" then text[#text + 1] = n.text end
		for _, c in ipairs(n.children or n) do walk(c) end
		for _, c in ipairs(n.kids or {}) do walk(c) end
	end
	walk(data)
	return hit, table.concat(text, "\n")
end
local HOLD = "#ff3b30"
local function held(c) return c and c.dim and not c.glow and c.badgeColor == HOLD and c.tip:find("breaks his Fear", 1, true) ~= nil end
local function dots(g) for _, n in ipairs({ "Bane of Agony", "Corruption", "Siphon Life", "Curse of Tongues", "Curse of Weakness" }) do UI.comboCast(n, g) end end
local function fresh(t) T = t; S.myDots = {}; S.lastCast, S.lastMiss, S.myCasting = nil, nil, nil; W.clock = W.clock + 60; dots(t.guid); W.clock = W.clock + 1.5 end

for _, cls in ipairs({ "HUNTER", "PALADIN", "DRUID" }) do             -- the three player rows that offer Wrack
	for _, lock in ipairs({ false, { "Bane of Agony", "Corruption", "Siphon Life", "Fear", "Wrack", "Drain Life" } }) do
		S.castLock = lock or nil
		local tag = cls .. (lock and " frozen" or " free")
		fresh({ guid = "Player-1-" .. cls, class = cls, player = true })
		local c, txt = wrack()
		assert(c and not held(c) and not txt:find("Feared: no Wrack", 1, true), tag .. ": not Feared, offered")
		UI.comboCast("Fear", T.guid); W.clock = W.clock + 1.3
		c, txt = wrack()
		assert(held(c) and c.badge == "~14" and c.hp == nil, tag .. ": Feared, held, rank 2 counts from 15: " .. tostring(c and c.badge))
		assert(txt:find("Feared: no Wrack", 1, true) and not txt:find("Wrack after your DoTs", 1, true), tag .. ": the line under the row agrees")
		W.clock = W.clock + 10; assert(held((wrack())), tag .. ": still held at 11 sec (the old 10 sec timer had run out)")
		W.clock = W.clock + 4.2; c, txt = wrack(); assert(c and not held(c) and txt:find("Wrack after your DoTs", 1, true), tag .. ": over: offered again")
	end
end
S.castLock = nil
-- gold never lands on a held Wrack
fresh({ guid = "Player-1-G", class = "HUNTER", player = true }); UI.comboCast("Fear", T.guid); W.clock = W.clock + 1
local st = UI.comboStates({ "Wrack", "Drain Life" }, T.guid); assert(st[1].state == "hold" and st[2].state == "next", "the next spell is the one after it")
local out = UI.lockedStates({ "Wrack", "Drain Life" }, { "Wrack", "Drain Life" }, st, T.guid); assert(out[1].state == "hold" and out[2].state == "next", "frozen row too")
-- broken early: he casts (name hidden)
T.cast = true; assert(not held((wrack())), "he casts: Fear is over"); T.cast = nil; assert(not held((wrack())), "and stays over")
assert(table.concat(WoWFeedDB.ui.dotLog, "\n"):find("fear over | after %d+%.%ds, seen by: he is casting"), "logged for the next check")
-- a cast still on screen as the Fear lands does not count
UI.comboCast("Fear", T.guid); T.cast = true; W.clock = W.clock + 0.3; assert(held((wrack())), "cut-off cast ignored"); T.cast = nil; W.clock = W.clock + 1; assert(held((wrack())))
-- a player keeps his target while Feared; a mob does not
T.aim = true; W.clock = W.clock + 2; wrack(); W.clock = W.clock + 1; assert(held((wrack())), "a player's target proves nothing")
fresh({ guid = "Creature-0-1-2-3-4", player = false }); UI.comboCast("Fear", T.guid); W.clock = W.clock + 2
assert(held((wrack())), "mob, no target: Feared"); T.aim = true; wrack(); assert(held((wrack())), "one look is not enough"); W.clock = W.clock + 0.6; assert(not held((wrack())), "mob has a target again: over")
-- the game's own event, plain and hidden
local function dr(info) for _, f in ipairs(W.frames) do if f.events.UNIT_SPELL_DIMINISH_CATEGORY_STATE_UPDATED and f.scripts.OnEvent then f.scripts.OnEvent(f, "UNIT_SPELL_DIMINISH_CATEGORY_STATE_UPDATED", "target", info) end end end
fresh({ guid = "Player-1-D", class = "DRUID", player = true }); UI.comboCast("Fear", T.guid); W.clock = W.clock + 1
dr(H()); dr({ category = H(), showCountdown = H(), duration = H() }); dr({ category = 2, showCountdown = true, duration = 18 }); dr({ category = 5, showCountdown = false, duration = 18 })
assert(held((wrack())), "hidden, another kind, or still running: held"); dr({ category = 5, showCountdown = true, duration = 18 }); assert(not held((wrack())), "ended")
-- resisted; another enemy; the same enemy by its second Fear
fresh({ guid = "Player-1-R", class = "PALADIN", player = true }); UI.comboCast("Fear", T.guid); UI.comboCombatText("target", "RESIST", 32); assert(not held((wrack())), "resisted: nothing to hold for")
UI.comboCast("Fear", "Player-1-Other"); W.clock = W.clock + 1; assert(not held((wrack())), "Fear on someone else does not hold it here")
UI.comboCast("Fear", T.guid); W.clock = W.clock + 1; assert(held((wrack()))); UI.comboCast("Fear", "Player-1-Other"); assert(not held((wrack())), "a second Fear frees the first")
-- already channeling: shown as casting, not as held
UI.comboCast("Fear", T.guid); W.clock = W.clock + 1; S.myCasting, S.myCastKey = "Wrack", T.guid; assert(wrack().glow == "#ffffff", "casting"); S.myCasting, S.myCastKey = nil, nil
-- length by rank
for id, n in pairs({ [5782] = 10, [6213] = 15, [6215] = 20 }) do RANK = id; assert(UI.fearFull() == n) end; RANK = nil; assert(UI.fearFull() == 10, "unknown rank")
io.stdout:write("wrack and fear ok\n")
