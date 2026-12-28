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
assert(#b == 16, "16 secure slots made")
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
io.stdout:write("combo cast ok\n")
