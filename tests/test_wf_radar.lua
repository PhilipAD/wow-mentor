-- WarlordsForever radar (wowmentor/addon-patches/WarlordsForever): a nameplate read while the player is still loading in
-- ("Unknown") is read again a second later and listed; rows get a distance number.
local dir = arg[1] or "wowmentor/addon-patches/WarlordsForever/"
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end

-- the world: one enemy player on nameplate3, whose name has not loaded yet
local unitName = { nameplate3 = "Unknown" }
local units = { nameplate3 = { guid = "Player-1-0001", class = "MAGE", faction = "Horde" } }
UNKNOWNOBJECT = "Unknown"
UnitExists = function(u) return units[u] ~= nil end
UnitIsPlayer = function(u) return units[u] ~= nil end
UnitIsFriend = function() return false end
UnitIsEnemy = function(_, u) return units[u] ~= nil end
UnitGUID = function(u) return units[u] and units[u].guid end
UnitName = function(u) return unitName[u] end
UnitClass = function(u) return "Mage", units[u] and units[u].class end
UnitRace = function() return "Orc", "Orc" end
UnitFactionGroup = function(u) return units[u] and units[u].faction end
UnitLevel = function() return 49 end
GetGuildInfo = function() return nil end
UnitIsDeadOrGhost = function() return false end
GetTime = function() return 100 end
IsInRaid = function() return false end
CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
local tickers = {}
C_Timer = { NewTicker = function(_, f) tickers[#tickers + 1] = f end, After = function() end }
strtrim = function(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end
local handlers = {}
local ns = { isForever = true, playerFaction = "Alliance" }
function ns.Readable(v) return v end
function ns.IsPlayerGUID(g) return type(g) == "string" and g:find("^Player%-") ~= nil end
function ns.On(ev, fn) handlers[ev] = fn end
function ns.Fire() end
function ns.UnitFullName(u) return UnitName(u) end
local chunk = assert(loadfile(dir .. "Enemies.lua"))
chunk("WarlordsForever", ns)
local E = ns.Enemies

handlers.NAME_PLATE_UNIT_ADDED("nameplate3")
check(E:Tracked().nameplate3 == nil, "a player still loading in is not listed as Unknown")
check(not (E:Get("Player-1-0001") or {}).name, "no name recorded while it reads Unknown")
unitName.nameplate3 = "Arcanum"
for _, f in ipairs(tickers) do pcall(f) end
check(E:Tracked().nameplate3 == "Player-1-0001", "the one-second rescan picks the player up once the name loads")
check((E:Get("Player-1-0001") or {}).name == "Arcanum", "with the real name")

-- distance: the Yards helper from Radar.lua
local src = io.open(dir .. "Radar.lua"):read("*a")
local a = src:find("local function Yards%(unit%)")
local b = src:find("\nlocal function Scan%(%)", a)
local env = setmetatable({ Readable = function(v) return v end }, { __index = _G })
local function yards(feed, interact)
	env.WoWFeedUI = feed and { rangeNow = feed } or nil
	CheckInteractDistance = interact
	local f = assert(loadstring(src:sub(a, b) .. "\nreturn Yards"))
	setfenv(f, env)
	return f()("nameplate3")
end
check(yards(function() return { live = true, d = 23.6, lo = 20, hi = 28 } end) == 24, "WoW Feed's live reading, rounded")
check(yards(function() return { lo = 20, hi = 30 } end) == 25, "a bracket only: its middle")
check(yards(function() return { lo = 30 } end) == "30+", "only a floor: 30+")
check(yards(nil, function(_, i) return i == 4 end) == 28, "without WoW Feed: the game's 28-yard check")
check(yards(nil, function() return false end) == "28+", "farther than every check: 28+")

-- nameplate settings: the radar raises the player plate distance and keeps fighting enemies' plates off screen,
-- and puts both back when its range setting is switched off
do
	local cv = { nameplateMaxDistance = "60", nameplatePlayerMaxDistance = "40", nameplateShowOffscreen = "0", nameplateMaxVerticalDistance = "30", nameplateTargetBehindMaxDistance = "0.1" }
	C_CVar = { GetCVar = function(n) return cv[n] end, SetCVar = function(n, v) cv[n] = v end, GetCVarBool = function(n) return cv[n] == "1" end }
	InCombatLockdown = function() return false end
	local a2 = src:find("local PLATE_CVAR = ")
	local b2 = src:find("\nfunction Radar:PlateRange", a2)
	local settings = { radar = true, radarPlateRange = true }
	local ns2 = { db = {} }
	local env2 = setmetatable({ Readable = function(v) return v end, S = function() return settings end, ns = ns2 }, { __index = _G })
	local f = assert(loadstring(src:sub(a2, b2) .. "\nreturn ApplyPlateRange"))
	setfenv(f, env2)
	local apply = f()
	apply()
	check(cv.nameplatePlayerMaxDistance == "60", "player plate distance raised to 60: " .. tostring(cv.nameplatePlayerMaxDistance))
	check(cv.nameplateShowOffscreen == "1", "plates of enemies fighting you stay when you look away")
	check(cv.nameplateMaxVerticalDistance == "0", "no height cutoff for plates")
	check(cv.nameplateMaxVerticalDistanceAtMaxRange == nil, "a setting the client doesn't have is left alone")
	check(cv.nameplateTargetBehindMaxDistance == "60", "target's plate kept behind the camera out to 60")
	settings.radarPlateRange = false
	apply()
	check(cv.nameplatePlayerMaxDistance == "40" and cv.nameplateShowOffscreen == "0" and cv.nameplateMaxVerticalDistance == "30" and cv.nameplateTargetBehindMaxDistance == "0.1", "all put back when switched off")
end
if fails > 0 then os.exit(1) end
print("radar ok")
