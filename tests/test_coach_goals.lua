-- CoachGoals sections: LEVELING, ENEMIES, DUELS, PVP_KIT, PVP_GEAR, PROF_TARGETS. Runs under plain Lua and LuaJIT; no game needed.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local w = W.installCoach()

local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end

local XP = { xp = 100, max = 1000 }
_G.UnitXP = function() return XP.xp end
_G.UnitXPMax = function() return XP.max end
_G.GetXPExhaustion = function() return 0 end
_G.IsResting = function() return false end
_G.GetRealZoneText = function() return w.zone end
_G.UnitClass = function(u) local x = w.units[u]; if x and x.cls then return x.cls, x.cls end return "Warlock", "WARLOCK" end
_G.GetGuildInfo = function(u) local x = w.units[u]; return x and x.guild end
_G.UnitIsPVP = function(u) local x = w.units[u]; return x and x.pvp end
w.units.player.level = 20
w.money = 455000

W.loadAddon()
local API, C = WoWFeed_API, WoWFeedCoach
local S, G = C.S, C.goals
check(G ~= nil, "CoachGoals loaded")
local pushed = {}
local realPush = API.push
API.push = function(sec, lines, age) pushed[sec] = lines; return realPush(sec, lines, age) end
local events = {}
local realEmit = C.emit
C.emit = function(t, d) events[#events + 1] = { t = t, d = d }; return realEmit(t, d) end
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.fire("PLAYER_ENTERING_WORLD", true, false)
local function tick(n) for _ = 1, n or 1 do W.advance(1); W.runTickers() end end
local function text(sec) return table.concat(pushed[sec] or {}, "\n") end
local function evs(t) local n, last = 0, nil; for _, e in ipairs(events) do if e.t == t then n = n + 1; last = e end end return n, last end
tick(2)

---------------------------------------------------------------- 1. LEVELING
local lv = table.concat(G.levelingLines(), "\n")
check(lv:find("well_fed=no sleeping_bag=no rested_xp=0"), "boosts: " .. lv)
check(lv:find("missing: eat cooked food"), "missing food: " .. lv)
check(lv:find("log out in an inn"), "missing rested: " .. lv)
-- riding: a warlock gets it free from Summon Felsteed (Forever hotfix 9 Nov); no gold fund for him
check(lv:find("riding: free at 40 for a warlock") and lv:find("20 levels to go") and lv:find("Strahad Farsan, Ratchet 62.6,35.5") and not lv:find("riding fund"), "warlock riding free: " .. lv)
w.units.player.level = 40
check(G.ridingLine(40):find("^riding: FREE now: quest Summon Felsteed 4488 from Demisette Cloyce"), "at 40: " .. G.ridingLine(40))
w.known[5784] = true
check(G.ridingLine(40):find("Felsteed known but no riding skill") and G.ridingLine(40):find("Ursula Deline"), "steed without riding: " .. G.ridingLine(40))
w.known[33388] = true
check(G.ridingLine(40) == "riding: Apprentice Riding known, Felsteed known", "riding done: " .. G.ridingLine(40))
w.known[5784], w.known[33388] = nil, nil
w.flagged[4488] = true
check(G.ridingLine(40):find("Felsteed known but no riding skill"), "quest flagged counts as the steed: " .. G.ridingLine(40))
w.flagged[4488] = nil
w.units.player.level = 20
local realClass = _G.UnitClass
_G.UnitClass = function() return "Mage", "MAGE" end
check(G.ridingLine(20) == "riding fund: 45g 50s of about 100g for riding at 40 (20 levels to go)", "other classes keep the fund: " .. G.ridingLine(20))
_G.UnitClass = realClass
w.auras.player = { { name = "Well Fed", id = 1 }, { name = "Cozy Sleeping Bag", id = 2 } }
_G.GetXPExhaustion = function() return 4000 end
lv = table.concat(G.levelingLines(), "\n")
check(lv:find("well_fed=yes sleeping_bag=yes rested_xp=4000") and not lv:find("missing"), "boosts on: " .. lv)
-- quest pace: accepted then handed in 12 minutes later for 1200 xp
W.fire("QUEST_ACCEPTED", 4740)
W.advance(720)
W.fire("QUEST_TURNED_IN", 4740, 1200, 0)
local done = G.db().done
check(#done == 1 and done[1].xp == 1200 and done[1].min == 12 and done[1].zone == "Elwynn Forest", "quest timed: " .. tostring(done[1] and done[1].min))
for i = 1, 6 do W.fire("QUEST_ACCEPTED", 100 + i); W.advance(60 * i); W.fire("QUEST_TURNED_IN", 100 + i, 600, 0) end
lv = table.concat(G.levelingLines(), "\n")
check(lv:find("quests timed: 7 ") and lv:find("0 over 240 min left out"), "count: " .. lv)
-- a quest picked up days ago is not a pace: left out of slowest/fastest
W.fire("QUEST_ACCEPTED", 200); W.advance(3 * 3600 * 24 - 60); W.fire("QUEST_TURNED_IN", 200, 5000, 0)
lv = table.concat(G.levelingLines(), "\n")
check(lv:find("quests timed: 7 ") and lv:find("1 over 240 min left out") and not lv:find("5000 xp"), "long quest left out: " .. lv)
check(lv:find("slowest xp/min: #106 600 xp in 6 min") or lv:find("slowest xp/min: [^\n]*600 xp in 6 min"), "slowest first: " .. lv)
check(lv:find("fastest xp/min: [^\n]*600 xp in 1 min"), "fastest: " .. lv)
-- zone pace: 600 xp over 10 active minutes in Elwynn, one death
for i = 1, 600 do if i % 60 == 0 then XP.xp = XP.xp + 60 end; tick(1) end
W.fire("PLAYER_DEAD"); W.fire("PLAYER_UNGHOST")
lv = table.concat(G.levelingLines(), "\n")
check(lv:find("zone pace: Elwynn Forest %d+ xp/h over %d+ min, 1 deaths"), "zone pace: " .. lv)
check(type(WoWFeedDB.goals) == "table", "pace is kept in the saved variables")

---------------------------------------------------------------- 2. ENEMIES
w.units.nameplate1 = { exists = true, isPlayer = true, attackable = true, name = "Stabby", level = 24, cls = "ROGUE", guild = "Gankers", pvp = true, guid = "Player-1-AAA" }
w.units.nameplate2 = { exists = true, isPlayer = false, attackable = true, name = "Murloc", level = 18, guid = "Creature-0-1-2-3-4-5-6" }
w.units.nameplate3 = { exists = true, isPlayer = true, attackable = true, name = "Lowbie", level = 15, cls = "MAGE", guid = "Player-1-BBB" }
w.plates = { "nameplate1", "nameplate2", "nameplate3" }
tick(3)
local en = text("enemies")
check(en:find("Stabby | ROGUE | L24 | guild Gankers | pvp=true | in view"), "enemy line: " .. en)
check(en:find("Lowbie | MAGE | L15"), "low level enemy listed: " .. en)
check(not en:find("Murloc"), "creatures are not enemy players")
for _, e in ipairs(events) do if e.t == "enemy_player" then check(e.d.name == nil, "the enemy_player event never carries a name") end end
-- a newcomer is pushed at once (dirty flag), not at the next 2 minute refresh
w.units.nameplate4 = { exists = true, isPlayer = true, attackable = true, name = "Newcomer", level = 21, cls = "WARRIOR", guid = "Player-1-CCC" }
w.plates = { "nameplate1", "nameplate3", "nameplate4" }
tick(4)
check(text("enemies"):find("Newcomer"), "new enemy pushed within seconds: " .. text("enemies"))
w.plates = {}
W.advance(200); tick(3)
check(text("enemies"):find("no enemy players seen"), "forgotten after 2 min: " .. text("enemies"))

---------------------------------------------------------------- 3. DUELS and the record by class
-- Forever names: "First Last"; his first name is Tester, his full name Tester Surname
_G.GetUnitName = function(u, full) local x = w.units[u]; if u == "player" then return full and "Tester Surname" or "Tester" end; return x and x.full or (x and x.name) end
w.units.nameplate1.full = "Stabby Knife"
_G.DUEL_WINNER_KNOCKOUT = "%1$s has defeated %2$s in a duel"
_G.DUEL_WINNER_RETREAT = "%2$s has fled from %1$s in a duel"
local a, b = G.duelResult("Tester has defeated Stabby in a duel")
check(a == "Tester" and b == "Stabby", "knockout parse")
a, b = G.duelResult("Tester has fled from Stabby in a duel")
check(a == "Stabby" and b == "Tester", "retreat: the one who fled lost")
w.plates = { "nameplate1" }; tick(3)                                       -- Stabby Knife (rogue) in view
W.fire("CHAT_MSG_SYSTEM", "Stabby Knife has defeated Tester Surname in a duel")
W.fire("CHAT_MSG_SYSTEM", "Tester Surname has defeated Stabby Knife in a duel")
W.fire("CHAT_MSG_SYSTEM", "Someone Else has defeated Other Guy in a duel")   -- not his duel
W.fire("CHAT_MSG_SYSTEM", "Testerina Moss has defeated Tester Surname in a duel")  -- a loss, even though her name starts like his
W.fire("CHAT_MSG_SYSTEM", "Tester Surname has fled from Testerina Moss in a duel") -- fled: a loss
W.fire("CHAT_MSG_SYSTEM", "Testerina Moss has defeated Bob Smith in a duel")       -- not his
W.fire("CHAT_MSG_SYSTEM", "You are now AFK")
_G.WarlordsForeverCharDB = { players = { g = { name = "Stabby", class = "ROGUE", kills = 1, deaths = 3 }, h = { name = "Zap", class = "MAGE", kills = 2, deaths = 0 } } }
local du = table.concat(G.duelLines(), "\n")
check(du:find("duels: won 1 lost 3"), "duel totals: " .. du)
check(du:find("vs ROGUE: duels 1%-1, world pvp kills 1 deaths 3"), "rogue record from the full name: " .. du)
check(du:find("lost to Testerina Moss"), "the opponent, not himself: " .. du)
check(not du:find("beat Tester"), "never recorded against himself: " .. du)
check(du:find("vs MAGE: duels 0%-0, world pvp kills 2 deaths 0"), "mage record: " .. du)
check(evs("duel_result") == 4, "four duel_result events, got " .. evs("duel_result"))
check(type(WoWFeedDB.goals["Tester Surname"]) == "table", "goal data is kept per character")
_G.WarlordsForeverCharDB = nil
w.units.target = { exists = false }

---------------------------------------------------------------- 4. PVP_KIT
w.counts = { [118] = 1, [858] = 1, [5509] = 1, [6265] = 2, [4390] = 3 }
_G.GetItemCooldown = function(id) if id == 4390 then return W.clock - 20, 60, 1 end return 0, 0, 1 end
local kit = table.concat(G.kitLines(), "\n")
check(kit:find("healing potions=2"), "healing potions: " .. kit)
check(kit:find("grenades and bombs %(shared 1 min cooldown%)=3 %(40s%)"), "device cooldown: " .. kit)
check(kit:find("warlock: healthstones=1 soulstones=0 soul_shards=2"), "warlock: " .. kit)
check(kit:find("pvp ready: no, missing 3%+ soul shards") and kit:find("Swiftness Potion"), "verdict: " .. kit)
check(not kit:find("Free Action Potion %(drink"), "FAP not asked below 30: " .. kit)
w.counts[6265] = 5; w.counts[2459] = 1
check(table.concat(G.kitLines(), "\n"):find("pvp ready: yes"), "ready: " .. table.concat(G.kitLines(), "\n"))
-- explosives need the Engineering skill to use: below 120 no bomb is asked for, and the devices line says why (Wowhead Forever tooltips)
w.counts[4390] = 0
local realSkill = C_SkillInfo.GetSkillLineInfo
local engRank = 50
C_SkillInfo.GetSkillLineInfo = function(i) local t = realSkill(i); if t and t.name == "Engineering" then t = { name = "Engineering", rank = engRank, maxRank = 150 } end return t end
w.units.player.level = 38
w.counts[5634] = 1
kit = table.concat(G.kitLines(), "\n")
check(G.engSkill() == 50, "engineering skill read: " .. tostring(G.engSkill()))
check(not kit:find("Grenades") and not kit:find("grenades or bombs") and kit:find("pvp ready: yes"), "no bomb asked for at Engineering 50: " .. kit)
check(kit:find("stun bombs need Engineering 120 to use, Iron Grenade 175; you have 50", 1, true), "devices line says why: " .. kit)
engRank = 180
kit = table.concat(G.kitLines(), "\n")
check(kit:find("missing Iron Grenades (you can use them: Engineering 180", 1, true), "Iron Grenade asked for at 180: " .. kit)
check(not kit:find("stun bombs need", 1, true), "no skill note once he can use them: " .. kit)
w.counts[4390] = 2
check(table.concat(G.kitLines(), "\n"):find("pvp ready: yes"), "grenades in bags: ready")
engRank = 300
w.counts[4390] = 0
check(table.concat(G.kitLines(), "\n"):find("missing Thorium Grenades", 1, true), "best bomb for the skill")
C_SkillInfo.GetSkillLineInfo = realSkill
w.counts[5634] = nil
w.units.player.level = 20
-- the rank 5 Combat Healing Potion counts as a healing potion
w.counts = { [18839] = 2 }
check(table.concat(G.kitLines(), "\n"):find("healing potions=2", 1, true), "Combat Healing Potion counted")
w.counts = { [118] = 1, [858] = 1, [5509] = 1, [6265] = 5, [2459] = 1 }

---------------------------------------------------------------- 5. PVP_GEAR
w.itemDB[9001] = { name = "Sturdy Robe", equipLoc = "INVTYPE_ROBE", quality = 2, link = "|Hitem:9001|h[Sturdy Robe]|h" }
w.itemDB[9002] = { name = "Glass Robe", equipLoc = "INVTYPE_CHEST", quality = 2 }
w.itemStats[9001] = { STAMINA = 10, INTELLECT = 2 }
w.itemStats[9002] = { STAMINA = 2, INTELLECT = 4 }
w.equipped[5] = "|Hitem:9002|h[Glass Robe]|h"
w.bagItems["0:1"] = { hyperlink = "|cff1eff00|Hitem:9001::|h[Sturdy Robe]|h|r", quality = 2, stackCount = 1, itemID = 9001 }
w.itemDB[9003] = { name = "Leather Vest", equipLoc = "INVTYPE_CHEST", quality = 2, sub = "Leather" }
w.itemStats[9003] = { STAMINA = 30 }
w.bagItems["0:2"] = { hyperlink = "|cff1eff00|Hitem:9003::|h[Leather Vest]|h|r", quality = 2, stackCount = 1, itemID = 9003 }
local pg = table.concat(G.pvpGearLines(), "\n")
check(not pg:find("Leather Vest"), "leather is not suggested to a warlock: " .. pg)
check(pg:find("pvp gear upgrades in bags: 1"), "one upgrade: " .. pg)
check(pg:find("Sturdy Robe %(robe%) pvp_gain=%+7%.3") or pg:find("Sturdy Robe %(robe%) pvp_gain=%+7%.%d"), "gain: " .. pg)
check(G.pvpScore({ STAMINA = 10 }) == 10 and G.pvpScore({ SPELL_POWER = 10 }) == 9, "weights")

---------------------------------------------------------------- 6. PROF_TARGETS
check(G.profTargetLines()[1]:find("not loaded"), "without Crafter's Journal")
_G.CraftersJournal = { Data = { Alchemy = { skillLine = 171, recipes = {
	[6624] = { name = "Free Action Potion", t = { 1, 175, 195, 215 }, train = 150, scroll = 5642, out = { 5634, 1 } },
	[11452] = { name = "Restorative Potion", t = { 1, 225, 245, 265 }, out = { 9030, 1 } },
	[2335] = { name = "Swiftness Potion", t = { 1, 90, 110, 130 }, train = 60, out = { 2459, 1 } } } },
	Engineering = { skillLine = 202, recipes = { [3962] = { name = "Iron Grenade", t = { 1, 175, 195, 215 }, train = 175, out = { 4390, 1 } } } } },
	GetProfessionSkill = function(self, line) if line == 171 then return 53, 75 elseif line == 202 then return 25, 75 end end,
	IsRecipeKnown = function(self, spell) return spell == 2335 end }
local pt = table.concat(G.profTargetLines(), "\n")
check(pt:find("Alchemy %(skill 53%): Swiftness Potion skill 60, trainer, known; Free Action Potion skill 150, recipe item 5642"), "alchemy targets: " .. pt)
check(pt:find("Engineering %(skill 25%): Iron Grenade skill 175, trainer"), "engineering targets: " .. pt)
check(pt:find("Restorative Potion skill about 215, quest or reputation recipe"), "a recipe with no train skill is estimated, not skill 1: " .. pt)
_G.CraftersJournal = nil

tick(5)
check(#S.errors == 0, "errors: " .. table.concat(S.errors, " | "))
check(#W.unsafe == 0, "unsafe calls: " .. table.concat(W.unsafe, ","))
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("coach goals ok\n")
