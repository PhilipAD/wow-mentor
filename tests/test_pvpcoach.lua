-- PvPCoach.lua: the matchup rows and the "what to press now" hints against an enemy player. Plain Lua 5.1, no game needed.
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end

-- the game, as far as PvPCoach reads it
local G = {
	known = { ["Fear"] = true, ["Death Coil"] = true, ["Corruption"] = true, ["Bane of Agony"] = true, ["Curse of Tongues"] = true,
		["Curse of Exhaustion"] = true, ["Drain Life"] = true, ["Will to Survive"] = true, ["Searing Pain"] = true, ["Immolate"] = true, ["Siphon Life"] = true },
	cd = {}, auras = {}, pet = nil, petSpells = {}, counts = {}, trinket = nil, loc = nil, hp = 1000, race = {}, combat = false,
}
_G.WoWFeedUI = { comboCooldown = function(n) return G.cd[n] or 0 end, combatSince = function() return 0 end }
_G.GetTime = function() return 100 end
_G.C_Spell = { GetSpellInfo = function(n) if G.known[n] then return { name = n } end end, GetSpellName = function(id) return id == 408 and "Kidney Shot" or nil end }
_G.UnitExists = function(u) return u == "pet" and G.pet ~= nil end
_G.UnitCreatureFamily = function() return G.pet end
_G.GetPetActionInfo = function(i) return G.petSpells[i] end
_G.GetPetActionCooldown = function() return 0, 0 end
_G.AuraUtil = { FindAuraByName = function(name, unit, filter) local a = G.auras[unit or ""]; return a and a[name] and name or nil end }
_G.C_Item = { GetItemCount = function(id) return G.counts[id] or 0 end }
_G.C_Container = { GetItemCooldown = function() return 0, 0 end }
_G.GetInventoryItemLink = function(_, slot) if slot == 13 and G.trinket then return "|Hitem:274445|h[Greater Insignia of the Alliance]|h" end end
_G.GetInventoryItemID = function() return 274445 end
_G.GetInventoryItemCooldown = function() return 0, 0 end
_G.C_LossOfControl = { GetActiveLossOfControlData = function() return G.loc end }
_G.UnitHealth = function() return G.hp end
_G.UnitHealthMax = function() return 1000 end
_G.UnitAffectingCombat = function() return G.combat end
_G.UnitName = function() return nil end
_G.UnitCanAttack = function() return true end
_G.UnitLevel = function() return 38 end
_G.UnitRace = function(u) local r = G.race[u or ""]; return r, r end

dofile("wowmentor/addon/WoWFeed/PvPCoach.lua")
local UI = WoWFeedUI
check(type(UI.pvpRow) == "function" and type(UI.pvpNow) == "function", "PvPCoach loaded")

local function joined(h) local t = { h and h.text or "" }; for _, a in ipairs(h and h.also or {}) do t[#t + 1] = a.text or "" end return table.concat(t, " | ") end

-- rows: Exhaustion is known, so it stands in the Rogue row; Forever facts in the notes
local row = UI.pvpRow("ROGUE")
check(table.concat(row[1], ">") == "Death Coil>Fear>Bane of Agony>Corruption>Curse of Exhaustion>Siphon Life>Drain Life", "rogue row: " .. table.concat(row[1], ">"))
check(row[2]:find("His Sap keeps him stealthed here.", 1, true), "rogue: Sap does not break stealth on Forever: " .. row[2])
check(UI.pvpRow("PALADIN")[2]:find("He cannot remove your bane or curse.", 1, true), "paladin cannot cleanse curses")
check(UI.pvpRow("SHAMAN")[2]:find("He cannot remove curses: Tongues stays.", 1, true), "shaman cannot remove curses")
check(not UI.pvpRow("HUNTER")[2]:find("Viper Sting", 1, true), "Felhunter notes stay hidden without a Felhunter")
G.pet = "Felhunter"
check(UI.pvpRow("HUNTER")[2]:find("Viper Sting is a poison: no Devour.", 1, true), "hunter with a Felhunter: Viper Sting cannot be devoured")
G.pet = nil
check(UI.pvpRow("NOPE") == nil, "unknown class: no row")

-- Curse of Recklessness on him: Fear fails on Forever, so Coil (or a note) and the immune flag
G.auras.target = { ["Curse of Recklessness"] = true }
local h = UI.pvpNow({ player = true, class = "WARRIOR", unit = "target" })
check(h and h.spell == "Death Coil" and h.immune and h.text:find("Fear fails", 1, true), "recklessness: Coil, not Fear: " .. joined(h))
G.cd["Death Coil"] = 60
h = UI.pvpNow({ player = true, class = "WARRIOR", unit = "target" })
check(h and h.spell == nil and h.immune and h.text:find("Tongues or Exhaustion", 1, true), "recklessness without Coil: swap the curse: " .. joined(h))
-- a heal while he is Fear-immune: no Fear offered
h = UI.pvpNow({ player = true, class = "PRIEST", unit = "target", casting = "Flash Heal" })
check(not (joined(h)):find("Fear now", 1, true), "no Fear on a Recklessness target: " .. joined(h))
G.cd["Death Coil"] = nil
G.auras.target = nil

-- Frigid Power (Forever mage buff, dispellable since 1 Dec) is a Devour target
G.pet = "Felhunter"; G.petSpells = { "Devour Magic", "Spell Lock" }
G.auras.target = { ["Frigid Power"] = true }
G.combat = true
h = UI.pvpNow({ player = true, class = "MAGE", unit = "target" })
check(joined(h):find("Devour Magic: take his Frigid Power", 1, true), "devour Frigid Power: " .. joined(h))
G.auras.target = nil; G.pet = nil; G.petSpells = {}

-- Viper Sting on him: the hint says it is a poison
G.auras.player = { ["Viper Sting"] = true }
h = UI.pvpNow({ player = true, class = "HUNTER", unit = "target" })
check(joined(h):find("a poison, Devour cannot take it", 1, true), "viper sting: " .. joined(h))
G.auras.player = nil

-- an Orc at the start of a fight: Shatter Curse clears bane and curse
G.combat = false
G.race.target = "Orc"
h = UI.pvpNow({ player = true, class = "WARRIOR", unit = "target" })
check(joined(h):find("Orc: Shatter Curse clears your bane and curse", 1, true), "orc note: " .. joined(h))
G.race.target = "Scourge"
h = UI.pvpNow({ player = true, class = "WARRIOR", unit = "target" })
check(not joined(h):find("Shatter Curse", 1, true), "no Orc note for an Undead")
G.race.target = nil
G.combat = true

-- Kidney Shot: Will to Survive first; on cooldown, the Greater Insignia (it breaks stuns on Forever)
G.loc = { locType = "STUN_MECHANIC", spellID = 408 }
h = UI.pvpNow({ player = true, class = "ROGUE", unit = "target" })
check(h and h.spell == "Will to Survive", "kidney: Will to Survive: " .. joined(h))
G.cd["Will to Survive"] = 120; G.trinket = true
h = UI.pvpNow({ player = true, class = "ROGUE", unit = "target" })
check(h and h.item == 274445 and h.text:find("PvP trinket", 1, true), "kidney, racial on cooldown: trinket: " .. joined(h))
G.loc = nil; G.cd = {}; G.trinket = nil

if fails > 0 then error(fails .. " failure(s)") end
print("pvpcoach ok")
