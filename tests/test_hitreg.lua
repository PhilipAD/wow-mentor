-- The click redirect: every hostile plate is bound once to its own region; the region (not the plate) follows the rows; Blizzard's
-- own resets are answered in the same tick; a recycled plate goes back to its default box; friends are left alone.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI = WoWFeedUI
local S = UI.state
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end
hooksecurefunc = hooksecurefunc or function(obj, name, fn) local orig = obj[name]; obj[name] = function(...) local r = orig(...); fn(...); return r end end
local friends, present = { [3] = true }, { true, true, true }
local plates = {}
local function mk(tok)
	local p = { tok = tok, can = true, sets = 0 }
	p.UnitFrame = { HealthBarsContainer = { healthBar = CreateFrame("Frame") } }
	local function default() p.pts = { { point = "TOPLEFT", relativeTo = p.UnitFrame.HealthBarsContainer.healthBar } } end
	default()
	p.UnitFrame.UpdateHitTestArea = default                                  -- Blizzard's reset
	function p:CanChangeHitTestPoints() return self.can end
	function p:SetAllHitTestPoints(reg) assert(self.can, "not allowed"); self.pts = { { point = "TOPLEFT", relativeTo = reg } }; self.sets = self.sets + 1 end
	function p:GetHitTestPoints() return self.pts or {} end
	function p:ClearAllHitTestPoints() self.pts = nil end
	return p
end
for t = 1, 3 do plates[t] = mk(t) end
C_NamePlate = C_NamePlate or {}
C_NamePlate.GetNamePlateForUnit = function(u) local t = tonumber(u:match("nameplate(%d+)")); return present[t] and plates[t] or nil end
local oldE, oldF = UnitExists, UnitIsFriend
UnitExists = function(u) local t = tonumber(tostring(u):match("^nameplate(%d+)$")); if t then return present[t] == true end return oldE(u) end
UnitIsFriend = function(a, u) local t = tonumber(tostring(u):match("^nameplate(%d+)$")); if t then return friends[t] == true end return oldF(a, u) end
local f = { slotOf = {}, row = {} }
for r = 1, 5 do f.row[r] = { bg = CreateFrame("Frame"), hl = CreateFrame("Frame"), hpUnit = nil } end
-- 1. every hostile plate bound once, to its own region, sitting on its default box; the friend is left alone
UI.hitApply(f)
check(plates[1].sets == 1 and plates[2].sets == 1, "hostile plates are bound once")
check(plates[3].sets == 0 and S.hitBoundReg[plates[3]] == nil, "a friendly plate is not touched")
check(plates[1].pts[1].relativeTo == S.hitReg[1] and plates[2].pts[1].relativeTo == S.hitReg[2], "each plate points at its own region")
check(S.hitAt[1] == "plate:" .. tostring(plates[1]), "the region sits on the plate's default box")
-- 2. an enemy gets a row: the REGION moves, the plate is not bound again
f.slotOf[2] = 1; f.row[1].hpUnit = "nameplate2"
UI.hitApply(f)
check(S.hitAt[2] == "row1" and plates[2].sets == 1, "region 2 moved to row 1, no new binding (" .. tostring(S.hitAt[2]) .. ", sets " .. plates[2].sets .. ")")
check(S.hitDiag.intactRows == 1 and S.hitDiag.rowsNow == 1, "the row counts as bound")
-- 3. Blizzard resets the click area (a CVar changed): put back in the same tick
plates[2].UnitFrame.UpdateHitTestArea()
check(plates[2].pts[1].relativeTo == S.hitReg[2] and S.hitDiag.rebound == 1 and S.hitDiag.resets == 1, "the hook puts the binding back at once")
-- 4. a reset in combat that the game does not allow us to answer: noticed and repaired the moment it is allowed
plates[2].can = false
plates[2].UnitFrame.UpdateHitTestArea()
check(S.hitDiag.resetRefused == 1, "a refused put-back is counted")
UI.hitApply(f)
check(S.hitDiag.intactRows == 0 and S.hitState[plates[2]] == "refused", "the row is honestly not bound while refused")
plates[2].can = true
UI.hitApply(f)
check(plates[2].pts[1].relativeTo == S.hitReg[2] and S.hitDiag.intactRows == 1 and S.hitDiag.lost == 1, "bound again as soon as allowed")
-- 5. the enemy leaves, another unit takes the plate: back on the default box, still bound to the same region
f.slotOf[2] = nil; f.row[1].hpUnit = nil
UI.hitApply(f)
check(S.hitAt[2] == "plate:" .. tostring(plates[2]) and plates[2].pts[1].relativeTo == S.hitReg[2], "a recycled plate follows its own box again")
-- 6. rows swap places: only regions move
f.slotOf[1], f.slotOf[2] = 1, 2; f.row[1].hpUnit, f.row[2].hpUnit = "nameplate1", "nameplate2"
UI.hitApply(f)
local s1, s2 = plates[1].sets, plates[2].sets
f.slotOf[1], f.slotOf[2] = 2, 1
UI.hitApply(f)
check(S.hitAt[1] == "row2" and S.hitAt[2] == "row1" and plates[1].sets == s1 and plates[2].sets == s2, "swapped rows: regions moved, no plate rebound")
-- 7. a plate that appears mid-combat is bound on its first tick (the one allowed moment) and hooked
present[4] = true; plates[4] = mk(4); plates[4].can = true
UI.hitApply(f)
check(plates[4].sets == 1 and S.hitHooked[plates[4]] == true, "a new plate is bound and hooked")
-- 8. off: nothing is touched
SlashCmdList.WFUI("hit off")
local before = plates[1].sets
plates[1].pts = nil
UI.hitApply(f)
check(plates[1].sets == before, "switched off: no binding")
f.slotOf[1] = 3
UI.hitApply(f)
check(S.hitAt[1] == "plate:" .. tostring(plates[1]), "switched off: a bound plate goes back to its own box, not a row")
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("hit regions ok\n")
