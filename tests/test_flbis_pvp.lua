-- WoW Mentor's PvP window for Forever Leveling BiS (wowmentor/addon-patches/ForeverLevelingBiS):
-- PvP weights follow the level brackets, the window ranks for PvP only while opened from the PvP
-- panel, and the PvP panel is a separate panel scored with the PvP profile.
local DIR = "wowmentor/addon-patches/ForeverLevelingBiS/"
local function frame()
    local f = { scripts = {}, hooks = {}, shown = false, regions = {}, children = {} }
    function f:RegisterEvent() end
    function f:SetScript(k, fn) self.scripts[k] = fn end
    function f:GetScript(k) return self.scripts[k] end
    function f:HookScript(k, fn) self.hooks[k] = self.hooks[k] or {}; table.insert(self.hooks[k], fn) end
    function f:IsShown() return self.shown end
    function f:IsVisible() return self.shown end
    function f:Show() self.shown = true; if self.scripts.OnShow then self.scripts.OnShow(self) end end
    function f:Hide() self.shown = false; for _, h in ipairs(self.hooks.OnHide or {}) do h(self) end end
    function f:GetRegions() return unpack(self.regions) end
    function f:GetChildren() return unpack(self.children) end
    function f:GetLeft() return 100 end
    function f:GetRight() return 300 end
    function f:GetEffectiveScale() return 1 end
    return f
end
CreateFrame = function() return frame() end
C_Timer = nil
hooksecurefunc = function(t, k, fn) local o = t[k]; t[k] = function(...) local r = o(...); fn(...); return r end end
IsModifiedClick = function() return false end
UIParent = { GetRight = function() return 1920 end, GetEffectiveScale = function() return 1 end }

local ns = {}
local saved = {}
ns.Specs = { WARLOCK = { "affliction", "afflictionpvp" } }
ns.Weights = { WARLOCK = { affliction = { brackets = {
    { upTo = 39, stats = { sta = 0.10, int = 0.12, splpwr = 1, critPct = 2, hitPct = 3 } },
    { upTo = 60, stats = { sta = 0.20, int = 0.20, splpwr = 1, critPct = 8, hitPct = 6 } } } } } }
ns.PvPWeights = { WARLOCK = { affliction = { sta = 1.10, int = 0.40, critPct = 5.5, hitPct = 3 } } }
ns.SpecSetups = function() return { "held" } end
ns.GetWeaponSetupPref = function() return "held" end
local profiles, nextId = {}, 1
ns.WeightProfiles = {
    SetupKey = function(c, s, setup) return setup end,
    List = function(c, s, setup) return profiles[c .. s .. setup] or {} end,
    Create = function(c, s, setup, name, brackets, icon)
        local p = { id = "p" .. nextId, name = name, brackets = brackets }
        nextId = nextId + 1
        profiles[c .. s .. setup] = profiles[c .. s .. setup] or {}
        table.insert(profiles[c .. s .. setup], p)
        return p
    end,
}
ns.db = saved
local player = { classFile = "WARLOCK", spec = "affliction", level = 39 }
local function copy(t) local o = {} for k, v in pairs(t) do o[k] = v end return o end
ns.GetPlayer = function() return copy(player) end
ns.GetProfile = function() return copy(player) end

-- the window
local title = { text = "Forever Leveling BiS" }
function title:GetText() return self.text end
function title:SetText(t) self.text = t end
function title:GetObjectType() return "FontString" end
local win = frame(); win.regions = { title }
local refreshed = 0
ns.UI = { Frame = function() return win end, Toggle = function() if win.shown then win:Hide() else win:Show() end end,
          Refresh = function() refreshed = refreshed + 1 end }

assert(loadfile(DIR .. "PvP.lua"))("ForeverLevelingBiS", ns)

-- 1. PvP profile: one per spec, level brackets kept, crit/hit scaled to each bracket
local id = ns.PvPId("WARLOCK", "affliction", "held")
assert(id, "no PvP profile")
local prof = profiles["WARLOCKafflictionheld"][1]
assert(#prof.brackets == 2 and prof.brackets[1].upTo == 39, "level brackets lost")
local b39, b60 = prof.brackets[1].stats, prof.brackets[2].stats
assert(b39.sta == 1.10 and b39.int == 0.40, "PvP stamina/intellect not laid over")
assert(math.abs(b39.critPct - 5.5 * 2 / 8) < 1e-9 and b60.critPct == 5.5, "crit not scaled to the level")
assert(math.abs(b39.hitPct - 3 * 3 / 6) < 1e-9, "hit not scaled to the level")
assert(ns.PvPId("WARLOCK", "afflictionpvp", "held") == nil, "the release's own PvP builds get no overlay")

-- 2. the window: normal until opened from the PvP panel, normal again once closed
assert(ns.GetProfile().weights == nil, "window should start normal")
ns.PvP.OpenWindow()
assert(win.shown and saved.winPvP == true, "window not opened for PvP")
assert(ns.GetProfile().weights == id and ns.GetProfile().pvp, "window not ranked with PvP weights")
assert(title.text:find("PvP"), "title has no PvP mark")
assert(player.weights == nil, "the real profile must not change")
win:Hide()
assert(saved.winPvP == nil and ns.GetProfile().weights == nil, "closing should put the window back to normal")
assert(not title.text:find("PvP"), "title keeps the PvP mark after closing")

-- 3. the PvP panel: separate panel beside My gear, scored with the PvP profile
local base = frame(); base.shown = true; base.fit = 400
function base:GetParent() return frame() end
function base:GetHeight() return 400 end
local panelMade, updated
CharacterFrame = frame()
ns.CharacterPanel = { Panel = function() return base end, Refresh = function() end }
ns.UI.NewGearPanel = function(parent, h)
    local p = frame()
    p.rows = { (function() local r = frame(); r.scripts.OnClick = function() end; return r end)() }
    p.weights = frame(); p.weights.shown = true
    p.tag = { Set = function(name) p.tagText = name end }
    p.open = frame()
    function p:ClearAllPoints() end
    function p:SetPoint() end
    function p:GetWidth() return 200 end
    function p:GetEffectiveScale() return 1 end
    panelMade = p
    return p
end
ns.UI.UpdateGearPanel = function(p) updated = p.data end
ns.GetEquipped = function(p) return {} end
ns.Rank = function(p) return { scoredWith = p.weights } end
ns.ArmorRule = function() return nil end
ns.PlanGear = function(p, gear) return gear end
assert(loadfile(DIR .. "PvPPanels.lua"))("ForeverLevelingBiS", ns)
for _, h in ipairs(CharacterFrame.hooks.OnShow or {}) do h() end
assert(panelMade and panelMade.shown, "PvP panel not shown beside My gear")
assert(updated and updated.p.weights == id and updated.ranked.scoredWith == id, "PvP panel not scored with PvP weights")
assert(updated.p.level == 39, "PvP panel must use your level")
assert(panelMade.tagText == "PvP" and not panelMade.weights.shown, "header does not say PvP")
base:Hide()
assert(not panelMade.shown, "PvP panel should hide with My gear")
-- its row opens the window ranked for PvP
win.shown = false
panelMade.rows[1].scripts.OnClick(panelMade.rows[1])
assert(saved.winPvP == true, "row click should rank the window for PvP")
print("ok")
