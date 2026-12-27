local _, ns = ...

-- My gear beside the game's Character frame: a second of the window's gear
-- panels (UI.NewGearPanel), with your gear scored for your main spec at your
-- level whatever the window plans (its spec box under the band changes your
-- main spec, UI.SetMainSpec, and its weights box the profile it scores
-- with: GearHeader.Create), and Equip best and the set note
-- as on the window's; a row opens the window on its slot. In the theme's look
-- (Widgets.lua), made when the Character frame first opens.
-- It opens with the Character frame, every time: its close button puts it
-- away until the frame opens again. It docks on the frame's right, level
-- with its top and at least as tall, or on its left without room there, and
-- steps aside while another of the game's windows (the spell book,
-- talents...) takes that place; other addons' panels on the frame's side
-- (TinyInspect's item list...) it docks beyond.
-- Settings' Shown on: Character Info switch turns it off (characterPanel =
-- false), at once.
-- DaylightUI draws a character window of its own (DaylightUICharacter): it
-- parks the game's frame under a hidden frame, shown but out of sight (and
-- so without OnShow), and shows its own in its place. While it does, the
-- panel goes on that one instead (Host).

local UI, T = ns.UI, ns.Theme

local P = {}
ns.CharacterPanel = P

-- The Classic theme's dialog border is see-through for its outer 4 points:
-- the panel reaches that much beyond the edges it lines up with.
local function Edge()
    return T.Classic() and 4 or 0
end

-- holder: the panel's parent, hidden while another window takes its place.
local holder, panel

local function On()
    return ns.db.characterPanel ~= false
end

-- The character window in sight: DaylightUI's while it shows, else the
-- game's Character frame. (Below, "the Character frame" is this one.)
local function Host()
    local daylight = rawget(_G, "DaylightUICharacter")
    if type(daylight) == "table" and daylight.IsShown and daylight:IsShown() then return daylight end
    return CharacterFrame
end

-- Whether the character window is open: the game's frame, parked or not.
local function Opened()
    return CharacterFrame and CharacterFrame:IsShown()
end

---------------------------------------------------------------- data

-- Your gear, scored and ranked for your main spec at your level (as the
-- window's for your own character: UI.Refresh).
local function Redraw()
    if not (panel and panel:IsVisible()) then return end
    local p = ns.GetPlayer()
    local gear = ns.GetEquipped(p)
    local ranked = ns.Rank(p, { classArmorOnly = ns.ArmorRule(), owned = gear })
    -- (where hit is capped, scored as the lists are: ns.PlanScorer)
    gear = ns.PlanGear(p, gear, ranked)
    panel.data = { p = p, gear = gear, worn = gear, ranked = ranked }
    UI.UpdateGearPanel(panel)
end

local Open

-- Redraws it while in sight, once per burst of calls: on every change the
-- window makes (UI.Refresh: your spec, its settings) and on gear events.
-- With the Character frame open, puts the switch's change in place first.
local pending
function P.Refresh()
    if Opened() and (panel or On()) then Open() end
    if not (panel and panel:IsVisible()) then return end
    if not (C_Timer and C_Timer.After) then return Redraw() end
    if pending then return end
    pending = true
    C_Timer.After(0.2, function()
        pending = false
        Redraw()
    end)
end

---------------------------------------------------------------- docking

-- The panel's place beside the window, among other windows and other addons'
-- panels: SideDock.lua.
local Fit
local dock = ns.SideDock({
    host = Host, edge = Edge, lift = true,
    open = function() return Opened() and On() end,
    own = function() return CharacterFrame end,
    -- (DaylightUI's window in the game's place, or back: the rows fill that one's height)
    moved = function()
        panel.fit = Fit()
        if panel:IsVisible() and panel.data then UI.UpdateGearPanel(panel) end
    end,
})
local Dock, Later = dock.Dock, dock.Later
P.watch = dock.watch -- (the smoketest's)

---------------------------------------------------------------- setup

-- The height the panel's rows fill: the Character frame's drawn height.
Fit = function()
    local _, _, t, b = dock.Insets()
    return Host():GetHeight() - t - b + 2 * Edge()
end

local function Create()
    holder = dock.NewHolder()
    panel = UI.NewGearPanel(holder, Fit())
    panel.OnClose = function() panel:Hide() end
    panel:SetScript("OnShow", Redraw)
    panel:Show()
    dock.Attach(panel)
end

-- With the Character frame showing: the panel in place, or while switched
-- off, out of sight (made only once wanted).
Open = function()
    if not On() then
        if holder then holder:Hide() end
        return
    end
    if not panel then Create() end
    Dock()
end

local function Shown()
    if panel then panel:Show() end -- (closed only until the frame opens again)
    Open()
    dock.Shown()
end

-- DaylightUI's character window, made as DaylightUI starts (at login): it
-- shows and hides in step with the game's parked frame, a frame after it.
local daylightHooked
local function HookDaylight()
    local daylight = rawget(_G, "DaylightUICharacter")
    if daylightHooked or type(daylight) ~= "table" or not daylight.HookScript then return end
    daylightHooked = true
    daylight:HookScript("OnShow", Shown)
    daylight:HookScript("OnHide", Later) -- (back on the game's frame, should it show instead)
    daylight:HookScript("OnSizeChanged", Later)
    if daylight:IsShown() then Shown() end
end

-- The frame's opening, seen twice over and acted on once (Opening): by our
-- hook on its OnShow, and by a child frame of ours on it (eye), shown along
-- with it. Another addon setting the frame's OnShow script anew drops the
-- hook, silently: without the eye, My gear never came until Settings'
-- switch made it (a player's report, 1.15.0). Hiding with UIParent (Alt+Z)
-- isn't closing: the panel the close button put away stays away.
local opened, PanelOpened -- (PanelOpened: below Hook)
local function Opening()
    if opened then return end
    opened = true
    Shown()
end
local function Closed()
    if not CharacterFrame:IsShown() then opened = false end
end

local hooked
local function Hook()
    HookDaylight()
    if hooked or not CharacterFrame then return end
    hooked = true
    CharacterFrame:HookScript("OnShow", Opening)
    CharacterFrame:HookScript("OnHide", Closed)
    local eye = CreateFrame("Frame", nil, CharacterFrame)
    eye.notNeighbor = true -- (SideDock.lua's Scan)
    eye:SetScript("OnShow", Opening)
    eye:SetScript("OnHide", Closed)
    CharacterFrame:HookScript("OnSizeChanged", Dock) -- (its stats pane folds out and in)
    if ShowUIPanel then hooksecurefunc("ShowUIPanel", PanelOpened) end
    if HideUIPanel then hooksecurefunc("HideUIPanel", Later) end
end

-- A safety net: the game opens the character window through ShowUIPanel,
-- whoever draws it. With it open, the switch on and My gear not yet made
-- (neither the hook nor the eye saw it open), it is made now; DaylightUI's
-- window, made after login, hooked now.
PanelOpened = function()
    local function Check()
        HookDaylight()
        if not panel and Opened() and On() then Shown() end
    end
    Check()
    if C_Timer and C_Timer.After then C_Timer.After(0, Check) end
    Later()
end

-- Redraws it from the rankings it has, once per burst of calls: the game
-- loaded names, or quest progress changed (its rows' marks). Neither
-- changes the rankings: ranking again (Redraw) on each was a lag spike.
local repaint
local function Repaint()
    if repaint or not (panel and panel:IsVisible() and panel.data) then return end
    repaint = true
    local function Run()
        repaint = false
        if panel:IsVisible() and panel.data then UI.UpdateGearPanel(panel) end
    end
    if C_Timer and C_Timer.After then C_Timer.After(0.2, Run) else Run() end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, id)
    if event == "ADDON_LOADED" or event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
        return Hook() -- (in case the Character frame loads late; DaylightUI's window is made at login)
    end
    if event == "GET_ITEM_INFO_RECEIVED" and panel and panel.data and not ns.WornWaiting(panel.data.gear, id)
        or event:find("^QUEST_") then
        return Repaint()
    end
    P.Refresh()
end)
-- (Skills: Player.lua calls UI.Refresh, and so P.Refresh, when one changes what you can wear.)
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP",
                     "PLAYER_EQUIPMENT_CHANGED", "GET_ITEM_INFO_RECEIVED",
                     "QUEST_DATA_LOAD_RESULT", -- (item and quest names loaded, see Locale.lua)
                     "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED" }) do -- (quest progress marks)
    pcall(events.RegisterEvent, events, e)
end
Hook()

-- WoW Mentor (12-27): My gear's panel, for the PvP panel beside it (PvPPanels.lua).
function P.Panel() return panel end
