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
-- seen IN combat and then gone in combat: really ended (dispelled)
AuraUtil = { FindAuraByName = function(name) return name, nil, nil, nil, 24, GetTime() + 18 end }
UI.comboLeft("Bane of Agony", "g1", "target")
AuraUtil = { FindAuraByName = function() return nil end }
W.clock = W.clock + 2
check(UI.comboLeft("Bane of Agony", "g1", "target") == 0, "seen in combat, gone in combat: it ended")
-- filed under the id before the pull, looked up by the nameplate frame in combat: the alias finds it
W.combat = false; AuraUtil = nil
local plate = {}
C_NamePlate = { GetNamePlateForUnit = function() return plate end }
UI.comboCast("Corruption", "Creature-1"); UI.keyAlias("Creature-1")
check(UI.comboLeft("Corruption", plate, nil) > 15, "id key found through the nameplate alias")
if fails > 0 then os.exit(1) end
io.stdout:write("dot visibility ok\n")
