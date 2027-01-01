-- Lower rows cast on enemies that join after the pull (1 Jan 2027). Set-up as in the enemy board rows test (28 Dec 2026): every named row targets by name (duplicates too), a nameless row steps like Tab, every row
-- takes the mouse, buttons act once on release, the nameplate click redirect is off by default, and no macro names a nameplate unit.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
RegisterStateDriver = function() end
local wraps = {}
SecureHandlerSetFrameRef = function(b, n, h) b.refs = rawget(b, "refs") or {}; b.refs[n] = h; b.GetFrameRef = function(self, k) return self.refs[k] end end
SecureHandlerWrapScript = function(b, _, h, body) wraps[b] = { h = h, body = body } end
local secure = {}
local realCreate = CreateFrame
CreateFrame = function(kind, name, parent, tmpl)
	local f = realCreate(kind, name, parent, tmpl)
	if tmpl == "SecureActionButtonTemplate" or tmpl == "SecureHandlerStateTemplate" then
		f.attrs = {}; f.SetAttribute = function(self, k, v) self.attrs[k] = v end
		f.HookScript = function() end; f.GetAttribute = function(self, k) return self.attrs[k] end
		secure[#secure + 1] = f
	end
	f.CreateTexture = function() return W.newStub("texture") end
	return f
end
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 0, 0 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local plates = { nameplate1 = "Mauler", nameplate2 = "Mauler", nameplate3 = "Shaman", nameplate4 = "Wolf", nameplate5 = "Bear" }
local fight, combat, inst = { "nameplate1" }, false, false
UnitExists = function(u) return plates[u] ~= nil end
UnitIsDead = function() return false end
UnitCanAttack = function(_, u) return plates[u] ~= nil end
UnitName = function(u) return plates[u] end
UnitIsPlayer = function() return false end
UnitIsUnit = function(a, b) return a == b end
UnitGUID = function(u) return "Creature-" .. u end
InCombatLockdown = function() return combat end
IsInInstance = function() return inst, inst and "party" or nil end
UI.comboThreats = function() local t = {}; for _, u in ipairs(fight) do t[#t + 1] = { unit = u, name = plates[u], guid = "Creature-" .. u } end; return t end
C_Spell = { GetSpellInfo = function(n) return { name = n } end }
-- before the pull: row 1 is the target, two rows wait for enemies near by, two stay nameless
UI.boardTick()
local f = S.board
assert(f and rawget(f, "secure"), "the secure handler is there: " .. tostring(S.boardErr))
assert(table.concat(S.boardAim, ",") == "Mauler,Shaman,Wolf,tab,tab", "aims: " .. table.concat(S.boardAim, ","))
for r = 1, 5 do for k = 1, 4 do local c = f.cast[r][k]; assert(c.shown and c.attrs.type == "macro" and c.attrs.macrotext:find("/cast ", 1, true), "row " .. r .. " icon " .. k .. " casts") end end
assert(f.cast[1][2].attrs.macrotext == "/targetexact Mauler\n/targetlasttarget [dead]\n/cast [harm,nodead] Bane of Agony", "the aimed row is as before")
assert(f.cast[2][2].attrs.macrotext:find("/targetexact [combat] Shaman", 1, true) and f.cast[2][2].attrs.macrotext:find("/cast [combat,harm,nodead] Bane", 1, true), "a waiting row acts only in a fight")
-- in the fight: the Shaman gets the row that carries its name, the second Mauler a nameless one; no button is touched
combat = true
local touched = 0
for _, b in ipairs(secure) do local o = b.SetAttribute; b.SetAttribute = function(...) touched = touched + 1; return o(...) end end
fight = { "nameplate1", "nameplate2", "nameplate3" }
UI.boardTick()
assert(f.slotOf[1] == 1 and f.slotOf[3] == 2 and f.slotOf[2] == 4, "newcomers: Shaman row 2, second Mauler row 4: " .. tostring(f.slotOf[3]) .. "," .. tostring(f.slotOf[2]))
assert(touched == 0, "no secure button is changed by the addon in a fight")
-- the secure snippet: first click steps and casts, the next on that row only casts, another row steps again
local function click(b)
	local w = wraps[b]
	load("local self, button, down = ...\n" .. w.body)(b, "LeftButton", true)
	load("local self, button, down = ...\n" .. w.body)(b, "LeftButton", false)
	return b.attrs.macrotext
end
assert(click(f.cast[4][2]):find("^/targetenemy"), "first click: next enemy, then cast")
assert(click(f.cast[4][3]) == "/cast [combat,harm,nodead] Corruption", "second DoT on the same row stays on that enemy")
click(f.cast[1][2])
assert(click(f.cast[4][3]):find("^/targetenemy"), "back from another row: step again")
click(f.btn[5]); assert(click(f.cast[5][2]) == "/cast [combat,harm,nodead] Bane of Agony", "row clicked first: its icons cast on that target")
-- a dungeon: no stepping casts, they could pull the next pack
combat, inst, fight = false, true, { "nameplate1" }
UI.boardTick()
assert(not f.cast[4][2].shown and not f.cast[2][2].shown, "dungeon: free rows do not cast")
io.stdout:write("board newcomers ok\n")
