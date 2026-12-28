-- Enemy board rows (28 Dec 2026): every named row targets by name (duplicates too), a nameless row steps like Tab, every row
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
	nameplate1 = { "Defias Bandit" }, nameplate2 = { "Defias Bandit" }, nameplate3 = { "Kobold Miner" }, nameplate4 = { nil },
}
UnitExists = function(u) return plates[u] ~= nil end
UnitIsDead = function() return false end
UnitCanAttack = function(_, u) return plates[u] ~= nil end
UnitName = function(u) local p = plates[u]; return p and p[1] end
UnitIsPlayer = function() return false end
UnitIsUnit = function(a, b) return a == b end
UnitGUID = function(u) return "Creature-" .. u end
UI.comboThreats = function()
	local t = {}
	for _, u in ipairs({ "nameplate1", "nameplate2", "nameplate3", "nameplate4" }) do
		t[#t + 1] = { unit = u, name = plates[u][1] or "Enemy", guid = "Creature-" .. u }
	end
	return t
end
C_Spell = { GetSpellInfo = function(n) return { name = n } end }
IsInInstance = function() return false end
local okB, errB = pcall(UI.boardTick); assert(okB, tostring(errB))
local rows = {}
for _, b in ipairs(secure) do if b.slot then rows[b.slot] = b end end
local aims = {}
for r = 1, 5 do local b = rows[r]; if b and b.attrs.type1 then aims[#aims + 1] = b.attrs.macrotext1 end end
local all = table.concat(aims, " | ")
assert(not all:find("nameplate"), "no nameplate unit in any row macro: " .. all)
local bandits, kobold, tab = 0, 0, 0
for _, m in ipairs(aims) do
	if m == "/targetexact Defias Bandit" then bandits = bandits + 1 end
	if m == "/targetexact Kobold Miner" then kobold = kobold + 1 end
	if m == "/targetenemy" then tab = tab + 1 end
end
assert(bandits == 2 and kobold == 1, "duplicate names get name buttons too: " .. all)
assert(tab == 1, "the nameless row steps like Tab, the empty row does nothing: " .. all)
for r = 1, 5 do local b = rows[r]; if b then assert(b.attrs.useOnKeyDown == false, "row " .. r .. " acts on release only") end end
-- spell icons on named rows: target that enemy and cast; nameless rows keep plain icons
C_Spell = C_Spell or {}
local casts = {}
for _, b in ipairs(secure) do if b.attrs.type == "macro" and (b.attrs.macrotext or ""):find("/cast ", 1, true) and b.shown then casts[#casts + 1] = b.attrs.macrotext end end
local ct = table.concat(casts, " || ")
assert(ct:find("/targetexact Kobold Miner\n/targetlasttarget [dead]\n/cast [harm,nodead] ", 1, true), "Kobold row icons target and cast: " .. ct)
assert(not ct:find("nameplate"), "no nameplate unit in cast macros")
for _, b in ipairs(secure) do if b.attrs.macrotext and b.attrs.macrotext:find("/cast ", 1, true) then assert(b.attrs.useOnKeyDown == false, "cast icon acts on release") end end
io.stdout:write("board targeting ok: " .. all .. " | " .. #casts .. " cast icons\n")
