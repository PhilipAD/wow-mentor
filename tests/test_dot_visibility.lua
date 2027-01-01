-- 29 Dec 2026: Bane of Agony landed but its icon did not grey. The aura was visible for a moment at the pull (out of combat),
-- then combat hid enemy auras and the "not there" answer was read as "it ended".
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end
W.combat = false
UI.comboCast("Bane of Agony", "g1")
AuraUtil = { FindAuraByName = function(name) return name, nil, nil, nil, 24, GetTime() + 24 end }
check(UI.comboLeft("Bane of Agony", "g1", "target") > 20, "visible at the pull")
W.combat = true                                                  -- combat: the game hides it and answers nil
AuraUtil = { FindAuraByName = function() return nil end }
W.clock = W.clock + 3
check(UI.comboLeft("Bane of Agony", "g1", "target") > 18, "combat hid it: the DoT stays up")
-- a secret value (hidden) is not "gone" either
issecretvalue = function(v) return v == "SECRET" end
AuraUtil = { FindAuraByName = function() return "SECRET" end }
check(UI.comboLeft("Bane of Agony", "g1", "target") > 18, "a hidden (secret) answer keeps it")
issecretvalue = nil
-- seen IN combat and then gone in combat: no proof either (1 Jan 2027: 3 of 3 recorded cases were still ticking)
AuraUtil = { FindAuraByName = function(name) return name, nil, nil, nil, 24, GetTime() + 18 end }
UI.comboLeft("Bane of Agony", "g1", "target")
AuraUtil = { FindAuraByName = function() return nil end }
W.clock = W.clock + 2
check(UI.comboLeft("Bane of Agony", "g1", "target") > 14, "seen in combat, gone in combat: stays up")
-- filed under the id before the pull, looked up by the nameplate frame in combat: the alias finds it
W.combat = false; AuraUtil = nil
local plate = {}
C_NamePlate = { GetNamePlateForUnit = function() return plate end }
UI.comboCast("Corruption", "Creature-1"); UI.keyAlias("Creature-1")
check(UI.comboLeft("Corruption", plate, nil) > 15, "id key found through the nameplate alias")
-- dungeon pull from range: no nameplate yet, so the target is keyed by name; then its nameplate shows and the key is the frame
C_NamePlate = nil
UI.trackTargetKey(nil)                                  -- a new target
UI.trackTargetKey("n:Razorfen Battleguard")
UI.comboCast("Bane of Agony", "n:Razorfen Battleguard")
local frame = {}
UI.trackTargetKey(frame)                                -- same target, its nameplate is up now
check(UI.comboLeft("Bane of Agony", frame, nil) > 20, "Bane moved with the target to its nameplate key")
check(S.myDots["n:Razorfen Battleguard"] == nil and S.dotStats.moved >= 1, "old key emptied, move counted")
-- after a target change nothing carries over
UI.trackTargetKey(nil); UI.trackTargetKey("n:Other"); UI.comboCast("Corruption", "n:Other")
UI.trackTargetKey(nil); UI.trackTargetKey({})
check(S.myDots["n:Other"] and S.myDots["n:Other"].Corruption, "a different target keeps its own DoT")
-- dungeon: Bane on the target (keyed by its id), then Tab away: its row is now keyed by its nameplate frame
local plateA = {}
C_NamePlate = { GetNamePlateForUnit = function(u) if u == "target" then return plateA end end }
UI.trackTargetKey(nil); UI.trackTargetKey("Creature-A")
UI.keyAlias("Creature-A")                                -- drawn while it is the target
UI.comboCast("Bane of Agony", "Creature-A")
C_NamePlate = { GetNamePlateForUnit = function() return nil end }
check(UI.comboLeft("Bane of Agony", plateA, "nameplate3") > 20, "after Tab: its enemy row (plate key) shows Bane up")
-- a recycled nameplate forgets the link
C_NamePlate = { GetNamePlateForUnit = function(u) if u == "nameplate3" then return plateA end end }
for _, f in ipairs(W.frames) do if f.events.NAME_PLATE_UNIT_REMOVED and f.scripts.OnEvent then f.scripts.OnEvent(f, "NAME_PLATE_UNIT_REMOVED", "nameplate3") end end
check(S.keyAlias[plateA] == nil, "recycled plate: link removed")
if fails > 0 then os.exit(1) end
io.stdout:write("dot visibility ok\n")
