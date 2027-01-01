-- Combo window: the right icon sequence for each situation, an action beside every other enemy, reminders out of combat.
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
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
local KNOWN = { ["Bane of Agony"] = 1, Corruption = 1, Immolate = 1, ["Shadow Bolt"] = 1, Fear = 1, ["Curse of Weakness"] = 1, ["Curse of Tongues"] = 1, ["Amplify Curse"] = 1,
	["Drain Life"] = 1, ["Rain of Fire"] = 1, ["Demon Armor"] = 1, ["Summon Imp"] = 1, ["Create Healthstone"] = 1, ["Drain Soul"] = 1 }
C_Spell.GetSpellInfo = function(name) return KNOWN[name] and { name = name } or nil end
local function seq(r) return table.concat(r.seq, ">") end
local mob = { name = "Gnoll", guid = "a" }
local r = UI.comboFor({ mob }, "Imp")
check(r.title == "One enemy" and seq(r) == "Bane of Agony>Corruption>Drain Life", "one mob: Bane, Corruption, Drain Life as the filler (no hard-cast Shadow Bolt, no Immolate): " .. seq(r))
r = UI.comboFor({ { name = "Ogre", elite = true, guid = "e" } }, "Imp")
check(r.title == "Elite" and seq(r):find("^Amplify Curse>Bane of Agony>Curse of Weakness"), "elite opens with Amplify Curse, Bane, a curse: " .. seq(r))
r = UI.comboFor({ mob, { name = "Gnoll Two", guid = "b", onMe = true } }, "Imp")
check(r.title == "2 enemies" and r.others[1].action == "Fear" and r.others[1].name == "Gnoll Two", "two: Fear on the second")
r = UI.comboFor({ mob, { name = "B", guid = "b" }, { name = "C", guid = "c", onPet = true } }, "Imp")
check(r.title == "3 enemies" and r.others[1].action == "Fear" and r.others[2].action == "Bane of Agony" and r.others[2].onPet, "three: one Fear, Bane of Agony first on the rest")
r = UI.comboFor({ mob, { name = "B", guid = "b" }, { name = "C", guid = "c" }, { name = "D", guid = "d" } }, "Imp")
check(r.title:find("too many", 1, true), "four: says too many")
r = UI.comboFor({ { name = "Xakras", player = true, class = "MAGE", guid = "p" } }, "Imp")
KNOWN["Searing Pain"] = 1
r = UI.comboFor({ { name = "Xakras", player = true, class = "MAGE", guid = "p" } }, "Imp")
check(r.title == "Player: Mage" and seq(r) == "Amplify Curse>Bane of Agony>Corruption>Curse of Tongues>Searing Pain>Fear" and r.note:find("Counterspell", 1, true), "mage: instants, bait, then Fear: " .. seq(r))
check(not seq(r):find("Shadow Bolt", 1, true), "never Shadow Bolt into a class with an interrupt")
KNOWN["Will to Survive"] = 1
r = UI.comboFor({ { name = "Tax", player = true, class = "ROGUE", guid = "q" } }, "Imp")
check(r.seq[1] == "Will to Survive" and r.seq[2] == "Fear", "rogue: break the stun, then Fear: " .. seq(r))
for cls in pairs({ MAGE = 1, PRIEST = 1, WARLOCK = 1, SHAMAN = 1, DRUID = 1, HUNTER = 1, ROGUE = 1, WARRIOR = 1, PALADIN = 1 }) do
	local c = UI.comboFor({ { name = "X", player = true, class = cls, guid = cls } }, "Imp")
	check(c and #c.seq >= 3 and c.note and #c.note > 10, "every class has a row and a reason: " .. cls)
	check(not (seq(c):find("Recklessness", 1, true) and seq(c):find("Fear", 1, true)), "Recklessness is never in a row with Fear: " .. cls)
end
r = UI.comboFor({ { name = "Big", player = true, class = "MAGE", guid = "s", level = 35 } }, "Imp", { level = 28 })
check(r.title:find("Stronger player", 1, true) and r.seq[1] == "Fear", "a player 5 or more above him: escape")
r = UI.comboFor({ { name = "A", player = true, class = "MAGE", guid = "s1" }, { name = "B", player = true, class = "ROGUE", guid = "s2" } }, "Imp", { level = 28 })
check(r.title == "2 players" and #r.others == 0 and r.players[2].action == "Fear" and r.players[2].name == "B", "two players: Fear one, both have a face")
-- enemy players in view who have not started anything: the matchup row is up already and every one has a face to click
r = UI.comboFor({ { name = "Idle Mage", player = true, class = "MAGE", guid = "i1", idle = true, level = 28 } }, "Imp", { level = 28 })
check(r and r.title == "Player nearby: Mage" and seq(r):find("Fear", 1, true) and #r.players == 1 and r.players[1].idle and r.now == nil, "a player in view with no target: row ready")
r = UI.comboFor({ { name = "I1", player = true, class = "MAGE", guid = "i1", idle = true }, { name = "I2", player = true, class = "ROGUE", guid = "i2", idle = true } }, "Imp", { level = 28 })
check(r.title == "2 players nearby" and #r.players == 2, "two watching players: " .. r.title)
r = UI.comboFor({ { name = "Gnoll", guid = "a", isTarget = true }, { name = "Lurker", player = true, class = "ROGUE", guid = "i3", idle = true } }, "Imp", { level = 28 })
check(r.title == "One enemy" and #r.others == 0 and #r.players == 1 and r.players[1].name == "Lurker", "a watching player does not change the mob row but is listed: " .. r.title)
WarlordsForeverCharDB = { players = { x = { name = "Lurker", deaths = 2, kills = 1 } } }
r = UI.comboFor({ { name = "Lurker", player = true, class = "ROGUE", guid = "i3", idle = true } }, "Imp", { level = 28 })
check(r.players[1].history and r.players[1].history.deaths == 2 and r.players[1].history.kills == 1, "history from the PvP addon")
WarlordsForeverCharDB = nil
r = UI.comboFor({ { name = "Fang", playerPet = true, guid = "pp", idle = true } }, "Imp", { level = 28 })
check(r and r.title == "Enemy pet in view" and r.note:find("owner is close", 1, true), "an enemy player's pet alone is a warning")
r = UI.comboFor({ { name = "Gnoll", guid = "a", isTarget = true }, { name = "Fang", playerPet = true, guid = "pp", idle = true } }, "Imp", { level = 28 })
check(r.title == "One enemy" and #r.pets == 1, "a pet in view does not change the mob row")
-- the nameplate settings are kept at their widest out of combat
do
	local cv = { nameplateShowEnemies = "1", nameplateShowAll = "0", nameplateMaxDistance = "20", nameplateShowEnemyPets = "0" }
	local oldG, oldS = GetCVar, SetCVar
	GetCVar = function(k) return cv[k] end
	SetCVar = function(k, v) if k == "nameplateMaxDistance" and tonumber(v) > 41 then return end; cv[k] = v end
	local fx = UI.radarRange()
	check(cv.nameplateShowAll == "1" and cv.nameplateShowEnemyPets == "1" and cv.nameplateMaxDistance == "41" and #fx == 3, "range: always show, pets, and the most the client allows: " .. tostring(cv.nameplateMaxDistance))
	check(#UI.radarRange() == 0, "nothing to fix the second time")
	GetCVar, SetCVar = oldG, oldS
end
r = UI.comboFor({ { name = "Wolf", guid = "lv", level = 31 } }, "Imp", { level = 28 })
check(r.title == "Strong enemy", "a mob 3 above him gets the long-fight row")
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 0 })
check(r.seq[#r.seq] == "Drain Soul", "no shard: finish with Drain Soul")
-- the row keeps its order; each icon says whether it is up, cooling down, being cast or the one to press next
AuraUtil = { FindAuraByName = function(name) if name == "Bane of Agony" or name == "Corruption" then return name, nil, nil, nil, 24, GetTime() + 12 end end }
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 3 })
check(seq(r) == "Bane of Agony>Corruption>Drain Life", "the row keeps its order: " .. seq(r))
check(r.states[1].state == "up" and math.abs(r.states[1].left - 12) < 0.5 and r.states[2].state == "up" and r.states[3].state == "next", "applied DoTs are marked up with seconds left, the next one is marked: " .. r.states[1].state .. "," .. r.states[3].state)
AuraUtil = { FindAuraByName = function(name) return name, nil, nil, nil, 24, GetTime() + 2 end }
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 3 })
check(r.states[1].state == "up", "a DoT stays ticked until it falls off, also in its last seconds: " .. r.states[1].state)
AuraUtil = { FindAuraByName = function(name) return nil end }
S.myDots, S.myCds = {}, {}
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 3 })
check(r.states[1].state == "next", "fallen off: it is the next press again")
AuraUtil = nil
-- auras hidden (as in combat here): his own casts are remembered per enemy
S.myDots, S.myCds = {}, {}
UI.comboCast("Corruption", "a")
UI.comboCast("Curse of Weakness", "a"); UI.comboCast("Curse of Tongues", "a")
UI.comboCast("Amplify Curse", "a")
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 3 })
check(r.states[2].state == "up" and r.states[2].est == true and r.states[1].state == "next", "remembered cast marks Corruption up (estimate), Bane is next")
check(UI.comboLeft("Curse of Weakness", "a") == 0 and UI.comboLeft("Curse of Tongues", "a") > 25, "a new curse replaces the old one")
check(UI.comboLeft("Corruption", "other") == 0, "another enemy has nothing on him")
check(UI.comboCooldown("Amplify Curse") > 170 and UI.comboCooldown("Corruption") == 0, "cooldown remembered from his cast")
r = UI.comboFor({ { name = "Ogre", elite = true, guid = "a" } }, "Imp", { level = 28 })
check(r.seq[1] == "Bane of Agony" and r.states[1].state == "next" and not seq(r):find("Amplify", 1, true), "Amplify Curse on cooldown gives its place back: " .. seq(r))
S.myCasting = "Drain Life"
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 3 })
check(r.states[3].state == "casting" and r.states[1].state == "ready" and r.states[2].state == "up", "while casting, that icon is lit and nothing else says press")
-- a spell already on him is ticked and shows its seconds; the state reaches the drawn cell
UI.comboCast("Corruption", "n:target")
r = UI.comboFor({ { name = "Enemy", guid = "n:target", isTarget = true, unit = "target" } }, "Imp", { level = 28, shards = 3 })
check(r.states[2].state == "up", "id and name hidden (dungeon): the cast is still remembered for the target")
-- the game answers "not there" for a ticking DoT when it hides auras: the tick must stay
AuraUtil = { FindAuraByName = function() return nil end }
S.myDots["n:target"].Corruption.at = GetTime() - 5
check(UI.comboLeft("Corruption", "n:target", "target") > 10, "a hidden aura does not remove the tick")
-- once the game has shown the aura, its disappearance is real out of combat, after a full second (1 Jan 2027)
AuraUtil = { FindAuraByName = function(name) return name, nil, nil, nil, 18, GetTime() + 9 end }
check(math.abs(UI.comboLeft("Corruption", "n:target", "target") - 9) < 0.5 and S.myDots["n:target"].Corruption.seen, "a visible aura gives its real time")
AuraUtil = { FindAuraByName = function() return nil end }
UI.comboLeft("Corruption", "n:target", "target"); W.clock = W.clock + 1.1
check(UI.comboLeft("Corruption", "n:target", "target") == 0, "seen before, gone now: it ended")
AuraUtil = nil
-- a DoT put on a mob stays on that mob's row after he targets something else
UI.comboCast("Corruption", "mobB")
r = UI.comboFor({ mob, { name = "Other", guid = "mobB", unit = "nameplate2", onMe = true } }, "Imp", { level = 28 })
local bs = r.others[1]
local ci
for i, nme in ipairs(bs.seq) do if nme == "Corruption" then ci = i end end
check(ci and bs.states[ci].state == "up" and bs.states[ci == 1 and 2 or 1].state == "ready", "the other enemy's row shows Corruption ticked without targeting it: " .. tostring(ci and bs.states[ci].state))
-- casting Immolate on a second enemy does not hide the first enemy's Immolate timer
S.myDots, S.myCds = {}, {}
UI.comboCast("Immolate", "mobA")
S.myCasting, S.myCastKey = "Immolate", "mobB"
local sa = UI.comboStates({ "Corruption", "Immolate" }, "mobA", "nameplate1")
local sb = UI.comboStates({ "Corruption", "Immolate" }, "mobB", "nameplate2")
check(sa[2].state == "up" and sb[2].state == "casting", "the cast shows on the enemy it is going to, the other keeps its timer: " .. sa[2].state .. "," .. sb[2].state)
S.myCastKey = nil
S.myCasting = nil; S.myDots, S.myCds = {}, {}
AuraUtil = nil
-- reacting to the enemy: casting -> Fear now; an immunity -> the warning, and Fear leaves the row
r = UI.comboFor({ { name = "Shaman", guid = "c1", casting = "Healing Wave" } }, "Imp", { level = 28, shards = 3 })
check(r.now and r.now.spell == "Fear" and r.now.text == "Healing (Healing Wave): Fear now", "a cast is answered with Fear")
AuraUtil = { FindAuraByName = function(name, unit, filter) if name == "Berserker Rage" and filter == "HELPFUL" then return name end end }
r = UI.comboFor({ { name = "War", player = true, class = "WARRIOR", guid = "w1", unit = "target" } }, "Imp", { level = 28, shards = 3 })
check(r.now and r.now.immune == "Berserker Rage" and not seq(r):find("Fear", 1, true), "Berserker Rage: warned, and Fear is out of the row: " .. seq(r))
AuraUtil = nil
-- an enemy on a party member is listed with whom it is on
r = UI.comboFor({ mob, { name = "Add", guid = "pa", onParty = "Healer" } }, "Imp", { level = 28, shards = 3 })
check(r.others[1].onParty == "Healer", "enemy on a party member is shown")
-- a row sent by the mentor replaces the built-in one, and unknown spells in it are still dropped
S.combos = { one = { seq = { "Corruption", "Bane of Agony", "Wrack", "Shadow Bolt" }, note = "From your fights: 14% faster over 22 fights." } }
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 3 })
check(seq(r) == "Bane of Agony>Corruption>Drain Life" and r.tuned and r.note:find("14%% faster"), "tuned row, its hard-cast Shadow Bolt becomes Drain Life: " .. seq(r))
S.combos = { ["pvp:MAGE"] = { seq = { "Corruption", "Shadow Bolt" }, note = "n" } }
check(table.concat(UI.pveFiller({ "Corruption", "Shadow Bolt" }, "pvp:MAGE"), ">") == "Corruption>Shadow Bolt", "player rows keep their own filler")
-- Shadow Trance (Nightfall) up: an instant Shadow Bolt goes first
S.combos = {}
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 3, trance = true })
check(seq(r):find("^Bane of Agony>Corruption>Shadow Bolt") and r.note:find("Shadow Trance", 1, true), "Shadow Trance: Shadow Bolt right after the instant DoTs: " .. seq(r))
S.combos = {}
KNOWN.Seduction = 1
r = UI.comboFor({ mob, { name = "Bandit", guid = "h", humanoid = true }, { name = "Wolf", guid = "w" } }, "Succubus")
check(r.others[1].action == "Seduction" and r.others[2].action == "Bane of Agony", "Succubus with Seduction: seduce the humanoid")
r = UI.comboFor({ mob, { name = "Wolf", guid = "w" } }, "Succubus")
check(r.others[1].action ~= "Seduction", "Seduction is never suggested on a beast")
KNOWN["Curse of Tongues"] = nil
r = UI.comboFor({ { name = "Xakras", player = true, class = "MAGE", guid = "p" } }, "Imp")
check(not seq(r):find("Tongues", 1, true), "a spell he does not know is left out")
check(UI.comboFor({}, "Imp") == nil, "nothing engaged: no combo")
-- which spell is going on which enemy: while casting, and for a moment after it lands
do
	S.myCasting, S.myCastKey, S.lastCast = "Corruption", "mobA", nil
	local sp, ph = UI.castOn("mobA")
	check(sp == "Corruption" and ph == "casting", "casting on the enemy it was aimed at")
	check(UI.castOn("mobB") == nil and UI.castOn(nil) == nil, "no other enemy, and nothing without a key")
	S.myCasting = nil
	UI.comboCast("Shadow Bolt", "mobB")
	sp, ph = UI.castOn("mobB")
	check(sp == "Shadow Bolt" and ph == "landed", "just landed on mobB")
	check(UI.castOn("mobA") == nil, "and not on mobA")
	W.advance(1.5)
	check(UI.castOn("mobB") == nil, "the mark fades after a moment")
	UI.comboCast("Demon Armor", nil)
	check(S.lastCast.spell == "Shadow Bolt", "a cast with no enemy does not move the mark")
	-- target switched mid-cast: the mark stays on the enemy it was aimed at
	S.myCasting, S.myCastKey = "Immolate", "mobA"
	check(select(1, UI.castOn("mobA")) == "Immolate" and UI.castOn("mobB") == nil, "stays on the original enemy after a target switch")
	S.myCasting, S.myCastKey, S.lastCast = nil, nil, nil
end
-- under-used spells come into the row when the fight is right for them
do
	local saved = {}
	for _, k in ipairs({ "Siphon Life", "Curse of the Elements", "Amplify Curse", "Rain of Fire", "Curse of Weakness", "Hellfire" }) do saved[k] = KNOWN[k]; KNOWN[k] = 1 end
	S.combos = {}
	-- a pack of four held by the tank in a dungeon: Rain of Fire on the pack, Elements as the curse, no Fear
	local pk = { { name = "Naga", guid = "q0", isTarget = true, unit = "target" } }
	for i = 1, 3 do pk[#pk + 1] = { name = "Naga", guid = "q" .. i, unit = "nameplate" .. i, partyOn = "Tank" } end
	local g = UI.comboFor(pk, "Imp", { level = 30, group = 4, instance = true })
	local sq = table.concat(g.seq, ">")
	check(g.rof and sq:find("Rain of Fire", 1, true) and sq:find("Curse of the Elements", 1, true) and not sq:find("Fear", 1, true) and #g.seq <= 6, "dungeon pack: Rain of Fire and Elements: " .. sq)
	check(g.note:find("Rain of Fire on the pack", 1, true), "the note says when")
	check(sq:find("Hellfire", 1, true) or #g.seq == 6, "dungeon pack held by the tank: Hellfire offered: " .. sq)
	local ow = UI.comboFor(pk, "Imp", { level = 30, group = 4 })
	check(not table.concat(ow.seq, ">"):find("Hellfire", 1, true), "never Hellfire in an open-world group")
	-- alone against one normal mob: none of the pack spells
	g = UI.comboFor({ { name = "Wolf", guid = "w1" } }, "Imp", { level = 30 })
	sq = table.concat(g.seq, ">")
	check(not sq:find("Rain of Fire", 1, true) and not sq:find("Amplify", 1, true) and not sq:find("Siphon", 1, true), "one normal mob: no pack or long-fight spells: " .. sq)
	-- an elite: Amplify Curse first, a curse, Siphon Life
	g = UI.comboFor({ { name = "Ogre", guid = "o1", elite = true } }, "Imp", { level = 30 })
	sq = table.concat(g.seq, ">")
	check(g.seq[1] == "Amplify Curse" and sq:find("Curse of ", 1, true) and sq:find("Siphon Life", 1, true), "elite: amplify, a curse, siphon: " .. sq)
	-- alone with three on him: Hellfire is offered
	g = UI.comboFor({ { name = "A", guid = "h1", onMe = true }, { name = "B", guid = "h2", onMe = true }, { name = "C", guid = "h3", onMe = true } }, "Imp", { level = 30 })
	sq = table.concat(g.seq, ">")
	check(g.rof and (sq:find("Hellfire", 1, true) or #g.seq == 6), "alone with three: Rain of Fire, Hellfire when there is room: " .. sq)
	-- a fight that ends in seconds: nothing extra
	S.combos = { ttk = { names = { Naga = 6 }, default = 15 } }
	g = UI.comboFor(pk, "Imp", { level = 30, group = 4, instance = true })
	check(not table.concat(g.seq, ">"):find("Rain of Fire", 1, true), "a pack that dies in seconds: no Rain of Fire: " .. table.concat(g.seq, ">"))
	S.combos = {}
	for k, v in pairs(saved) do KNOWN[k] = v end
end
-- the party's fight counts: idle from the first pull by anyone
do
	local oldU, oldE = UnitAffectingCombat, UnitExists
	UnitExists = function(u) return u == "party1" end
	UnitAffectingCombat = function(u) return u == "party1" end
	check(UI.groupInCombat() == true, "a party member fighting counts")
	local oldR = UnitInRange
	UnitInRange = function() return false end
	check(UI.groupInCombat() == false, "but not one far away")
	UnitInRange = oldR
	UnitAffectingCombat, UnitExists = oldU, oldE
end
-- the idle warning: nothing cast for 3 seconds in a fight
do
	local I = UI.idleSeconds
	check(I(110, 100, 90, false, false, true, false, false) == 10, "10 seconds since the last cast in a fight")
	check(I(102, 100, 90, false, false, true, false, false) == nil, "2 seconds is not idle")
	check(I(103.5, 100, 90, false, false, true, false, false) == 3, "3 seconds is")
	check(I(110, 100, 90, true, false, true, false, false) == nil, "mid cast is not idle")
	check(I(110, 100, 90, false, false, false, false, false) == nil, "out of combat never")
	check(I(110, 100, 90, false, false, true, true, false) == nil, "stunned or feared: not his fault")
	check(I(104, 100, 90, false, true, true, false, false) == nil and I(106, 100, 90, false, true, true, false, false) == 6, "moving: allowed 5 seconds")
	check(I(100, nil, 95, false, false, true, false, false) == 5, "no cast since the pull: counted from the pull")
	check(I(103, 100, 90, false, false, true, false, false, 2) == 3 and I(101, 100, 90, false, false, true, false, false, 2) == nil, "his own threshold")
end
-- the enemy board: which row each enemy nameplate gets
do
	local slotOf = {}
	local rows = UI.boardAssign(slotOf, { [3] = { name = "A" }, [17] = { name = "B" } }, true)
	check(rows[1].name == "A" and rows[2].name == "B", "between fights enemies fill the rows from the top")
	rows = UI.boardAssign(slotOf, { [3] = { name = "A" }, [17] = { name = "B" }, [25] = { name = "C" } }, false)
	check(slotOf[3] == 1 and slotOf[17] == 2 and slotOf[25] == 5 and rows[5].name == "C", "a newcomer mid-fight takes the row where its button waits (25 -> row 5): " .. tostring(slotOf[25]))
	rows = UI.boardAssign(slotOf, { [3] = { name = "A" }, [17] = { name = "B" }, [25] = { name = "C" }, [5] = { name = "D" } }, false)
	check(slotOf[5] ~= 5 and slotOf[5] == 3, "its waiting row is taken: the first free row instead: " .. tostring(slotOf[5]))
	local s3 = {}
	UI.boardAssign(s3, { [9] = { name = "P" } }, false, { [9] = 0 })
	check(s3[9] == 1, "a button parked away: the enemy still gets the first free row (shown, not clickable): " .. tostring(s3[9]))
	local s2 = {}
	UI.boardAssign(s2, { [8] = { name = "N" } }, false, { [8] = 4 })
	check(s2[8] == 4, "the waiting row is wherever its button was last put: " .. tostring(s2[8]))
	rows = UI.boardAssign(slotOf, { [17] = { name = "B" } }, false)
	check(slotOf[3] == nil and slotOf[17] == 2 and rows[2].name == "B" and rows[1] == nil, "a dead enemy frees its row, the others stay where they are")
end
-- in a group the pack is the tank's: only what is on him decides the row, same-named mobs fold, the list is short, no Fear in a dungeon
do
	local pack = { { name = "Naga", guid = "g0", isTarget = true, elite = true } }
	for i = 1, 6 do pack[#pack + 1] = { name = (i <= 4) and "Naga" or "Priestess", guid = "g" .. i, unit = "nameplate" .. i, partyOn = "Tank", elite = true } end
	local g = UI.comboFor(pack, "Imp", { level = 28, group = 4, instance = true })
	check(g.title == "Elite" and not g.title:find("too many", 1, true), "six mobs on the tank are not 'too many on you': " .. g.title)
	check(#g.others == 6 and g.others[1].name == "Naga" and #g.others[1].seq == 3, "seven fit: one row each, each with its own DoT icons: " .. #g.others .. " " .. tostring(g.others[1] and g.others[1].name))
	local big = { pack[1] }
	for i = 1, 9 do big[#big + 1] = { name = (i <= 6) and "Naga" or "Priestess", guid = "b" .. i, unit = "nameplate" .. i, partyOn = "Tank", elite = true } end
	local gb = UI.comboFor(big, "Imp", { level = 28, group = 4, instance = true })
	check(#gb.others == 2 and gb.others[1].name == "Naga x6" and gb.others[2].name == "Priestess x3", "too many to show: same-named ones share a row: " .. #gb.others)
	check(not table.concat(g.seq, ">"):find("Fear", 1, true) and g.others[1].seq[1] ~= "Fear", "no Fear in a dungeon")
	pack[3].onMe = true
	g = UI.comboFor(pack, "Imp", { level = 28, group = 4, instance = true })
	check(g.title == "2 enemies" and g.note:find("run to the tank", 1, true) and g.others[1].onMe, "one on him in a dungeon: go to the tank: " .. g.title)
	-- focus fire: the more party members on his target, the shorter the row, down to direct damage only
	S.combos = { ttk = { names = { Naga = 20 }, default = 15 } }
	local secs, len, from = UI.comboPredict({ name = "Naga", focus = 4 }, 1, { level = 28, group = 4 })
	check(secs == 5 and len == "burst" and from:find("4 with you", 1, true), "four friends on a 20 sec mob: burst: " .. secs .. " " .. len)
	g = UI.comboFor({ { name = "Naga", guid = "f1", isTarget = true, focus = 4 } }, "Imp", { level = 28, group = 4, instance = true })
	check(g.seq[1] == "Shadow Bolt" and not table.concat(g.seq, ">"):find("Corruption", 1, true) and g.note:find("no DoTs", 1, true), "burst row is direct damage only: " .. table.concat(g.seq, ">"))
	secs, len = UI.comboPredict({ name = "Naga", focus = 0 }, 1, { level = 28, group = 4 })
	check(secs == 20 and len == "normal", "in a group but nobody else on it: his own kill time")
	secs, len = UI.comboPredict({ name = "Naga", focus = 1 }, 1, { level = 28, group = 4 })
	check(len == "normal" and secs == 11, "one friend on it: DoTs still pay: " .. secs)
	S.combos = {}
	local many = { mob }
	for i = 1, 12 do many[#many + 1] = { name = "Mob" .. i, guid = "m" .. i, onMe = true } end
	g = UI.comboFor(many, "Imp", { level = 28 })
	check(#g.others == 6 and g.more == 6, "alone: the list stops at six more rows and counts the rest: " .. #g.others .. " " .. tostring(g.more))
end
-- every other enemy has his own small row and a picture; one a party member is hitting says so
r = UI.comboFor({ mob, { name = "Add", guid = "ad", unit = "nameplate3", onMe = true }, { name = "Tanked", guid = "tk", unit = "party1target", partyOn = "Bob" } }, "Imp", { level = 28 })
check(r.main and r.main.name == "Gnoll" and #r.others == 2, "main picture and two other rows")
check(r.others[1].seq[1] == "Fear" and r.others[1].seq[2] == "Bane of Agony" and r.others[1].unit == "nameplate3" and r.others[1].states[1].state == "ready", "the second enemy: Fear then Corruption, no gold frame")
check(r.others[2].seq[1] == "Bane of Agony" and r.others[2].partyOn == "Bob", "the one a party member is on: DoTs, and it says who is on it")
-- the row is sized to how long the fight will last
S.combos = { ttk = { names = { ["Sickly Deer"] = 6, ["Stone Giant"] = 40 }, default = 15 } }
local secs, len, from = UI.comboPredict({ name = "Sickly Deer" }, 1, { level = 28 })
check(secs == 6 and len == "short" and from == "your kills", "a mob he kills in 6 sec is a short fight")
r = UI.comboFor({ { name = "Sickly Deer", guid = "sd" } }, "Imp", { level = 28 })
check(seq(r) == "Corruption" and r.note:find("Short fight", 1, true), "short fight: Corruption, then the wand (Shoot is unknown in this test): " .. seq(r))
r = UI.comboFor({ { name = "Stone Giant", guid = "sg" } }, "Imp", { level = 28 })
check(r.seq[1] == "Amplify Curse" and r.predict.len == "long", "a mob that takes him 40 sec gets the long-fight row: " .. seq(r))
r = UI.comboFor({ { name = "Unknown Boar", guid = "ub" } }, "Imp", { level = 28 })
check(r.predict.secs == 15 and r.predict.from == "your average" and seq(r):find("^Bane of Agony>Corruption"), "an unknown mob uses his average: normal row")
S.combos.ttk.default = 40
r = UI.comboFor({ { name = "Unknown Boar", guid = "ub" } }, "Imp", { level = 28 })
check(seq(r):find("^Bane of Agony>Corruption") and not r.predict.sure, "his average alone never changes the row, even when it is long: " .. seq(r))
S.combos.ttk.default = 15
secs, len = UI.comboPredict({ name = "Unknown Ogre", elite = true }, 1, { level = 28 })
check(secs == 45 and len == "long", "an elite he never fought: three times his average")
secs, len, from = UI.comboPredict({ name = "Unknown Ogre", elite = true }, 1, { level = 28, group = 4 })
check(secs == 11 and from == "group of 5", "with four friends on it the same elite dies fast: " .. secs)
r = UI.comboFor({ { name = "Dungeon Trash", guid = "dt", elite = true } }, "Imp", { level = 28, group = 4 })
check(r.predict.len == "normal" and r.title == "Elite", "group elite: " .. r.predict.len)
secs, len, from = UI.comboPredict({ name = "X", player = true }, 1, { level = 28 })
check(len == "long" and from == "player", "a player is a long fight")
S.combos = {}
-- reactions to what the enemy is casting
local nowr = UI.comboNow({ unit = "target", casting = "Healing Touch" })
check(nowr and nowr.spell == "Fear" and nowr.text:find("Healing", 1, true), "a heal: Fear now")
nowr = UI.comboNow({ unit = "target", casting = "Polymorph" })
check(nowr and nowr.spell == nil and nowr.text:find("DoTs keep ticking", 1, true), "Polymorph: a note, not a Fear that cannot land in time")
nowr = UI.comboNow({ unit = "target", casting = "Some Unknown Spell" })
check(nowr and nowr.spell == "Fear", "an unknown cast still gets Fear")
S.combos = { one = { seq = { "Corruption", "Bane of Agony", "Immolate" }, note = "Trial 1 of 6: open this way so it can be measured." } }
r = UI.comboFor({ mob }, "Imp", { level = 28, shards = 3 })
check(r.tuned == "trial" and r.seq[1] == "Bane of Agony" and r.seq[2] == "Corruption", "a trial row is marked as a trial")
S.combos = {}
-- reminders out of combat
GetItemCount = function() return 0 end
C_Item = C_Item or {}; C_Item.GetItemCount = GetItemCount
local rem = UI.comboReminders()
local txt = ""
for _, x in ipairs(rem) do txt = txt .. x.text .. "|" end
check(txt:find("Buff: Demon Armor", 1, true) and txt:find("Summon your demon", 1, true) and txt:find("Healthstone: needs a Soul Shard", 1, true) and txt:find("No Soul Shard", 1, true), "reminders: " .. txt)
for i = 1, 30 do W.advance(0.1); W.runDriver(0.1) end
local P = S.panels["sys-combo"]
check(P and P.data and P.data.title == "Before you pull" and #S.errors == 0, "reminder panel shows out of combat: " .. table.concat(S.errors, " | "))
-- between pulls: the drink prompt and where he stood in the last group fight
S.lastRank = { rank = 3, of = 5, dps = 35.4, best = 57.1, bestName = "Jack", idle = 6, at = GetTime() }
S.comboDue = 0
for i = 1, 30 do W.advance(0.1); W.runDriver(0.1) end
local PP = S.panels["sys-combo"]
local tx = ""
for _, c in ipairs(PP.data.children) do tx = tx .. (c.text or "") .. "|" end
check(tx:find("Drink to full before the pull", 1, true) and tx:find("Last fight: #3 of 5, 35.4 DPS", 1, true) and tx:find("best: Jack 57.1", 1, true) and tx:find("idle 6s", 1, true), "between pulls: " .. tx)
check(#S.errors == 0, "no errors: " .. table.concat(S.errors, " | "))
-- rolling gap to the best player, over the last fights
S.rankHist = { { rank = 2, dps = 80, best = 96 }, { rank = 1, dps = 90, best = 85 }, { rank = 3, dps = 70, best = 100 } }
S.comboDue = 0
for i = 1, 30 do W.advance(0.1); W.runDriver(0.1) end
tx = ""
for _, c in ipairs(S.panels["sys-combo"].data.children) do tx = tx .. (c.text or "") .. "|" end
check(tx:find("Last 3 fights: you 80 DPS, best 94 (gap 14). You led 1.", 1, true), "rolling gap line: " .. tx)
-- a death shows who and what, between pulls
S.deathNote = { text = "Died to Frostbane-Joey (Cheap Shot 100)", at = GetTime() }
S.comboDue = 0
for i = 1, 30 do W.advance(0.1); W.runDriver(0.1) end
tx = ""
for _, c in ipairs(S.panels["sys-combo"].data.children) do tx = tx .. (c.text or "") .. "|" end
check(tx:find("Died to Frostbane-Joey", 1, true), "death line shows between pulls: " .. tx)
-- a live fight: the idle meter, the stats line, the next-enemy cue and the bars are all there, and nothing errors
do
	local oldT, oldF, oldC = UI.comboThreats, UI.comboFor, UnitAffectingCombat
	UI.comboThreats = function() return { { name = "Mob", guid = "m1", unit = "target", isTarget = true } } end
	UI.comboFor = function()
		return { title = "Two enemies", seq = { "Bane of Agony", "Corruption", "Immolate" }, note = "n", predict = { secs = 30, len = "long", sure = true, from = "your kills" },
			states = { { state = "up", left = 3 }, { state = "ready" }, { state = "next" } }, main = { unit = "target", name = "Mob", guid = "m1" },
			others = { { name = "Second x2", action = "Bane of Agony", seq = { "Bane of Agony" }, states = { { state = "ready" } } } }, players = {}, pets = {} }
	end
	UnitAffectingCombat = function() return true end
	S.combatAt, S.lastCastAt, S.fightCasts, S.fightIdle = GetTime() - 30, GetTime() - 2.5, 20, 6
	S.comboDue = 0
	for i = 1, 30 do W.advance(0.1); W.runDriver(0.1) end
	local kinds, txt2 = {}, ""
	for _, c in ipairs(S.panels["sys-combo"].data.children) do kinds[c.type] = (kinds[c.type] or 0) + 1; txt2 = txt2 .. (c.text or "") .. "|" end
	check((kinds.meter or 0) == 1 and (kinds.hpbar or 0) >= 3, "idle meter and the three bars are in the live window")
	check(txt2:find("idle ", 1, true) and txt2:find("casts/min", 1, true), "the fight line: " .. txt2)
	local hasNext = false
	for _, c in ipairs(S.panels["sys-combo"].data.children) do if c.type == "icon" and c.text and c.text:find("Next: Bane of Agony on Second", 1, true) then hasNext = true end end
	check(hasNext, "the next enemy's DoT is offered")
	check(#S.errors == 0, "no errors in the live fight: " .. table.concat(S.errors, " | "))
	UI.comboThreats, UI.comboFor, UnitAffectingCombat = oldT, oldF, oldC
	S.combatAt, S.lastCastAt = nil, nil
end
-- after-fight line does not fail
check(pcall(UI.fightLine, { casts = 20, secs = 40, idle = 8, at = GetTime(), gap = 5, gapAt = 12 }), "fightLine runs")
check(#S.errors == 0, "no errors after the new lines: " .. table.concat(S.errors, " | "))
-- which curse goes on which enemy
do
	local known = function() return true end
	local function pick(o, ctx) ctx.known = ctx.known or known; local c = UI.pickCurse(o, ctx); return c end
	check(pick({ name = "Scarlet Diviner", casting = "Heal" }, { grouped = true, long = true, n = 1 }) == "Curse of Tongues", "a casting mob gets Tongues")
	check(pick({ name = "Scarlet Gallant", npcClass = "WARRIOR", onMe = true }, { grouped = false, long = false, n = 1 }) == "Curse of Weakness", "a warrior hitting him gets Weakness")
	check(pick({ name = "Boss", elite = true }, { grouped = true, long = true, n = 1, physical = 3, casters = 0, fear = false }) == "Curse of Recklessness", "an elite with a physical party gets Recklessness")
	check(pick({ name = "Boss", elite = true }, { grouped = true, long = true, n = 1, physical = 3, casters = 0, fear = true }) == "Curse of the Elements", "no Recklessness when Fear is in the row")
	check(pick({ name = "Mob" }, { grouped = true, long = true, n = 1, physical = 1, casters = 2 }) == "Curse of the Elements", "casters in the party: Elements")
	check(pick({ name = "Mob", casting = "Heal" }, { grouped = true, long = true, short = true, n = 1 }) == nil, "no curse on something that dies in seconds")
	check(pick({ name = "Mob" }, { grouped = true, long = true, n = 1, known = function(nm) return nm ~= "Curse of the Elements" end }) == nil, "a curse he does not know is never chosen")
end
-- a resisted / missed DoT is not "on the target": the miss text on the enemy he cast at undoes the cast, and his recast clears it
do
	S.myDots, S.myCds = {}, {}
	local oldKey = UI.unitKey
	UI.unitKey = function(u) return u == "target" and "mobM" or ("other:" .. tostring(u)) end
	UI.comboCast("Corruption", "mobM")
	check(UI.comboLeft("Corruption", "mobM") > 10, "before the miss: Corruption is timed on the mob")
	check(UI.comboCombatText("target", "WOUND", 32) == false and S.myDots.mobM.Corruption, "a hit changes nothing")
	check(UI.comboCombatText("nameplate3", "RESIST", 32) == false and S.myDots.mobM.Corruption, "a resist on another enemy changes nothing")
	check(UI.comboCombatText("target", "RESIST", 4) == false and S.myDots.mobM.Corruption, "a resist in another school (someone's Fire spell) changes nothing")
	check(UI.comboCombatText("target", "RESIST", 32) == true, "his Corruption resisted on the mob is matched")
	check(UI.comboLeft("Corruption", "mobM") == 0 and S.lastMiss and S.lastMiss.kind == "RESIST", "after the resist Corruption is not up, so the strip asks for it again")
	check(UI.comboCombatText("target", "RESIST", 32) == false, "one cast, one miss: a second text does not match again")
	UI.comboCast("Corruption", "mobM")
	check(S.lastMiss == nil and UI.comboLeft("Corruption", "mobM") > 10, "the recast clears the miss and times it again")
	UI.comboCast("Death Coil", "mobM")
	check(UI.comboCombatText("target", "IMMUNE", 32) == true and UI.comboCooldown("Death Coil") > 100, "a missed Death Coil keeps its real cooldown")
	-- his demon's swing on the same mob right after his DoT: never undoes it (28 Dec 2026)
	UI.comboCast("Bane of Agony", "mobM")
	check(UI.comboCombatText("target", "DODGE", 1) == false and UI.comboLeft("Bane of Agony", "mobM") > 10, "a dodged demon swing does not undo Agony")
	check(UI.comboCombatText("target", "MISS", nil) == false and UI.comboLeft("Bane of Agony", "mobM") > 10, "a miss with no school does not undo Agony")
	check(UI.comboCombatText("target", "PARRY", 0) == false and UI.comboLeft("Bane of Agony", "mobM") > 10, "a parry does not undo Agony")
	check(UI.comboCombatText("target", "RESIST", nil) == true, "a resist with no school is still his spell")
	S.pendingHit = { spell = "Fear", key = "mobM", at = GetTime() - 5 }
	check(UI.comboCombatText("target", "MISS", 32) == false and S.pendingHit == nil, "a miss text long after the cast is someone else's")
	UI.unitKey = oldKey
	S.myDots, S.myCds, S.lastMiss, S.lastCast = {}, {}, nil, nil
end
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("combo ok\n")
