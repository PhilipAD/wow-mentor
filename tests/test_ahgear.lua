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
GetItemInfo = function(id) return "Item" .. id, nil, 2 end
C_Item.GetItemInfo = GetItemInfo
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
check(text:find("TOO DEAR", 1, true) and text:find("Head:", 1, true) and text:find("+12%", 1, true) and text:find("4g 50s", 1, true), "head: big gain but more than his gold: " .. text)
check(text:find("None: ", 1, true) and text:find("Chest", 1, true) and text:find("Trinket", 1, true), "slots without an upgrade are listed as none")
check(text:find("instead: ", 1, true) and text:find("+5%", 1, true) and text:find("9s", 1, true), "the best head is too dear: the cheaper upgrade that is a buy is shown under it: " .. text)
check(text:find("Buy list: 3 items for 10s 97c", 1, true), "buy list totals what is worth buying, the cheaper head included: " .. text)
-- the verdict math
local function v(g, p, m) return (UI.gearVerdict(g, p, m)) end
check(v(12, 500, 10000) == "BUY" and v(6, 900, 10000) == "BUY" and v(12, 2400, 10000) == "BUY", "BUY: gain 5+ under 10% of gold, or 10+ under 25%")
check(v(3, 200, 10000) == "CHEAP WIN", "CHEAP WIN: small gain for 3% or less")
check(v(15, 4000, 10000) == "BIG, PRICEY", "BIG, PRICEY: 10+ gain for 25 to 60% of gold")
check(v(43, 7000, 10000) == "TOO DEAR" and v(5, 20000, 10000) == "TOO DEAR", "TOO DEAR: over 60% of gold")
check(v(4, 1500, 10000) == "WORTH IT" and v(3, 1400, 10000) == "WORTH IT", "WORTH IT: 3% or more for under 15% of gold")
check(v(4, 2000, 10000) == "SKIP" and v(1, 10, 10000) == "SKIP" and v(2, 900, 10000) == "SKIP", "SKIP: small gain that is not cheap, or under 2")
-- a name that is not cached yet shows "loading..." and is replaced as soon as the game delivers the item
local known = false
GetItemInfo = function(id) if id == 3 and not known then return nil end return "Item" .. id, nil, 2 end
C_Item.GetItemInfo = GetItemInfo
C_Item.GetItemNameByID = function() return nil end
local asked3 = 0
C_Item.RequestLoadItemDataByID = function(id) if id == 3 then asked3 = asked3 + 1 end end
UI.refreshBuiltin()
local function body() local t = ""; for _, c in ipairs(S.panels["sys-ahgear"].data.children) do t = t .. (c.text or "") .. "\n" end; return t end
check(body():find("Ring: loading...", 1, true) and asked3 >= 1 and not body():find("item 3", 1, true), "no item numbers: loading until the name is known")
known = true
W.fire("GET_ITEM_INFO_RECEIVED", 3, true)
check(body():find("Item3", 1, true) and not body():find("loading", 1, true), "the name appears when the game delivers it")
-- it rates again by itself: a new scan, a gear change, and gold changes the verdicts at once
CraftersJournalDB.scans.newer = { time = 900, items = { [1] = { minUnit = 100 } } }
for i = 1, 60 do W.advance(0.1); W.runDriver(0.1) end
check(S.gear.scanT == 900 and S.gear.best.Head and S.gear.best.Head.id == 1 and S.gear.best.Ring == nil, "a newer scan is picked up and rated without reopening the window")
local gains = { [1] = 9 }
ForeverLevelingBiS_API.GetGain = function(link) return gains[tonumber(link:match("item:(%d+)"))] end
gains[1] = 20
W.fire("PLAYER_EQUIPMENT_CHANGED")
for i = 1, 60 do W.advance(0.1); W.runDriver(0.1) end
check(S.gear.best.Head.gain == 20, "a gear change rates again")
check(body():find("BUY", 1, true), "cheap and good is BUY")
GetMoney = function() return 120 end
W.fire("PLAYER_MONEY")
check(body():find("TOO DEAR", 1, true), "less gold: the verdict changes at once")
W.fire("AUCTION_HOUSE_CLOSED")
check(S.panels["sys-ahgear"].removed, "panel gone when the window closes")
check(#S.errors == 0, "no errors: " .. table.concat(S.errors, " | "))
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("ahgear ok\n")
