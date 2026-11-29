-- Gear upgrades at the auction house: rates the Crafter's Journal scan with Forever Leveling BiS, best per slot, shown only at the AH.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI = WoWFeedUI
local S = UI.state
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[]}' }
W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
local LOC = { [1] = "INVTYPE_HEAD", [2] = "INVTYPE_HEAD", [3] = "INVTYPE_FINGER", [4] = "", [5] = "INVTYPE_CHEST", [6] = "INVTYPE_LEGS" }
local CLS = { [1] = 4, [2] = 4, [3] = 4, [4] = 7, [5] = 4, [6] = 4 }
GetItemInfoInstant = function(id) return id, "Armor", "Cloth", LOC[id], 1, CLS[id], 1 end
C_Item = C_Item or {}; C_Item.GetItemInfoInstant = GetItemInfoInstant
local asked, loadingOnce = {}, { [6] = true }
ForeverLevelingBiS_API = { version = 2, GetGain = function(link)
	local id = tonumber(link:match("item:(%d+)")); asked[id] = (asked[id] or 0) + 1
	if loadingOnce[id] then loadingOnce[id] = nil; return nil, true end
	return ({ [1] = 5, [2] = 12, [3] = 3, [5] = -4, [6] = 7 })[id]
end }
CraftersJournalDB = { scans = { old = { time = 10, items = { [1] = { minUnit = 1 } } },
	new = { time = 500, items = { [1] = { minUnit = 900 }, [2] = { minUnit = 45000 }, [3] = { minUnit = 120 }, [4] = { minUnit = 5 }, [5] = { minUnit = 50 }, [6] = { minUnit = 77 } } } } }
GetMoney = function() return 10000 end
check(S.panels["sys-ahgear"] == nil or S.panels["sys-ahgear"].removed, "no panel away from the auction house")
W.fire("AUCTION_HOUSE_SHOW")
for i = 1, 40 do W.advance(0.1); W.runDriver(0.1) end
local G = S.gear
check(G.state == "done", "scan finished: " .. tostring(G.state))
check(G.best.Head and G.best.Head.id == 2 and G.best.Head.gain == 12 and G.best.Head.price == 45000, "best head is the bigger gain from the newest scan")
check(G.best.Ring and G.best.Ring.id == 3, "ring found")
check(G.best.Chest == nil, "a downgrade is not listed")
check(G.best.Legs and G.best.Legs.id == 6 and asked[6] == 2, "an item that was still loading is asked again")
check(asked[4] == nil, "non gear is never rated")
local P = S.panels["sys-ahgear"]
check(P and P.data and not P.removed, "panel shown at the auction house")
local text = ""
for _, c in ipairs(P.data.children) do text = text .. (c.text or "") .. "\n" end
check(text:find("Head: {item:2}", 1, true) and text:find("+12%", 1, true) and text:find("[c=#ff5a36]4g 50s", 1, true), "head line with gain and a red price above his gold: " .. text)
check(text:find("Chest: none", 1, true) and text:find("Trinket: none", 1, true), "slots without an upgrade say none")
W.fire("AUCTION_HOUSE_CLOSED")
check(S.panels["sys-ahgear"].removed, "panel gone when the window closes")
check(#S.errors == 0, "no errors: " .. table.concat(S.errors, " | "))
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("ahgear ok\n")
