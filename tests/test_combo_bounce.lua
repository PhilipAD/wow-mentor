-- A DoT the window lost track of: the game refuses it as already active, so the row shows it as up (28 Dec 2026).
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 0, 0 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
SPELL_FAILED_AURA_BOUNCED = "A more powerful spell is already active"
UnitExists = function(u) return u == "target" end
UnitGUID = function() return "Creature-0-0-0-0-1-kurzen" end
C_Spell = { GetSpellInfo = function(id) return { name = id == 980 and "Bane of Agony" or "Other" } end }
local key = "Creature-0-0-0-0-1-kurzen"
assert(select(1, UI.comboLeft("Bane of Agony", key)) == 0, "not known to be on")
-- failed first, then the reason
UI.comboBounce("UNIT_SPELLCAST_FAILED", "player", nil, 980)
UI.comboBounce("UI_ERROR_MESSAGE", 51, "A more powerful spell is already active")
local left = UI.comboLeft("Bane of Agony", key)
assert(left > 0, "now shown as on, left " .. tostring(left))
-- another failure reason does not mark it
S.myDots = {}
UI.comboBounce("UNIT_SPELLCAST_FAILED", "player", nil, 980)
UI.comboBounce("UI_ERROR_MESSAGE", 51, "Out of range.")
assert(UI.comboLeft("Bane of Agony", key) == 0, "out of range is not 'already on'")
-- reason first, then failed
S.failCast, S.bounceAt = nil, nil
UI.comboBounce("UI_ERROR_MESSAGE", 51, "A more powerful spell is already active")
UI.comboBounce("UNIT_SPELLCAST_FAILED", "player", nil, 980)
assert(UI.comboLeft("Bane of Agony", key) > 0, "either order works")
io.stdout:write("combo bounce ok\n")
