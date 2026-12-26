-- WoWFeed range: how far your target is, in yards, live, and what that distance means in this matchup (added 12 Dec 2026).
--
-- Addons are not told enemy positions. Two things are still plain numbers, even in combat:
--   1. The game's own range checks: CheckInteractDistance (about 10, 11 and 28 yards) and whether each of your spells is in range
--      (Fear 20, Shadow Bolt 30 ...). They give a bracket that is always right but coarse.
--   2. The size of the target's nameplate. The game shrinks plates with distance by its own settings. This file sets those settings
--      so the shrink runs in a straight line from full size at the camera to nameplateMinScale at 60 yards, then reads the plate's
--      size back and turns it into yards. The camera sits behind you, so the result is corrected by your camera zoom and, every time
--      the bracket from (1) proves it wrong, nudged back inside the bracket (self-calibrating).
-- The plates of far enemies therefore look a little smaller than before. /wfrange off puts the game's own settings back.
local UI = WoWFeedUI
if not UI then return end

local MIN_SCALE, MAX_DIST = 0.55, 60
local CVARS = { nameplateMinScale = tostring(MIN_SCALE), nameplateMaxScale = "1", nameplateMaxScaleDistance = "0", nameplateMinScaleDistance = "0" }
local function plain(v) return v ~= nil and not (issecretvalue and issecretvalue(v)) end
local function store()
	WoWFeedDB = WoWFeedDB or {}
	WoWFeedDB.range = WoWFeedDB.range or {}
	return WoWFeedDB.range
end

-- ---------------------------------------------------------------------------------------------------------------------------
-- Setting the plate shrink (only outside combat: the game refuses these settings in a fight)
local function applyCvars()
	local R = store()
	if R.off or InCombatLockdown() then return end
	R.orig = R.orig or {}
	for k, v in pairs(CVARS) do
		local cur = GetCVar(k)
		if cur and cur ~= v then
			if R.orig[k] == nil then R.orig[k] = cur end
			pcall(SetCVar, k, v)
		end
	end
end
local function restoreCvars()
	local R = store()
	if InCombatLockdown() then return false end
	for k, v in pairs(R.orig or {}) do pcall(SetCVar, k, v) end
	R.orig = nil
	return true
end

-- ---------------------------------------------------------------------------------------------------------------------------
-- The bracket: what the game's range checks prove
local SPELLS = {           -- your spells by range; a spell you do not know is skipped (the bracket is just coarser)
	-- Wowhead Forever (checked 26 Dec 2026): Fear and Drain Life 20 yd; Drain Soul, Wrack, Death Coil, Corruption, Shadow Bolt 30 yd
	{ "Fear", 20 }, { "Drain Life", 20 },
	{ "Shadow Bolt", 30 }, { "Corruption", 30 }, { "Drain Soul", 30 }, { "Immolate", 30 }, { "Searing Pain", 30 },
}
local spellRange = {}      -- name -> yards, filled from the game (C_Spell.GetSpellInfo maxRange) when it tells
local function knownSpell(name)
	local ok, r = pcall(function() return IsPlayerSpell and C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(name) end)
	return ok and r and r.spellID and IsPlayerSpell(r.spellID) and r or nil
end
local function inSpell(name, u)
	if not (C_Spell and C_Spell.IsSpellInRange) then return nil end
	local ok, r = pcall(C_Spell.IsSpellInRange, name, u)
	if not ok or not plain(r) or r == nil then return nil end
	return r == true or r == 1
end
local function interact(u, idx)
	if not CheckInteractDistance then return nil end
	-- in combat the game allows this check on enemies only (protected for other units since the 10.2 hotfixes of 16 Nov and
	-- 11 Dec 2023): asking about a friendly unit then raises ADDON_ACTION_BLOCKED, which pcall does not stop
	if InCombatLockdown and InCombatLockdown() then
		local ok, foe = pcall(UnitCanAttack, "player", u)
		if not (ok and plain(foe) and foe) then return nil end
	end
	local ok, r = pcall(CheckInteractDistance, u, idx)
	if not ok or not plain(r) then return nil end
	return r == true or r == 1
end
local CHECKS                -- { yards, test(u) } sorted by yards
local function buildChecks()
	CHECKS = {
		{ 9.9, function(u) return interact(u, 3) end },    -- duel range
		{ 11.1, function(u) return interact(u, 2) end },   -- trade range
		{ 28, function(u) return interact(u, 4) end },     -- follow range
	}
	for _, s in ipairs(SPELLS) do
		local info = knownSpell(s[1])
		if info then
			local yd = (plain(info.maxRange) and type(info.maxRange) == "number" and info.maxRange > 0) and info.maxRange or s[2]
			spellRange[s[1]] = yd
			CHECKS[#CHECKS + 1] = { yd, function(u) return inSpell(s[1], u) end }
		end
	end
	table.sort(CHECKS, function(a, b) return a[1] < b[1] end)
end
-- lo, hi: the target is farther than lo and nearer than hi (hi = nil: farther than every check)
local function bracket(u)
	if not CHECKS then buildChecks() end
	local lo, hi = 0, nil
	for _, c in ipairs(CHECKS) do
		local r = c[2](u)
		if r == true then hi = (hi and min(hi, c[1])) or c[1]
		elseif r == false then lo = max(lo, c[1]) end
	end
	return lo, hi
end

-- ---------------------------------------------------------------------------------------------------------------------------
-- The plate: continuous distance from its size
local function plateScale(u)
	local s
	pcall(function()
		local f = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(u)
		if not f or not f:IsShown() then return end
		local e, base = f:GetEffectiveScale(), UIParent:GetEffectiveScale()
		if plain(e) and plain(base) and base > 0 then s = e / base end
	end)
	if not s then return nil end
	local sel = tonumber(GetCVar("nameplateSelectedScale") or "1") or 1
	local glob = tonumber(GetCVar("nameplateGlobalScale") or "1") or 1
	if UnitIsUnit(u, "target") and sel > 0 then s = s / sel end
	if glob > 0 then s = s / glob end
	return s
end
local bias                  -- yards between the camera and you along the line to the target (learned)
local function zoom()
	local ok, z = pcall(GetCameraZoom)
	return (ok and plain(z) and type(z) == "number") and z or 6
end

-- UI.rangeNow(u): { d = yards (best estimate), lo, hi = what the game proves, live = true when the plate gave a reading }
function UI.rangeNow(u)
	u = u or "target"
	if not UnitExists(u) then return nil end
	local lo, hi = bracket(u)
	local res = { lo = lo, hi = hi }
	local s = (not store().off) and plateScale(u)
	if s and s > 0 and s <= 1.05 then
		local cam = (1 - min(1, s)) / (1 - MIN_SCALE) * MAX_DIST
		bias = bias or zoom()
		local d = max(0, cam - bias)
		local want = d
		if d < lo then want = lo + 0.5 elseif hi and d > hi then want = hi - 0.5 end
		if want ~= d then bias = bias + 0.35 * (d - want); d = want end      -- the bracket proved the plate reading wrong: learn
		res.d, res.live, res.raw = d, true, s
	else
		res.d = hi and ((lo + hi) / 2) or max(lo + 3, 32)
	end
	return res
end

-- ---------------------------------------------------------------------------------------------------------------------------
-- What each distance means against each class. Zones run from yards a to b; the colour says how good it is for you there:
-- "red" his best range or his crowd control reaches you, "gold" even, "green" yours. `go` is which way to move: "out", "in", "hold".
-- Yards are Classic/Forever spell data (Wowhead Forever); `why` is what the zone is about, kept to a few words.
local Z = {
	PRIEST = {
		{ 0, 9, "red", "out", "Psychic Scream (8 yd)" },
		{ 9, 20, "green", "hold", "Fear him; his Silence reaches" },
		{ 20, 30, "gold", "in", "past Silence, in Mind Blast" },
		{ 30, 40, "gold", "in", "out of your range" },
	},
	MAGE = {
		{ 0, 11, "red", "out", "Frost Nova / Cone of Cold (10)" },
		{ 11, 20, "green", "hold", "Fear range, outside Nova" },
		{ 20, 30, "gold", "in", "DoTs only; he blinks to 30" },
		{ 30, 40, "red", "in", "Fireball reaches, you don't" },
	},
	WARRIOR = {
		{ 0, 10, "red", "out", "melee, Intimidating Shout (10)" },
		{ 10, 25, "gold", "out", "Charge / Intercept (8-25)" },
		{ 25, 30, "green", "hold", "DoT him: past Charge" },
		{ 30, 40, "gold", "in", "out of your range" },
	},
	ROGUE = {
		{ 0, 6, "red", "out", "melee: Kick, Gouge, Kidney" },
		{ 6, 10, "red", "out", "Blind range (10)" },
		{ 10, 20, "green", "hold", "Fear range" },
		{ 20, 30, "green", "hold", "DoTs, keep him slowed" },
		{ 30, 40, "gold", "in", "out of your range" },
	},
	HUNTER = {
		{ 0, 5, "gold", "hold", "his melee: Wing Clip, Fear him" },
		{ 5, 8, "green", "hold", "dead zone (5-8): no shots" },
		{ 8, 15, "red", "in", "Scatter Shot (15): close in" },
		{ 15, 30, "red", "in", "his best range: close in" },
		{ 30, 40, "red", "in", "he out-ranges you (35)" },
	},
	WARLOCK = {
		{ 0, 10, "red", "out", "Howl of Terror (10)" },
		{ 10, 20, "gold", "hold", "both Fear range: Spell Lock his" },
		{ 20, 30, "green", "hold", "past his Fear; Coil, Spell Lock reach" },
		{ 30, 40, "gold", "in", "out of your range" },
	},
	SHAMAN = {
		{ 0, 6, "red", "out", "melee: Stormstrike" },
		{ 6, 20, "red", "out", "Earth / Frost Shock (20)" },
		{ 20, 30, "green", "hold", "past his shocks, DoTs land" },
		{ 30, 40, "gold", "in", "out of your range" },
	},
	DRUID = {
		{ 0, 6, "red", "out", "Bash (melee)" },
		{ 6, 20, "green", "hold", "Fear; Feral Charge reaches (8-25)" },
		{ 20, 30, "gold", "hold", "DoTs; his Roots reach (30)" },
		{ 30, 40, "gold", "in", "out of your range" },
	},
	PALADIN = {
		{ 0, 11, "red", "out", "Hammer of Justice (10)" },
		{ 11, 20, "green", "hold", "Fear; Repentance reaches (20)" },
		{ 20, 30, "green", "hold", "DoTs, past Repentance" },
		{ 30, 40, "gold", "in", "out of your range" },
	},
}
UI.RANGE_ZONES = Z
function UI.rangeZones(class) return class and Z[class] end
function UI.rangeZoneAt(zones, d)
	if not zones or not d then return nil end
	for _, z in ipairs(zones) do if d >= z[1] and d < z[2] then return z end end
	return zones[#zones]
end

-- ---------------------------------------------------------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:RegisterEvent("SPELLS_CHANGED")
ev:SetScript("OnEvent", function(_, e)
	if e == "SPELLS_CHANGED" then CHECKS = nil return end
	pcall(applyCvars)
end)

SLASH_WFRANGE1 = "/wfrange"
SlashCmdList.WFRANGE = function(msg)
	msg = (msg or ""):lower()
	local R = store()
	if msg == "off" then
		R.off = true
		print("|cff00ff00WoWFeed|r range from nameplate size off" .. (restoreCvars() and ", game settings restored" or " (settings restore after this fight)"))
		return
	elseif msg == "on" then
		R.off = nil; applyCvars(); print("|cff00ff00WoWFeed|r range from nameplate size on"); return
	end
	local r = UI.rangeNow("target")
	if not r then print("|cff00ff00WoWFeed|r range: no target") return end
	print(("|cff00ff00WoWFeed|r range: %s yd (%s), game proves %d to %s yd, plate %s, camera %.1f, bias %s"):format(
		r.d and ("%.1f"):format(r.d) or "?", r.live and "live from the plate" or "bracket only", r.lo, r.hi and tostring(r.hi) or "far",
		r.raw and ("%.3f"):format(r.raw) or "none", zoom(), bias and ("%.1f"):format(bias) or "-"))
end
