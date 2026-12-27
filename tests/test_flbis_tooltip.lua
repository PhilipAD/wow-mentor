-- Loads the patched Forever Leveling BiS Tooltip.lua with catch-all stubs: an inspected
-- player's item gets their PvE and PvP rows (Tip.TheirRows). Run: lua5.1 tests/test_flbis_tooltip.lua
-- catch-all stubs: any unknown name is a callable, indexable dummy
local function dummy()
  local d = {}
  return setmetatable(d, { __index = function(t, k) local v = dummy() rawset(t, k, v) return v end,
    __call = function() return nil end, __concat = function(a, b) return "" end })
end
setmetatable(_G, { __index = function(t, k) local v = dummy() rawset(t, k, v) return v end })
ns = dummy()
local function frame() local f = dummy() local m = getmetatable(f) m.__call = nil
  f.SetScript = function() end f.RegisterEvent = function() end f.HookScript = function() end return f end
CreateFrame = function() return frame() end
hooksecurefunc = function() end
ns.L = setmetatable({}, { __index = function(_, k) return k end })
ns.SlotGroups = { { key = "head", label = "Head", inv = { [1] = true } }, { key = "finger", label = "Finger", inv = { [11] = true }, slots = 2 } }
ns.GroupLabel = function(g) return g.label end
local chunk = assert(loadfile(arg[1] or "wowmentor/addon-patches/ForeverLevelingBiS/Tooltip.lua"))
local ok, err = pcall(chunk, "ForeverLevelingBiS", ns)
print("load", ok, err)
local Tip = ns.Tooltip
assert(type(rawget(Tip, "TheirRows")) == "function", "TheirRows missing")
-- the case: you inspect a warlock wearing item 100 (head), ranked 2nd of their head list
local shown = true
ns.InspectPanel = { Panel = function() return { IsShown = function() return shown end } end,
  Current = function() return { unit = "target", result = {
    p = { classFile = "WARLOCK", spec = "affliction" },
    gear = { head = { { id = 100 } } },
    ranked = { head = { all = { { id = 200, score = 20 }, { id = 100, score = 15 } } } } } } end }
ns.PvPPanels = { ThemData = function() return {
    p = { classFile = "WARLOCK", spec = "affliction", pvp = true },
    gear = { head = { { id = 100 } } },
    ranked = { head = { all = { { id = 100, score = 30 }, { id = 300, score = 25 } } } } } end }
UnitName = function() return "Enemy" end
Tip.LineLabels = function(list) local o, pc = {}, {} for i, p in ipairs(list) do o[i] = p.spec pc[i] = { icon = "I", name = p.spec } end return o, pc end
Tip.RowLabel = function(who) return (who.pieces.name or "") .. " · " .. (who.pieces.more or "") end
local rows = Tip.TheirRows(100, { slot = 1 })
assert(#rows == 2, "want PvE and PvP rows, got " .. #rows)
assert(rows[1].r.score == 15 and rows[1].r.rank == 2 and math.abs(rows[1].r.ratio - 0.75) < 1e-9, "PvE row")
assert(rows[1].pieces.more == "Enemy", "PvE row names them: " .. tostring(rows[1].pieces.more))
assert(rows[2].r.score == 30 and rows[2].r.rank == 1 and rows[2].r.ratio == 1, "PvP row")
assert(rows[2].pieces.more == "PvP · Enemy", "PvP row label: " .. tostring(rows[2].pieces.more))
assert(rows[1].full and rows[2].full and rows[1].r.worn and rows[1].r.label == "Head", "full, worn, label")
assert(#Tip.TheirRows(999, { slot = 1 }) == 0, "an item they don't wear gets no rows")
shown = false
assert(#Tip.TheirRows(100, { slot = 1 }) == 0, "no rows when not inspecting")
shown = true
ns.PvPPanels.ThemData = function() return nil end
assert(#Tip.TheirRows(100, { slot = 1 }) == 1, "PvE row alone while the PvP panel waits")
ns.InspectPanel.Current = function() error("boom") end
assert(#Tip.TheirRows(100, { slot = 1 }) == 0, "an error gives no rows, not a broken tooltip")
print("their rows ok")
