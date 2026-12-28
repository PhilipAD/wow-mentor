-- Line-of-sight, facing and range coach (added 28 Dec 2026). The game's own red error ("Target not in line of sight", "You are
-- facing the wrong way", "Out of range", "Can't do that while moving") is a plain event, even in combat. This counts them per
-- fight, says once per fight what to change when the same one repeats, and adds the tally to the fight record the mentor
-- reviews ("4 casts lost to line of sight"). Nothing is cast or moved for you.
local C = WoWFeedCoach
if not C then return end
local KINDS = {
	{ "los", { "SPELL_FAILED_LINE_OF_SIGHT" }, "line of sight", "step out from behind the pillar/tree before you cast; Fear and DoTs need a clear line" },
	{ "facing", { "SPELL_FAILED_UNIT_NOT_INFRONT", "ERR_BADATTACKFACING" }, "facing", "turn to face him (hold right mouse button and steer); instants like Corruption and Death Coil need it too" },
	{ "range", { "SPELL_FAILED_OUT_OF_RANGE", "ERR_OUT_OF_RANGE", "ERR_SPELL_OUT_OF_RANGE" }, "out of range", "watch the range ruler: Fear and Death Coil are 20 yd, DoTs 30 yd" },
	{ "moving", { "SPELL_FAILED_MOVING", "ERR_SPELL_FAILED_MOVING" }, "moving", "stop for cast-time spells; while moving use instants: Corruption, curses, Death Coil" },
}
local byText
local function build()
	byText = {}
	for _, k in ipairs(KINDS) do
		for _, g in ipairs(k[2]) do
			local s = rawget(_G, g)
			if type(s) == "string" and s ~= "" then byText[s] = k end
		end
	end
end
local REPEAT = 3                 -- the same error this many times in one fight -> one tip
local tally, told = {}, {}
C.positionTally = function() return tally end

C.on("UI_ERROR_MESSAGE", function(_, msg)
	if type(msg) ~= "string" or (issecretvalue and issecretvalue(msg)) then return end
	if not byText then build() end
	local k = byText[msg]
	if not k then return end
	tally[k[1]] = (tally[k[1]] or 0) + 1
	local inFight = InCombatLockdown and InCombatLockdown()
	if inFight and tally[k[1]] == REPEAT and not told[k[1]] then
		told[k[1]] = true
		if WoWFeedUI and WoWFeedUI.mentorSay then
			pcall(WoWFeedUI.mentorSay, ("%d casts failed on %s this fight: %s."):format(REPEAT, k[3], k[4]))
		end
	end
end)
C.on("PLAYER_REGEN_DISABLED", function() tally, told = {}, {} end)
C.on("PLAYER_REGEN_ENABLED", function()
	local n, parts = 0, {}
	for _, k in ipairs(KINDS) do
		local c = tally[k[1]]
		if c and c > 0 then n = n + c; parts[#parts + 1] = c .. " " .. k[3] end
	end
	if n > 0 then pcall(C.event, "cast_errors", { total = n, los = tally.los or 0, facing = tally.facing or 0, range = tally.range or 0, moving = tally.moving or 0 }) end
	WoWFeedDB = WoWFeedDB or {}
	local L = WoWFeedDB.castErrors or { fights = 0 }
	L.fights = L.fights + 1
	for _, k in ipairs(KINDS) do L[k[1]] = (L[k[1]] or 0) + (tally[k[1]] or 0) end
	WoWFeedDB.castErrors = L
end)
