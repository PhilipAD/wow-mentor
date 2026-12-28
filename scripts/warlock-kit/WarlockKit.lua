-- WarlockKit: one-click installer for the Warlock PvP+PvE macro kit (WoW Forever 1.60.1, Interface 16001).
-- Nothing is cast, run or automated here: each Install button calls CreateMacro/EditMacro (account macros) and
-- PickupMacro, so the macro lands on your cursor to drop on an action bar. Out of combat only. /wk undo reverts the last one; /wk restore puts back every macro of yours the kit replaced.
-- /wk = window, /wk list = print all, /wk all = create/update every macro, /wk undo, /wk install <Name>
-- Lua 5.1 (no goto, no //).

local ACCOUNT_MAX = (Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_ACCOUNT_MACROS) or 120
local MACROS = {
    { name = "Focus", set = "shared", body = "#showtooltip Focus\n/clearfocus [mod:shift]\n/focus [nomod,@mouseover,harm,nodead][nomod]", why = "Set focus: hover an enemy + press = focus; no mouseover = current target; Shift = clear focus." },
    { name = "Fear", set = "shared", body = "#showtooltip Fear\n/cast [mod:shift,@focus,harm,nodead] Fear; [harm,nodead] Fear; [@mouseover,harm,nodead] Fear; Fear", why = "Fear on the current target, else the hostile mouseover. Shift = focus (if it is a live hostile)." },
    { name = "Howl", set = "shared", body = "#showtooltip Howl of Terror\n/cast [known:Howl of Terror] Howl of Terror", why = "Howl of Terror (level 40, 2s cast, 40s cd). No-op until trained; never errors before that." },
    { name = "DeathCoil", set = "shared", body = "#showtooltip Death Coil\n/cast [mod:shift,@focus,harm,nodead,known:Death Coil] Death Coil; [harm,nodead,known:Death Coil] Death Coil; [@mouseover,harm,nodead,known:Death Coil] Death Coil; [known:Death Coil] Death Coil", why = "Death Coil (level 42). Shift = focus, else your hostile target, else the hostile mouseover. No-op until trained." },
    { name = "Seduce", set = "shared", body = "#showtooltip Seduction\n/petpassive\n/cast [mod:shift,@focus,harm,nodead,pet:Succubus] Seduction; [harm,nodead,pet:Succubus] Seduction; [@mouseover,harm,nodead,pet:Succubus] Seduction; [pet:Succubus] Seduction", why = "Succubus Seduce: she goes passive first (her Lash would break it). Shift = focus, else your hostile target, else the hostile mouseover. Only fires with Succubus out." },
    { name = "SpellLock", set = "shared", body = "#showtooltip Spell Lock\n/cast [mod:shift,@focus,harm,nodead,pet:Felhunter] Spell Lock; [harm,nodead,pet:Felhunter] Spell Lock; [@mouseover,harm,nodead,pet:Felhunter] Spell Lock; [pet:Felhunter] Spell Lock", why = "Felhunter Spell Lock: Shift = focus, else your hostile target, else the hostile mouseover. Only fires with the Felhunter out; silence has no DR, school lock 6s (8s from rank 2 at 52)." },
    { name = "Devour", set = "shared", body = "#showtooltip Devour Magic\n/cast [mod:shift,pet:Felhunter] Devour Magic; [@mouseover,help,nodead,pet:Felhunter] Devour Magic; [@player,pet:Felhunter] Devour Magic", why = "Devour Magic: no modifier = on the friendly mouseover else on yourself (cleanse Fear/Polymorph/roots); Shift = on the current enemy target (strip their buff). Felhunter only." },
    { name = "PetAttack", set = "shared", body = "#showtooltip Attack\n/petattack", why = "Send the pet at your current target (pair with a DoT key or use alone after a swap)." },
    { name = "PetPassive", set = "shared", body = "#showtooltip Passive\n/petpassive\n/petfollow", why = "Pet passive + follow: stop pulls, park it, set up a Seduce/CC or avoid pet-breaking." },
    { name = "PetDefense", set = "shared", body = "#showtooltip Defensive\n/petdefensive", why = "Pet defensive: attacks what attacks you, returns to you out of combat. Solo default." },
    { name = "PetTauntOff", set = "shared", body = "#showtooltip Pet Taunt Off\n/petautocastoff Torment\n/petautocastoff Suffering", why = "Turn off Voidwalker Torment and Suffering (group/raid: never pull off the tank)." },
    { name = "PetTauntOn", set = "shared", body = "#showtooltip Pet Taunt On\n/petautocaston Torment", why = "Turn Torment back on (solo tanking)." },
    { name = "PetLashOff", set = "shared", body = "#showtooltip Lash Off\n/petautocastoff Lash of Pain", why = "Stop the Succubus auto-casting Lash of Pain (pure Seduction / parked pet)." },
    { name = "PetSwap", set = "shared", body = "#showtooltip Summon Felhunter\n/cast [mod:shift,known:Summon Voidwalker] Summon Voidwalker; [mod:ctrl,known:Summon Succubus] Summon Succubus; [mod:alt] Summon Imp; [known:Summon Felhunter] Summon Felhunter; Summon Imp", why = "One key, four demons: Shift=Voidwalker, Ctrl=Succubus, Alt=Imp, no modifier=Felhunter (falls back to Imp until the Felhunter quest is done). Swap between pulls: your demon is stunned while a new one is summoned." },
    { name = "Healthstone", set = "shared", body = "#showtooltip Healthstone\n/use Healthstone", why = "Use your Healthstone (separate cooldown from potions; make a fresh one after every fight/login)." },
    { name = "HealPot", set = "shared", body = "#showtooltip Greater Healing Potion\n/use Greater Healing Potion", why = "Use a healing potion (shares the 2-minute potion cooldown with other potions)." },
    { name = "Trinket", set = "shared", body = "#showtooltip Satchel of Potions\n/use 13", why = "Use trinket slot 13 (currently Satchel of Potions: random potion, 10 min cd). Swap to a PvP trinket/Insignia when you get one." },
    { name = "WillSurvive", set = "shared", body = "#showtooltip Will to Survive\n/cast Will to Survive", why = "Human racial: instantly removes all Stun effects, 3 min cooldown (your Kidney Shot / Cheap Shot answer)." },
    { name = "Soulstone", set = "shared", body = "#showtooltip Minor Soulstone\n/use [@mouseover,help,nodead] Minor Soulstone; [@player] Minor Soulstone", why = "Use a Soulstone on a friendly mouseover, else on yourself. Replace the item name with your highest rank (Minor/Lesser/Greater/Major Soulstone)." },
    { name = "LifeTap", set = "shared", body = "#showtooltip Life Tap\n/cast Life Tap", why = "Life Tap (Improved Life Tap 2/2 = +20%). Tap before a pull or when low; never with a rogue nearby." },
    { name = "ShadowWard", set = "shared", body = "#showtooltip Shadow Ward\n/cast Shadow Ward", why = "Shadow Ward vs Shadow damage (Warlock/Priest/SPriest burst, Shadow Bolt)." },
    { name = "Banish", set = "shared", body = "#showtooltip Banish\n/cast [mod:shift,@focus,harm,nodead] Banish; [harm,nodead] Banish; [@mouseover,harm,nodead] Banish; Banish", why = "Banish a demon/elemental: Shift = focus, else your hostile target, else the hostile mouseover (one at a time, 20s; use on Felhunter/Succubus/Voidwalker or dungeon elementals)." },
    { name = "CurseTongue", set = "shared", body = "#showtooltip Curse of Tongues\n/cast [mod:shift,@focus,harm,nodead] Curse of Tongues; [harm,nodead] Curse of Tongues; [@mouseover,harm,nodead] Curse of Tongues; Curse of Tongues", why = "Curse of Tongues (+50% cast time at rank 1): Shift = focus, else your hostile target, else the hostile mouseover. The anti-healer/anti-caster curse; only Orc Shatter Curse / cleanse removes it." },
    { name = "Exhaust", set = "shared", body = "#showtooltip Curse of Exhaustion\n/cast [mod:shift,@focus,harm,nodead,known:Curse of Exhaustion][harm,nodead,known:Curse of Exhaustion][@mouseover,harm,nodead,known:Curse of Exhaustion][known:Curse of Exhaustion] Curse of Exhaustion", why = "Curse of Exhaustion (30% slow, 12s; Amplify Curse before it for the bigger slow): Shift = focus, else your hostile target, else the hostile mouseover. No-op if the talent is not learned." },
    { name = "CurseElems", set = "shared", body = "#showtooltip Curse of the Elements\n/cast [mod:shift,@focus,harm,nodead] Curse of the Elements; [harm,nodead] Curse of the Elements; [@mouseover,harm,nodead] Curse of the Elements; Curse of the Elements", why = "Curse of the Elements (all magic res -30, +4/6/8/10% magic damage taken by rank: raid caster debuff, PvE default). Shift = focus, else your hostile target, else the hostile mouseover." },
    { name = "CurseSel", set = "shared", body = "#showtooltip Curse of the Elements\n/cast [mod:shift] Curse of Tongues; [mod:ctrl,known:Curse of Exhaustion] Curse of Exhaustion; [mod:alt] Curse of the Elements; [nomod] Curse of Weakness", why = "One curse key for PvE/PvP: Shift = Tongues, Ctrl = Exhaustion, Alt = Elements, no modifier = Weakness (tank/melee damage reduction; -attack power)." },
    { name = "Corruption", set = "shared", body = "#showtooltip Corruption\n/cast [mod:shift,@focus,harm,nodead] Corruption; [harm,nodead] Corruption; [@mouseover,harm,nodead] Corruption; Corruption", why = "Corruption (instant, 5/5 Improved Corruption): Shift = focus, else your hostile target, else the mouseover (multi-DoT: hover with no hostile target)." },
    { name = "Bane", set = "shared", body = "#showtooltip Bane of Agony\n/cast [mod:shift,@focus,harm,nodead] Bane of Agony; [harm,nodead] Bane of Agony; [@mouseover,harm,nodead] Bane of Agony; Bane of Agony", why = "Bane of Agony: Shift = focus, else your hostile target, else the hostile mouseover." },
    { name = "Siphon", set = "shared", body = "#showtooltip Siphon Life\n/cast [mod:shift,@focus,harm,nodead,known:Siphon Life] Siphon Life; [harm,nodead,known:Siphon Life] Siphon Life; [@mouseover,harm,nodead,known:Siphon Life] Siphon Life; [known:Siphon Life] Siphon Life", why = "Siphon Life: Shift = focus, else your hostile target, else the hostile mouseover. Needs the talent (you have it)." },
    { name = "Immolate", set = "shared", body = "#showtooltip Immolate\n/cast [mod:shift,@focus,harm,nodead] Immolate; [harm,nodead] Immolate; [@mouseover,harm,nodead] Immolate; Immolate", why = "Immolate (Fire; your big mana cost, cast on elites/big mobs only while leveling): Shift = focus, else your hostile target, else the hostile mouseover." },
    { name = "ShadowBolt", set = "shared", body = "#showtooltip Shadow Bolt\n/cast Shadow Bolt", why = "Shadow Bolt: hard-cast only on a Nightfall proc (Shadow Trance) while leveling/PvP; PvE filler in the Shadow build." },
    { name = "SearingPain", set = "shared", body = "#showtooltip Searing Pain\n/cast Searing Pain", why = "Searing Pain (Fire, short cast): the answer while Shadow is locked out (school interrupt) and the kick-bait spell in PvP." },
    { name = "Wand", set = "shared", body = "#showtooltip Shoot\n/cast Shoot", why = "Shoot with the wand (0.5s stand-still now; kills runners, totems, finish low mobs; drifts off at range)." },
    { name = "Bomb", set = "shared", body = "#showtooltip Rough Copper Bomb\n/use [@cursor] Rough Copper Bomb", why = "Use an Engineering bomb at the cursor: Rough Copper Bomb (Eng 30: 22-28 Fire + 1s stun in 3 yds, 1 min cd). Once Eng 55: SAF-T Copper Bomb; Eng 85: Satchel of Copper Bombs (thrown)." },
    { name = "StopCast", set = "shared", body = "#showtooltip Stop Casting\n/stopcasting", why = "Stop casting: cancel a Searing Pain to bait a kick, break your own channel or abort a cast." },
    { name = "Perception", set = "pvp", body = "#showtooltip Perception\n/cast Perception", why = "Human racial Perception (stealth detection, 20s): pop it when a Rogue is about to open or after he Vanishs." },
    { name = "DotsSeq", set = "pve", body = "#showtooltip Corruption\n/castsequence reset=target/15 Corruption, Bane of Agony, Siphon Life", why = "One-button DoT opener: press 3 times = Corruption, Bane of Agony, Siphon Life; resets when your target changes (or after 15s idle)." },
    { name = "TankDot", set = "pve", body = "#showtooltip Corruption\n/cast [@targettarget,harm,nodead] Corruption; [@mouseover,harm,nodead] Corruption; Corruption", why = "DoT the tank's target while you have the tank targeted (target of target), else mouseover, else your target." },
    { name = "Wrack", set = "pve", body = "#showtooltip Wrack\n/cast [known:Wrack,nochanneling] Wrack", why = "Wrack (Affliction capstone at 40): 6s channel; while channelled Corruption/Bane/Siphon tick twice as fast. Never clips another channel." },
    { name = "DrainLife", set = "pve", body = "#showtooltip Drain Life\n/cast [nochanneling:Drain Life] Drain Life", why = "Drain Life: does not clip itself (moving/recast already handled); with all 3 DoTs up Soul Siphon adds 36%." },
    { name = "DrainSoul", set = "pve", body = "#showtooltip Drain Soul\n/cast [nochanneling:Drain Soul] Drain Soul", why = "Drain Soul: shard on kill while channelling; do not start another cast until it ends." },
    { name = "RainOfFire", set = "pve", body = "#showtooltip Rain of Fire\n/cast [@cursor] Rain of Fire", why = "Rain of Fire at the cursor (@cursor: one press, no ground click): ranged AoE for 3+ packed mobs when you cannot stand in them." },
    { name = "Hellfire", set = "pve", body = "#showtooltip Hellfire\n/cast Hellfire", why = "Hellfire: strongest AoE when you can stand in the pack (hurts you; watch threat). Recast to toggle off if the client allows." },
    { name = "HealthFunnel", set = "pve", body = "#showtooltip Health Funnel\n/cast [@pet,nodead] Health Funnel", why = "Health Funnel on your pet (@pet): heal the demon between pulls; cheaper threat than Life Tap? No: it pumps your health into it." },
    { name = "CreateHS", set = "pve", body = "#showtooltip Create Healthstone\n/cast Create Healthstone", why = "Create a Healthstone (highest rank known, needs a soul shard). Hand out to the group in dungeons." },
    { name = "CreateSS", set = "pve", body = "#showtooltip Create Soulstone\n/cast Create Soulstone", why = "Create a Soulstone (highest rank known, needs a shard). Put it on the healer before each boss pull." },
    { name = "Ritual", set = "pve", body = "#showtooltip Ritual of Summoning\n/cast [nocombat] Ritual of Summoning", why = "Ritual of Summoning (out of combat, needs a shard and 2 helpers): the only way to summon a player to a dungeon in Forever." },
}

WarlockKitDB = WarlockKitDB or {}

local function say(msg) print("|cffffcc33WarlockKit|r: " .. msg) end

local function indexOf(name)
	for i = 1, ACCOUNT_MAX do
		local ok, n = pcall(GetMacroInfo, i)
		if ok and n == name then return i end
	end
end

local install

local function confirmReplace(name, m)
	if type(StaticPopupDialogs) == "table" and type(StaticPopup_Show) == "function" then
		if not StaticPopupDialogs["WARLOCKKIT_REPLACE"] then
			StaticPopupDialogs["WARLOCKKIT_REPLACE"] = {
				text = "WarlockKit: replace your existing macro \"%s\" with the kit's version?",
				button1 = OKAY, button2 = CANCEL, timeout = 0, whileDead = true, hideOnEscape = true,
				OnAccept = function(_, data) if data then install(data, true) end end,
			}
		end
		pcall(StaticPopup_Show, "WARLOCKKIT_REPLACE", name, nil, m)
		return
	end
	say("a macro named \"" .. name .. "\" exists with another body. Delete it in /macro and try again.")
end

install = function(m, confirmed, noPickup)
	if InCombatLockdown and InCombatLockdown() then say("macros can't be changed in combat; try again after the fight."); return end
	if type(m) ~= "table" or type(m.name) ~= "string" or type(m.body) ~= "string" then return end
	local len = #m.body
	if len > 255 then say(m.name .. " is too long (" .. len .. "/255)."); return end
	local okI, idx = pcall(indexOf, m.name)
	if not okI then idx = nil end
	local oldIcon, oldBody
	if idx then
		local ok, _, ic, bd = pcall(GetMacroInfo, idx)
		if ok then oldIcon, oldBody = ic, bd end
		if oldBody ~= m.body and not confirmed then confirmReplace(m.name, m); return end
	end
	if MacroFrame and MacroFrame.IsShown and MacroFrame:IsShown() then pcall(HideUIPanel, MacroFrame) end
	local ok, newIndex
	if idx then
		ok, newIndex = pcall(EditMacro, idx, m.name, nil, m.body)
		if ok and type(newIndex) == "number" then
			WarlockKitDB.undo = { name = m.name, created = false, oldIcon = oldIcon, oldBody = oldBody }
			-- the first version of a macro we ever replaced is kept for good: /wk restore puts every one back
			WarlockKitDB.backup = WarlockKitDB.backup or {}
			if oldBody and oldBody ~= m.body and not WarlockKitDB.backup[m.name] then WarlockKitDB.backup[m.name] = { icon = oldIcon, body = oldBody } end
		end
	else
		local okN, acc = pcall(GetNumMacros)
		if okN and type(acc) == "number" and acc >= ACCOUNT_MAX then say("account macros are full (" .. ACCOUNT_MAX .. "); delete one in /macro first."); return end
		ok, newIndex = pcall(CreateMacro, m.name, 134400, m.body, false)
		if ok and type(newIndex) == "number" then WarlockKitDB.undo = { name = m.name, created = true } end
	end
	if not ok or type(newIndex) ~= "number" then say("could not save \"" .. m.name .. "\": " .. tostring(newIndex):sub(1, 90)); return end
	if not noPickup and PickupMacro then pcall(PickupMacro, newIndex) end
	say("\"" .. m.name .. "\" " .. (idx and "updated" or "created") .. (noPickup and "." or " and on your cursor - click an action bar slot to place it."))
end

local function undo()
	if InCombatLockdown and InCombatLockdown() then say("macros can't be changed in combat."); return end
	local u = WarlockKitDB.undo
	if type(u) ~= "table" then say("nothing to undo."); return end
	local idx = indexOf(u.name)
	if not idx then say("macro \"" .. u.name .. "\" is gone already."); WarlockKitDB.undo = nil; return end
	if MacroFrame and MacroFrame.IsShown and MacroFrame:IsShown() then pcall(HideUIPanel, MacroFrame) end
	if u.created then
		pcall(DeleteMacro, idx)
		say("removed \"" .. u.name .. "\".")
	else
		pcall(EditMacro, idx, u.name, u.oldIcon, u.oldBody)
		say("restored your old \"" .. u.name .. "\".")
	end
	WarlockKitDB.undo = nil
end

---------------------------------------------------------------- window
local frame, content
local function build()
	frame = CreateFrame("Frame", "WarlockKitFrame", UIParent, "BasicFrameTemplateWithInset")
	frame:SetSize(660, 540)
	frame:SetPoint("CENTER")
	if UIParent and UIParent.GetCenter then end
	if frame.TitleText then frame.TitleText:SetText("WarlockKit - PvP + PvE macros") end
	frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving); frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("TOPLEFT", 14, -30); hint:SetPoint("TOPRIGHT", -14, -30)
	hint:SetText("Click Install: the macro lands on your cursor - click an action bar slot. Out of combat. Shift = focus, mouseover = hovered enemy.")
	local sf = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
	sf:SetPoint("TOPLEFT", 10, -48); sf:SetPoint("BOTTOMRIGHT", -32, 46)
	content = CreateFrame("Frame", nil, sf)
	content:SetSize(600, #MACROS * 26 + 8)
	sf:SetScrollChild(content)
	for i, m in ipairs(MACROS) do
		local row = CreateFrame("Frame", nil, content)
		row:SetSize(590, 24)
		row:SetPoint("TOPLEFT", 0, -((i - 1) * 26))
		local btn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		btn:SetSize(74, 20)
		btn:SetPoint("LEFT", 0, 0)
		btn:SetText("Install")
		btn:SetScript("OnClick", function() install(m) end)
		local nm = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		nm:SetPoint("LEFT", 82, 0); nm:SetWidth(108); nm:SetJustifyH("LEFT"); nm:SetText(m.name)
		local inf = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		inf:SetPoint("LEFT", 194, 0); inf:SetWidth(392); inf:SetJustifyH("LEFT")
		inf:SetText(string.format("%-6s %3d/255  %s", m.set or "", #m.body, m.why or ""))
	end
	local ub = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	ub:SetSize(110, 22); ub:SetPoint("BOTTOM", 0, 14); ub:SetText("Undo last"); ub:SetScript("OnClick", undo)
	frame:Hide()
end

SLASH_WARLOCKKIT1 = "/wk"
SLASH_WARLOCKKIT2 = "/warlockkit"
SlashCmdList["WARLOCKKIT"] = function(msg)
	msg = string.lower(msg or "")
	if msg == "" then
		if not frame then build() end
		if frame:IsShown() then frame:Hide() else frame:Show() end
	elseif msg == "undo" then undo()
	elseif msg == "restore" then
		if InCombatLockdown and InCombatLockdown() then say("macros can't be changed in combat."); return end
		local n = 0
		for name, b in pairs(WarlockKitDB.backup or {}) do
			local idx = indexOf(name)
			if idx and pcall(EditMacro, idx, name, b.icon, b.body) then n = n + 1 end
		end
		WarlockKitDB.backup = {}
		say(n .. " macro(s) put back as they were before the kit replaced them.")
	elseif msg == "list" then
		for i, m in ipairs(MACROS) do say(string.format("%2d  %-12s %3d/255  %s", i, m.name, #m.body, m.set or "")) end
	elseif msg == "all" then
		for _, m in ipairs(MACROS) do install(m, true, true) end
		say("all " .. #MACROS .. " macros created/updated. Open /macro and drag them onto your bars (or use /wk for one-click install).")
	elseif msg:match("^install%s+") then
		local want = msg:match("^install%s+(%S+)")
		if want then
			for _, m in ipairs(MACROS) do if string.lower(m.name) == want then install(m); return end end
		end
		say("usage: /wk | /wk list | /wk all | /wk undo | /wk restore | /wk install <Name>")
	else
		say("usage: /wk | /wk list | /wk all | /wk undo | /wk restore | /wk install <Name>")
	end
end
