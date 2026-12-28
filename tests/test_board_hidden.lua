-- Dungeon rows (28 Dec 2026): the hidden name goes into the button when the game takes it; otherwise Tab.
-- Based on the enemy board rows test: every named row targets by name (duplicates too), a nameless row steps like Tab, every row
-- takes the mouse, buttons act once on release, the nameplate click redirect is off by default, and no macro names a nameplate unit.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
RegisterStateDriver = function() end
local secure = {}
local realCreate = CreateFrame
CreateFrame = function(kind, name, parent, tmpl)
	local f = realCreate(kind, name, parent, tmpl)
	if tmpl == "SecureActionButtonTemplate" then
		f.attrs = {}; f.SetAttribute = function(self, k, v) self.attrs[k] = v end
		f.HookScript = function() end
		secure[#secure + 1] = f
	end
	f.CreateTexture = function() return W.newStub("texture") end
	return f
end
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 0, 0 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local plates = {
	nameplate1 = { "Defias Bandit" },
}
UnitExists = function(u) return plates[u] ~= nil end
UnitIsDead = function() return false end
UnitCanAttack = function(_, u) return plates[u] ~= nil end
UnitName = function(u) local p = plates[u]; return p and p[1] end
UnitIsPlayer = function() return false end
UnitIsUnit = function(a, b) return a == b end
UnitGUID = function(u) return "Creature-" .. u end
SECRET = setmetatable({}, { __concat = function(a, b) return SECRET end, __tostring = function() return "s" end })
issecretvalue = function(v) return v == SECRET end
UnitName = function(u) return SECRET end
UI.comboThreats = function() return { { unit = "nameplate1", name = "Enemy", guid = "Creature-nameplate1", key = "k1" } } end
C_Spell = { GetSpellInfo = function(n) return { name = n } end }
IsInInstance = function() return true, "party" end
-- 1. the game takes it
local okB, errB = pcall(UI.boardTick); assert(okB, tostring(errB))
local row
for _, b in ipairs(secure) do if b.slot == 1 then row = b end end
assert(row.attrs.macrotext1 == SECRET, "hidden name taken into row 1")
local casts = 0
for _, b in ipairs(secure) do if b.attrs.macrotext == SECRET and b.shown then casts = casts + 1 end end
assert(casts == 3, "3 dungeon spell icons armed, got " .. casts)
-- 2. the game refuses secrets in attributes: Tab, no cast icons
for _, b in ipairs(secure) do
	b.wfWant, b.wfKey = nil, nil
	b.SetAttribute = function(self, k, v) if v == SECRET then error("secret") end self.attrs[k] = v end
end
okB, errB = pcall(UI.boardTick); assert(okB, tostring(errB))
assert(row.attrs.macrotext1 == "/targetenemy", "refused: Tab, got " .. tostring(row.attrs.macrotext1))
io.stdout:write("board hidden names ok\n")
