-- ComboCast.lua: secure buttons sit on the combo row's spell icons and cast what they show; frozen at the pull; never touched in a
-- fight; shown with their own icon only where the window stops drawing that spell.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
local lock = false
InCombatLockdown = function() return lock end
local attrs = {}
local realCreate = CreateFrame
local touchedInCombat = 0
CreateFrame = function(kind, name, parent, tmpl)
	local f = realCreate(kind, name, parent, tmpl)
	if tmpl == "SecureActionButtonTemplate" then
		f.attr = {}
		f.SetAttribute = function(self, k, v) if lock then touchedInCombat = touchedInCombat + 1 end; self.attr[k] = v end
		local show, hide, pt = f.Show, f.Hide, f.SetPoint
		f.Show = function(self) if lock then touchedInCombat = touchedInCombat + 1 end; show(self) end
		f.Hide = function(self) if lock then touchedInCombat = touchedInCombat + 1 end; hide(self) end
		f.SetPoint = function(self, ...) if lock then touchedInCombat = touchedInCombat + 1 end; self.pt = { ... } end
		attrs[#attrs + 1] = f
	end
	return f
end
WoWFeedUI = { state = {} }
local S = WoWFeedUI.state
local function icon(x) local t = W.newStub("texture"); t.GetCenter = function() return x, 300 end; t.GetSize = function() return 30, 30 end; return t end
S.castSeq = { "Corruption", "Bane of Agony", "Drain Life" }
S.castTex = { icon(100), icon(134), icon(168) }
WoWFeedDB = {}
dofile("wowmentor/addon/WoWFeed/ComboCast.lua")
WoWFeedUI.castSync()
local b = attrs
assert(#b == 23, "23 secure slots made")
assert(b[1].attr.type == "spell" and b[1].attr.spell == "Corruption" and b[1].attr.unit == "target" and b[1].attr["shift-unit*"] == "focus", "slot 1 casts Corruption on target, focus with shift")
assert(b[2].attr.spell == "Bane of Agony" and b[3].attr.spell == "Drain Life", "slots follow the row")
assert(b[1].shown and b[3].shown and not b[4].shown, "only slots with an icon are shown")
assert(b[2].pt[4] == 134, "placed on its icon")
-- the row changes between fights: the buttons follow
S.castSeq = { "Fear", "Corruption" }; S.castTex[3].shown = false
WoWFeedUI.castSync()
assert(b[1].attr.spell == "Fear" and b[2].attr.spell == "Corruption" and not b[3].shown, "re-aimed between fights")
-- the pull: frozen
local ev; for _, f in ipairs(W.frames) do if f.events.PLAYER_REGEN_DISABLED and f.scripts.OnUpdate then ev = f end end
ev.scripts.OnEvent(ev, "PLAYER_REGEN_DISABLED")
assert(S.castLock and S.castLock[1] == "Fear" and S.castLock[2] == "Corruption" and S.castLock[3] == nil, "lock = what the buttons are aimed at")
lock = true
S.castSeq = { "Drain Life", "Corruption" }                  -- (the window would draw the lock; simulate it drawing something else)
ev.scripts.OnUpdate(ev, 0.3)
assert(touchedInCombat == 0, "no secure button touched in combat")
assert(b[1].icon.alpha == 0.9 and b[2].icon.alpha == 0, "own icon only where the window draws a different spell")
lock = false
ev.scripts.OnEvent(ev, "PLAYER_REGEN_ENABLED")
assert(S.castLock == nil, "unlocked after the fight")
-- /wfcast off hides them
SlashCmdList.WFCAST("off")
assert(not b[1].shown and WoWFeedDB.noCastClicks, "switched off")
-- Life Tap and a Healthstone in the strip below the row
SlashCmdList.WFCAST("on")
lock = false
S.castSeq[9] = "Life Tap"; S.castTex[9] = icon(400)
S.castSeq[10] = "item:5512"; S.castTex[10] = icon(430)
WoWFeedUI.castSync()
assert(b[9].shown and b[9].attr.type == "spell" and b[9].attr.spell == "Life Tap", "Life Tap clickable")
assert(b[10].shown and b[10].attr.type == "item" and b[10].attr.item == "item:5512", "Healthstone used as an item")
-- the window slides in a fight: it is moved back under the buttons, not the buttons
local pinned
WoWFeedUI.pinCombo = function(dx, dy) pinned = { dx, dy } end
WoWFeedUI.unpinCombo = function() pinned = "off" end
lock = false; S.castSeq = { "Corruption" }; S.castTex = { icon(100) }
WoWFeedUI.castSync()
b[1].GetCenter = function() return b[1].pt[4], b[1].pt[5] end
ev.scripts.OnEvent(ev, "PLAYER_REGEN_DISABLED"); lock = true
S.castTex[1] = icon(100); S.castTex[1].GetCenter = function() return 100, 260 end     -- slid 40 down
ev.scripts.OnUpdate(ev, 0.3)
assert(type(pinned) == "table" and pinned[1] == 0 and pinned[2] == 40, "window moved back by 40")
assert(touchedInCombat == 0, "buttons untouched")
lock = false; ev.scripts.OnEvent(ev, "PLAYER_REGEN_ENABLED")
assert(pinned == "off", "released after the fight")
-- a pull with no row on screen: the last drawn row is used
S.castTex[1].shown = false
ev.scripts.OnEvent(ev, "PLAYER_REGEN_DISABLED")
assert(S.castPullFallback == true and b[1].shown and b[1].attr.spell == "Corruption" and S.castLock[1] == "Corruption", "fallback row at the pull")
lock = false; ev.scripts.OnEvent(ev, "PLAYER_REGEN_ENABLED"); WoWFeedUI.castSync()
assert(not b[1].shown, "fallback gone after the fight")
-- the click log: a click, then the game's answer
local sent = {}
WoWFeedCoach = { event = function(t, d) sent[#sent + 1] = { t, d } end }
GetTime = function() return 100 end
WoWFeedUI.logCastClick("row 1", "Curse of Weakness", true)
local le
for _, f in ipairs(W.frames) do if f.events and f.events.UI_ERROR_MESSAGE and f.scripts.OnUpdate then le = f end end
le.scripts.OnEvent(le, "UI_ERROR_MESSAGE", 51, "Out of range.")
GetTime = function() return 100.3 end
le.scripts.OnUpdate(le, 0.3)
assert(#sent == 1 and sent[1][1] == "cast_click" and sent[1][2].result == "refused: Out of range." and sent[1][2].spell == "Curse of Weakness", "click logged with the game's answer")
assert(WoWFeedDB.castClicks[#WoWFeedDB.castClicks].onIcon == true, "kept in saved log")
-- a long row, then a shorter one, then a pull with no row on screen: the fallback is the short row only, never a mix
lock = false
S.castSeq = { "Corruption", "Bane of Agony", "Curse of Weakness", "Immolate", "Drain Life" }; S.castTex = { icon(100), icon(134), icon(168), icon(202), icon(236) }
WoWFeedUI.castSync()
S.castSeq = { "Curse of Weakness", "Corruption" }; S.castTex = { icon(100), icon(134) }
WoWFeedUI.castSync()
S.castTex[1].shown = false; S.castTex[2].shown = false
ev.scripts.OnEvent(ev, "PLAYER_REGEN_DISABLED")
local L = S.castLock
assert(L[1] == "Curse of Weakness" and L[2] == "Corruption" and L[3] == nil, "fallback = the last row only: " .. table.concat(L, ","))
lock = false; ev.scripts.OnEvent(ev, "PLAYER_REGEN_ENABLED")
-- "failed" first, then the game's reason: both kept
sent = {}
GetTime = function() return 200 end
WoWFeedUI.logCastClick("row 2", "Bane of Agony", true)
le.scripts.OnEvent(le, "UNIT_SPELLCAST_FAILED", "player", "x", 980)
le.scripts.OnEvent(le, "UI_ERROR_MESSAGE", 51, "A more powerful spell is already active")
GetTime = function() return 201 end
le.scripts.OnUpdate(le, 0.3)
assert(sent[1] and sent[1][2].result:find("already active", 1, true), "reason kept: " .. tostring(sent[1] and sent[1][2].result))
io.stdout:write("combo cast ok\n")
