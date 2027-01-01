-- 1 Jan 2027: after a Crafter's Journal scan the gear window could keep showing older data. Every way that happened, one test each.
package.path = "tests/?.lua;" .. package.path
debugprofilestop = function() return os.clock() * 1000 end
local W = require("wowstub")
W.install()
time = time or function() return math.floor(W.epoch) end
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stdout:write("FAIL: " .. m .. "\n") end end
W.slots["WFSlot000"] = { rev = 5, json = '{"v":1,"rev":5,"panels":[]}' }; W.meta = 5
for _, f in ipairs(W.frames) do if f.events.PLAYER_LOGIN and f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
W.runTimers()
local function run(sec) for _ = 1, math.floor(sec * 10 + 0.5) do W.advance(0.1); W.runDriver(0.1); W.runTickers() end end
local LOC = { [1] = "INVTYPE_HEAD", [2] = "INVTYPE_HEAD", [3] = "INVTYPE_FINGER", [4] = "", [7] = "INVTYPE_2HWEAPON" }
GetItemInfoInstant = function(id) return id, "", "", LOC[id], 1, (id == 4) and 7 or 4, 1 end
C_Item = C_Item or {}; C_Item.GetItemInfoInstant = GetItemInfoInstant
GetItemInfo = function(x) return "Item" .. tostring(type(x) == "number" and x or "L"), nil, 2 end; C_Item.GetItemInfo = GetItemInfo
C_Item.RequestLoadItemDataByID = function() end
GetMoney = function() return 1000000 end
GetInventoryItemLink = function(_, s) if s == 16 then return "|Hitem:999:::|h[W]|h" end end
local OWL = "|cff1eff00|Hitem:7::::::::41:::1:1:99:|h[Staff of the Owl]|h|r"
local gains = { [1] = 5, [2] = 12, [3] = 6 }
local owlGain, owlLoading = 30, 0
ForeverLevelingBiS_API = { ScoreItem = function() return 100 end, GetGain = function(link)
	if link:find("of the Owl", 1, true) then if owlLoading > 0 then owlLoading = owlLoading - 1; return nil, true end return owlGain end
	return gains[tonumber(link:match("item:(%d+)"))]
end }
local KEY = "gm14-Alliance"
local busy, status = false, "Waiting"
CraftersJournal = { RealmKey = function() return KEY end, Scanner = { IsBusy = function() return busy end, statusText = status } }
local rep = {}
C_AuctionHouse = C_AuctionHouse or {}
C_AuctionHouse.GetNumReplicateItems = function() return #rep end
C_AuctionHouse.GetReplicateItemLink = function(i) local r = rep[i + 1]; if r and (r.noLink or 0) > 0 then r.noLink = r.noLink - 1; return nil end return r and r.link end
C_AuctionHouse.GetReplicateItemInfo = function(i) local r = rep[i + 1]; if not r then return end return "x", 1, 1, 2, r.usable ~= false, 30, "", 1, 1, r.buyout, 0, nil, nil, nil, nil, 1, r.id, r.info ~= false end
local function scan(head, total) return { time = time(), total = total, items = { [1] = { minUnit = head }, [3] = { minUnit = 500 }, [4] = { minUnit = 1 } } } end
local function text() local t = ""; UI.refreshGearPanel(); local P = S.panels["sys-ahgear"]; for _, c in ipairs(P and P.data and P.data.children or {}) do t = t .. (c.text or "") .. "\n" end return t end
local function close() W.fire("AUCTION_HOUSE_CLOSED"); rep = {} end

-- 1. no scan yet: the first scan is picked up by itself
CraftersJournalDB = { scans = {} }
W.fire("AUCTION_HOUSE_SHOW"); run(1)
check(S.gear.state == "noscan", "no scan yet")
CraftersJournalDB.scans[KEY] = scan(1000); run(6)
check(S.gear.state == "done" and S.gear.best.Head and S.gear.best.Head.price == 1000, "the very first scan is rated without reopening: " .. tostring(S.gear.state))
-- 2. a scan seconds after the last rating is not held back 90 seconds
run(3); CraftersJournalDB.scans[KEY] = scan(900); run(6)
check(S.gear.state == "done" and S.gear.best.Head.price == 900, "a new scan right after a rating is rated at once: " .. tostring(S.gear.best.Head and S.gear.best.Head.price))
-- 3. a scan that lands while the old one is still being rated replaces it
S.gearForce = true; UI.gearScanStart(); S.gear.wait = GetTime() + 60
run(1); CraftersJournalDB.scans[KEY] = scan(800); run(6)
check(S.gear.state == "done" and S.gear.best.Head.price == 800, "a scan during a rating restarts it: " .. tostring(S.gear.state))
-- 4. another realm or faction never counts, however new
CraftersJournalDB.scans["gm99-Horde"] = { time = time() + 5000, total = 1, items = { [1] = { minUnit = 1 } } }
S.gearForce = true; UI.gearInvalidate("manual"); run(6)
check(S.gear.best.Head.price == 800, "only his own auction house: " .. tostring(S.gear.best.Head.price))
CraftersJournalDB.scans["gm99-Horde"] = nil
-- 5. Auctionator's price must not replace the scan's unless it is certainly newer
local age, aprice = 0, 55555
Auctionator = { API = { v1 = { GetAuctionPriceByItemID = function() return aprice end, GetAuctionAgeByItemID = function() return age end } } }
check(not text():find("5g 55s", 1, true) and text():find("8s 0c", 1, true), "same-day Auctionator price does not replace the scan: " .. text())
age = 6; check(not text():find("5g 55s", 1, true), "a 6 day old Auctionator price does not replace the scan")
close(); CraftersJournalDB.scans[KEY].time = time() - 3 * 86400; age = 0
W.fire("AUCTION_HOUSE_SHOW"); run(6)
check(text():find("5g 55s", 1, true), "over a 3 day old scan today's Auctionator price is used: " .. text())
Auctionator = nil
-- 6. while the scan runs: nothing is rated from the half-filled list, and the window says so
busy = true; rep = { { id = 7, link = OWL, buyout = 400 } }
S.gearForce = true; UI.gearInvalidate("manual"); run(4)
check(not (S.gear.best.Weapon), "a half-filled list is not rated")
check(text():find("scanning now", 1, true), "the window says a scan is running: " .. text())
-- 7. then it finishes: random-stat items come from this scan, also when the auction house closes before the rating is done
rep = { { id = 7, link = OWL, buyout = 400 }, { id = 7, link = OWL, buyout = 300, noLink = 1 }, { id = 4, link = "|Hitem:4|h[x]|h", buyout = 5 }, { id = 1, link = "|Hitem:1::::::::41:|h[H]|h", buyout = 700 } }
owlLoading = 3; busy = false; CraftersJournalDB.scans[KEY] = scan(700, #rep)
for _ = 1, 60 do run(0.1); if S.gear.state ~= "done" and S.gear.state ~= "reading" and (S.gear.scanT == CraftersJournalDB.scans[KEY].time) then break end end
close(); run(2); W.fire("AUCTION_HOUSE_SHOW"); run(12)
local w = S.gear.best.Weapon
check(S.gear.state == "done" and w and w.gain == 30 and w.price == 300, "exact auctions survive closing the window, a late link and a loading item: " .. tostring(w and w.price) .. " " .. tostring(S.gear.state))
check(WoWFeedDB.ui.gearVar and WoWFeedDB.ui.gearVar.scanT == S.gear.scanT, "saved for this scan")
-- 8. after a /reload the saved ones are rated again with the gear he wears now
S.gearCapture = nil; owlGain = 8; S.gearForce = true; UI.gearInvalidate("manual"); run(8)
check(S.gear.best.Weapon and S.gear.best.Weapon.gain == 8, "saved exact items are re-rated, not copied: " .. tostring(S.gear.best.Weapon and S.gear.best.Weapon.gain))
-- 9. the window names the scan it uses, and a failed newer one
check(text():find("Prices: your scan of", 1, true), "the scan's time is shown: " .. text())
CraftersJournalDB.lastScanFail = { [KEY] = { time = time() + 1, reason = "You closed the Auction House" } }; W.advance(2)
check(text():find("did not finish", 1, true), "a failed scan is named: " .. text())
CraftersJournalDB.lastScanFail = nil
-- 10. what he browses: the newest look wins, up or down, and a new scan drops what was browsed before it
local bp = 650
C_AuctionHouse.GetBrowseResults = function() return { { itemKey = { itemID = 1, itemSuffix = 0 }, minPrice = bp } } end
W.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"); check(S.gear.best.Head.price == 650, "browsed price updates the row: " .. tostring(S.gear.best.Head.price))
bp = 9000; W.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED"); check(S.gear.best.Head.price == 9000, "the cheap one is gone: the price goes up: " .. tostring(S.gear.best.Head.price))
run(3); CraftersJournalDB.scans[KEY] = scan(720); run(8)
check(S.gear.best.Head.price == 720, "a newer scan replaces browsed prices: " .. tostring(S.gear.best.Head.price))
-- 11. a list that does not belong to the scan is not mixed in
rep = { { id = 7, link = OWL, buyout = 1 } }; owlGain = 50
S.gearCapture = nil; WoWFeedDB.ui.gearVar = nil; CraftersJournalDB.scans[KEY] = scan(710, 5000); run(8)
check(S.gear.state == "done" and not S.gear.best.Weapon and text():find("did not run", 1, true), "a list of another size is not used, and it says so")
-- 12. a scan that fails (busy, then no new scan): the rating he asked for still happens
busy = true; S.gearForce = true; UI.gearInvalidate("manual"); run(4); S.gear.best = {}; busy = false; run(8)
check(S.gear.state == "done" and S.gear.best.Head and S.gear.best.Head.price == 710, "after a failed scan the rating still runs")
check(#S.errors == 0, "no errors: " .. table.concat(S.errors, " | "))
if fails > 0 then io.stdout:write(fails .. " failed\n"); os.exit(1) end
io.stdout:write("ahgear fresh ok\n")
