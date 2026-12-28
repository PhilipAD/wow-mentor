-- CoachPosition.lua: line-of-sight/facing/range/moving errors are counted per fight, one tip after 3 of the same kind, a fight event
-- with the tally, and a running total kept.
local H, events, said = {}, {}, {}
_G.WoWFeedCoach = {
	on = function(e, fn) local p = H[e]; H[e] = p and function(...) p(...); fn(...) end or fn end,
	event = function(t, d) events[#events + 1] = { t, d } end,
}
_G.WoWFeedUI = { mentorSay = function(s) said[#said + 1] = s end }
_G.SPELL_FAILED_LINE_OF_SIGHT = "Target not in line of sight"
_G.SPELL_FAILED_UNIT_NOT_INFRONT = "Target needs to be in front of you."
_G.SPELL_FAILED_OUT_OF_RANGE = "Out of range."
local combat = false
_G.InCombatLockdown = function() return combat end
WoWFeedDB = {}
dofile("wowmentor/addon/WoWFeed/CoachPosition.lua")
combat = true; H.PLAYER_REGEN_DISABLED()
for _ = 1, 4 do H.UI_ERROR_MESSAGE(nil, "Target not in line of sight") end
H.UI_ERROR_MESSAGE(nil, "Target needs to be in front of you.")
H.UI_ERROR_MESSAGE(nil, "Not enough mana")                        -- not ours
assert(#said == 1 and said[1]:find("line of sight"), "one tip after 3 line-of-sight errors: " .. tostring(said[1]))
combat = false; H.PLAYER_REGEN_ENABLED()
local e = events[1]
assert(e and e[1] == "cast_errors" and e[2].total == 5 and e[2].los == 4 and e[2].facing == 1, "fight tally sent")
assert(WoWFeedDB.castErrors.los == 4 and WoWFeedDB.castErrors.fights == 1, "running total kept")
combat = true; H.PLAYER_REGEN_DISABLED()
for _ = 1, 3 do H.UI_ERROR_MESSAGE(nil, "Target not in line of sight") end
assert(#said == 2, "the tip comes again in a new fight")
io.stdout:write("coach position ok\n")
