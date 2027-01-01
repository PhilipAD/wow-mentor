-- The order of the combo row for every matchup and situation (1 Jan 2027), with every spell he has at level 41.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub"); W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local KNOWN = {}
for _, n in ipairs({ "Bane of Agony","Corruption","Immolate","Shadow Bolt","Fear","Curse of Weakness","Curse of Tongues","Curse of the Elements","Curse of Recklessness","Curse of Exhaustion","Amplify Curse","Drain Life","Drain Mana","Rain of Fire","Hellfire","Drain Soul","Siphon Life","Wrack","Howl of Terror","Searing Pain","Life Tap","Shoot","Will to Survive","Banish","Shadow Ward","Seduction" }) do KNOWN[n]=1 end
C_Spell.GetSpellInfo = function(name) return KNOWN[name] and { name = name } or nil end
pcall(dofile,"wowmentor/addon/WoWFeed/PvPCoach.lua")
local UI, S = WoWFeedUI, WoWFeedUI.state
S.combos = { two={seq={"Corruption","Bane of Agony","Immolate","Fear","Drain Life"},note="From your fights"}, three={seq={"Bane of Agony","Corruption","Fear","Rain of Fire"},note="From your fights"}, ttk={default=30.7,names={Quick=8,Slow=45}} }
local function me(x) local m={level=41,shards=3,hp=1,armor=true,pet=true}; for k,v in pairs(x or {}) do m[k]=v end return m end

local fails = 0
local function check(ok, msg) if not ok then fails = fails + 1; print("FAIL: " .. msg) end end
local function row(t, m) local r = UI.comboFor(t, "Imp", me(m)); return r, table.concat(r.seq, ">"), (function() local a = {}; for i, n in ipairs(r.seq) do a[n] = i end; return a end)() end
local function mob(n, x) local o = { name = n, guid = n, level = 40 }; for k, v in pairs(x or {}) do o[k] = v end; return o end
local CL = { "ROGUE", "WARRIOR", "HUNTER", "MAGE", "PRIEST", "WARLOCK", "SHAMAN", "DRUID", "PALADIN" }
for _, c in ipairs(CL) do
	for _, idle in ipairs({ false, true }) do
		local r, q, a = row({ mob("P", { player = true, class = c, idle = idle or nil }) })
		check(#r.seq <= 6, c .. ": six slots: " .. q)
		check(a["Amplify Curse"] and a["Bane of Agony"] == a["Amplify Curse"] + 1, c .. ": Amplify right before Agony: " .. q)
		for nm, i in pairs(a) do
			if nm:find("^Curse of ") or nm == "Corruption" or nm == "Siphon Life" or nm == "Wrack" then check(i > a["Bane of Agony"], c .. ": Agony before " .. nm .. ": " .. q) end
		end
		check(a["Corruption"], c .. ": Corruption in the row: " .. q)
		if not idle then check(a["Fear"], c .. ": Fear in the row: " .. q) end
	end
	local r, q, a = row({ mob("P", { player = true, class = c, level = 48 }) })
	check(r.seq[1] == "Fear" and a["Curse of Exhaustion"] and not a["Bane of Agony"] and not a["Corruption"], "stronger " .. c .. ": Fear, slow, no DoTs that break it: " .. q)
end
local r, q, a = row({ mob("P", { player = true, class = "ROGUE" }) })
check(r.seq[1] == "Fear", "rogue: control first: " .. q)
r, q, a = row({ mob("P", { player = true, class = "WARRIOR" }) })
check(a["Fear"] == #r.seq, "warrior: Fear last, after Berserker Rage: " .. q)
for _, c in ipairs({ "MAGE", "PRIEST", "WARLOCK", "SHAMAN" }) do r, q, a = row({ mob("P", { player = true, class = c }) }); check(a["Curse of Tongues"], c .. ": Tongues on a caster: " .. q) end
-- Amplify Curse used: its place goes back
S.myCds["Amplify Curse"] = { at = GetTime(), dur = 180 }
local cd = UI.comboCooldown
UI.comboCooldown = function(n) return n == "Amplify Curse" and 100 or 0 end
r, q, a = row({ mob("E", { elite = true }) })
check(not a["Amplify Curse"] and a["Drain Life"] and a["Wrack"], "Amplify on cooldown: Drain Life is back: " .. q)
UI.comboCooldown = cd; S.myCds = {}
r, q, a = row({ mob("E", { elite = true }) })
check(r.seq[1] == "Amplify Curse" and r.seq[2] == "Bane of Agony" and a["Wrack"], "elite: Amplify, Agony, ... Wrack: " .. q)
r, q, a = row({ mob("A") })
check(not a["Amplify Curse"], "one normal mob: Amplify is saved: " .. q)
r, q, a = row({ mob("Quick") })
check(not a["Bane of Agony"], "a mob that dies in seconds: no Agony: " .. q)
-- two mobs: the other one gets the one Fear, this one the DoTs
r, q, a = row({ mob("A", { onMe = true }), mob("B", { onMe = true }) })
check(not a["Fear"] and r.others[1].action == "Fear", "two: Fear goes to the other one: " .. q)
-- a pack held by the tank: Rain of Fire, no Fear, no Wrack
r, q, a = row({ mob("A", { elite = true }), mob("B", { elite = true }), mob("C", { elite = true }) }, { instance = true, group = 4 })
check(a["Rain of Fire"] and a["Hellfire"] and not a["Fear"] and not a["Wrack"], "dungeon pack: " .. q)
-- Shadow Trance: after the instants, before every channel
r, q, a = row({ mob("A") }, { trance = true })
check(a["Shadow Bolt"] and a["Shadow Bolt"] > a["Corruption"] and a["Shadow Bolt"] < a["Wrack"], "trance: " .. q)
-- the clickable row is frozen in a fight: the gold follows the order of now
S.myDots, S.myCasting = {}, nil
local lock = { "Bane of Agony", "Corruption", "Drain Life" }
local now = { "Corruption", "Rain of Fire", "Bane of Agony" }
local st, miss = UI.lockedStates(lock, now, UI.comboStates(now, "z"), "z")
check(st[2].state == "next" and st[1].state == "ready" and miss == nil, "frozen row: gold on Corruption, second place")
now = { "Rain of Fire", "Bane of Agony" }
st, miss = UI.lockedStates(lock, now, UI.comboStates(now, "z"), "z")
check(miss == "Rain of Fire" and st[1].state == "next", "frozen row without the spell: it is named, the next best is gold")
-- Curse of Exhaustion is followed like the other curses
S.myDots = {}
check(UI.comboUp("Curse of Exhaustion") ~= nil, "Exhaustion is tracked")
if fails > 0 then error(fails .. " failure(s)") end
