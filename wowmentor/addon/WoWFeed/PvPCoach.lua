-- PvPCoach.lua: warlock matchup knowledge for the combo window (researched 12 Dec 2026 from Wowhead Forever spell data,
-- Blizzard hotfix notes and Forever fan guides; mirrors Stage 12 of the "60 PvP Pre-Honor Gear" guide). Re-checked 26 Dec 2026 against
-- Blizzard's hotfix list to 18 Dec, wowcamp.fun Warlock PvP (18 Dec) and timesaver.gg Demonology PvP (5 Dec): Curse of Recklessness makes
-- the target Fear-immune on Forever, Frigid Power is dispellable (1 Dec), Viper Sting is a poison, Orc Shatter Curse clears curses AND banes,
-- Sap does not break a Rogue's stealth, Priests, Paladins and Shamans cannot remove curses, and the Greater Insignia breaks stuns too.
-- Advice only: nothing is cast, used or targeted for the player. Every game call is guarded, and anything the game hides
-- (secret values in combat) simply gives no advice. If this file fails to load, the combo window falls back to its old rows.
local UI = WoWFeedUI
if type(UI) ~= "table" then return end
local pcall, type, pairs, ipairs, tostring, tonumber = pcall, type, pairs, ipairs, tostring, tonumber
local max = math.max

local function now() return GetTime and GetTime() or 0 end
local function secret(v) return (issecretvalue and v ~= nil and issecretvalue(v)) and true or false end
local function num(v) if type(v) ~= "number" or secret(v) then return nil end return v end
local function str(v) if type(v) ~= "string" or secret(v) then return nil end return v end

local function knows(name)
	local ok, info = pcall(function() return (C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(name)) or (GetSpellInfo and GetSpellInfo(name)) end)
	return ok and info ~= nil
end
-- seconds left on one of his own spells (0 when ready or unknown)
local function cdLeft(name)
	local ok, v = pcall(function() return UI.comboCooldown and UI.comboCooldown(name) end)
	if ok and type(v) == "number" then return v end
	return 0
end
local function ready(name) return knows(name) and cdLeft(name) < 0.5 end

-- the demon's own spells (Spell Lock, Devour Magic) live on the pet action bar
local function petSpell(name)
	local found, left = false, 0
	pcall(function()
		if not (UnitExists and UnitExists("pet")) then return end
		for i = 1, 10 do
			local n = str((GetPetActionInfo(i)))
			if n == name then
				found = true
				local s, d = GetPetActionCooldown(i)
				s, d = num(s), num(d)
				if s and d and d > 1.6 then left = max(0, s + d - now()) end
				return
			end
		end
	end)
	return found, left
end
-- set to autocast on the pet bar: the demon uses it by itself, so no button and no advice (last seen state kept: a fight can hide the bar)
local autoSeen = {}
local function petAuto(name)
	pcall(function()
		for i = 1, 10 do
			local n, _, _, _, allowed, on = GetPetActionInfo(i)
			if str(n) == name and not secret(allowed) and not secret(on) then autoSeen[name] = (allowed and on) and true or false; return end
		end
	end)
	return autoSeen[name] == true
end
local function petReady(name) local f, l = petSpell(name); return f and l < 0.5 end
local function petFamily()
	local ok, fam = pcall(UnitCreatureFamily, "pet")
	return ok and str(fam) or nil
end

local function aura(unit, name, filter)
	if not unit then return false end
	local ok, r = pcall(function() return AuraUtil and AuraUtil.FindAuraByName and AuraUtil.FindAuraByName(name, unit, filter) end)
	return ok and r ~= nil and not secret(r)
end
local function anyAura(unit, list, filter)
	for _, n in ipairs(list) do if aura(unit, n, filter) then return n end end
	return nil
end

-- items: count in bags, cooldown left, first usable
local function count(id)
	local ok, c = pcall((C_Item and C_Item.GetItemCount) or GetItemCount, id)
	return (ok and num(c)) or 0
end
local function itemCd(id)
	local left = 0
	pcall(function()
		local f = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
		local s, d = f(id)
		s, d = num(s), num(d)
		if s and d and d > 1.6 then left = max(0, s + d - now()) end
	end)
	return left
end
local function usable(ids)
	for _, id in ipairs(ids) do if count(id) > 0 and itemCd(id) < 0.5 then return id end end
	return nil
end
-- PvP trinket (Insignia / Medallion) in a trinket slot: item id and whether it is ready
local function trinket()
	local id, rdy
	pcall(function()
		for _, slot in ipairs({ 13, 14 }) do
			local link = str(GetInventoryItemLink("player", slot))
			if link and (link:find("Insignia") or link:find("Medallion")) then
				id = GetInventoryItemID("player", slot)
				local s, d = GetInventoryItemCooldown("player", slot)
				s, d = num(s), num(d)
				rdy = not (s and d and d > 1.6 and s + d - now() > 0.5)
				return
			end
		end
	end)
	return id, rdy
end

local ITEMS = {
	freeAction = { 5634, 287976 }, livingAction = { 20008 }, limitedInvuln = { 3387 }, restorative = { 9030 },
	shadowProt = { 13459, 6048 }, frostProt = { 13456, 6050 }, fireProt = { 13457, 6049 }, natureProt = { 13458, 6052 },
	swiftness = { 2459, 287975, 288898 }, purification = { 13462, 223912 }, jujuChill = { 12457 }, jujuEmber = { 12455 },
	healing = { 18839, 13446, 223913, 3928, 288896, 1710, 223914, 287977, 929 },
	healthstone = { 5512, 19004, 19005, 5511, 19006, 19007, 5509, 19008, 19009, 5510, 19010, 19011, 9421, 19012, 19013 },
}
local ICON = { devour = { id = 19505, tex = "Spell_Nature_Purge" }, lock = { id = 19244, tex = "Spell_Shadow_MindRot" },
	perception = { id = 20600, tex = "Spell_Nature_Sleep" }, note = { tex = "INV_Misc_Note_01" }, wait = { tex = "Spell_Holy_DivineIntervention" } }

-- One row per class: the opener in order. A table entry is "first of these he knows" (Exhaustion comes with talents, so
-- Weakness or Tongues stands in until then). Unknown spells drop out of the row on their own.
local ROWS = {
	ROGUE = { { "Death Coil", "Fear", "Bane of Agony", "Corruption", { "Curse of Exhaustion", "Curse of Weakness" }, "Siphon Life", "Drain Life" },
		{ { "Let Cheap Shot run, break Kidney Shot with Will to Survive.", "Will to Survive" }, { "Then Death Coil and Fear.", "Death Coil" }, { "Then Fear.", "-Death Coil" },
		  { "Keep a DoT on him so Vanish fails." }, { "Kicked: Searing Pain.", "Searing Pain" }, { "His Sap keeps him stealthed here." }, { "Never Life Tap with a rogue near." } } },
	WARRIOR = { { "Bane of Agony", "Corruption", { "Curse of Exhaustion", "Curse of Weakness" }, "Siphon Life", "Drain Life", "Death Coil", "Fear" },
		{ { "DoT him from 25 yd: in combat he cannot Charge (Intercept still can)." }, { "No Fear while Berserker Rage or Death Wish is up:" }, { "Coil, then", "Death Coil" }, { "Fear as it ends." },
		  { "Stay over 20% (Execute)." } } },
	HUNTER = { { "Bane of Agony", "Corruption", { "Curse of Exhaustion", "Curse of Tongues" }, "Fear", "Drain Life", "Death Coil" },
		{ { "Close in behind cover, fight inside 8 yd." }, { "Devour his trap or roots off you.", "fel" }, { "Viper Sting is a poison: no Devour.", "fel" }, { "Bestial Wrath: Coil him.", "Death Coil" }, { "Feign Death: keep him targeted." } } },
	MAGE = { { "Bane of Agony", "Curse of Tongues", "Corruption", { "Siphon Life", "Immolate" }, "Searing Pain", "Fear" },
		{ { "Devour Ice Barrier.", "devour" }, { "He clears one curse per cast: keep both on." }, { "Fear only after his Counterspell." }, { "Counterspelled: Fire spells." },
		  { "Polymorph: Devour it.", "fel" }, { "Polymorph: trinket it.", "trinket" } } },
	PRIEST = { { "Bane of Agony", "Curse of Tongues", "Corruption", { "Siphon Life", "Immolate" }, "Fear", "Drain Life" },
		{ { "He cannot remove your bane or curse." }, { "Devour Fear Ward and Shield, then Fear.", "devour" }, { "Coil ignores Fear Ward.", "Death Coil" },
		  { "Stay 9+ yd from Scream." }, { "Spell Lock Mind Blast or heals.", "lock" } } },
	WARLOCK = { { "Bane of Agony", "Curse of Tongues", "Corruption", "Fear", "Siphon Life", "Drain Life" },
		{ { "Bait his Spell Lock with Searing Pain.", "Searing Pain" }, { "Spell Lock his Fear, Banish his Felhunter.", "lock" }, { "Banish his Felhunter.", "-lock", "Banish" },
		  { "Shadow Ward on cooldown.", "Shadow Ward" }, { "Never trinket a Coil.", "trinket" } } },
	SHAMAN = { { "Bane of Agony", "Curse of Tongues", "Corruption", { "Siphon Life", "Immolate" }, "Fear", "Drain Life" },
		{ { "Kill Tremor and Grounding totems first (wand)." }, { "Fear only with no Tremor up." }, { "He cannot remove curses: Tongues stays." }, { "Earth Shock lock: Immolate.", "Immolate" },
		  { "Purge took your armor: recast it." } } },
	DRUID = { { "Bane of Agony", "Corruption", "Curse of Tongues", { "Siphon Life", "Immolate" }, "Fear", "Drain Life" },
		{ { "He removes bane and curse: reapply." }, { "Fear his heals in caster form." }, { "Spell Lock them instead when it is ready.", "lock" },
		  { "Devour Rejuvenation, Barkskin, Innervate.", "devour" } } },
	PALADIN = { { "Bane of Agony", { "Curse of Exhaustion", "Curse of Tongues" }, "Corruption", { "Siphon Life", "Immolate" }, "Fear", "Drain Life" },
		{ { "Stay out of melee." }, { "He cannot remove your bane or curse." }, { "Devour Blessing of Freedom.", "devour" }, { "Spell Lock Holy Light.", "lock" }, { "Bubble: wait, DoT again after." } } },
}
-- a note piece shows only when he has what it needs: "fel" (Felhunter out), "trinket" (PvP trinket worn), a spell name he knows,
-- or the same with "-" in front for "does not have"
local function has(need)
	if need == nil then return true end
	local neg = need:sub(1, 1) == "-"
	if neg then need = need:sub(2) end
	local r
	if need == "fel" then r = petFamily() == "Felhunter"
	elseif need == "devour" then r = petFamily() == "Felhunter" and not petAuto("Devour Magic")      -- enemy buffs: only when it is not doing it already
	elseif need == "lock" then r = petFamily() == "Felhunter" and not petAuto("Spell Lock")
	elseif need == "trinket" then r = (trinket()) ~= nil
	else r = knows(need) end
	if neg then return not r end
	return r
end
function UI.pvpRow(class)
	local r = ROWS[class or ""]
	if not r then return nil end
	local seq = {}
	for _, e in ipairs(r[1]) do
		if type(e) == "table" then
			for _, n in ipairs(e) do if knows(n) then seq[#seq + 1] = n; break end end
		else seq[#seq + 1] = e end
	end
	local parts = {}
	for _, piece in ipairs(r[2]) do
		local ok = true
		for i = 2, #piece do if not has(piece[i]) then ok = false end end
		if ok then parts[#parts + 1] = piece[1] end
	end
	return { seq, table.concat(parts, " ") }
end

local HEALS = {}
for _, n in ipairs({ "Heal", "Greater Heal", "Lesser Heal", "Flash Heal", "Prayer of Healing", "Penance", "Holy Light", "Flash of Light", "Healing Touch", "Regrowth",
	"Wild Growth", "Healing Wave", "Lesser Healing Wave", "Chain Heal" }) do HEALS[n] = true end
-- casts worth a Spell Lock (locks that school 6 sec at rank 1, 8 sec at rank 2 from level 52): his big spells and his CC
local LOCKABLE = {}
for _, n in ipairs({ "Polymorph", "Frostbolt", "Fireball", "Pyroblast", "Frostfire Bolt", "Arcane Blast", "Mind Blast", "Mind Flay", "Mana Burn", "Mind Control", "Smite", "Holy Fire",
	"Fear", "Shadow Bolt", "Incinerate", "Soul Fire", "Drain Life", "Starfire", "Wrath", "Hibernate", "Entangling Roots", "Lightning Bolt", "Chain Lightning", "Hex", "Repentance" }) do LOCKABLE[n] = true end
local SHADOW_CASTS = { ["Shadow Bolt"] = true, ["Mind Blast"] = true, ["Mind Flay"] = true, ["Drain Life"] = true, ["Shadow Word: Death"] = true, ["Incinerate"] = false }
-- his buffs that the Felhunter's Devour Magic should take, most important first
local DEVOUR_BUFFS = { "Fear Ward", "Power Word: Shield", "Ice Barrier", "Blessing of Freedom", "Innervate", "Nature's Swiftness", "Presence of Mind", "Power Infusion",
	"Barkskin", "Blessing of Protection", "Divine Favor", "Mana Shield", "Fingers of Frost", "Frigid Power", "Arcane Power", "Rejuvenation", "Regrowth", "Renew", "Wild Growth" }
-- his buffs that make Fear useless right now
local NO_FEAR = { "Berserker Rage", "Death Wish", "Recklessness", "Fear Ward", "Will of the Forsaken" }
-- control on him (the player) that the Felhunter can Devour off him: magic effects
local MAGIC_CC = { ["Polymorph"] = true, ["Fear"] = true, ["Psychic Scream"] = true, ["Seduction"] = true, ["Howl of Terror"] = true, ["Freezing Trap Effect"] = true,
	["Freezing Trap"] = true, ["Hammer of Justice"] = true, ["Repentance"] = true, ["Silence"] = true, ["Frost Nova"] = true, ["Frostbite"] = true, ["Entangling Roots"] = true,
	["Entrapment"] = true, ["Nature's Grasp"] = true, ["Chastise"] = true, ["Confounding Flash"] = true, ["Spell Lock"] = true, ["Counterspell - Silenced"] = true, ["Blackout"] = true, ["Impact"] = true, ["Pyroclasm"] = true, ["Death Coil"] = false }

local function spellName(id)
	local ok, n = pcall(function() return (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id)) or (GetSpellInfo and GetSpellInfo(id)) end)
	return ok and str(n) or nil
end
local function myHealth()
	local ok, h, m = pcall(function() return UnitHealth("player"), UnitHealthMax("player") end)
	h, m = ok and num(h), ok and num(m)
	if h and m and m > 0 then return h / m end
	return nil
end
local function inCombat() local ok, v = pcall(UnitAffectingCombat, "player"); return ok and v == true end
-- a totem of the enemy in view (nameplates)
local function totemInView(name)
	local seen = false
	pcall(function()
		for i = 1, 40 do
			local u = "nameplate" .. i
			if UnitExists(u) and str(UnitName(u)) == name and UnitCanAttack("player", u) == true then seen = true; return end
		end
	end)
	return seen
end

local function spellHint(name, text, extra)
	local h = { spell = name, text = text }
	if extra then for k, v in pairs(extra) do h[k] = v end end
	return h
end
local function iconHint(icon, text, extra)
	local h = { spellId = icon.id, texture = icon.tex, text = text }
	if extra then for k, v in pairs(extra) do h[k] = v end end
	return h
end
local function itemHint(id, text) return { item = id, text = text } end

-- The potion to drink as the fight starts, by class (all potions share one 2 minute cooldown, so one per fight).
local OPEN_POTION = {
	ROGUE = { { "freeAction", "Free Action Potion before his opener: no stunlock" }, { "livingAction", "Living Action Potion: breaks his stuns" } },
	WARRIOR = { { "limitedInvuln", "Limited Invulnerability Potion when he pops Recklessness or Death Wish" }, { "freeAction", "Free Action Potion: no Hamstring or Intercept" } },
	HUNTER = { { "swiftness", "Swiftness Potion to close the gap" }, { "restorative", "Restorative Potion: clears his stings" } },
	MAGE = { { "frostProt", "Greater Frost Protection Potion (Fire one if he is Fire)" }, { "restorative", "Restorative Potion" } },
	PRIEST = { { "shadowProt", "Greater Shadow Protection Potion" }, { "restorative", "Restorative Potion: clears Silence and his DoTs" } },
	WARLOCK = { { "shadowProt", "Greater Shadow Protection Potion" }, { "restorative", "Restorative Potion" } },
	PALADIN = { { "freeAction", "Free Action Potion before he closes: no Hammer of Justice" }, { "limitedInvuln", "Limited Invulnerability against his burst" } },
	SHAMAN = { { "natureProt", "Greater Nature Protection Potion when he bursts" }, { "freeAction", "Free Action Potion" } },
	DRUID = { { "freeAction", "Free Action Potion: no Bash or Roots" }, { "limitedInvuln", "Limited Invulnerability against a Cat" } },
}
local FEL_CLASSES = { HUNTER = true, MAGE = true, PRIEST = true, PALADIN = true, DRUID = true, WARLOCK = true, SHAMAN = true }

-- What to press right now against this enemy player. Returns { spell | spellId | item, texture, text, immune, also = {...} } or nil.
function UI.pvpNow(t)
	if type(t) ~= "table" or not t.player then return nil end
	local class = t.class or ""
	local fel = petFamily() == "Felhunter"
	local devour = fel and petReady("Devour Magic")
	local strip = devour and not petAuto("Devour Magic")      -- taking enemy buffs
	local lock = fel and petReady("Spell Lock") and not petAuto("Spell Lock")
	local main, also = nil, {}
	local immune = false
	local function addAlso(h) if h and #also < 2 then also[#also + 1] = h end end
	local function set(h) if not main then main = h else addAlso(h) end end

	-- 1. control on him (the game always shows his own loss of control)
	pcall(function()
		local d = C_LossOfControl and C_LossOfControl.GetActiveLossOfControlData and C_LossOfControl.GetActiveLossOfControlData(1)
		if type(d) ~= "table" then return end
		local loc = str(d.locType) or ""
		local cc = str(d.displayText) or (num(d.spellID) and spellName(d.spellID)) or loc
		local src = num(d.spellID) and spellName(d.spellID) or cc
		local tid, tready = trinket()
		if loc == "STUN" or loc == "STUN_MECHANIC" then
			if src == "Cheap Shot" and class == "ROGUE" then set(iconHint(ICON.note, "Cheap Shot: let it run, save Will to Survive for Kidney Shot"))
			elseif MAGIC_CC[src] and devour then set(iconHint(ICON.devour, src .. ": Devour Magic on yourself, keep Will to Survive"))
			elseif ready("Will to Survive") then set(spellHint("Will to Survive", "Stunned (" .. src .. "): Will to Survive"))
			elseif tid and tready then set(itemHint(tid, "Stunned (" .. src .. "): PvP trinket"))
			else set(iconHint(ICON.note, "Stunned (" .. src .. "): wait it out")) end
		elseif loc == "SCHOOL_INTERRUPT" then
			local school = num(d.lockoutSchool) or 0
			if school % 64 >= 32 then                                  -- Shadow is locked: Fire still works
				if knows("Searing Pain") then set(spellHint("Searing Pain", "Shadow locked: Searing Pain and Immolate until it ends")) end
			else set(iconHint(ICON.note, "Locked out: cast Shadow spells")) end
		elseif loc == "SILENCE" or loc == "PACIFYSILENCE" then
			if devour then set(iconHint(ICON.devour, "Silenced: Devour Magic on yourself")) else set(iconHint(ICON.note, "Silenced: wand or wait")) end
		elseif loc == "ROOT" then
			if MAGIC_CC[src] and devour then set(iconHint(ICON.devour, src .. ": Devour Magic on yourself"))
			else set(iconHint(ICON.note, src .. ": rooted, you can still cast. DoT and Fear")) end
		elseif loc ~= "" then                                      -- fear, charm, confuse, polymorph, sleep, incapacitate
			if src == "Death Coil" then set(iconHint(ICON.note, "Death Coil: only 3 sec, do not trinket it"))
			elseif MAGIC_CC[src] and devour then set(iconHint(ICON.devour, src .. ": Devour Magic on yourself"))
			elseif tid and tready then set(itemHint(tid, src .. ": PvP trinket if he can follow up"))
			else set(iconHint(ICON.note, src .. ": wait it out")) end
		end
	end)

	-- 2. his health
	local hp = myHealth()
	if hp and hp < 0.35 then
		if ready("Death Coil") then set(spellHint("Death Coil", "Low health: Death Coil heals you"))
		else
			local hs = usable(ITEMS.healthstone)
			if hs then set(itemHint(hs, "Low health: Healthstone"))
			else local hpot = usable(ITEMS.healing); if hpot then set(itemHint(hpot, "Low health: healing potion")) end end
		end
	end

	-- 3. the enemy's buffs: immune, cannot be Feared, or worth a Devour
	local u = t.unit
	if aura(u, "Divine Shield", "HELPFUL") or aura(u, "Ice Block", "HELPFUL") then
		immune = true
		local b = aura(u, "Ice Block", "HELPFUL") and "Ice Block" or "Divine Shield"
		if b == "Ice Block" and knows("Life Tap") then set(spellHint("Life Tap", "Ice Block: Life Tap" .. (knows("Health Funnel") and " and Health Funnel" or "") .. ", DoT again after", { immune = true }))
		else set(iconHint(ICON.wait, b .. ": stop spending, DoT again when it drops", { immune = true })) end
	end
	local nf = anyAura(u, NO_FEAR, "HELPFUL")
	if nf then
		immune = true
		if nf == "Fear Ward" and strip then set(iconHint(ICON.devour, "Fear Ward: Devour Magic it, then Fear", { immune = true }))
		elseif ready("Death Coil") then set(spellHint("Death Coil", nf .. ": no Fear now. Death Coil instead", { immune = true }))
		else set(iconHint(ICON.note, nf .. ": no Fear now. DoT and drain until it ends", { immune = true })) end
	end
	if aura(u, "Bestial Wrath", "HELPFUL") and ready("Death Coil") then set(spellHint("Death Coil", "Bestial Wrath: Death Coil the hunter")) end
	-- Forever: Curse of Recklessness only lowers armor now, and the cursed target cannot be Feared (wowcamp.fun, 18 Dec 2026)
	if not nf and aura(u, "Curse of Recklessness", "HARMFUL") then
		immune = true
		if ready("Death Coil") then set(spellHint("Death Coil", "Curse of Recklessness on him: Fear fails. Death Coil instead", { immune = true }))
		else set(iconHint(ICON.note, "Curse of Recklessness on him: Fear fails. Put Tongues or Exhaustion on instead", { immune = true })) end
	end

	-- 4. what he is casting
	local c = t.casting
	if not c and FEL_CLASSES[class] and class ~= "HUNTER" and UI.castLive then       -- in a fight the game hides what he casts, not that he casts
		local on, _, _, trade = UI.castLive(u)
		if on and not trade then
			local fearOn = false
			pcall(function() fearOn = UI.comboUp and UI.comboUp("Fear") == true end)
			if lock then set(iconHint(ICON.lock, "He is casting: Spell Lock if it is a heal or a big spell"))
			elseif ready("Death Coil") then set(spellHint("Death Coil", "He is casting: Death Coil stops it if it is a heal or a big spell"))
			elseif class ~= "MAGE" and not immune and not fearOn and knows("Fear") then set(spellHint("Fear", "He is casting: Fear if it is a long heal")) end
		end
	end
	if c then
		if HEALS[c] then
			if lock then set(iconHint(ICON.lock, "Healing (" .. c .. "): Spell Lock now"))
			elseif not immune and knows("Fear") then set(spellHint("Fear", "Healing (" .. c .. "): Fear now"))
			elseif ready("Death Coil") then set(spellHint("Death Coil", "Healing (" .. c .. "): Death Coil interrupts it"))
			elseif knows("Curse of Tongues") then set(spellHint("Curse of Tongues", "Healing: Curse of Tongues slows his heals")) end
		elseif c == "Fear" and ready("Death Coil") then set(spellHint("Death Coil", "He is casting Fear: Death Coil stops it"))
		elseif LOCKABLE[c] and lock then
			local okl, lvl = pcall(UnitLevel, "player")
			set(iconHint(ICON.lock, "Casting " .. c .. ": Spell Lock now (locks that school " .. (((okl and num(lvl)) or 0) >= 52 and "8" or "6") .. " sec)"))
		elseif SHADOW_CASTS[c] and ready("Shadow Ward") then set(spellHint("Shadow Ward", "Casting " .. c .. ": Shadow Ward"))
		elseif c == "Aimed Shot" or c == "Sniper Shot" then set(iconHint(ICON.note, c .. ": break line of sight or get inside 8 yards")) end
	end

	-- 5. a buff to strip
	if strip then
		local b = anyAura(u, DEVOUR_BUFFS, "HELPFUL")
		if b and b ~= "Fear Ward" then addAlso(iconHint(ICON.devour, "Devour Magic: take his " .. b)) end
	end

	-- 6. shaman totems
	if class == "SHAMAN" then
		if totemInView("Tremor Totem") then immune = true; set(iconHint(ICON.note, "Tremor Totem up: wand it before you Fear", { immune = true })) end
		if totemInView("Grounding Totem") then set(iconHint(ICON.note, "Grounding Totem: pop it with Corruption before Coil or Fear")) end
	end

	-- 7. his own debuffs that change the plan
	if aura("player", "Viper Sting", "HARMFUL") then addAlso(iconHint(ICON.note, "Viper Sting (a poison, Devour cannot take it): short casts, Life Tap")) end
	if aura("player", "Mortal Strike", "HARMFUL") then addAlso(iconHint(ICON.note, "Mortal Strike: healing halved, Healthstone early")) end
	if aura("player", "Death Mark", "HARMFUL") then addAlso(iconHint(ICON.note, "Death Mark bursts in 6 sec: Shadow Ward or Healthstone ready")) end

	-- 8. the opening: the right potion, Felhunter, Perception against a rogue
	local fresh = not inCombat() or (UI.combatSince and UI.combatSince() or 99) < 6
	if fresh then
		for _, p in ipairs(OPEN_POTION[class] or {}) do
			local id = usable(ITEMS[p[1]])
			if id then addAlso(itemHint(id, p[2])); break end
		end
		if class == "MAGE" then local j = usable(ITEMS.jujuChill); if j then addAlso(itemHint(j, "Juju Chill: +15 Frost resistance")) end end
		if class == "ROGUE" and ready("Perception") then addAlso(iconHint(ICON.perception, "Perception: spot him in stealth")) end
		if FEL_CLASSES[class] and not fel and not inCombat() and knows("Summon Felhunter") then addAlso(spellHint("Felhunter", "Summon the Felhunter for this one")) end
		local okr, _, race = pcall(UnitRace, u)
		if okr and str(race) == "Orc" then addAlso(iconHint(ICON.note, "Orc: Shatter Curse clears your bane and curse. Reapply both after it")) end
	end

	if not main and #also > 0 then main = table.remove(also, 1) end
	if not main then return nil end
	main.also = also
	if immune then main.immune = true end
	return main
end

-- The plan as steps (2 Jan 2027), from the player's own matchup notes, kept only where they agree with this game's spell data:
-- Will to Survive removes stuns and nothing else, so never for a fear, a silence or a Freezing Trap. Same "needs" as the rows above.
local BEST = { ROGUE = { "Voidwalker", "Succubus" }, WARRIOR = { "Voidwalker", "Succubus" }, HUNTER = { "Felhunter", "Voidwalker" }, MAGE = { "Felhunter" }, PRIEST = { "Felhunter" },
	WARLOCK = { "Felhunter" }, SHAMAN = { "Felhunter" }, DRUID = { "Felhunter" }, PALADIN = { "Felhunter", "Voidwalker" } }
local PLANS = {
	ROGUE = { before = { { "Perception near flags and chokepoints.", "Perception" }, { "Healthstone ready, no Life Tap near him." } },
		opener = { { "Let Cheap Shot run." }, { "Sacrifice for the shield.", "pet:Voidwalker" }, { "Seduce him.", "pet:Succubus" }, { "Will to Survive is for Kidney Shot." }, { "Then Death Coil.", "Death Coil" }, { "Then Fear.", "-Death Coil" } },
		pressure = { { "Corruption and Agony at once, so Vanish cannot reset the fight." }, { "Start a Fear and cancel it to bait Kick, then Fear for real." }, { "Drain Life." } },
		watch = { { "Kicked: Searing Pain.", "Searing Pain" }, { "His Sap keeps him stealthed here." } } },
	WARRIOR = { before = { { "Start at 25 yd: in combat he cannot Charge, only Intercept." } },
		opener = { { "Every DoT, then slow or weaken him." }, { "Sacrifice when he reaches you.", "pet:Voidwalker" } },
		pressure = { { "Fear, drain, keep the distance." }, { "Coil, then Fear as it ends.", "Death Coil" } },
		watch = { { "No Fear during Berserker Rage or Death Wish." }, { "Stay over 20% (Execute)." } } },
	HUNTER = { before = { { "Come in behind cover." } },
		opener = { { "Run at him: inside 8 yd he cannot shoot." }, { "DoT the hunter first, then his beast." } },
		pressure = { { "Fear the hunter, not the beast." }, { "Bestial Wrath: Coil him.", "Death Coil" }, { "Sacrifice against the beast.", "pet:Voidwalker" } },
		watch = { { "Frozen or rooted: Devour it off you.", "fel" }, { "Will to Survive does not break Freezing Trap." }, { "Viper Sting is a poison: Devour cannot take it." }, { "Feign Death: target him again." } } },
	MAGE = { before = { { "Felhunter attacks him: hits push his casts back.", "fel" } },
		opener = { { "Devour Ice Barrier.", "devour" }, { "Agony, Tongues, Corruption. He clears one curse per cast, so keep both on." } },
		pressure = { { "Start a Fear and cancel it to bait Counterspell, then Fear." }, { "Coil if he Blinks out.", "Death Coil" } },
		watch = { { "Polymorph: Spell Lock the cast.", "lock" }, { "Polymorph: Devour it off you.", "fel" }, { "Polymorph: trinket it.", "trinket", "-fel" }, { "Frost Nova: Devour it off you.", "fel" }, { "Counterspelled: Fire spells." } } },
	PRIEST = { before = { { "Stay out of his 8 yd: Psychic Scream." } },
		opener = { { "Agony, Tongues, Corruption. He cannot remove the bane or the curse." }, { "Devour Shield and Fear Ward.", "devour" } },
		pressure = { { "Fear, then Drain Life." }, { "Spell Lock Mind Blast, Mana Burn or a big heal.", "lock" }, { "Coil ignores Fear Ward.", "Death Coil" } },
		watch = { { "Scream or Silence: Devour it off you.", "fel" }, { "Scream or Silence: trinket, Will to Survive does not work.", "trinket", "-fel" }, { "He dispels Corruption: put it back." } } },
	WARLOCK = { before = { { "Shadow Ward before he casts.", "Shadow Ward" } },
		opener = { { "Agony, Tongues, Corruption, then Fear first." }, { "Searing Pain baits his Spell Lock.", "Searing Pain" } },
		pressure = { { "Spell Lock his Fear.", "lock" }, { "Banish his Felhunter.", "Banish" }, { "Drain Life." } },
		watch = { { "His Coil is only 3 sec: wait it out." }, { "Feared: Devour it off you.", "fel" } } },
	SHAMAN = { before = { { "Look for Tremor and Grounding totems." } },
		opener = { { "Wand the totems, then Agony, Tongues, Corruption." }, { "He cannot remove curses." } },
		pressure = { { "Fear only with no Tremor up." }, { "Spell Lock his heals.", "lock" }, { "Drain Life." } },
		watch = { { "Earth Shock locks a school: Immolate.", "Immolate" }, { "Purge took your armor: recast it." } } },
	DRUID = { before = { { "Watch for a stealthed Cat." } },
		opener = { { "Agony, Corruption, Tongues. He removes bane and curse: put them back." } },
		pressure = { { "Fear him when he leaves form to heal." }, { "Spell Lock the heal.", "lock" }, { "Devour Rejuvenation, Barkskin, Innervate.", "devour" } },
		watch = { { "Roots: you can still cast." }, { "Bash is a stun: Will to Survive." } } },
	PALADIN = { before = { { "Start at range, stay out of melee." } },
		opener = { { "Agony, a curse, Corruption. He cannot remove the bane or the curse." } },
		pressure = { { "Fear, then Drain Life." }, { "Spell Lock Holy Light.", "lock" }, { "Devour Blessing of Freedom.", "devour" }, { "Sacrifice for his burst.", "pet:Voidwalker" } },
		watch = { { "Hammer of Justice: Devour it or Will to Survive.", "fel" }, { "Will to Survive is for Hammer of Justice.", "-fel" }, { "Bubble: run, then put every DoT back." } } },
}
local function planHas(need)
	local fam = type(need) == "string" and need:match("^pet:(.+)$")
	if fam then return petFamily() == fam end
	return has(need)
end
function UI.pvpPlan(class)
	local p = PLANS[class or ""]
	if not p then return nil end
	local function line(list)
		local out = {}
		for _, piece in ipairs(list) do
			local ok = true
			for i = 2, #piece do if not planHas(piece[i]) then ok = false end end
			if ok then out[#out + 1] = piece[1] end
		end
		return table.concat(out, " ")
	end
	local fighting = inCombat()
	local since = UI.combatSince and num(UI.combatSince()) or 99
	local out = {}
	local function add(name, text, isNow) if text ~= "" then out[#out + 1] = { name = name, text = text, now = isNow or false } end end
	if not fighting then
		local fam, demon = petFamily(), nil
		for _, d in ipairs(BEST[class]) do if d == fam then demon = d .. " is right for him." end end
		if not demon then for _, d in ipairs(BEST[class]) do if knows("Summon " .. d) then demon = "Best demon: " .. d .. " (a soul shard)."; break end end end
		add("Before", ((demon and demon .. " ") or "") .. line(p.before), true)
		add("Opener", line(p.opener))
	else
		add("Opener", line(p.opener), since < 6)
		add("Then", line(p.pressure), since >= 6)
	end
	add("Watch", line(p.watch))
	return out
end
UI.petSpellState, UI.petFamilyName, UI.pvpTrinket, UI.petAuto = petSpell, petFamily, trinket, petAuto
function UI.healPotion() return usable(ITEMS.healing) end
function UI.devourable(unit) return anyAura(unit, DEVOUR_BUFFS, "HELPFUL") end
function UI.magicControl(name) return MAGIC_CC[name or ""] == true end
function UI.worthLock(name) return HEALS[name or ""] == true or LOCKABLE[name or ""] == true end
function UI.shadowCast(name) return SHADOW_CASTS[name or ""] == true end
