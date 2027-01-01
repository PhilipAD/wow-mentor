-- Gear upgrades at the auction house: rates the Crafter's Journal scan with Forever Leveling BiS, best per slot, shown only at the AH.
package.path = "tests/?.lua;" .. package.path
debugprofilestop = function() return os.clock() * 1000 end
local W = require("wowstub")
W.install()
time = time or function() return math.floor(W.epoch) end   -- the game has it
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
end, ScoreItem = function(link) return 100 end }      -- one worn item scoring 100: a gain of n points is n% of his gear
GetInventoryItemLink = function(_, slot) if slot == 16 then return "|cff0070dd|Hitem:999::::::::37:::::|h[Worn Staff]|h|r" end end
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
check(text:find("TOO DEAR", 1, true) and text:find("Head:", 1, true) and text:find("+12% (+12)", 1, true) and text:find("4g 50s", 1, true), "head: big gain but more than his gold: " .. text)
check(text:find("None: ", 1, true) and text:find("Chest", 1, true) and text:find("Trinket", 1, true), "slots without an upgrade are listed as none")
check(text:find("instead: ", 1, true) and text:find("+5.0% (+5)", 1, true) and text:find("9s", 1, true), "the best head is too dear: the cheaper upgrade that is a buy is shown under it: " .. text)
check(text:find("Buy list: 3 items for 10s 97c", 1, true), "buy list totals what is worth buying, the cheaper head included: " .. text)
-- the verdict math
local function v(g, p, m) return (UI.gearVerdict(g, p, m)) end
check(v(2, 1000, 10000) == "BUY" and v(4, 2500, 10000) == "BUY" and v(12, 500, 10000) == "BUY", "BUY: 2%+ of his gear under 10% of gold, or 4%+ under 25%")
check(v(1, 300, 10000) == "CHEAP WIN", "CHEAP WIN: 1%+ for 3% of gold or less")
check(v(4, 4000, 10000) == "BIG, PRICEY", "BIG, PRICEY: 4%+ for 25 to 60% of gold")
check(v(43, 7000, 10000) == "TOO DEAR" and v(5, 20000, 10000) == "TOO DEAR", "TOO DEAR: over 60% of gold")
check(v(1.5, 1500, 10000) == "WORTH IT" and v(3, 1400, 10000) == "WORTH IT", "WORTH IT: 1.5%+ for under 15% of gold")
check(v(1.4, 2000, 10000) == "SKIP" and v(0.9, 10, 10000) == "SKIP" and v(1.2, 900, 10000) == "SKIP", "SKIP: under 1%, or a small gain that is not cheap")
-- the gain is Forever Leveling BiS score points: shown as a share of his whole worn gear (13 points on a gear score of 221 is +5.9%)
check(math.abs(UI.gearPct(13, 221) - 5.88) < 0.01 and UI.gearPct(11, nil) == 5, "points -> percent of the worn gear; 220 assumed before it can be scored")
check(UI.gearTotal() == 100, "worn gear total from ScoreItem")
check(UI.gearPctText(5.88, 13) == "+5.9% (+13)" and UI.gearPctText(12.4, 27) == "+12% (+27)", "percent with one decimal under 10, points in brackets")
check(text:find("Gains are a share of your whole gear's score (100 points", 1, true), "the window says what the percent means")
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
S.gear.doneAt = (S.gear.doneAt or 0) - 200  -- the last rating is older than the 90 s minimum
for i = 1, 60 do W.advance(0.1); W.runDriver(0.1) end
check(S.gear.scanT == 900 and S.gear.best.Head and S.gear.best.Head.id == 1 and S.gear.best.Ring == nil, "a newer scan is picked up and rated without reopening the window")
local gains = { [1] = 9 }
ForeverLevelingBiS_API.GetGain = function(link) return gains[tonumber(link:match("item:(%d+)"))] end
gains[1] = 20
W.fire("PLAYER_EQUIPMENT_CHANGED")
for i = 1, 60 do W.advance(0.1); W.runDriver(0.1) end
check(S.gear.best.Head.gain ~= 20 and S.gearStale, "a gear change only marks the rating stale (no re-rating while he reads)")
UI.gearView("rate")
for i = 1, 60 do W.advance(0.1); W.runDriver(0.1) end
check(S.gear.best.Head.gain == 20, "/wfui gear rate rates again")
check(#(WoWFeedDB.ui.gearHist or {}) >= 1, "finished ratings are stored in the saved history")
check(body():find("BUY", 1, true), "cheap and good is BUY")
GetMoney = function() return 120 end
W.fire("PLAYER_MONEY")
check(body():find("TOO DEAR", 1, true), "less gold: the verdict changes at once")
W.fire("AUCTION_HOUSE_CLOSED")
check(S.panels["sys-ahgear"].removed, "panel gone when the window closes")
check(#S.errors == 0, "no errors: " .. table.concat(S.errors, " | "))
-- random-stat items: rated from the exact auction links of the scan the game still holds
do
	local LINK = "|cff1eff00|Hitem:7::::::::30:::1:1:99:|h[Acrobatic Staff of the Channeler]|h|r"
	LOC[7] = "INVTYPE_2HWEAPON"; CLS[7] = 2
	local rep = {
		{ link = LINK, id = 7, buyout = 900, count = 1 },
		{ link = LINK, id = 7, buyout = 700, count = 1 },                         -- the same item, cheaper
		{ link = "|cff1eff00|Hitem:7::::::::30:::1:1:55:|h[Acrobatic Staff of the Boar]|h|r", id = 7, buyout = 100, count = 1 },   -- no gain for him
		{ link = "|cffffffff|Hitem:4::::::::30:::::|h[Linen]|h|r", id = 4, buyout = 5, count = 1 },
	}
	C_AuctionHouse = C_AuctionHouse or {}
	C_AuctionHouse.GetNumReplicateItems = function() return #rep end
	C_AuctionHouse.GetReplicateItemLink = function(i) return rep[i + 1] and rep[i + 1].link end
	C_AuctionHouse.GetReplicateItemInfo = function(i) local r = rep[i + 1]; return "x", 1, r.count, 2, true, 30, "", 1, 1, r.buyout, 0, nil, nil, nil, nil, 1, r.id, true end
	local oldGain = ForeverLevelingBiS_API.GetGain
	ForeverLevelingBiS_API.GetGain = function(link)
		if link:find("of the Channeler", 1, true) then return 27.4 end
		if link:find("of the Boar", 1, true) then return -3 end
		return oldGain(link)
	end
	-- the same staff listed three times with different unique IDs is rated once; one priced far beyond his gold is not rated at all
	do
		local calls = 0
		local g = ForeverLevelingBiS_API.GetGain
		ForeverLevelingBiS_API.GetGain = function(link) calls = calls + 1; return g(link) end
		rep[#rep + 1] = { link = "|cff1eff00|Hitem:7:::::::1111:30:::1:1:99:|h[Acrobatic Staff of the Channeler]|h|r", id = 7, buyout = 800, count = 1 }
		rep[#rep + 1] = { link = "|cff1eff00|Hitem:7:::::::2222:30:::1:1:99:|h[Acrobatic Staff of the Channeler]|h|r", id = 7, buyout = 650, count = 1 }
		rep[#rep + 1] = { link = "|cff1eff00|Hitem:7::::::::30:::1:1:77:|h[Acrobatic Staff of the Owl]|h|r", id = 7, buyout = 99999999, count = 1 }
		W.fire("AUCTION_HOUSE_SHOW")
		UI.gearInvalidate("test")
		for i = 1, 80 do W.advance(0.1); W.runDriver(0.1); W.runTickers() end
		local Tm = S.gear.timing
		check(Tm and Tm.rows == #rep and Tm.cached >= 3 and Tm.filtered == 1, "timing: repeats skipped and the far-too-dear row left out: " .. tostring(Tm and (Tm.cached .. "/" .. Tm.filtered)))
		check(S.gear.best.Weapon and S.gear.best.Weapon.price == 650, "the cheapest copy wins across unique IDs: " .. tostring(S.gear.best.Weapon and S.gear.best.Weapon.price))
		ForeverLevelingBiS_API.GetGain = g
		for i = #rep, #rep - 2, -1 do rep[i] = nil end
	end
	S.gearCapture, WoWFeedDB.ui.gearVar = nil, nil          -- another list: the game only has one after a new scan
	W.fire("AUCTION_HOUSE_SHOW")
	UI.gearInvalidate("test")
	for i = 1, 80 do W.advance(0.1); W.runDriver(0.1); W.runTickers() end
	local G2 = S.gear
	check(G2.state == "done", "the second stage finishes: " .. tostring(G2.state))
	check(G2.best.Weapon and G2.best.Weapon.link == LINK and G2.best.Weapon.gain == 27.4 and G2.best.Weapon.price == 700, "the random-stat staff is the best weapon, at its cheapest buyout: " .. tostring(G2.best.Weapon and G2.best.Weapon.price))
	check(G2.variants == 1, "one exact link rated (the Boar one is no upgrade): " .. tostring(G2.variants))
	local t2 = ""
	for _, c in ipairs(S.panels["sys-ahgear"].data.children) do t2 = t2 .. (c.text or "") .. "\n" end
	check(t2:find("Acrobatic Staff of the Channeler", 1, true) and t2:find("+27%", 1, true), "shown with its full name and gain: " .. t2)
	check(WoWFeedDB.ui.gearVar and #WoWFeedDB.ui.gearVar.list >= 1, "step 2 is saved")
	do
		local keepRep = {}
		for i = 1, #rep do keepRep[i] = rep[i]; rep[i] = nil end            -- the game dropped its list (a /reload)
		S.gearCapture = nil                                                       -- and the addon's memory with it
		S.gearForce = true; UI.gearInvalidate("manual")
		for i = 1, 80 do W.advance(0.1); W.runDriver(0.1); W.runTickers() end
		check(S.gear.state == "done" and S.gear.best.Weapon and S.gear.best.Weapon.link == LINK and S.gear.timing and S.gear.timing.saved, "with the list gone the saved step 2 is used")
		for i = 1, #keepRep do rep[i] = keepRep[i] end
	end
	-- what he browses joins the list too: a browse row has no link, so one is built from the item and its suffix
	C_AuctionHouse.GetBrowseResults = function() return { { itemKey = { itemID = 7, itemSuffix = 77 }, minPrice = 300 } } end
	ForeverLevelingBiS_API.GetGain = function(link) if link == "item:7::::::::::::1:77" then return 40 end return 1 end
	W.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	check(S.gear.best.Weapon and S.gear.best.Weapon.gain == 40 and S.gear.best.Weapon.link == "item:7::::::::::::1:77" and S.gear.best.Weapon.price == 300, "a browsed random-stat item is rated by its suffix: " .. tostring(S.gear.best.Weapon and S.gear.best.Weapon.gain))
	-- above his level: left out
	local oldInfo = C_Item.GetItemInfo
	C_Item.GetItemInfo = function(x) return "Too High", nil, 2, 40, 45 end
	UnitLevel = function() return 30 end
	check(UI.gearLevelOk("item:9") == false, "an item above his level is not offered")
	C_Item.GetItemInfo = oldInfo
	check(UI.gearConsider("item:7::::::::::::1:77", 7, 250, false) == false, "one the auction house says he cannot use is refused")
end
-- Forever Dungeon Routes is set up once: position on, route fading
do
	ForeverDungeonRoutesDB = { locate = false, locateOptIn = true }
	check(UI.dungeonAddons() == true and ForeverDungeonRoutesDB.locate == true and ForeverDungeonRoutesDB.fadeWalked == true, "dungeon routes set up")
	ForeverDungeonRoutesDB.locate = false
	check(UI.dungeonAddons() == false and ForeverDungeonRoutesDB.locate == false, "his later choice is left alone")
	check(UI.dungeonAddons(true) == true and ForeverDungeonRoutesDB.locate == true, "/wfui dungeonaddons applies it again")
end
-- the panel says what it is doing and redraws by itself while the auction house stays open
do
	S.winOpen = S.winOpen or {}
	S.winOpen.auction = true
	S.gear = { state = "scanning", i = 300, total = 1000, best = {}, startAt = GetTime() - 5 }
	UI.refreshGearPanel()
	local P = S.panels["sys-ahgear"]
	local txt = ""
	for _, c in ipairs(P and P.data and P.data.children or {}) do txt = txt .. (c.text or "") .. "|" end
	check(txt:find("STEP 1 OF 2", 1, true) and txt:find("300 of 1000", 1, true) and txt:find("30%%"), "working line with the count: " .. txt)
	S.gear.i = 700
	for i = 1, 12 do W.advance(0.1); W.runDriver(0.1) end
	txt = ""
	for _, c in ipairs(S.panels["sys-ahgear"].data.children) do txt = txt .. (c.text or "") .. "|" end
	check(txt:find("STEP 1 OF 2", 1, true) and not txt:find("300 of 1000", 1, true), "it redrew by itself, no close and reopen: " .. txt)
end
-- items the game has not loaded yet are asked for and retried far longer than 3 times; what was checked per slot is shown
do
	local prev = ForeverLevelingBiS_API.GetGain
	local still = 8
	local reqs = 0
	C_Item.RequestLoadItemDataByID = function() reqs = reqs + 1 end
	ForeverLevelingBiS_API.GetGain = function(link)
		local id = tonumber(link:match("item:(%d+)"))
		if id == 6 and still > 0 then still = still - 1; return nil, true end
		return prev(link)
	end
	CraftersJournalDB.scans.newer2 = { time = 2000, items = CraftersJournalDB.scans.new.items }
	S.winOpen = S.winOpen or {}; S.winOpen.auction = true
	S.gearForce = true
	UI.gearScanStart()
	for i = 1, 600 do W.advance(0.1); W.runDriver(0.1) end
	check(S.gear.state == "done" and S.gear.best.Legs and S.gear.best.Legs.id == 6, "an item still loading after 8 tries is rated in the end: " .. tostring(S.gear.state))
	check(reqs >= 1, "the game is asked to load the item")
	check(S.gear.slotN and S.gear.slotN.Head and S.gear.slotN.Head >= 2 and S.gear.slotN.Chest == 1, "what was checked per slot is counted, also what was no better")
	ForeverLevelingBiS_API.GetGain = prev
end
-- Buy all: a buy is only a claim until the server confirms it; a refused one is taken back and offered again
do
	local said = {}
	local prevSay = UI.mentorSay
	UI.mentorSay = function(t) said[#said + 1] = t end
	local B = { bought = 2, spent = 300, skipped = 0 }
	S.gearBought = { a = true, b = true }
	S.gearBuyPending = { { auctionID = 11, key = "a", price = 100, what = "Item A", at = GetTime(), B = B },
		{ auctionID = 12, key = "b", price = 200, what = "Item B", at = GetTime(), B = B } }
	W.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 11)
	check(#S.gearBuyPending == 1 and S.gearBought.a, "a confirmed buy stays bought")
	W.fire("AUCTION_HOUSE_SHOW_ERROR", 3)
	check(#S.gearBuyPending == 0 and S.gearBought.b == nil, "a refused buy is taken back")
	check(B.bought == 1 and B.spent == 100 and B.skipped == 1, "counts corrected: " .. B.bought .. " " .. B.spent)
	check(said[#said] and said[#said]:find("not bought: Item B"), "he is told: " .. tostring(said[#said]))
	S.gearBuyPending = { { auctionID = 13, key = "c", price = 50, what = "Item C", at = GetTime() - 30, B = B } }
	W.fire("AUCTION_HOUSE_SHOW_ERROR", 3)
	check(#S.gearBuyPending == 1, "an error long after the last buy is not blamed on it")
	S.gearBuyPending = nil
	UI.mentorSay = prevSay
end
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("ahgear ok\n")
