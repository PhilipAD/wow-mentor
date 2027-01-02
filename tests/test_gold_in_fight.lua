-- 2 Jan 2027: every gold trigger of the escape and demon row with the values hidden the way the game hides them in a fight.
-- A hidden value is a table whose use in any comparison, sum, join or lookup raises, like the real ones do for addons.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub"); W.install()
local function boom() error("a hidden value was used", 2) end
local function H(tag) return setmetatable({ tag = tag }, { __eq = boom, __lt = boom, __le = boom, __add = boom, __sub = boom, __div = boom, __mul = boom, __concat = boom, __len = boom, __index = boom, __tostring = boom, __call = boom }) end
issecretvalue = function(v) return type(v) == "table" and getmetatable(v) ~= nil and getmetatable(v).__concat == boom end
local KNOWN = { ["Will to Survive"] = true, ["Shadow Ward"] = true, Perception = true, Corruption = true, ["Shadow Bolt"] = true }
local lock, fight, pet, bar, loc, cds = true, true, "Felhunter", { "Devour Magic", "Spell Lock", "Sacrifice", "Seduction" }, {}, {}
InCombatLockdown = function() return lock end; UnitAffectingCombat = function() return fight end
C_Spell = { GetSpellInfo = function(x) if type(x) == "number" then return ({ [19244] = { name = "Spell Lock" }, [853] = { name = "Hammer of Justice" }, [118] = { name = "Polymorph" } })[x] end return KNOWN[x] and { name = x } or nil end }
C_LossOfControl = { GetActiveLossOfControlDataCount = function() return #loc end, GetActiveLossOfControlData = function(i) return loc[i] end }
GetPetActionInfo = function(i) return bar[i], nil, false, false, true, false end
GetPetActionCooldown = function() return H("s"), H("d") end
UnitCreatureFamily = function() return pet end
local T = { name = "Foe", class = "MAGE", player = true, hitsMe = false, type = "Humanoid", cast = nil, lockedOut = nil }
UnitExists = function(u) return u == "target" or u == "player" or (u == "pet" and pet ~= nil) end
UnitCanAttack = function(_, u) return u == "target" end; UnitIsDead = function() return false end; UnitName = function(u) return u == "target" and T.name or "Me" end
UnitIsPlayer = function() return T.player end; UnitIsUnit = function(a, b) return a == "targettarget" and T.hitsMe end; UnitCreatureType = function() return T.type end
UnitHealth = function() return H("hp") end; UnitHealthMax = function() return H("max") end
local bid = 1
UnitCastingInfo = function(u) if u == "target" and T.cast then return H("name"), H("text"), H("tex"), H("a"), H("b"), false, H("g"), T.lockedOut, H("id"), bid end end
UnitChannelInfo = function(u) if u == "target" and T.chan then return H("name"), H("text"), H("tex"), H("a"), H("b"), false, H("l"), H("id"), false, 0, bid end end
GetInventoryItemLink = function() return nil end
WoWFeedDB = {}; WoWFeedUI = { state = {}, comboCooldown = function(n) return cds[n] or 0 end, comboLeft = function(n) return T.dot == n and 9 or 0 end }
dofile("wowmentor/addon/WoWFeed/PvPCoach.lua"); dofile("wowmentor/addon/WoWFeed/ComboCast.lua")
local UI = WoWFeedUI
local function cell(label, combo)
	combo = combo or {}; combo.main = { unit = "target", guid = "g", class = T.player and T.class or nil, player = T.player }
	local ok, cells = pcall(UI.toolCells, combo, false); assert(ok, tostring(cells))
	for _, c in ipairs(cells) do if c.castAs == label then return c end end
end
local GOLD = "#f5c518"
-- Spell Lock: any cast of a caster, name hidden; channels too; not for melee classes; counted down from the demon's own cast
assert(not cell("Spell Lock").glow, "quiet with no cast")
T.cast = true; local c = cell("Spell Lock"); assert(c.glow == GOLD and c.castOf == "target" and c.castId == 1, "hidden cast: gold, with its picture")
T.cast, T.chan = nil, true; assert(cell("Spell Lock").glow == GOLD, "hidden channel"); T.chan = nil; T.cast = true
T.class = "WARRIOR"; assert(not cell("Spell Lock").glow, "a warrior's bandage is not worth it"); T.class = "MAGE"
T.player = false; T.class = nil; assert(cell("Spell Lock").glow == GOLD, "a mob's cast"); T.player = true; T.class = "MAGE"
for _, f in ipairs(W.frames) do if f.events.UNIT_SPELLCAST_SUCCEEDED and f.events.UNIT_PET and f.scripts.OnEvent then f.scripts.OnEvent(f, "UNIT_SPELLCAST_SUCCEEDED", "pet", nil, 19244) end end
c = cell("Spell Lock"); assert(c.dim and c.badge == "30" and not c.glow, "used: counts down though the bar hides it"); W.clock = W.clock + 31; assert(cell("Spell Lock").glow, "ready again")
-- the picture and "cannot be interrupted" go straight to the game's draw calls
local pic, fr = W.newStub("texture"), W.newStub("texture"); local got
pic.SetTexture = function(_, v) got = v end; fr.SetAlphaFromBoolean = function(_, v, a, b) fr.by = { v, a, b } end
T.lockedOut = H("no"); assert(UI.castPaint("target", pic, fr) and issecretvalue(got) and fr.by[2] == 0 and fr.by[3] == 1, "drawn from hidden values"); T.lockedOut = nil; T.cast = nil
-- Will to Survive / Devour / trinket
local function ctl(t, id, left) loc = { { locType = t, spellID = id, displayText = "x", timeRemaining = left } } end
ctl("STUN", 853, 5); assert(cell("Will to Survive").glow == GOLD and cell("Devour off you").glow == GOLD, "Hammer of Justice: both")
ctl("STUN", 853, 0.5); assert(not cell("Will to Survive").glow, "stun nearly over: keep it")
loc = { { locType = "ROOT", displayText = "Frost Nova" }, { locType = "STUN", displayText = "Kidney Shot" } }; assert(cell("Will to Survive").glow == GOLD and cell("Devour off you").glow == GOLD, "two at once: both seen")
ctl("CONFUSE", 118, 6); assert(not cell("Will to Survive").glow and cell("Devour off you").glow == GOLD, "Polymorph: Devour only")
loc = { { locType = "STUN", displayText = "Cheap Shot" } }; c = cell("Will to Survive"); assert(c.glow == "#ff3b30" and c.glowHp[1].unit == "player", "Cheap Shot: hold, gold when low")
loc = { { locType = H("t"), spellID = H("i"), displayText = H("d") } }; c = cell("Will to Survive"); assert(c.glow == GOLD and c.badge == "?" and c.tip:find("if this is a stun", 1, true), "kind hidden: says so")
loc = {}; UI.pvpTrinket = function() return 18854, true end
lock = false; assert(UI.toolLabels()[3] == "item:18854"); lock = true
ctl("CONFUSE", 118, 6); WoWFeedUI.state.ctlAt = nil; assert(not cell("item:18854").glow, "Devour is ready: that first"); W.clock = W.clock + 2; assert(cell("item:18854").glow == GOLD, "still held 2 sec later: trinket")
ctl("STUN", 1, 5); assert(not cell("item:18854").glow, "stun: Will to Survive first"); cds["Will to Survive"] = 90; assert(cell("item:18854").glow == GOLD, "stun with it on cooldown: trinket"); cds = {}
ctl("SILENCE", 1, 3); assert(not cell("item:18854").glow, "no trinket for a silence"); loc = {}
-- Shadow Ward
assert(not cell("Shadow Ward").glow, "a mage: no"); T.class = "PRIEST"; assert(cell("Shadow Ward").glow == GOLD, "a priest: all fight"); cds["Shadow Ward"] = 20; assert(not cell("Shadow Ward").glow, "on cooldown"); cds = {}
T.player = false; T.name = "Twilight Shadowmancer"; T.hitsMe = true; assert(cell("Shadow Ward").glow == GOLD, "a Shadow mob on him"); T.name = "Twilight Worg"; assert(not cell("Shadow Ward").glow, "a worg: no")
assert(cell("Shadow Ward", { others = { { name = "Twilight Ritualist x2", onMe = true } } }).glow == GOLD, "another one on him")
-- Sacrifice
pet = "Voidwalker"; c = cell("Sacrifice"); assert(not c.glow and c.glowHp[1].unit == "player" and c.glowHp[1].thr == 0.40 and c.glowHp[2].unit == "pet", "health-driven frames")
ctl("STUN", 853, 5); assert(cell("Sacrifice").glow == GOLD, "stunned"); loc = {}
assert(cell("Sacrifice", { others = { { name = "a", onMe = true }, { name = "b", onMe = true } } }).glow == GOLD, "three on him")
lock = false; assert(not cell("Sacrifice").glowHp, "never outside a fight"); lock = true
-- Seduction
pet = "Succubus"; T.player, T.class, T.hitsMe = true, "WARRIOR", true; assert(cell("Seduction").glow == GOLD, "a warrior on him, no DoT")
T.dot = "Corruption"; assert(not cell("Seduction").glow, "a DoT would break it"); T.dot = nil
T.player, T.type = false, "Beast"; assert(cell("Seduction").dim, "not a humanoid")
-- kept for checking against real fights
assert(#WoWFeedDB.goldLog >= 10 and #WoWFeedDB.ctlLog >= 5 and WoWFeedDB.castSeen.hidden >= 1, "logs kept")
-- the matchup hint
pet, T.player, T.class, T.type, T.cast = "Felhunter", true, "PRIEST", "Humanoid", true
local h = UI.pvpNow({ player = true, class = "PRIEST", unit = "target" }); assert(h and h.text:find("He is casting: Spell Lock", 1, true), "hint for a hidden cast: " .. tostring(h and h.text))
pet = "Imp"; KNOWN.Fear = true; C_SpellBook = nil; h = UI.pvpNow({ player = true, class = "PRIEST", unit = "target" })
assert(h == nil or not tostring(h.text):find("Spell Lock", 1, true), "no Felhunter: no Spell Lock")
io.stdout:write("gold ok\n")
