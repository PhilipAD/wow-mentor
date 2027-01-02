-- Click-to-cast on the combo window's spell row (added 28 Dec 2026).
-- Left click casts that spell on your target, Shift-click on your focus. These are the game's own secure action buttons (like an
-- action bar): his click does the casting, nothing is cast by the addon. The game forbids creating, moving or re-aiming such a
-- button in a fight, so:
--   * between fights each button sits exactly on its icon and is aimed at the spell drawn there (checked 5 times a second);
--   * at the pull the row is frozen: the buttons keep their spells and places, and the combo window keeps drawing those same
--     spells in those places (UI.lua reads S.castLock), only their states change. Should the window stop drawing that row in the
--     fight, each button shows its own spell icon, so a click always casts what is shown.
-- /wfcast off | on switches it off and on (out of combat).
local UI = WoWFeedUI
if not UI or not UI.state then return end
local S = UI.state
local TOOL0 = 16       -- 17-23: three demon abilities, pet attack, Will to Survive, Shadow Ward, PvP trinket or Perception
local SLOTS = 23       -- 1-6 the spell row; 7-13 finishers, wand, Life Tap, Healthstone, Drain Life; 14-16 the coach's hints
-- buttons that need a macro: his demon's spells, and who they go on
local MAC = {
	["Spell Lock"] = { pet = "Felhunter", spell = "Spell Lock", id = 19244, tex = "Spell_Shadow_MindRot", text = "/cast [mod:shift,@focus,harm,nodead] Spell Lock; Spell Lock" },
	["Devour his buff"] = { pet = "Felhunter", spell = "Devour Magic", id = 19505, tex = "Spell_Nature_Purge", text = "/cast [mod:shift,@focus,nodead] Devour Magic; Devour Magic" },
	["Devour off you"] = { pet = "Felhunter", spell = "Devour Magic", id = 19505, tex = "Spell_Nature_Purge", text = "/cast [@player] Devour Magic", me = true },
	["Sacrifice"] = { pet = "Voidwalker", spell = "Sacrifice", id = 7812, tex = "Spell_Shadow_SacrificialShield", text = "/cast Sacrifice", me = true },
	["Torment"] = { pet = "Voidwalker", spell = "Torment", id = 3716, tex = "Spell_Shadow_GatherShadows", text = "/cast Torment" },
	["Suffering"] = { pet = "Voidwalker", spell = "Suffering", id = 17735, tex = "Spell_Shadow_BlackPlague", text = "/cast Suffering" },
	["Seduction"] = { pet = "Succubus", spell = "Seduction", id = 6358, tex = "Spell_Shadow_MindSteal", text = "/cast [mod:shift,@focus,harm,nodead] Seduction; Seduction" },
	["Fire Shield on you"] = { pet = "Imp", spell = "Fire Shield", id = 2947, tex = "Spell_Fire_FireArmor", text = "/cast [@player] Fire Shield", me = true },
	["Pet attack"] = { spell = "Pet attack", tex = "Ability_GhoulFrenzy", text = "/petattack [mod:shift,@focus,harm,nodead][harm,nodead]" },
}
local strip, btn

local function locked() local ok, v = pcall(InCombatLockdown); return ok and v == true end
local function db() WoWFeedDB = WoWFeedDB or {}; return WoWFeedDB end
local function itemOf(name) return type(name) == "string" and name:match("^item:(%d+)$") end
local function spellTex(name)
	local iid = itemOf(name)
	if MAC[name] then return "Interface\\Icons\\" .. MAC[name].tex end
	if iid then local ok, t = pcall(function() return (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(tonumber(iid))) or (GetItemIcon and GetItemIcon(tonumber(iid))) end); return ok and t or nil end
	local ok, t = pcall(function() return (C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(name)) or (GetSpellTexture and GetSpellTexture(name)) end)
	return ok and t or nil
end
local function spellID(name)
	local ok, info = pcall(function() return C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(name) end)
	return ok and type(info) == "table" and info.spellID or nil
end

local function build()
	if strip or locked() then return strip end
	local ok = pcall(function()
		local f = CreateFrame("Frame", "WoWFeedCastStrip", UIParent)
		f:SetSize(1, 1); f:SetPoint("CENTER"); f:SetFrameStrata("HIGH")
		local list = {}
		for i = 1, SLOTS do
			local b = CreateFrame("Button", "WoWFeedCast" .. i, f, "SecureActionButtonTemplate")
			b:RegisterForClicks("AnyUp", "AnyDown")
			b:SetAttribute("useOnKeyDown", false)          -- act once, on release, whatever the key-down setting is
			b:SetAttribute("type", "spell")
			b:SetAttribute("unit", "target")
			b:SetAttribute("shift-unit*", "focus")
			b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetAllPoints(); b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93); b.icon:SetAlpha(0)
			b.hl = b:CreateTexture(nil, "HIGHLIGHT"); b.hl:SetAllPoints(); b.hl:SetColorTexture(1, 1, 1, 0.18)
			b:HookScript("OnEnter", function(self)
				pcall(function()
					GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
					local iid = itemOf(self.spell)
					local mac = MAC[self.spell or ""]
					local id = (mac and mac.id) or (self.spell and not iid and not mac and spellID(self.spell))
					if iid and GameTooltip.SetItemByID then GameTooltip:SetItemByID(tonumber(iid))
					elseif id and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(id) else GameTooltip:AddLine(self.spell or "?", 1, 1, 1) end
					GameTooltip:AddLine((mac and mac.me and (self.spell .. ": click to use it.")) or (mac and (self.spell .. ": click for your target.  Shift-click: your focus.")) or "Click: cast on your target.  Shift-click: on your focus.", 0.6, 0.9, 0.6, true)
					if locked() then GameTooltip:AddLine("This row stays as it was at the pull until the fight ends.", 0.7, 0.7, 0.7, true) end
					GameTooltip:Show()
				end)
			end)
			b:HookScript("OnLeave", function() pcall(GameTooltip.Hide, GameTooltip) end)
			b:Hide()
			list[i] = b
		end
		strip, btn = f, list
	end)
	if not ok then strip, btn = nil, nil end
	return strip
end

-- out of combat only: aim each button at the spell its icon shows and put it on the icon.
-- atPull: the moment before the lockdown. If the spell row is not on screen then (no target yet, window hidden), the row's
-- buttons go where the row was last drawn, aimed at the spells it last had, so the fight still has a clickable row (the window
-- then draws those spells there, or the buttons show their own icons).
local function rowShown()
	for i = 1, 6 do local t = S.castTex and S.castTex[i]; if S.castSeq and S.castSeq[i] and t and t.IsVisible and t:IsVisible() then return true end end
	return false
end
local PROC = 10        -- the Shadow Bolt for a Shadow Trance proc: kept clickable even when its line was not on screen at the pull
local KEEP = { [10] = "Shadow Bolt", [11] = "Life Tap", [13] = "Drain Life" }      -- strip buttons that always hold the same spell
-- Where the row last was and what it held, saved with the addon's settings (2 Jan 2027: pulled by surprise after a /reload, before any
-- row had been drawn: no button had a place, and the game does not let one be placed in a fight, so eleven seconds of clicks did
-- nothing). Only used on the same character and the same screen size.
local function screenKey()
	local k
	pcall(function() k = ("%s|%.0f|%.0f|%.3f"):format(tostring(UnitName("player")), UIParent:GetWidth(), UIParent:GetHeight(), UIParent:GetEffectiveScale()) end)
	return k
end
local function remember() if S.castLast and S.castPos and S.castLast[1] then db().castMem = { key = screenKey(), last = S.castLast, pos = S.castPos, tool = S.toolPos } end end
local function recall()
	if S.castLast and S.castLast[1] and S.castPos and S.castPos[1] then return end
	local m = db().castMem
	if type(m) ~= "table" or type(m.last) ~= "table" or type(m.pos) ~= "table" or m.key == nil or m.key ~= screenKey() then return end
	local last, pos, n = {}, {}, 0
	for i = 1, 6 do                                            -- still known spells only, without a gap
		local nm = m.last[i]
		if nm and m.pos[i] then
			local ok, info = pcall(function() return C_Spell.GetSpellInfo(nm) end)
			if ok and info then n = n + 1; last[n], pos[n] = nm, m.pos[n] end
		end
	end
	if n == 0 then return end
	for i in pairs(KEEP) do last[i], pos[i] = m.last[i], m.pos[i] end
	S.castLast, S.castPos = last, pos
	if not next(S.toolPos or {}) and type(m.tool) == "table" then S.toolPos = m.tool end
end
local function sync(atPull)
	if locked() or not build() then return end
	local off = db().noCastClicks
	local shownNow = rowShown()
	if atPull and not shownNow and not off then pcall(recall) end
	local fallback = atPull and not off and not shownNow and S.castLast and S.castPos
	S.castPullFallback = (fallback and S.castLast[1] and true) or (not shownNow and "none") or false
	-- the last drawn row is kept whole: a shorter row must not leave an older row's spells behind in the slots after it
	-- (28 Dec 2026: a curse showed twice after a pull built from such a mix)
	if shownNow and not off then 
		local l, p = {}, {}
		for i in pairs(KEEP) do l[i], p[i] = S.castLast and S.castLast[i], S.castPos and S.castPos[i] end
		S.castLast, S.castPos = l, p
	end
	S.toolPos = S.toolPos or {}
	local tools = atPull and not off and UI.toolLabels and UI.toolLabels() or nil
	for i = 1, SLOTS do
		local b = btn[i]
		local name = (not off) and S.castSeq and S.castSeq[i] or nil
		local tex = S.castTex and S.castTex[i]
		local cx, cy
		if name and tex and tex.IsVisible and tex:IsVisible() then cx, cy = tex:GetCenter() end
		local pos
		if cx and cy then
			local k = (tex:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
			local w, h = tex:GetSize()
			pos = { cx * k, cy * k, (w or 30) * k, (h or 30) * k }
			if i > TOOL0 then S.toolPos[i] = pos end
			if i <= 6 or KEEP[i] == name then S.castPos = S.castPos or {}; S.castLast = S.castLast or {}; S.castPos[i] = pos; S.castLast[i] = name end
		elseif fallback and i <= 6 and S.castLast[i] and S.castPos[i] then
			name, pos = S.castLast[i], S.castPos[i]
		elseif atPull and not off and KEEP[i] and S.castLast and S.castPos and S.castLast[i] == KEEP[i] and S.castPos[i] then
			name, pos = S.castLast[i], S.castPos[i]
		elseif tools and i > TOOL0 and tools[i - TOOL0] and S.toolPos[i] then      -- its line was not on screen: the place it last had, for the demon he has now
			name, pos = tools[i - TOOL0], S.toolPos[i]
		end
		if pos then
			if b.spell ~= name then
				local iid = itemOf(name)
				b:SetAttribute("macrotext", MAC[name] and MAC[name].text or nil)
				if MAC[name] then b:SetAttribute("type", "macro"); b:SetAttribute("spell", nil); b:SetAttribute("item", nil)
				elseif iid then b:SetAttribute("type", "item"); b:SetAttribute("item", name); b:SetAttribute("spell", nil)
				else b:SetAttribute("type", "spell"); b:SetAttribute("spell", name); b:SetAttribute("item", nil) end
				b.spell = name; b.icon:SetTexture(spellTex(name) or "Interface\\Icons\\INV_Misc_QuestionMark")
			end
			b:ClearAllPoints(); b:SetPoint("CENTER", UIParent, "BOTTOMLEFT", pos[1], pos[2]); b:SetSize(pos[3], pos[4])
			b.icon:SetAlpha((cx and cy) and 0 or 0.9)
			b:Show()
		else
			b:Hide(); b.spell = nil; b:SetAttribute("spell", nil); b:SetAttribute("item", nil); b:SetAttribute("macrotext", nil)
		end
	end
	if shownNow and not off then remember() end
end
UI.castSync = sync
-- a fight in which no row button could be placed: the window says so instead of showing icons that do nothing
function UI.castDead() return locked() and not db().noCastClicks and S.castLock ~= nil and #S.castLock == 0 end

-- in a fight: nothing moves; a button shows its own icon only where the window no longer draws the same spell under it
local function combatLook()
	if not btn then return end
	-- the window slid (another panel above it grew or went): move it back under the buttons, which cannot move
	for i = 1, 6 do
		local b, tex = btn[i], S.castTex and S.castTex[i]
		if b:IsShown() and b.spell and S.castSeq and S.castSeq[i] == b.spell and tex and tex:IsVisible() then
			local bx, by = b:GetCenter()
			local tx, ty = tex:GetCenter()
			if bx and tx then
				local k = (tex:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
				local dx, dy = bx - tx * k, by - ty * k
				if (dx * dx + dy * dy) > 1 and UI.pinCombo then pcall(UI.pinCombo, dx, dy) end
			end
			break
		end
	end
	for i = 1, SLOTS do
		local b = btn[i]
		if b:IsShown() then
			local tex = S.castTex and S.castTex[i]
			local same = S.castSeq and S.castSeq[i] == b.spell and tex and tex:IsVisible()
			b.icon:SetAlpha(same and 0 or (i <= 6 and 0.9 or (i == PROC and UI.tranceUp and UI.tranceUp() and 1) or 0.45))
		end
	end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_REGEN_DISABLED")
ev:RegisterEvent("PLAYER_REGEN_ENABLED")
ev:SetScript("OnEvent", function(_, e)
	if e == "PLAYER_REGEN_DISABLED" then
		pcall(sync, true)               -- the event comes just before the lockdown: last chance to aim
		local lock, seen = {}, {}
		if btn then for i = 1, 6 do
			local sp = btn[i]:IsShown() and btn[i].spell
			if not sp or seen[sp] then break end              -- never the same spell twice in the frozen row
			seen[sp] = true; lock[i] = sp
		end end
		S.castLock = lock
		local tl, lab = {}, (UI.toolLabels and UI.toolLabels()) or {}
		for i = 1, SLOTS - TOOL0 do local b = btn and btn[TOOL0 + i]; tl[i] = (b and b:IsShown() and b.spell) or lab[i] or false end
		S.toolLock = tl
	else
		S.castLock = nil; S.toolLock = nil
		if UI.unpinCombo then pcall(UI.unpinCombo) end
	end
end)
local acc = 0
ev:SetScript("OnUpdate", function(_, dt)
	acc = acc + dt
	if acc < 0.2 then return end
	acc = 0
	if locked() then pcall(combatLook) else pcall(sync) end
end)

SLASH_WFCAST1 = "/wfcast"
SlashCmdList.WFCAST = function(msg)
	msg = (msg or ""):lower()
	if locked() then print("|cff00ff00WoWFeed|r: change this after the fight."); return end
	if msg == "off" then db().noCastClicks = true elseif msg == "on" then db().noCastClicks = nil end
	pcall(sync)
	if msg == "why" then
		print(("|cff00ff00WoWFeed|r last pull: row %s; window moved back under the buttons %d times"):format(S.castPullFallback == "none" and "had no buttons (nothing drawn yet to place them on)" or S.castPullFallback and "placed from the last drawn row (it was not on screen)" or "aimed where it was drawn", S.castPinMoves or 0))
		return
	end
	print("|cff00ff00WoWFeed|r click-to-cast on the combo row: " .. (db().noCastClicks and "off (/wfcast on)" or "on (/wfcast off). Click = target, Shift-click = focus."))
end

-- Click log (28 Dec 2026): every click on a combo-window spell, with what the game did with it, so a click that "did nothing" can
-- be explained afterwards: the spell started or was cast, the game refused it (its own red error text), or nothing came back.
-- Kept: the last 40 in WoWFeedDB.castClicks (saved), each sent to the feed as a "cast_click" event. /wfcast log prints the last 10.
local pend
local function plain(v) if v == nil or (issecretvalue and issecretvalue(v)) then return nil end return v end
local function finish()
	if not pend then return end
	local p = pend; pend = nil
	local rec = { at = date and date("%H:%M:%S") or "", slot = p.slot, spell = p.spell, fight = p.fight, target = p.target, onIcon = p.onIcon,
		result = p.result or "nothing came back (no cast, no error: GCD, already casting, or the button was not under the pointer)" }
	local d = db(); d.castClicks = d.castClicks or {}
	table.insert(d.castClicks, rec); while #d.castClicks > 40 do table.remove(d.castClicks, 1) end
	if WoWFeedCoach and WoWFeedCoach.event then pcall(WoWFeedCoach.event, "cast_click", rec) end
end
-- slot: "row 3", "strip 2", "board 1/2" ...; onIcon: true/false/nil (unknown)
function UI.logCastClick(slot, spell, onIcon)
	if pend then finish() end
	local t = "none"
	pcall(function()
		if UnitExists("target") then
			t = (UnitIsDead("target") and "dead " or "") .. (UnitCanAttack("player", "target") and "enemy" or "friendly")
		end
	end)
	pend = { slot = slot, spell = spell, fight = locked(), target = plain(t) or "hidden", onIcon = onIcon, t0 = GetTime and GetTime() or 0 }
end
local function alignedOf(i)
	local b, tex = btn and btn[i], S.castTex and S.castTex[i]
	if not b or not tex or not tex.IsVisible or not tex:IsVisible() or not (S.castSeq and S.castSeq[i] == b.spell) then return false end
	local bx, by = b:GetCenter(); local tx, ty = tex:GetCenter()
	if not bx or not tx then return nil end
	local k = (tex:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
	return ((bx - tx * k) ^ 2 + (by - ty * k) ^ 2) <= 9
end
local hooked = false
local function hookButtons()
	if hooked or not btn then return end
	hooked = true
	for i = 1, SLOTS do
		local b = btn[i]
		b:HookScript("PreClick", function(self, mb, down)
			if down then return end                                   -- acts on release only
			local where = (i <= 6 and ("row " .. i)) or (i <= 13 and ("strip " .. (i - 6))) or (i > TOOL0 and ("tool " .. (i - TOOL0))) or ("hint " .. (i - 13))
			pcall(UI.logCastClick, where, self.spell, alignedOf(i))
		end)
	end
end
local logEv = CreateFrame("Frame")
for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UI_ERROR_MESSAGE" }) do pcall(logEv.RegisterEvent, logEv, e) end
logEv:SetScript("OnEvent", function(_, e, a1, a2, a3)
	if not pend then return end
	if e == "UI_ERROR_MESSAGE" then
		local msg = plain(type(a2) == "string" and a2 or a1)
		if type(msg) ~= "string" then return end
		-- the game's reason, also when its "failed" signal came first (28 Dec 2026: six failed Banes logged without a reason)
		if not pend.result then pend.result = "refused: " .. msg
		elseif pend.result:sub(1, 7) == "failed:" and not pend.result:find(" %- ") then pend.result = pend.result .. " - " .. msg end
		return
	end
	if pend.result then return end
	local mac = MAC[pend.spell or ""]
	if a1 ~= "player" and not (a1 == "pet" and mac) then return end
	local name
	pcall(function() local info = C_Spell.GetSpellInfo(a3); name = plain(info and info.name) end)
	if mac and name ~= mac.spell then return end              -- the demon casts on its own too (Firebolt)
	if e == "UNIT_SPELLCAST_FAILED" then pend.result = "failed: " .. (name or "?")
	elseif e == "UNIT_SPELLCAST_SUCCEEDED" then pend.result = "cast: " .. (name or "?")
	else pend.result = "started: " .. (name or "?") end
end)
logEv:SetScript("OnUpdate", function()
	if not hooked then pcall(hookButtons) end
	if pend and GetTime and (GetTime() - pend.t0 > 0.8 or (pend.result and pend.result:sub(1, 7) ~= "failed:" and GetTime() - pend.t0 > 0.15)) then pcall(finish) end
end)
local oldSlash = SlashCmdList.WFCAST
SlashCmdList.WFCAST = function(msg)
	if (msg or ""):lower() == "log" then
		local L = db().castClicks or {}
		print("|cff00ff00WoWFeed|r last clicks on combo spells:")
		for i = math.max(1, #L - 9), #L do
			local r = L[i]
			print(("%s %s %s (%s, target %s%s): %s"):format(r.at or "", r.slot or "?", r.spell or "?", r.fight and "fight" or "no fight", r.target or "?", r.onIcon == false and ", button NOT on its icon" or "", r.result or "?"))
		end
		return
	end
	return oldSlash(msg)
end

-- Shadow Trance (Nightfall), 1 Jan 2027: 9 of 85 procs used in his logs, 1 of 37 on the last day. In a fight the game hides his own buffs
-- from addons, so the proc is read from what it does show: its spell alert events, the glow state of Shadow Bolt, and Shadow Bolt's
-- cast time (0 while it is instant). The button in the combo window flashes and one ping plays per proc. /wfcast ping off | on.
-- Kept: the last 40 procs in WoWFeedDB.tranceLog, with the signal that showed each one and whether it was used.
local LEN = 10
local P = { at = nil, flag = nil, sawCast = false }
local function num(v) v = plain(v); return type(v) == "number" and v or nil end
local function clock() return GetTime and GetTime() or 0 end
local function boltInfo()
	local id, ms
	pcall(function() local i = C_Spell.GetSpellInfo("Shadow Bolt"); if type(i) == "table" then id, ms = num(i.spellID), num(i.castTime) end end)
	return id, ms
end
local function isProc(id)
	id = num(id)
	if not id then return false end
	if id == 17941 then return true end
	local nm
	pcall(function() local i = C_Spell.GetSpellInfo(id); nm = plain(i and i.name) end)
	return nm == "Shadow Bolt" or nm == "Shadow Trance"
end
-- which signal says it is up right now: a name, or nil
local function signal()
	local id, ms = boltInfo()
	if ms and ms > 0 then P.sawCast = true end
	if ms == 0 and P.sawCast then return "cast time" end
	local lit = false
	if id then pcall(function() lit = plain(C_SpellActivationOverlay.IsSpellOverlayed(id)) == true end) end
	if lit then return "glow" end
	if P.flag and clock() - P.flag < LEN + 0.3 then return "alert" end
	local aura
	pcall(function() aura = plain(AuraUtil.FindAuraByName("Shadow Trance", "player", "HELPFUL")) end)
	return aura and "buff" or nil
end
local function tranceStep()
	local sig = signal()
	local t = clock()
	if sig and not P.at then
		P.at, P.sig, P.used = (sig == "alert" and P.flag) or t, sig, false
		S.comboDue = 0
		if not db().noTrancePing and UI.playSound then pcall(UI.playSound, "ping") end
	elseif not sig and P.at then
		local d = db(); d.tranceLog = d.tranceLog or {}
		table.insert(d.tranceLog, { at = date and date("%m-%d %H:%M:%S") or "", signal = P.sig, fight = locked(), secs = math.floor((t - P.at) * 10 + 0.5) / 10, used = P.used })
		while #d.tranceLog > 40 do table.remove(d.tranceLog, 1) end
		P.at, P.flag = nil, nil
		S.comboDue = 0
	end
end
UI.tranceStep = tranceStep
function UI.tranceUp() return P.at ~= nil end
function UI.tranceLeft() return P.at and math.max(0, math.ceil(P.at + LEN - clock())) or nil end
local tv = CreateFrame("Frame")
for _, e in ipairs({ "SPELL_ACTIVATION_OVERLAY_SHOW", "SPELL_ACTIVATION_OVERLAY_HIDE", "SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", "SPELL_ACTIVATION_OVERLAY_GLOW_HIDE" }) do pcall(tv.RegisterEvent, tv, e) end
for _, e in ipairs({ "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED" }) do if not pcall(tv.RegisterUnitEvent, tv, e, "player") then pcall(tv.RegisterEvent, tv, e) end end
tv:SetScript("OnEvent", function(_, e, a1, _, a3)
	if e == "UNIT_SPELLCAST_START" or e == "UNIT_SPELLCAST_SUCCEEDED" then
		if a1 ~= "player" or num(a3) == 17941 or not isProc(a3) then return end
		if e == "UNIT_SPELLCAST_START" then P.slow = true; return end        -- a normal cast: it began before the proc and does not use it
		if not P.slow and P.at then P.used = true; P.flag = nil end
		P.slow = nil
	elseif e:find("SHOW", 1, true) then
		if isProc(a1) then P.flag = clock(); if P.at then P.at = P.flag end end
	elseif a1 == nil or isProc(a1) then P.flag = nil end
	tranceStep()
end)
local tacc = 0
tv:SetScript("OnUpdate", function(_, dt)
	tacc = tacc + dt
	if tacc < 0.1 then return end
	tacc = 0
	pcall(tranceStep)
end)
local slash2 = SlashCmdList.WFCAST
SlashCmdList.WFCAST = function(msg)
	local m = (msg or ""):lower()
	if m == "ping off" or m == "ping on" then
		db().noTrancePing = (m == "ping off") or nil
		print("|cff00ff00WoWFeed|r Shadow Trance ping: " .. (db().noTrancePing and "off" or "on")); return
	end
	return slash2(msg)
end

-- The demon and escape row (2 Jan 2027): three demon abilities, pet attack, Will to Survive, Shadow Ward, PvP trinket (or Perception).
-- Always seven places, so nothing moves. The buttons are aimed at the demon that is out when the fight starts. Advice by colour only.
local function knowsSpell(n) local ok, i = pcall(function() return C_Spell.GetSpellInfo(n) end); return ok and i ~= nil end
local PET_ROW = { Felhunter = { "Spell Lock", "Devour his buff", "Devour off you" }, Voidwalker = { "Sacrifice", "Suffering", "Torment" }, Succubus = { "Seduction" }, Imp = { "Fire Shield on you" } }
local petHad = {}                -- demon -> ability -> true: seen on its bar (the game can hide the bar's names in a fight)
local function petAbility(fam, spell)
	local found, left = false, 0
	pcall(function() found, left = UI.petSpellState(spell) end)
	petHad[fam] = petHad[fam] or {}
	if found then petHad[fam][spell] = true end
	return found or petHad[fam][spell] or false, num(left) or 0
end
local function family() local ok, f = pcall(function() return UI.petFamilyName and UI.petFamilyName() end); return ok and f or nil end
function UI.toolLabels()
	local out = { false, false, false, false, false, false, false }
	local fam = family()
	for i, label in ipairs(PET_ROW[fam or ""] or {}) do if petAbility(fam, MAC[label].spell) or knowsSpell(MAC[label].spell) then out[i] = label end end
	if fam then out[4] = "Pet attack" end
	if knowsSpell("Will to Survive") then out[5] = "Will to Survive" end
	if knowsSpell("Shadow Ward") then out[6] = "Shadow Ward" end
	local tid
	pcall(function() tid = num((UI.pvpTrinket())) end)
	out[7] = (tid and "item:" .. tid) or (knowsSpell("Perception") and "Perception") or false
	return out
end
-- what has control of him right now: kind and the spell's name (the game always shows his own loss of control)
local function control()
	local loc, src
	pcall(function()
		local d = C_LossOfControl.GetActiveLossOfControlData(1)
		if type(d) ~= "table" then return end
		loc = plain(d.locType)
		local id = num(d.spellID)
		if id then local i = C_Spell.GetSpellInfo(id); src = plain(i and i.name) end
		src = src or plain(d.displayText)
	end)
	return loc, src
end
local ICONS = { ["Will to Survive"] = 1259718, ["Shadow Ward"] = 6229, ["Perception"] = 20600 }
function UI.toolCells(combo, blink)
	local labels = (locked() and S.toolLock) or UI.toolLabels()
	local main = combo and combo.main or {}
	local unit = main.unit or "target"
	local loc, src = control()
	local stunned = loc == "STUN" or loc == "STUN_MECHANIC"
	local hold = stunned and src == "Cheap Shot" and main.class == "ROGUE"
	local fam = family()
	local hp
	pcall(function() local h, m = num(UnitHealth("player")), num(UnitHealthMax("player")); if h and m and m > 0 then hp = h / m end end)
	local lit = blink and "#ffffff" or "#f5c518"
	local cells = {}
	for i = 1, SLOTS - TOOL0 do
		local label = labels[i]
		if not label then cells[i] = { type = "spacer", height = 1 }
		else
			local mac, iid = MAC[label], itemOf(label)
			local c = { type = "icon", iconSize = 26, spell = (mac and mac.id) or ICONS[label], texture = mac and mac.tex, item = iid and tonumber(iid) or nil, tip = label, castSlot = TOOL0 + i, castAs = label }
			local left, use, why = 0, false, nil
			if mac and mac.pet then
				if fam ~= mac.pet then c.dim = true; why = "your " .. mac.pet .. " is gone"
				else local _; _, left = petAbility(fam, mac.spell) end
			elseif not iid and not mac then left = num(UI.comboCooldown and UI.comboCooldown(label)) or 0
			elseif iid then
				pcall(function() local id, rdy = UI.pvpTrinket(); if id and rdy == false then left = 1; why = "on cooldown" end end)
			end
			if why == nil then
				if label == "Spell Lock" then use = type(main.casting) == "string"; why = use and ("he is casting " .. main.casting .. ", stop it now") or "save it for a heal or a big cast"
				elseif label == "Devour his buff" then
					local b; pcall(function() b = UI.devourable(unit) end)
					use = b ~= nil; why = b and ("takes his " .. b) or "takes one magic buff off your target"
				elseif label == "Devour off you" then use = src ~= nil and UI.magicControl ~= nil and UI.magicControl(src); why = use and ("takes " .. src .. " off you") or "takes one magic effect off you: Polymorph, Fear, roots"
				elseif label == "Sacrifice" then use = stunned or (hp ~= nil and hp < 0.4); why = "a shield for 30 sec, your casts are not pushed back. The Voidwalker is gone after it"
				elseif label == "Suffering" then why = "pulls every enemy near the Voidwalker onto it"
				elseif label == "Torment" then why = "the Voidwalker takes your target's attention"
				elseif label == "Seduction" then
					if main.humanoid == false and not main.player then c.dim = true; why = "humanoids only" else use = stunned; why = "humanoids only, any damage breaks it. Shares its limit with Fear" end
				elseif label == "Fire Shield on you" then why = "burns whoever hits you in melee"
				elseif label == "Pet attack" then
					local off = false
					pcall(function()
						local same = plain(UnitIsUnit("pettarget", unit))
						off = locked() and plain(UnitCanAttack("player", unit)) == true and (plain(UnitExists("pettarget")) == false or same == false)
					end)
					if not fam then c.dim = true; why = "no demon out" else use = off; why = off and "your demon is not on this target" or "sends your demon at your target" end
				elseif label == "Will to Survive" then use = stunned and not hold; why = hold and "let Cheap Shot run, keep this for Kidney Shot" or "ends a stun and nothing else, 3 min cooldown"
				elseif label == "Shadow Ward" then use = type(main.casting) == "string" and UI.shadowCast ~= nil and UI.shadowCast(main.casting); why = "soaks Shadow damage"
				elseif label == "Perception" then why = "helps you see stealthed enemies"
				else use = loc ~= nil and not stunned and loc ~= "ROOT" and loc ~= "SCHOOL_INTERRUPT" and src ~= "Death Coil"; why = "PvP trinket: for a fear or Polymorph that Will to Survive cannot end" end
			end
			if left > 0.5 then c.dim = true; if not iid then c.badge = left >= 60 and (math.floor(left / 60 + 0.5) .. "m") or tostring(math.floor(left + 0.5)); c.badgeColor = "#ff5a36" end
			elseif use and not c.dim then c.glow = lit
			elseif hold and label == "Will to Survive" then c.glow = "#ff3b30"; c.badge = "!"; c.badgeColor = "#ff3b30" end
			c.tip = (iid and "Trinket" or label) .. ": " .. why
			S.castSeq = S.castSeq or {}; S.castSeq[c.castSlot] = label
			cells[i] = c
		end
	end
	return cells
end
-- seconds since this fight began, nil outside one (PvPCoach.lua: the opener step and the first-seconds hints)
function UI.combatSince() return S.combatAt and locked() and clock() - S.combatAt or nil end
