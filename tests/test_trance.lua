-- Shadow Trance button (1 Jan 2027): the proc is seen through any of its signals, one ping per proc, used / lost is logged, and the
-- Shadow Bolt button is aimed before the fight even when its line was not on screen at the pull.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub"); W.install()
local lock, t = false, 100
InCombatLockdown = function() return lock end
GetTime = function() return t end
local real, secure, touched = CreateFrame, {}, 0
CreateFrame = function(kind, name, parent, tmpl)
	local f = real(kind, name, parent, tmpl)
	if tmpl == "SecureActionButtonTemplate" then
		f.attr = {}; f.SetAttribute = function(self, k, v) if lock then touched = touched + 1 end; self.attr[k] = v end
		secure[#secure + 1] = f
	end
	return f
end
local pings, cast, lit = 0, 1700, false
WoWFeedUI = { state = {}, playSound = function() pings = pings + 1 end }
WoWFeedDB = {}
local UI, S = WoWFeedUI, WoWFeedUI.state
local NAMES = { [7641] = "Shadow Bolt", [686] = "Shadow Bolt", [17941] = "Shadow Trance", [172] = "Corruption" }
C_Spell = { GetSpellInfo = function(x) if x == "Shadow Bolt" then return { name = x, spellID = 7641, castTime = cast } end; return NAMES[x] and { name = NAMES[x], spellID = x } or nil end }
C_SpellActivationOverlay = { IsSpellOverlayed = function() return lit end }
AuraUtil = { FindAuraByName = function() error("secret") end }          -- hidden in a fight
dofile("wowmentor/addon/WoWFeed/ComboCast.lua")
local tv; for _, f in ipairs(W.frames) do if f.events.SPELL_ACTIVATION_OVERLAY_SHOW then tv = f end end
local function ev(...) tv.scripts.OnEvent(tv, ...) end
local function tick(s) t = t + s; tv.scripts.OnUpdate(tv, s) end
tick(1); assert(not UI.tranceUp() and pings == 0, "no proc, no ping")
-- 1. the alert event; a second proc restarts the clock without a second ping; the instant cast uses it
ev("SPELL_ACTIVATION_OVERLAY_SHOW", 172); assert(not UI.tranceUp(), "another spell's alert is ignored")
ev("SPELL_ACTIVATION_OVERLAY_SHOW", 17941); assert(UI.tranceUp() and pings == 1 and UI.tranceLeft() == 10, "alert: up, one ping")
tick(4); assert(UI.tranceLeft() == 6, "seconds left")
ev("SPELL_ACTIVATION_OVERLAY_SHOW", 17941); assert(pings == 1 and UI.tranceLeft() == 10, "restarted, no second ping")
ev("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 7641); assert(not UI.tranceUp(), "used: off")
assert(WoWFeedDB.tranceLog[1].used == true and WoWFeedDB.tranceLog[1].signal == "alert", "logged as used")
-- 2. only the cast time tells; it runs out
cast = 0; tick(0.2); assert(UI.tranceUp() and pings == 2, "cast time 0: up")
cast = 1700; tick(10); assert(not UI.tranceUp() and WoWFeedDB.tranceLog[2].used == false and WoWFeedDB.tranceLog[2].signal == "cast time", "lost is logged")
-- 3. only the glow state tells
lit = true; tick(0.2); assert(UI.tranceUp() and pings == 3, "glow: up"); lit = false; tick(0.2); assert(not UI.tranceUp(), "glow off")
-- 4. a slow Shadow Bolt begun before the proc does not use it; no hide event: it ends by itself
ev("UNIT_SPELLCAST_START", "player", "x", 7641); ev("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 7641); ev("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 7641)
assert(UI.tranceUp(), "slow cast leaves the proc"); tick(10.5); assert(not UI.tranceUp(), "ends after 10 seconds")
SlashCmdList.WFCAST("ping off"); local n = pings; ev("SPELL_ACTIVATION_OVERLAY_SHOW", 17941); assert(UI.tranceUp() and pings == n, "ping off"); ev("SPELL_ACTIVATION_OVERLAY_HIDE", 17941)
-- the button: aimed when drawn; a pull with the line off screen keeps it; nothing touched in the fight
local function icon(x) local i = W.newStub("texture"); i.GetCenter = function() return x, 300 end; i.GetSize = function() return 28, 28 end; return i end
S.castSeq = { "Corruption", [10] = "Shadow Bolt" }; S.castTex = { icon(100), [10] = icon(200) }
UI.castSync(); assert(secure[10].shown and secure[10].attr.spell == "Shadow Bolt" and secure[10].attr.unit == "target", "aimed at the target")
S.castSeq = { "Corruption" }; S.castTex[10].shown = false
UI.castSync(); assert(not secure[10].shown, "not on screen: hidden between fights")
UI.castSync(true); assert(secure[10].shown and secure[10].attr.spell == "Shadow Bolt", "at the pull it is there")
lock = true; touched = 0; ev("SPELL_ACTIVATION_OVERLAY_SHOW", 17941); tick(0.5); assert(touched == 0, "no secure change in a fight")
io.stdout:write("trance ok\n")
