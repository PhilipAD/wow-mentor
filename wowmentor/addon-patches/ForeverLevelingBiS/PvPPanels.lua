local _, ns = ...

-- PvP gear panel (WoW Mentor local addition, not part of the release; kept on
-- top of updates by the overlay guard). A separate panel beside My gear
-- (CharacterPanel.lua): the same gear panel, scored for your main spec at your
-- level with that spec's PvP weights (PvP.lua), "PvP" after your name. It
-- shows and hides with My gear, on its far side from the Character frame (or
-- on the frame's other side without room), and follows My gear's spec box:
-- pick Affliction there and this panel is Affliction PvP. Its emblem button
-- and its rows open the main window ranked for PvP.
-- The same beside the Inspect panel (InspectPanel.lua): the inspected player's
-- gear for the spec that panel shows, scored with that spec's PvP weights at
-- their level (after it scores them, never in a fight).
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

-- Beside its base panel (My gear, or the Inspect panel), on the side away from
-- the game's frame; without room there, beside the frame's other edge.
local function DockBeside(panel, base, frame)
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

local function Dock() DockBeside(panel, base, CharacterFrame) end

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

---------------------------------------------------------------- the inspected player's

local them, themBase -- (our panel, the Inspect panel)
-- What the Inspect PvP panel shows (its tooltips' rows: Tooltip.lua Tip.TheirRows), nil when hidden.
function Panels.ThemData()
    return them and them:IsShown() and them.data or nil
end
local scoredFrom, scoredChoice -- (the Inspect panel's result we scored after, and for which spec)

local function InFight()
    return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player"))
end

-- Their gear as the Inspect panel scores it (ns.Inspect.Score, its preset), with
-- their spec's PvP weights: the profile it makes gets them before their gear is read.
local function ScoreThem(cur)
    local c = cur and cur.choice
    if not (c and ns.Inspect and ns.Inspect.Score) then return nil end
    local spec = ns.PvP.ReleasePvP(cur.class and cur.class.file, c.spec) or c.spec
    local real = ns.db
    local id = ns.PvPId(cur.class and cur.class.file, spec, c.setup)
    if not id then return nil end
    local LinkGear = ns.LinkGear
    ns.LinkGear = function(p, ...)
        -- (inside the Inspect panel's preset stand-in for ns.db: the weight profiles are yours)
        if ns.db ~= real then ns.db.weightProfiles = real.weightProfiles end
        p.spec, p.weights, p.pvp = spec, id, true
        return LinkGear(p, ...)
    end
    -- (against the "+ PvP" twin of the Inspect panel's preset: PvP gear counts)
    local ok, r = pcall(ns.Inspect.Score, cur, c, ns.PvP.PresetTwin(real.inspectPreset, true))
    ns.LinkGear = LinkGear
    return ok and id and r or nil
end

local function ThemHeader(cur)
    -- (the header is My gear's: their name in place of yours, "PvP" after it, and none
    -- of your own buttons or boxes)
    for _, k in ipairs({ "spec", "weights", "equip", "wear", "setNote", "open" }) do
        if them[k] and them[k].Hide then them[k]:Hide() end
    end
    if them.ilvl then them.ilvl:SetText("") end
    if them.charName then
        local name = cur.unit and (GetUnitName and GetUnitName(cur.unit, true) or UnitName(cur.unit))
        them.charName:SetWidth(0)
        them.charName:SetText(name or "")
    end
    if them.tag then them.tag.Set("PvP") end
end

local function DrawThem()
    if not (them and them:IsVisible()) then return end
    local cur = ns.InspectPanel.Current and ns.InspectPanel.Current()
    local r = cur and cur.result
    if not (r and r.ranked) or cur.waiting then return end
    if r == scoredFrom and cur.choice == scoredChoice and them.data then return end
    if InFight() then return end -- (as the Inspect panel: scored once the fight ends)
    scoredFrom, scoredChoice = r, cur.choice
    local pr = ScoreThem(cur)
    if not pr then
        them.data = nil
        return them:Hide()
    end
    them.data = { p = pr.p, gear = pr.gear, worn = pr.gear, ranked = pr.ranked }
    UI.UpdateGearPanel(them)
    ThemHeader(cur)
end

local function CreateThem()
    them = UI.NewGearPanel(themBase:GetParent(), themBase.fit or themBase:GetHeight())
    them.pvp, them.inspect = true, true
    them.OnClose = function() them:Hide() end
    -- (their rows: item links on a modified click; a plain click opens nothing of yours)
    for _, row in ipairs(them.rows) do
        local click = row:GetScript("OnClick")
        row:SetScript("OnClick", function(self, ...)
            if click and self.entry and IsModifiedClick and IsModifiedClick() then click(self, ...) end
        end)
    end
    them:SetScript("OnShow", function()
        DockBeside(them, themBase, InspectFrame or themBase:GetParent())
        them.data = nil
        DrawThem()
    end)
    local wait = 0
    them:SetScript("OnUpdate", function(_, elapsed)
        wait = wait + elapsed
        if wait < 0.3 then return end
        wait = 0
        DockBeside(them, themBase, InspectFrame or themBase:GetParent())
        DrawThem()
    end)
    themBase:HookScript("OnShow", function() if On() then them:Show() end end)
    themBase:HookScript("OnHide", function() them:Hide() end)
end

local function AttachThem()
    themBase = themBase or (ns.InspectPanel and ns.InspectPanel.Panel and ns.InspectPanel.Panel())
    if not themBase then return end
    if not them then CreateThem() end
    if On() and themBase:IsShown() then them:Show() else them:Hide() end
end

local inspectEvents = CreateFrame("Frame")
inspectEvents:SetScript("OnEvent", function()
    -- (the Inspect panel is made as the first inspect is ready: a moment later)
    if C_Timer and C_Timer.After then
        C_Timer.After(0.5, AttachThem)
        C_Timer.After(2, AttachThem)
    else
        AttachThem()
    end
end)
pcall(inspectEvents.RegisterEvent, inspectEvents, "INSPECT_READY")
