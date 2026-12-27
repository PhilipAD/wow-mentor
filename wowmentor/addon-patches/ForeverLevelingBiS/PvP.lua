local _, ns = ...

-- PvP weights (WoW Mentor local addition, not part of the release; kept on top
-- of updates by the overlay guard).
-- Each class/spec/weapon setup gets one built-in weight profile named "PvP",
-- saved with the others (ForeverLevelingBiSDB.weightProfiles) and marked
-- pvp = true. Its brackets are the spec's own per-level brackets with the PvP
-- values of Data/PvPWeights.lua laid over them, so PvP gear is ranked for your
-- level exactly as the normal lists are: Stamina, Intellect, armor... set as
-- given (Stamina and armor never below the spec's own); weapon DPS and haste
-- left as the spec's; +1% crit and +1% hit scaled to each level bracket as the
-- spec's own values change with level. Rebuilt at every login.
-- ns.PvPProfile gives a profile scored with them (PvPPanels.lua's panel).
-- The main window ranks for PvP while it was opened from the PvP panel
-- (ns.db.winPvP; its title then says PvP); closing it puts it back.

local PvP = {}
ns.PvP = PvP

local PCT = { critPct = true, hitPct = true }
local KEEP = { dps = true, ohDps = true, rangedDps = true, hastertng = true }
local FLOOR = { sta = true, armor = true }
local ICON = 133452 -- WP.OTHER_ICONS' "PvP"
local MARK = "  |cffff7f00PvP|r"
local ensured

-- The spec's own brackets for weapon setup `setup`, with the PvP overlay `over` laid on each.
local function Brackets(classFile, spec, setup, over)
    local specWeights = ns.Weights[classFile] and ns.Weights[classFile][spec]
    if not (specWeights and specWeights.brackets) then return nil end
    local set = setup and specWeights.setups and specWeights.setups[setup] or specWeights
    if not (set.brackets and #set.brackets > 0) then return nil end
    local top = set.brackets[#set.brackets].stats
    local out = {}
    for _, b in ipairs(set.brackets) do
        local stats = {}
        for k, v in pairs(b.stats) do stats[k] = v end
        for k, v in pairs(over) do
            if KEEP[k] then
                -- (the spec's own)
            elseif FLOOR[k] then
                stats[k] = math.max(v, b.stats[k] or 0)
            elseif PCT[k] then
                local ref, here = top[k], b.stats[k]
                if ref and ref > 0 and here then
                    stats[k] = v * here / ref
                else
                    stats[k] = v * math.min(b.upTo, 60) / 60
                end
            else
                stats[k] = v
            end
        end
        out[#out + 1] = { upTo = b.upTo, stats = stats }
    end
    return out
end

local function Find(classFile, spec, setup)
    for _, prof in ipairs(ns.WeightProfiles.List(classFile, spec, setup)) do
        if prof.pvp then return prof end
    end
end

-- Makes (or rebuilds) every class/spec/setup's PvP profile. Needs ns.db.
function PvP.Ensure()
    if ensured or not (ns.db and ns.PvPWeights and ns.Weights and ns.WeightProfiles) then return ensured end
    local WP = ns.WeightProfiles
    for classFile, specs in pairs(ns.Specs) do
        for _, spec in ipairs(specs) do
            local over = ns.PvPWeights[classFile] and ns.PvPWeights[classFile][spec]
            if over then
                local done = {}
                for _, setup in ipairs(ns.SpecSetups(classFile, spec)) do
                    local key = WP.SetupKey(classFile, spec, setup)
                    if not done[key] then
                        done[key] = true
                        local brackets = Brackets(classFile, spec, key, over)
                        if brackets then
                            local prof = Find(classFile, spec, key)
                            if prof then
                                prof.brackets, prof.icon = brackets, ICON
                            else
                                prof = WP.Create(classFile, spec, key, "PvP", brackets, ICON)
                                prof.pvp = true
                            end
                        end
                    end
                end
            end
        end
    end
    ensured = true
    return true
end

function ns.PvPId(classFile, spec, setup)
    PvP.Ensure()
    local prof = Find(classFile, spec, setup)
    return prof and prof.id
end

-- The release's own level 60 PvP builds (Data/Builds.lua: afflictionpvp...): the spec
-- they are built on. Our PvP panel is per spec, so they stay out of the spec boxes.
local function ReleasePvP(classFile, spec)
    if not (spec and ns.IsPvPBuild and ns.IsPvPBuild(classFile, spec)) then return nil end
    local b = ns.BuildOf(classFile, spec)
    return b and b.parent or nil
end
PvP.ReleasePvP = ReleasePvP

-- A copy of profile `p` scored with its spec's PvP weights (p.pvp = true); nil without them.
function ns.PvPProfile(p)
    if not p then return nil end
    local out = {}
    for k, v in pairs(p) do out[k] = v end
    out.spec = ReleasePvP(p.classFile, p.spec) or p.spec
    local id = ns.PvPId(out.classFile, out.spec, ns.GetWeaponSetupPref(out))
    if not id then return nil end
    out.weights, out.pvp = id, true
    return out
end

-- PvP has its own panels: the release's PvP builds are not offered in the spec boxes
-- (My gear's, the window's, the Inspect panel's, Settings').
local SpecShown = ns.SpecShown
function ns.SpecShown(classFile, spec, level)
    if ReleasePvP(classFile, spec) then return false end
    return SpecShown(classFile, spec, level)
end

-- An inspected player's PvP talents match their spec (the Inspect panel scores
-- the spec, its PvP panel the same spec's PvP).
if ns.Inspect and ns.Inspect.Match then
    local Match = ns.Inspect.Match
    function ns.Inspect.Match(classFile, ...)
        local spec, split = Match(classFile, ...)
        return ReleasePvP(classFile, spec) or spec, split
    end
end

-- Whether the PvP panel is on (ForeverLevelingBiSDB.pvpPanel = false: off). Its own setting:
-- ns.db.pvp is the release's "PvP gear" source filter.
function PvP.On()
    return ns.db and ns.db.pvpPanel ~= false
end

---------------------------------------------------------------- PvE and PvP apart

-- PvE and PvP are separate goals with separate gear, never mixed in one list:
-- * a ranking for a PvP profile (p.pvp: the PvP panels, the window opened from
--   the PvP panel, the tooltip's PvP line) counts PvP gear (honor and
--   battleground vendors); every other ranking never does, whatever the PvP
--   source filter says;
-- * the Sources preset box offers the PvE presets (Pre-raid, Raid Tier 1) in
--   the normal window and the Inspect panel, and only their "+ PvP" twins in
--   the window opened for PvP.
-- (Inside ns.WithPreset, the Inspect panel's scoring, ns.db is a stand-in with
-- the preset's sources: left to it.)
local realDB
function PvP.RealDB()
    if not realDB and ns.db and ns.db.chars and not ns.db.chars[ns.INSPECTED or "inspect"] then realDB = ns.db end
    return realDB
end

local rankingPvP = 0
local Rank = ns.Rank
function ns.Rank(p, ...)
    if not (p and p.pvp) then return Rank(p, ...) end
    rankingPvP = rankingPvP + 1
    local out = { pcall(Rank, p, ...) }
    rankingPvP = rankingPvP - 1
    if not out[1] then error(out[2], 0) end
    return unpack(out, 2)
end

local SourceOn = ns.SourceOn
function ns.SourceOn(sourceType)
    if sourceType == "pvp" and ns.db ~= nil and ns.db == PvP.RealDB() then
        return rankingPvP > 0 or (ns.db.winPvP == true)
    end
    return SourceOn(sourceType)
end

-- The presets: all of them (ns.Preset finds any), the box shows one side's.
local ALL = {}
for i, p in ipairs(ns.PRESETS or {}) do ALL[i] = p end
local function IsPvPPreset(p) return p.sources and p.sources.pvp == true or false end
-- (user 12-27: "why is it not just PvP"): in the PvP window they read as what they rank for.
-- Its lists are ranked with the PvP weights; the sources are every non-raid one plus the
-- battleground and honor vendors, because PvP gear is a mix: the honor set is 8 armor slots
-- from level 55, and neck, cloak, rings and weapons come from dungeons, quests, crafting
-- and battleground reputation (Wowhead Forever PvP overview, Skill Capped Forever PvP gear).
local PVP_TEXT = { preraidpvp = "PvP", t1pvp = "PvP + Raid Tier 1" }
for _, p in ipairs(ALL) do
    if PVP_TEXT[p.key] then p.text = (ns.L and ns.L[PVP_TEXT[p.key]]) or PVP_TEXT[p.key] end
end
function ns.Preset(key)
    for _, p in ipairs(ALL) do
        if p.key == key then return p end
    end
    return ns.PRESETS[1] or ALL[1]
end
-- Preset `key`'s twin on the PvP side (pvp true) or the PvE side.
function PvP.PresetTwin(key, pvp)
    local p = ns.Preset(key)
    if IsPvPPreset(p) == pvp then return p.key end
    for _, q in ipairs(ALL) do
        if IsPvPPreset(q) == pvp and (q.raids ~= nil) == (p.raids ~= nil) then return q.key end
    end
    return p.key
end
local function ShowPresets(pvp)
    pvp = pvp == true
    if not ns.PRESETS then return end
    for i = #ns.PRESETS, 1, -1 do ns.PRESETS[i] = nil end
    for _, p in ipairs(ALL) do
        if IsPvPPreset(p) == pvp then ns.PRESETS[#ns.PRESETS + 1] = p end
    end
end
-- The window's own filters follow its side: the PvP source on only while it
-- ranks for PvP, so the filter bar's preset reads Pre-raid, or Pre-raid + PvP.
local function FiltersFor(pvp)
    local db = PvP.RealDB()
    if not db then return end
    db.pvp, db.pvpAuto = pvp and true or nil, nil
    if db.inspectPreset and IsPvPPreset(ns.Preset(db.inspectPreset)) then db.inspectPreset = nil end
    ShowPresets(pvp)
end
PvP.FiltersFor = FiltersFor
ShowPresets(false)

---------------------------------------------------------------- the window in PvP

-- The main window's title text (found once: W.TitleBand keeps it local).
local titleText
local function Title()
    if titleText then return titleText end
    local frame = ns.UI.Frame and ns.UI.Frame()
    if not frame then return nil end
    local function Scan(f, depth)
        for _, r in ipairs({ f:GetRegions() }) do
            if r.GetText and r:GetObjectType() == "FontString" then
                local t = r:GetText()
                if t and t:find("^Forever Leveling BiS") then return r end
            end
        end
        if depth > 0 then
            for _, c in ipairs({ f:GetChildren() }) do
                local r = Scan(c, depth - 1)
                if r then return r end
            end
        end
    end
    titleText = Scan(frame, 2)
    return titleText
end

local function ShowMark()
    local t = Title()
    if t then t:SetText("Forever Leveling BiS" .. (ns.db and ns.db.winPvP and MARK or "")) end
end

local hookedHide
-- Ranks the main window for PvP (on) or normally; redraws it when that changes.
function PvP.SetWindow(on)
    if not ns.db then return end
    on = on and true or nil
    local frame = ns.UI.Frame and ns.UI.Frame()
    if frame and not hookedHide then
        hookedHide = true
        frame:HookScript("OnHide", function() PvP.SetWindow(false) end)
    end
    if ns.db.winPvP == on then return ShowMark() end
    ns.db.winPvP = on
    FiltersFor(on == true)
    ShowMark()
    if ns.QuestWindow and ns.QuestWindow.Refresh then pcall(ns.QuestWindow.Refresh) end
    if frame and frame:IsShown() then ns.UI.Refresh() end
end

-- Opens the main window ranked for PvP (from the PvP panel).
function PvP.OpenWindow()
    if not (ns.UI.Frame and ns.UI.Frame() and ns.UI.Frame():IsShown()) then ns.UI.Toggle() end
    PvP.SetWindow(true)
end

-- While the window ranks for PvP, it ranks your profile with its PvP weights.
local GetProfile = ns.GetProfile
function ns.GetProfile(...)
    local p = GetProfile(...)
    if ns.db and ns.db.winPvP and p and not p.pvp then
        local ok, pvp = pcall(ns.PvPProfile, p)
        if ok and pvp then return pvp end
    end
    return p
end

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function()
    if ns.db then ns.db.winPvP = nil end -- (each session's window opens normally)
    PvP.RealDB()
    FiltersFor(false)
    PvP.Ensure()
    -- (once) a main spec that is one of the release's PvP builds (picked from the spec box
    -- before they left it) goes back to its spec: PvP is the PvP panel's
    local function Fix()
        local you = ns.GetPlayer and ns.GetPlayer()
        local parent = you and ReleasePvP(you.classFile, you.spec)
        if parent and ns.Tooltip and ns.Tooltip.SetMainSpec then
            ns.Tooltip.SetMainSpec(parent)
            if ns.CharacterPanel and ns.CharacterPanel.Refresh then ns.CharacterPanel.Refresh() end
        end
    end
    if C_Timer and C_Timer.After then C_Timer.After(1, function() pcall(Fix) end) else pcall(Fix) end
end)
