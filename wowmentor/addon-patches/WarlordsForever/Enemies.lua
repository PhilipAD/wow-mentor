-- Enemy players we can see: nameplates, target, focus and mouseover.
--
-- On Forever the combat log is closed to addons, so this is how we learn who an enemy is (class, race,
-- level, guild) and witness them dying. Player-controlled units keep readable identity in the open world;
-- inside instances it can be secret, so every read is checked and anything unreadable is simply skipped.

local _, ns = ...
local Enemies = {}
ns.Enemies = Enemies

local Readable = ns.Readable

local info = {}       -- guid -> { name, class, race, raceName, level, guild, guildRank, pvpRank, title, faction, seen }
local tracked = {}    -- unit token -> guid currently shown by that token
local seenAlive = {}  -- guid -> GetTime() last seen alive (a corpse we walk up to is not a fresh death)
local confirming = {} -- guid -> true while a death waits out Feign Death
local deaths = {}     -- recent witnessed enemy deaths { guid, t, credited }

local DEATH_CONFIRM = 4      -- seconds: Feign Death gets up before this
local DEATH_KEEP = 30        -- seconds witnessed deaths stay available for assist matching
local FORGET_AFTER = 15 * 60 -- seconds before an unseen enemy's cached info is dropped

--- Everything we know about a player GUID (may be nil).
function Enemies:Get(guid)
	return guid and info[guid]
end

--- Look up a cached enemy by display name (used for the honor message, which only names the victim).
function Enemies:FindByName(name)
	if not name then return nil end
	local first = name:match("^(%S+)")
	local fallback
	for guid, entry in pairs(info) do
		if entry.name == name then return guid end
		if not fallback and entry.name and entry.name:match("^(%S+)") == first then fallback = guid end
	end
	return fallback
end

--- Fill in what the client knows about a GUID without a unit token (works for players in range).
function Enemies:Learn(guid)
	if not ns.IsPlayerGUID(guid) then return nil end
	local entry = info[guid]
	if entry and entry.class then return entry end
	local _, classFile, raceName, raceFile, _, name, realm = GetPlayerInfoByGUID(guid)
	classFile, raceFile, name = Readable(classFile), Readable(raceFile), Readable(name)
	if not name then return entry end
	realm = Readable(realm)
	entry = entry or { seen = GetTime() }
	entry.name = entry.name or ((realm and realm ~= "") and (name .. " " .. realm) or name)
	entry.class = entry.class or classFile
	entry.race = entry.race or raceFile
	entry.raceName = entry.raceName or Readable(raceName)
	entry.faction = entry.faction or ns.RACE_FACTION[entry.race] -- nil for Skyborne (both sides)
	info[guid] = entry
	return entry
end

-- What the client kept secret, for /wl status: inside PvP matches Forever may hide enemy identities,
-- and anything unreadable is skipped (the radar can't list a player it can't name).
Enemies.hidden = { player = 0, enemy = 0, guid = 0, name = 0 }

local function IsEnemyPlayer(unit)
	if not UnitExists(unit) then return false end
	local isPlayer = Readable(UnitIsPlayer(unit))
	if isPlayer == nil then
		Enemies.hidden.player = Enemies.hidden.player + 1
		return false
	end
	if not isPlayer then return false end
	local enemy = Readable(UnitIsEnemy("player", unit))
	if enemy ~= nil then return enemy end
	local faction = Readable(UnitFactionGroup(unit))
	if faction == nil then Enemies.hidden.enemy = Enemies.hidden.enemy + 1 end
	return faction ~= nil and faction ~= ns.playerFaction
end

--- Honor rank name ("Knight-Lieutenant", "Rank 8"), where the client has the classic rank API.
local function PvPRank(unit)
	if not UnitPVPRank then return nil end
	local ok, rank = pcall(UnitPVPRank, unit)
	rank = ok and Readable(rank)
	if type(rank) ~= "number" or rank < 5 then return nil end -- below 5 = no rank
	local name = GetPVPRankInfo and Readable((GetPVPRankInfo(rank, unit)))
	return (name and name ~= "") and name or ("Rank " .. (rank - 4))
end

--- The title shown with the name ("Sergeant", "the Bloodthirsty"), when it can be told apart from the name.
local function Title(unit, fullName)
	if not UnitPVPName or not fullName then return nil end
	local ok, shown = pcall(UnitPVPName, unit)
	shown = ok and Readable(shown)
	if not shown or shown == fullName then return nil end
	local at, stop = shown:find(fullName, 1, true)
	if not at then return nil end
	local title = strtrim(((shown:sub(1, at - 1) .. shown:sub(stop + 1)):gsub("^[%s,]+", ""):gsub("[%s,]+$", "")))
	return (title ~= "" and #title < 40) and title or nil
end

local function Track(unit)
	if not unit then return end
	if not IsEnemyPlayer(unit) then
		tracked[unit] = nil
		return
	end
	local guid = Readable(UnitGUID(unit))
	if not guid then
		Enemies.hidden.guid = Enemies.hidden.guid + 1
		return
	end
	-- WoWMentor: a player still loading in reads as "Unknown". Leave them untracked until the real name arrives;
	-- the one-second rescan below picks them up then (before, a plate read too early was never read again).
	local fullName = ns.UnitFullName(unit)
	if fullName == UNKNOWNOBJECT or fullName == UKNOWNBEING or fullName == "Unknown" then fullName = nil end
	if not fullName and not (info[guid] and info[guid].name) then
		Enemies.hidden.name = Enemies.hidden.name + 1
		tracked[unit] = nil
		return
	end
	tracked[unit] = guid

	local entry = info[guid] or {}
	info[guid] = entry
	entry.seen = GetTime()
	entry.name = fullName or entry.name
	entry.class = Readable(select(2, UnitClass(unit))) or entry.class
	local raceName, raceFile = UnitRace(unit)
	entry.race = Readable(raceFile) or entry.race
	entry.raceName = Readable(raceName) or entry.raceName
	entry.faction = Readable(UnitFactionGroup(unit)) or entry.faction
	local level = Readable(UnitLevel(unit))
	if type(level) == "number" then entry.level = level end -- -1 = skull
	local ok, guild, guildRank = pcall(GetGuildInfo, unit)
	guild, guildRank = ok and Readable(guild), ok and Readable(guildRank)
	if guild and guild ~= "" then
		entry.guild = guild
		entry.guildRank = (guildRank and guildRank ~= "") and guildRank or entry.guildRank
	end
	entry.pvpRank = PvPRank(unit) or entry.pvpRank
	entry.title = Title(unit, entry.name) or entry.title

	if Readable(UnitIsDeadOrGhost(unit)) == false then
		seenAlive[guid] = GetTime()
	end
	ns.Fire("ENEMY_SEEN", unit, guid, entry)
end

--- Whether a GUID is currently visible and alive.
local function IsAliveNow(guid)
	for unit, g in pairs(tracked) do
		if g == guid and Readable(UnitGUID(unit)) == guid and Readable(UnitIsDeadOrGhost(unit)) == false then
			return true
		end
	end
	return false
end

local function RecordDeath(guid)
	local now = GetTime()
	for _, d in ipairs(deaths) do
		if d.guid == guid and now - d.t < DEATH_KEEP then return end
	end
	table.insert(deaths, { guid = guid, t = now })
	ns.Debug("witnessed death: %s", info[guid] and info[guid].name or guid)
	ns.Fire("ENEMY_DIED", guid)
end

local function ConfirmDeath(guid)
	if confirming[guid] then return end
	confirming[guid] = true
	C_Timer.After(DEATH_CONFIRM, function()
		confirming[guid] = nil
		if IsAliveNow(guid) then
			seenAlive[guid] = GetTime() -- Feign Death
			return
		end
		RecordDeath(guid)
	end)
end

local function CheckDeath(unit)
	local guid = tracked[unit]
	if not guid or Readable(UnitGUID(unit)) ~= guid then return end
	local dead = Readable(UnitIsDeadOrGhost(unit))
	if dead == nil then return end
	if not dead then
		seenAlive[guid] = GetTime()
	elseif seenAlive[guid] then
		seenAlive[guid] = nil
		ConfirmDeath(guid)
	end
end

--- Record a death the game told us about directly (a group member's killing blow).
function Enemies:NoteDeath(guid)
	RecordDeath(guid)
end

--- The newest witnessed enemy death not yet credited to an assist, within `window` seconds of `at`.
function Enemies:TakeRecentDeath(at, window)
	local best
	for _, d in ipairs(deaths) do
		if not d.credited and d.t >= at - window and (not best or d.t > best.t) then best = d end
	end
	if best then
		best.credited = true
		return best.guid
	end
end

--- Mark a death as credited (our own killing blow already counted it).
function Enemies:MarkCredited(guid)
	for _, d in ipairs(deaths) do
		if d.guid == guid then d.credited = true end
	end
end

--- Visible unit tokens for a GUID.
function Enemies:UnitFor(guid)
	for unit, g in pairs(tracked) do
		if g == guid and Readable(UnitGUID(unit)) == guid then return unit end
	end
end

function Enemies:Tracked()
	return tracked
end

--- Enemies seen within `seconds` (visible ones first), each { guid, name, class, level, guild, ... }.
function Enemies:Recent(seconds)
	local out, now, visible = {}, GetTime(), {}
	for unit, guid in pairs(tracked) do
		if Readable(UnitGUID(unit)) == guid and Readable(UnitIsDeadOrGhost(unit)) ~= true then visible[guid] = true end
	end
	for guid, entry in pairs(info) do
		if entry.name and (visible[guid] or now - (entry.seen or 0) <= seconds) then
			out[#out + 1] = setmetatable({ guid = guid, visible = visible[guid] }, { __index = entry })
		end
	end
	table.sort(out, function(a, b)
		if (a.visible or false) ~= (b.visible or false) then return a.visible or false end
		return (a.seen or 0) > (b.seen or 0)
	end)
	return out
end

-- ---------------------------------------------------------------------------

ns.On("NAME_PLATE_UNIT_ADDED", Track)
ns.On("NAME_PLATE_UNIT_REMOVED", function(unit) tracked[unit] = nil end)
ns.On("PLAYER_TARGET_CHANGED", function() Track("target") end)
ns.On("PLAYER_FOCUS_CHANGED", function() Track("focus") end)
ns.On("UPDATE_MOUSEOVER_UNIT", function() Track("mouseover") end)
-- Earlier sightings (added 12 Dec 2026). Your own nameplates stop at 60 yards and the combat log is closed, so also look through
-- every other unit token that can point at an enemy player farther away: your soft target, what your target, focus and demon are
-- fighting, what party and raid members (who may be far ahead of you) have targeted, and what friendly players near you are fighting.
local EXTRA = { "softenemy", "targettarget", "focustarget", "pettarget", "mouseovertarget" }
for i = 1, 4 do EXTRA[#EXTRA + 1] = "party" .. i .. "target"; EXTRA[#EXTRA + 1] = "partypet" .. i .. "target" end
local inRaidTokens = false
local function TrackExtra()
	for _, u in ipairs(EXTRA) do Track(u) end
	local raid = IsInRaid and IsInRaid()
	if raid then
		for i = 1, 40 do Track("raid" .. i .. "target") end
		inRaidTokens = true
	elseif inRaidTokens then
		for i = 1, 40 do tracked["raid" .. i .. "target"] = nil end
		inRaidTokens = false
	end
	for i = 1, 40 do
		local p = "nameplate" .. i
		-- WoWMentor: like Spy, look again every second at enemy players' plates that are not on the list yet (read too early,
		-- while the player was still loading in, or the faction was not known yet)
		if not tracked[p] and UnitExists(p) and Readable(UnitIsPlayer(p)) == true then Track(p) end
		if UnitExists(p) and Readable(UnitIsPlayer(p)) == true and Readable(UnitIsFriend("player", p)) == true then Track(p .. "target")
		else tracked[p .. "target"] = nil end
	end
end
do
	local xf = CreateFrame("Frame")
	for _, ev in ipairs({ "PLAYER_SOFT_ENEMY_CHANGED", "UNIT_TARGET" }) do pcall(xf.RegisterEvent, xf, ev) end
	xf:SetScript("OnEvent", function(_, ev, unit)
		if ev == "PLAYER_SOFT_ENEMY_CHANGED" then pcall(Track, "softenemy")
		elseif type(unit) == "string" and (unit:find("^party") or unit:find("^raid") or unit == "pet" or unit == "focus" or unit == "target") then pcall(Track, unit .. "target") end
	end)
	C_Timer.NewTicker(1, function() pcall(TrackExtra) end)
end

ns.On("UNIT_HEALTH", function(unit)
	if tracked[unit] then CheckDeath(unit) end
end)
ns.On("UNIT_DIED", function(guid)
	guid = Readable(guid)
	if not ns.IsPlayerGUID(guid) or guid == ns.playerGUID then return end
	local entry = info[guid] or Enemies:Learn(guid)
	if entry and entry.faction and entry.faction == ns.playerFaction then return end
	if entry and (entry.faction or seenAlive[guid]) then ConfirmDeath(guid) end
end)

-- Prune old state once a minute so long sessions stay small.
C_Timer.NewTicker(60, function()
	local now = GetTime()
	for i = #deaths, 1, -1 do
		if now - deaths[i].t > DEATH_KEEP then table.remove(deaths, i) end
	end
	local visible = {}
	for _, guid in pairs(tracked) do visible[guid] = true end
	for guid, entry in pairs(info) do
		if not visible[guid] and now - (entry.seen or 0) > FORGET_AFTER then
			info[guid], seenAlive[guid] = nil, nil
		end
	end
end)
