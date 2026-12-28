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

-- out of combat only: aim each button at the spell its icon shows and put it on the icon
local function sync()
	if locked() or not build() then return end
	local off = db().noCastClicks
	for i = 1, SLOTS do
		local b = btn[i]
		local name = (not off) and S.castSeq and S.castSeq[i] or nil
		local tex = S.castTex and S.castTex[i]
		local cx, cy
		if name and tex and tex.IsVisible and tex:IsVisible() then cx, cy = tex:GetCenter() end
		if cx and cy then
			if b.spell ~= name then
				local iid = itemOf(name)
				if iid then b:SetAttribute("type", "item"); b:SetAttribute("item", name); b:SetAttribute("spell", nil)
				else b:SetAttribute("type", "spell"); b:SetAttribute("spell", name); b:SetAttribute("item", nil) end
				b.spell = name; b.icon:SetTexture(spellTex(name) or "Interface\\Icons\\INV_Misc_QuestionMark")
			end
			local k = (tex:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
			local w, h = tex:GetSize()
			b:ClearAllPoints(); b:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx * k, cy * k); b:SetSize((w or 30) * k, (h or 30) * k)
			b.icon:SetAlpha(0)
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
		pcall(sync)                     -- the event comes just before the lockdown: last chance to aim
		local lock = {}
		if btn then for i = 1, 6 do if btn[i]:IsShown() and btn[i].spell then lock[i] = btn[i].spell else break end end end
		S.castLock = lock
	else
		S.castLock = nil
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
	print("|cff00ff00WoWFeed|r click-to-cast on the combo row: " .. (db().noCastClicks and "off (/wfcast on)" or "on (/wfcast off). Click = target, Shift-click = focus."))
end
