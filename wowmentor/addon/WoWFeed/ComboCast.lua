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
local SLOTS = 16       -- 1-6 the spell row; 7-13 finishers, wand, Life Tap, Healthstone, Drain Life; 14-16 the coach's hints
local strip, btn

local function locked() local ok, v = pcall(InCombatLockdown); return ok and v == true end
local function db() WoWFeedDB = WoWFeedDB or {}; return WoWFeedDB end
local function itemOf(name) return type(name) == "string" and name:match("^item:(%d+)$") end
local function spellTex(name)
	local iid = itemOf(name)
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
					local id = self.spell and not iid and spellID(self.spell)
					if iid and GameTooltip.SetItemByID then GameTooltip:SetItemByID(tonumber(iid))
					elseif id and GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(id) else GameTooltip:AddLine(self.spell or "?", 1, 1, 1) end
					GameTooltip:AddLine("Click: cast on your target.  Shift-click: on your focus.", 0.6, 0.9, 0.6, true)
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
local function sync(atPull)
	if locked() or not build() then return end
	local off = db().noCastClicks
	local shownNow = rowShown()
	local fallback = atPull and not off and not shownNow and S.castLast and S.castPos
	S.castPullFallback = fallback and true or false
	-- the last drawn row is kept whole: a shorter row must not leave an older row's spells behind in the slots after it
	-- (28 Dec 2026: a curse showed twice after a pull built from such a mix)
	if shownNow and not off then S.castLast, S.castPos = {}, {} end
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
			if i <= 6 then S.castPos = S.castPos or {}; S.castLast = S.castLast or {}; S.castPos[i] = pos; S.castLast[i] = name end
		elseif fallback and i <= 6 and S.castLast[i] and S.castPos[i] then
			name, pos = S.castLast[i], S.castPos[i]
		end
		if pos then
			if b.spell ~= name then
				local iid = itemOf(name)
				if iid then b:SetAttribute("type", "item"); b:SetAttribute("item", name); b:SetAttribute("spell", nil)
				else b:SetAttribute("type", "spell"); b:SetAttribute("spell", name); b:SetAttribute("item", nil) end
				b.spell = name; b.icon:SetTexture(spellTex(name) or "Interface\\Icons\\INV_Misc_QuestionMark")
			end
			b:ClearAllPoints(); b:SetPoint("CENTER", UIParent, "BOTTOMLEFT", pos[1], pos[2]); b:SetSize(pos[3], pos[4])
			b.icon:SetAlpha((cx and cy) and 0 or 0.9)
			b:Show()
		else
			b:Hide(); b.spell = nil; b:SetAttribute("spell", nil); b:SetAttribute("item", nil)
		end
	end
end
UI.castSync = sync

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
			b.icon:SetAlpha(same and 0 or (i <= 6 and 0.9 or 0.45))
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
	else
		S.castLock = nil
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
		print(("|cff00ff00WoWFeed|r last pull: row %s; window moved back under the buttons %d times"):format(S.castPullFallback and "placed from the last drawn row (it was not on screen)" or "aimed where it was drawn", S.castPinMoves or 0))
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
			local where = (i <= 6 and ("row " .. i)) or (i <= 13 and ("strip " .. (i - 6))) or ("hint " .. (i - 13))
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
	if a1 ~= "player" then return end
	local name
	pcall(function() local info = C_Spell.GetSpellInfo(a3); name = plain(info and info.name) end)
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
