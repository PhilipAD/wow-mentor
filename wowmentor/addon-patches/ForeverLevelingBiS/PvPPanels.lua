local _, ns = ...

-- PvP gear panel (WoW Mentor local addition, not part of the release; kept on
-- top of updates by the overlay guard). A separate panel beside My gear
-- (CharacterPanel.lua): the same gear panel, scored for your main spec at your
-- level with that spec's PvP weights (PvP.lua), "PvP" after your name. It
-- shows and hides with My gear, on its far side from the Character frame (or
-- on the frame's other side without room), and follows My gear's spec box:
-- pick Affliction there and this panel is Affliction PvP. Its emblem button
-- and its rows open the main window ranked for PvP.
-- Its close button puts it away until the Character frame opens again;
-- /run ForeverLevelingBiSDB.pvpPanel = false turns it off for good (nil: on).

local UI = ns.UI
local GAP = 4

local Panels = {}
ns.PvPPanels = Panels

local panel, base

local function On()
    return ns.PvP and ns.PvP.On()
end

local function Redraw()
    if not (panel and panel:IsVisible()) then return end
    local p = ns.PvPProfile(ns.GetPlayer())
    if not p then return panel:Hide() end
    local gear = ns.GetEquipped(p)
    local ranked = ns.Rank(p, { classArmorOnly = ns.ArmorRule(), owned = gear })
    gear = ns.PlanGear(p, gear, ranked)
    panel.data = { p = p, gear = gear, worn = gear, ranked = ranked }
    UI.UpdateGearPanel(panel)
    -- (its header: "PvP" after your name in place of My gear's weights box,
    -- which would show the normal weights)
    if panel.weights then panel.weights:Hide() end
    if panel.tag then panel.tag.Set("PvP") end
end

-- Beside My gear, on the side away from the Character frame; without room
-- there, beside the frame's other edge.
local function Dock()
    local frame = CharacterFrame
    if not (panel and base and frame and base:GetLeft() and frame:GetLeft()) then return end
    local scale = panel:GetEffectiveScale()
    local function X(f, edge) return (edge == "left" and f:GetLeft() or f:GetRight()) * f:GetEffectiveScale() / scale end
    local screen = UIParent:GetRight() * UIParent:GetEffectiveScale() / scale
    local width = panel:GetWidth() + GAP
    panel:ClearAllPoints()
    if X(base, "left") >= X(frame, "left") then -- (My gear on the frame's right)
        if X(base, "right") + width <= screen or X(frame, "left") - width < 0 then
            panel:SetPoint("TOPLEFT", base, "TOPRIGHT", GAP, 0)
        else
            panel:SetPoint("TOPRIGHT", frame, "TOPLEFT", -GAP, 0)
        end
    else
        if X(base, "left") - width >= 0 or X(frame, "right") + width > screen then
            panel:SetPoint("TOPRIGHT", base, "TOPLEFT", -GAP, 0)
        else
            panel:SetPoint("TOPLEFT", frame, "TOPRIGHT", GAP, 0)
        end
    end
end

local function OpenTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Forever Leveling BiS  |cffff7f00PvP|r")
    GameTooltip:AddLine("Click to open the window ranked for PvP", 1, 1, 1)
    GameTooltip:Show()
end

local function Create()
    panel = UI.NewGearPanel(base:GetParent(), base.fit or base:GetHeight())
    panel.pvp = true
    panel.fit = base.fit
    panel.OnClose = function() panel:Hide() end
    if panel.open then
        panel.open:SetScript("OnClick", function() ns.PvP.OpenWindow() end)
        panel.open:SetScript("OnEnter", OpenTip)
    end
    -- (a row opens the window on its slot, as My gear's: ranked for PvP)
    for _, row in ipairs(panel.rows) do
        local click = row:GetScript("OnClick")
        row:SetScript("OnClick", function(self, ...)
            if not (self.entry and IsModifiedClick and IsModifiedClick()) then ns.PvP.SetWindow(true) end
            if click then click(self, ...) end
            if not (self.entry and IsModifiedClick and IsModifiedClick()) then ns.PvP.SetWindow(true) end
        end)
    end
    panel:SetScript("OnShow", function()
        Dock()
        Redraw()
    end)
    base:HookScript("OnShow", function() if On() then panel:Show() end end)
    base:HookScript("OnHide", function() panel:Hide() end)
    base:HookScript("OnSizeChanged", function()
        panel.fit = base.fit
        Dock()
    end)
end

-- Makes the panel once My gear exists, and shows it while My gear shows.
local function Attach()
    base = base or (ns.CharacterPanel and ns.CharacterPanel.Panel and ns.CharacterPanel.Panel())
    if not base then return end
    if not panel then Create() end
    if On() and base:IsShown() then
        panel:Show()
        Dock()
        Redraw()
    else
        panel:Hide()
    end
end

local pending
function Panels.Refresh()
    if not (panel and panel:IsVisible()) then return end
    if not (C_Timer and C_Timer.After) then return Redraw() end
    if pending then return end
    pending = true
    C_Timer.After(0.25, function()
        pending = false
        Dock()
        Redraw()
    end)
end

-- On or off (ForeverLevelingBiSDB.pvpPanel = false is off).
function Panels.Toggle()
    if not ns.db then return end
    if ns.db.pvpPanel == false then ns.db.pvpPanel = nil else ns.db.pvpPanel = false end
    print("|cff33ff99Forever Leveling BiS|r: PvP panel " .. (On() and "on." or "off."))
    Attach()
end

---------------------------------------------------------------- hooks

local function Later()
    if C_Timer and C_Timer.After then C_Timer.After(0, Attach) else Attach() end
end

local hooked = {}
local function HookFrames()
    if not hooked.frame and CharacterFrame then
        hooked.frame = true
        CharacterFrame:HookScript("OnShow", Later)
    end
    -- (My gear redraws on its own events and on every change the window makes: ours with it)
    if not hooked.refresh and ns.CharacterPanel and ns.CharacterPanel.Refresh then
        hooked.refresh = true
        hooksecurefunc(ns.CharacterPanel, "Refresh", function()
            Attach()
            Panels.Refresh()
        end)
    end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function() HookFrames() end)
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN" }) do
    pcall(events.RegisterEvent, events, e)
end
HookFrames()

