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
local TOOL0 = 16       -- 17-21: Will to Survive, Shadow Ward, PvP trinket or Perception, then what the demon does not do by itself
local SLOTS = 21       -- 1-6 the spell row; 7-13 finishers, wand, Life Tap, Healthstone, Drain Life; 14-16 the coach's hints
-- buttons that need a macro: his demon's spells, and who they go on
local MAC = {
	["Spell Lock"] = { pet = "Felhunter", spell = "Spell Lock", id = 19244, tex = "Spell_Shadow_MindRot", text = "/cast [mod:shift,@focus,harm,nodead] Spell Lock; Spell Lock" },
	["Devour off you"] = { pet = "Felhunter", spell = "Devour Magic", id = 19505, tex = "Spell_Nature_Purge", text = "/cast [@player] Devour Magic", me = true },
	["Sacrifice"] = { pet = "Voidwalker", spell = "Sacrifice", id = 7812, tex = "Spell_Shadow_SacrificialShield", text = "/cast Sacrifice", me = true },
	["Seduction"] = { pet = "Succubus", spell = "Seduction", id = 6358, tex = "Spell_Shadow_MindSteal", text = "/cast [mod:shift,@focus,harm,nodead] Seduction; Seduction" },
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

-- The escape and demon row (2 Jan 2027): Will to Survive, Shadow Ward, PvP trinket (or Perception), then at most two demon abilities.
-- Only what the demon does not do by itself: no attack, no taunts, no Fire Shield, no taking enemy buffs, and nothing set to autocast.
-- "Devour off you" stays: 28 Devours in the 1 Jan log, every one on an enemy, none on him. Fixed places, so nothing moves. The buttons are aimed at the demon that is out when the fight starts. Advice by colour only.
local function knowsSpell(n) local ok, i = pcall(function() return C_Spell.GetSpellInfo(n) end); return ok and i ~= nil end
local PET_ROW = { Felhunter = { "Spell Lock", "Devour off you" }, Voidwalker = { "Sacrifice" }, Succubus = { "Seduction" } }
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
	local out = { false, false, false, false, false }
	local fam, n = family(), 3
	for _, label in ipairs(PET_ROW[fam or ""] or {}) do
		local sp = MAC[label].spell
		local auto = label ~= "Devour off you" and UI.petAuto and UI.petAuto(sp)
		if not auto and (petAbility(fam, sp) or knowsSpell(sp)) then n = n + 1; out[n] = label end
	end
	if knowsSpell("Will to Survive") then out[1] = "Will to Survive" end
	if knowsSpell("Shadow Ward") then out[2] = "Shadow Ward" end
	local tid
	pcall(function() tid = num((UI.pvpTrinket())) end)
	out[3] = (tid and "item:" .. tid) or (knowsSpell("Perception") and "Perception") or false
	return out
end
-- What lights the row (2 Jan 2027). In a fight the game hides what an enemy casts, everyone's health and most cooldowns. It does show
-- THAT someone casts (the cast's name is there but hidden), the player's own loss of control, and it can fade a frame by a hidden health
-- value. So: Spell Lock goes by "is casting", Sacrifice by health-driven frames, demon cooldowns by the demon's own casts.
-- Kept to check against real fights: WoWFeedDB.goldLog (what lit and why), ctlLog (each loss of control as the game gave it), castSeen.
local function hid(v) return issecretvalue ~= nil and issecretvalue(v) == true end
local function keep(list, rec, n) local d = db(); d[list] = d[list] or {}; local L = d[list]; L[#L + 1] = rec; while #L > n do table.remove(L, 1) end end
local function stamp() return date and date("%m-%d %H:%M:%S") or "" end
-- is this unit casting: on, name (nil while hidden), cast id (never hidden), tradeskill
function UI.castLive(unit)
	local on, name, id, trade = false, nil, nil, false
	pcall(function()
		local n, _, _, _, _, tr, _, _, _, bar = UnitCastingInfo(unit)
		if not hid(n) and n == nil then local _; n, _, _, _, _, tr, _, _, _, _, bar = UnitChannelInfo(unit) end
		if hid(n) then on = true elseif n ~= nil then on = true; name = n end
		id = num(bar); trade = plain(tr) == true
	end)
	return on, name, id, trade
end
-- the picture of that cast in the button's corner, and no gold when the game says it cannot be interrupted: both may be hidden values,
-- which only the game's own draw calls accept
function UI.castPaint(unit, pic, frame)
	local done = false
	pcall(function()
		local n, _, tex, _, _, _, _, locked1 = UnitCastingInfo(unit)
		if not hid(n) and n == nil then local _; n, _, tex, _, _, _, locked1 = UnitChannelInfo(unit) end
		if not hid(n) and n == nil then return end
		pic:SetTexture(tex); done = true
		if frame then
			if hid(locked1) then frame:SetAlphaFromBoolean(locked1, 0, 1) elseif locked1 == true then frame:SetAlpha(0) end
		end
	end)
	return done
end
-- demon cooldowns: the bar's own number when it can be read, else counted from the demon's last cast
local PET_CD = { ["Spell Lock"] = 30, ["Devour Magic"] = 8 }
local petUsed, petBarLeft = {}, petAbility
petAbility = function(fam, spell)
	local has, left = petBarLeft(fam, spell)
	local at, len = petUsed[spell], PET_CD[spell]
	if at and len then left = math.max(left, len - (clock() - at)) end
	return has, math.max(0, left)
end
local pe = CreateFrame("Frame")
if not pcall(pe.RegisterUnitEvent, pe, "UNIT_SPELLCAST_SUCCEEDED", "pet") then pcall(pe.RegisterEvent, pe, "UNIT_SPELLCAST_SUCCEEDED") end
pcall(pe.RegisterEvent, pe, "UNIT_PET")
pe:SetScript("OnEvent", function(_, e, unit, _, id)
	if e == "UNIT_PET" then if family() == nil then petUsed = {} end return end
	if unit ~= "pet" then return end
	local name
	if hid(id) then name = pend and MAC[pend.spell or ""] and MAC[pend.spell].spell       -- hidden: it is the button he just clicked, if any
	else pcall(function() local i = C_Spell.GetSpellInfo(id); name = plain(i and i.name) end) end
	if name then petUsed[name] = clock() end
end)
-- everything that has control of him, all at once (a root under a stun and the like)
local NOT_HARD = { ROOT = true, SCHOOL_INTERRUPT = true, SILENCE = true, PACIFY = true, PACIFYSILENCE = true, DISARM = true, SNARE = true, DAZE = true }
local function controls()
	local c, n = { left = nil }, 1
	pcall(function() n = num(C_LossOfControl.GetActiveLossOfControlDataCount()) or 1 end)
	for i = 1, math.min(n, 6) do pcall(function()
		local d = C_LossOfControl.GetActiveLossOfControlData(i)
		if type(d) ~= "table" then return end
		local loc, src, id = plain(d.locType), nil, num(d.spellID)
		if id then local s = C_Spell.GetSpellInfo(id); src = plain(s and s.name) end
		src = src or plain(d.displayText)
		c.any = true; c.src = c.src or src
		if loc == nil then c.hidden = true
		elseif loc == "STUN" or loc == "STUN_MECHANIC" then c.stun = src or "a stun"; c.cheap = c.cheap or src == "Cheap Shot"; c.left = num(d.timeRemaining)
		elseif not NOT_HARD[loc] and src ~= "Death Coil" then c.hard = src or "this"; c.hardLeft = num(d.timeRemaining) end
		if src and UI.magicControl and UI.magicControl(src) then c.magic = src end
		c.log = (c.log and c.log .. " + " or "") .. tostring(loc or "hidden") .. " " .. tostring(src or "hidden")
	end) end
	if c.any then
		if not S.ctlAt or S.ctlSig ~= c.log then S.ctlAt, S.ctlSig = clock(), c.log; keep("ctlLog", stamp() .. " | " .. tostring(c.log), 30) end
		c.age = clock() - S.ctlAt
	else S.ctlAt, S.ctlSig = nil, nil end
	return c
end
-- mobs that cast Shadow at him: from his own combat logs, by name, and any seen starting a Shadow spell before the fight hides it
local SHADOW_MOB = { ["Twilight Shadowmancer"] = true, ["Twilight Ritualist"] = true, ["Shadowforge Darkweaver"] = true, ["Chogg'Zac"] = true }
local function shadowMob(name)
	if not name then return false end
	if SHADOW_MOB[name] or (db().shadowMobs and db().shadowMobs[name]) then return true end
	local l = name:lower()
	for _, w in ipairs({ "warlock", "shadowmancer", "necromancer", "darkweaver", "shadowcaster", "shadow priest" }) do if l:find(w, 1, true) then return true end end
	return false
end
local SHADOW_CLASS = { WARLOCK = true, PRIEST = true }
local NO_LOCK_CLASS = { WARRIOR = true, ROGUE = true, HUNTER = true }       -- nothing of theirs is stopped by it
local DOTS = { "Corruption", "Bane of Agony", "Siphon Life", "Immolate", "Wrack", "Drain Life" }
-- the situation once per redraw
local function look(combo)
	local main = combo and combo.main or {}
	local v = { c = controls(), fight = locked(), class = main.class, player = main.player, onMe = 0 }
	pcall(function() v.foe = plain(UnitExists("target")) == true and plain(UnitCanAttack("player", "target")) == true and plain(UnitIsDead("target")) ~= true end)
	if v.foe then
		pcall(function() v.name = plain(UnitName("target")); v.hits = plain(UnitIsUnit("targettarget", "player")) == true end)
		pcall(function() v.humanoid = plain(UnitCreatureType("target")) end)
		v.cast, v.castName, v.castId, v.trade = UI.castLive("target")
		if v.cast then
			if v.castId == nil or v.castId ~= S.castSeenId then
				S.castSeenId = v.castId
				local d = db(); d.castSeen = d.castSeen or { hidden = 0, named = 0 }; local k = v.castName and "named" or "hidden"; d.castSeen[k] = (d.castSeen[k] or 0) + 1
			end
			if v.castName and not v.player and v.name and UI.shadowCast and UI.shadowCast(v.castName) then local d = db(); d.shadowMobs = d.shadowMobs or {}; d.shadowMobs[v.name] = true end
		end
	end
	pcall(function()
		if plain(UnitExists("focus")) == true and plain(UnitCanAttack("player", "focus")) == true and plain(UnitIsUnit("focus", "target")) ~= true then
			local _
			v.fcast, v.fname, _, v.ftrade = UI.castLive("focus")
			local _, cl = UnitClass("focus"); v.fclass = plain(UnitIsPlayer("focus")) == true and plain(cl) or nil
		end
	end)
	if v.hits then v.onMe = 1 end
	for _, o in ipairs(combo and combo.others or {}) do if o.onMe then
		v.onMe = v.onMe + 1
		if shadowMob(type(o.name) == "string" and o.name:gsub(" x%d+$", "") or nil) then v.shadow = o.name end
	end end
	for _, p in ipairs(combo and combo.players or {}) do if p.onMe and not p.isTarget then
		v.onMe = v.onMe + 1
		if SHADOW_CLASS[p.class or ""] then v.shadow = p.name end
	end end
	if v.foe and ((v.player and SHADOW_CLASS[v.class or ""]) or (not v.player and shadowMob(v.name) and (v.hits or v.cast))) then v.shadow = v.name or "he" end
	local _, dl = petAbility("Felhunter", "Devour Magic")
	v.devour = family() == "Felhunter" and dl < 0.5
	return v
end
local function lockable(cast, name, trade, class)
	if not cast or trade or NO_LOCK_CLASS[class or ""] then return false end
	return name == nil or UI.worthLock == nil or UI.worthLock(name)
end
-- label -> use, why, extra { badge, hp = frames that follow health, castOf = show that unit's cast, hold, dim }
local RULE = {}
RULE["Will to Survive"] = function(v)
	local c = v.c
	if c.stun and c.cheap then return false, "let Cheap Shot run, keep this for Kidney Shot. Gold if your health is low", { hold = true, hp = { { unit = "player", thr = 0.35 } } } end
	if c.stun and c.left and c.left < 1 then return false, "the stun is nearly over, keep it" end
	if c.stun then return true, "ends " .. c.stun .. " now" end
	if c.hidden and not c.hard then return true, "you lost control. Press it if this is a stun", { badge = "?" } end
	return false, "ends a stun and nothing else, 3 min cooldown"
end
RULE["Devour off you"] = function(v)
	local c = v.c
	if c.magic then return true, "takes " .. c.magic .. " off you" end
	if c.hidden then return true, "you lost control. Takes it off if it is magic", { badge = "?" } end
	return false, "takes one magic effect off you: Polymorph, Fear, roots, silences"
end
RULE["trinket"] = function(v)
	local c = v.c
	if c.stun and not c.cheap then
		if (num(UI.comboCooldown and UI.comboCooldown("Will to Survive")) or 0) > 0.5 and not (c.left and c.left < 1.5) then return true, "Will to Survive is on cooldown: trinket " .. c.stun end
	elseif c.hard or c.hidden then
		if c.hardLeft and c.hardLeft < 1.5 then return false, "nearly over, keep it" end
		if c.magic and v.devour and (c.age or 0) < 1.5 then return false, "Devour it first, trinket if that does not work" end
		return true, "breaks " .. (c.hard or "this"), c.hidden and { badge = "?" } or nil
	end
	return false, "PvP trinket: for a fear or Polymorph that Will to Survive cannot end"
end
RULE["Spell Lock"] = function(v)
	if v.foe and lockable(v.cast, v.castName, v.trade, v.class) then return true, (v.castName and "he is casting " .. v.castName or "he is casting") .. ", stop it now", { castOf = "target", castId = v.castId } end
	if lockable(v.fcast, v.fname, v.ftrade, v.fclass) then return true, "your focus is casting: shift-click", { castOf = "focus", badge = "S" } end
	return false, "save it for a heal or a big cast"
end
RULE["Shadow Ward"] = function(v)
	if v.shadow and v.fight then return true, v.shadow .. " does Shadow damage: keep it up" end
	if v.foe and v.castName and UI.shadowCast and UI.shadowCast(v.castName) then return true, "he is casting " .. v.castName end
	return false, "soaks Shadow damage"
end
RULE["Sacrifice"] = function(v)
	local why = "a shield for 30 sec, your casts are not pushed back. The Voidwalker is gone after it"
	if not v.fight then return false, why end
	if v.c.stun then return true, "you are stunned: shield yourself" end
	if v.onMe >= 3 then return true, v.onMe .. " enemies on you: shield yourself" end
	return false, why .. ". Gold when you are under 40% or it is about to die", { hp = { { unit = "player", thr = 0.40 }, { unit = "pet", thr = 0.20 } } }
end
RULE["Seduction"] = function(v, combo)
	local why = "humanoids only, any damage breaks it. Shares its limit with Fear"
	if v.foe and not v.player and v.humanoid and v.humanoid ~= "Humanoid" then return false, "humanoids only", { dim = true } end
	if not (v.foe and v.fight and v.humanoid) then return false, why end
	if petUsed["Seduction"] and clock() - petUsed["Seduction"] < 12 then return false, "he is seduced: no damage on him" end
	for _, d in ipairs(DOTS) do
		local ok, l = pcall(UI.comboLeft, d, combo and combo.main and combo.main.guid, "target")
		if ok and (num(l) or 0) > 0 then return false, "your " .. d .. " on him would break it" end
	end
	if v.c.stun then return true, "you are stunned and he has no DoT: seduce him" end
	if v.hits and (v.player or v.onMe >= 2) then return true, "he is on you and has no DoT: seduce him" end
	return false, why
end
RULE["Perception"] = function(v)
	if v.player and v.class == "ROGUE" and not v.fight then return true, "a rogue: spot him when he stealths" end
	return false, "helps you see stealthed enemies"
end
local ICONS = { ["Will to Survive"] = 1259718, ["Shadow Ward"] = 6229, ["Perception"] = 20600 }
local goldOn = {}
function UI.toolCells(combo, blink)
	local labels = (locked() and S.toolLock) or UI.toolLabels()
	local fam, v = family(), look(combo)
	local petDead = false
	pcall(function() petDead = plain(UnitIsDead("pet")) == true end)
	local lit = blink and "#ffffff" or "#f5c518"
	local cells = {}
	for i = 1, SLOTS - TOOL0 do
		local label = labels[i]
		if not label then cells[i] = { type = "spacer", height = 1 }
		else
			local mac, iid = MAC[label], itemOf(label)
			local c = { type = "icon", iconSize = 26, spell = (mac and mac.id) or ICONS[label], texture = mac and mac.tex, item = iid and tonumber(iid) or nil, castSlot = TOOL0 + i, castAs = label }
			local left, out = 0, nil
			if mac and mac.pet then
				if fam ~= mac.pet or petDead then c.dim = true; out = "your " .. mac.pet .. " is gone"
				else local _; _, left = petAbility(fam, mac.spell) end
			elseif iid then
				pcall(function() local id, rdy = UI.pvpTrinket(); if id and rdy == false then left = 1; out = "on cooldown" end end)
			else left = num(UI.comboCooldown and UI.comboCooldown(label)) or 0 end
			local use, why, x = RULE[iid and "trinket" or label](v, combo)
			x = x or {}
			if x.dim then c.dim = true end
			if left > 0.5 then c.dim = true; if not iid then c.badge = left >= 60 and (math.floor(left / 60 + 0.5) .. "m") or tostring(math.floor(left + 0.5)); c.badgeColor = "#ff5a36" end end
			if not c.dim then
				if use then c.glow = lit; c.badge = x.badge; c.castOf, c.castId = x.castOf, x.castId
				elseif x.hold then c.glow = "#ff3b30"; c.badge = "!"; c.badgeColor = "#ff3b30" end
				if x.hp then c.glowHp = { color = lit }; for k, h in ipairs(x.hp) do c.glowHp[k] = h end end
			end
			local now1 = use and not c.dim or false
			if now1 and not goldOn[label] then keep("goldLog", stamp() .. " | " .. label .. " | " .. tostring(why), 60) end
			goldOn[label] = now1
			c.tip = (iid and "Trinket" or label) .. ": " .. tostring(out or why)
			S.castSeq = S.castSeq or {}; S.castSeq[c.castSlot] = label
			cells[i] = c
		end
	end
	for i = #cells + 1, 7 do cells[i] = { type = "spacer", height = 1 } end      -- same grid as the spell row above
	return cells
end
-- seconds since this fight began, nil outside one (PvPCoach.lua: the opener step and the first-seconds hints)
function UI.combatSince() return S.combatAt and locked() and clock() - S.combatAt or nil end
