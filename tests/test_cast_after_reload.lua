-- 2 Jan 2027: after a /reload, pulled before any row was drawn: the buttons come back where they last were; other character or screen: not.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub"); W.install()
local lock, me, width = false, "Doom", 2560
InCombatLockdown = function() return lock end
UnitName = function() return me end
UIParent.GetWidth = function() return width end; UIParent.GetHeight = function() return 1200 end; UIParent.GetEffectiveScale = function() return 1 end
local known = { Corruption = true, ["Siphon Life"] = true, ["Bane of Agony"] = true, ["Life Tap"] = true, ["Shadow Bolt"] = true, ["Drain Life"] = true }
C_Spell = { GetSpellInfo = function(n) return known[n] and { name = n } or nil end }
local sec, real = {}, CreateFrame
CreateFrame = function(k, n, p, t) local f = real(k, n, p, t); if t == "SecureActionButtonTemplate" then f.attr = {}; f.SetAttribute = function(s, a, v) assert(not lock, "touched in a fight"); s.attr[a] = v end; f.SetPoint = function(s, ...) s.pt = { ... } end; sec[#sec + 1] = f end; return f end
local function icon(x) local i = W.newStub("texture"); i.GetCenter = function() return x, 300 end; i.GetSize = function() return 30, 30 end; i.GetEffectiveScale = function() return 1 end; return i end
WoWFeedDB = {}
local function load()
	sec = {}; lock = false; local from = #W.frames
	WoWFeedUI = { state = {} }; dofile("wowmentor/addon/WoWFeed/ComboCast.lua")
	local ev; for i = from + 1, #W.frames do local f = W.frames[i]; if f.events.PLAYER_REGEN_DISABLED and f.scripts.OnUpdate then ev = ev or f end end
	return WoWFeedUI, WoWFeedUI.state, function() ev.scripts.OnEvent(ev, "PLAYER_REGEN_DISABLED"); lock = true end
end
-- first use: nothing known yet, and it says so
local UI, S, pull = load(); UI.castSync(); pull()
assert(not sec[1].shown and UI.castDead() and S.castPullFallback == "none", "no place known: says clicks are off")
-- a row is drawn once: remembered
UI, S, pull = load()
S.castSeq = { "Bane of Agony", "Corruption", "Siphon Life", [10] = "Shadow Bolt", [11] = "Life Tap", [13] = "Drain Life" }
S.castTex = { icon(100), icon(134), icon(168), [10] = icon(200), [11] = icon(230), [13] = icon(290) }
UI.castSync(); assert(WoWFeedDB.castMem and WoWFeedDB.castMem.last[2] == "Corruption", "saved")
-- /reload, then the surprise pull (a friendly targeted, no row on screen)
UI, S, pull = load(); UI.castSync(); assert(not sec[1].shown, "nothing floats about between fights"); pull()
assert(sec[1].shown and sec[1].attr.spell == "Bane of Agony" and sec[3].attr.spell == "Siphon Life" and sec[2].pt[4] == 134, "row back in its place")
assert(sec[10].shown and sec[11].attr.spell == "Life Tap" and sec[13].attr.spell == "Drain Life", "Shadow Bolt, Life Tap, Drain Life too")
assert(S.castLock[1] == "Bane of Agony" and #S.castLock == 3 and not UI.castDead() and S.castPullFallback == true, "the window draws that row")
-- a spell he no longer has is left out, without a gap
known.Corruption = nil; UI, S, pull = load(); pull(); assert(S.castLock[2] == "Siphon Life" and #S.castLock == 2, "no gap"); known.Corruption = true
-- another character, or another window size: not used
me = "Alt"; UI, S, pull = load(); pull(); assert(not sec[1].shown, "other character"); me = "Doom"
width = 1680; UI, S, pull = load(); pull(); assert(not sec[1].shown and UI.castDead(), "other screen size")
-- switched off: no warning
lock = false; WoWFeedDB.noCastClicks = true; width = 2560; UI, S, pull = load(); pull(); assert(not sec[1].shown and not UI.castDead(), "off stays off")
io.stdout:write("ok\n")
