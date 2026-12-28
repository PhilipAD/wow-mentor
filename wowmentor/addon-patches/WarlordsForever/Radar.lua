-- Radar: who is around. Our own take on what Spy does, built for Forever and for a world PvP guild.
--
-- Detection. The combat log is closed on Forever, so enemies are seen the way Enemies.lua sees them:
-- nameplates (enemy nameplates must be on, ~40 yards), target, focus and mouseover. Visible enemies
-- are rescanned every second; an enemy stays on the list for a while after it was last seen.
--
-- Alerts. A soft radar ping for a new enemy, the raid-warning klaxon and a centre-screen warning for
-- Kill On Sight players and members of Kill On Sight guilds, and a stealth alarm:
--   * when the game shows the cast: Stealth, Prowl, Vanish or Shadowmeld (matched by spell name, so
--     any rank and any client language);
--   * or a Rogue, a Druid or a Night Elf seen with a stealth aura (your stealth detection found them).
--     A nameplate merely disappearing raises nothing: that is usually just range.
--
-- Guild. Kill On Sight is the guild-shared list (KillOnSight.lua). When you spot a Kill On Sight or
-- bounty target, your guild is told where (a small addon message, paced): guildmates in the same zone
-- get it on their radar and hear the alarm. Bounties can be placed from the radar's right-click menu.
--
-- The window. What you see and what you click are separate: the rows you see are plain frames, so the
-- list keeps updating in combat (new enemies, who's in view, targets, tags, the window growing). A click
-- targets through a secure button laid over each row, and secure buttons are frozen in combat: rows
-- that had one when combat started keep their place, enemies who turn up during the fight are listed
-- below them and can be shift- or right-clicked straight away, targeted by click once combat ends.

local _, ns = ...
local Radar = {}
ns.Radar = Radar

local Readable, Guild, Norm = ns.Readable, ns.Guild, ns.Guild.Norm

local SCAN_SECONDS = 1
local STEALTH_TAG = 30        -- seconds a row shows STEALTH
local STEALTH_REALERT = 20
local HOUR = 3600
local PING_GAP = 1.5          -- at most one detection ping per this many seconds
local SHARE_PREFIX = "WLPR"
local SHARE_AGAIN = 120       -- seconds before the same target is reported to the guild again
local SHARE_GAP = 2
local SEEN_AGAIN = 25         -- "share all sightings": an enemy still in view is sent again this often
local SEEN_HEARD = 20         -- ...unless a guildmate reported them this recently (they've got it covered)
local SEEN_QUEUE_MAX = 20
local SEEN_SOUND_YARDS = 120  -- a guildmate's sighting plays the new-enemy sound only this close
local CALLOUT_GAP = 5

local SOUND_REMOTE = SOUNDKIT.READY_CHECK or 8960

-- Alert sounds to pick from (Settings > Radar). The first three are ours (sounds/Radar, synthesised for
-- this addon); the rest are the game's own.
local SOUND_DIR = "Interface\\AddOns\\WarlordsForever\\sounds\\Radar\\"
local SOUNDS = {
	contact = { "Warlords - contact blip", file = "contact.mp3" },
	stealth = { "Warlords - stealth sweep", file = "stealth.mp3" },
	kos = { "Warlords - Kill On Sight alarm", file = "kos.mp3" },
	raidwarning = { "Game - raid warning", kit = SOUNDKIT.RAID_WARNING or 8959 },
	bosswhisper = { "Game - boss whisper", kit = SOUNDKIT.UI_RAID_BOSS_WHISPER_WARNING or 37666 },
	readycheck = { "Game - ready check", kit = SOUNDKIT.READY_CHECK or 8960 },
	alarmclock = { "Game - alarm clock", kit = SOUNDKIT.ALARM_CLOCK_WARNING_3 or 12889 },
	ping = { "Game - map ping (quiet)", kit = SOUNDKIT.MAP_PING or 3175 },
}
local SOUND_ORDER = { "contact", "stealth", "kos", "raidwarning", "bosswhisper", "readycheck", "alarmclock", "ping" }
Radar.SOUNDS, Radar.SOUND_ORDER = SOUNDS, SOUND_ORDER

local function PlayAlert(key, fallback)
	if key == "none" then return end -- a sound switched off in its dropdown
	local snd = SOUNDS[key] or SOUNDS[fallback]
	if not snd then return end
	if snd.file then
		ns.PlayFile(SOUND_DIR .. snd.file)
	else
		PlaySound(snd.kit, "Master")
	end
end

local STEALTH_IDS = { 1784, 1785, 1786, 1787, 5215, 6783, 9913, 1856, 1857, 20580 }
local STEALTH_CLASSES = { ROGUE = true, DRUID = true }

local entries = {}  -- key (Norm(name)) -> { key, name, guid, class, level, guild, guildRank, race, raceName, pvpRank, title, first, last, visible, remote, zone, sub, stealthAt, alerted, tgt, tgtAt, tgtAlertAt }
local plates = {}   -- nameplate unit -> { key, guid, at, lo, hi } (stealth classes: last distance reading)
local ignored       -- ns.db.radarIgnore
local active, pausedWhy = false, nil
local lastPing, pendingNew = 0, 0
local diedAt, loadingAt = {}, 0 -- guid -> GetTime() of a death; last loading screen

local function S() return ns.db.settings end

-- ---------------------------------------------------------------------------
-- Where the radar runs
-- ---------------------------------------------------------------------------

local function ZoneState()
	if not S().radar then return false, "switched off" end
	local inInstance, kind = IsInInstance()
	if inInstance and (kind == "party" or kind == "raid" or kind == "scenario") then return false, "in a dungeon" end
	if (kind == "pvp" or kind == "arena") and not S().radarInBattlegrounds then return false, "in a battleground" end
	local pvpType = C_PvP and C_PvP.GetZonePVPInfo and Readable(C_PvP.GetZonePVPInfo())
	if pvpType == "sanctuary" then return false, "sanctuary" end
	if S().radarOnlyFlagged and Readable(UnitIsPVP("player")) == false then return false, "not PvP flagged" end
	return true
end

function Radar:IsActive() return active end

local function NameplatesOn()
	if not (C_CVar and C_CVar.GetCVarBool) then return nil end
	local ok, v = pcall(C_CVar.GetCVarBool, "nameplateShowEnemies")
	return ok and Readable(v) or nil
end

-- How far away nameplates are drawn decides how early the radar sees anyone: without the combat log
-- a player without a nameplate is invisible to addons. Classic-style clients draw them out to only
-- ~20 yards by default, so we raise the nameplateMaxDistance CVar to the most the client allows (and
-- put the old value back when the setting is switched off). Guild markers sit on nameplates too, so
-- the range is raised while the radar or the guild markers are on. CVars can't be changed in combat.
local PLATE_CVAR = "nameplateMaxDistance"
local plateRangePending = false

local function GetPlateRange()
	if not (C_CVar and C_CVar.GetCVar) then return nil end
	local ok, v = pcall(C_CVar.GetCVar, PLATE_CVAR)
	return ok and tonumber(Readable(v)) or nil
end

local function SetPlateRange(v)
	if not (C_CVar and C_CVar.SetCVar) then return end
	pcall(C_CVar.SetCVar, PLATE_CVAR, tostring(v))
end

local function ApplyPlateRange()
	if InCombatLockdown() then
		plateRangePending = true
		return
	end
	plateRangePending = false
	local cur = GetPlateRange()
	if not cur then return end
	if (S().radar or S().guildIcons) and S().radarPlateRange then
		if not ns.db.plateRangeBefore then ns.db.plateRangeBefore = cur end
		for _, want in ipairs({ 60, 41 }) do -- the client clamps or refuses what it doesn't allow
			if cur >= want then break end
			SetPlateRange(want)
			cur = GetPlateRange() or cur
		end
	elseif ns.db.plateRangeBefore then
		SetPlateRange(ns.db.plateRangeBefore)
		ns.db.plateRangeBefore = nil
	end
	-- WoWMentor: two more settings with the same switch (old values put back when it is off):
	--   nameplatePlayerMaxDistance: players have their own nameplate distance limit on Forever, raised like the one above;
	--   nameplateShowOffscreen: keeps the nameplate of anyone fighting you or your group while you look away, so the radar
	--   keeps them "in view" and keeps their distance live (the game gives no nameplate to an idle player behind the camera).
	if not (C_CVar and C_CVar.GetCVar and C_CVar.SetCVar) then return end
	local on = (S().radar or S().guildIcons) and S().radarPlateRange
	ns.db.plateExtraBefore = ns.db.plateExtraBefore or {}
	local before = ns.db.plateExtraBefore
	-- nameplateMaxVerticalDistance(AtMaxRange) 0: Forever 1.60.1 beta 5 hides plates of non-target units far above or below you
	--   (Blizzard's notes: "a value of 0 disables the check"), so enemies on ledges, hills and bridges get plates again;
	-- nameplateTargetBehindMaxDistance: how far your target's plate stays while they are behind the camera (default 0.1).
	-- A setting this client doesn't have reads as nil and is skipped.
	for _, c in ipairs({ { "nameplatePlayerMaxDistance", 60, true }, { "nameplateShowOffscreen", 1 },
		{ "nameplateMaxVerticalDistance", 0 }, { "nameplateMaxVerticalDistanceAtMaxRange", 0 },
		{ "nameplateTargetBehindMaxDistance", 60, true } }) do
		local name, want, atLeast = c[1], c[2], c[3]
		local ok, v = pcall(C_CVar.GetCVar, name)
		local cur = ok and tonumber(Readable(v))
		if cur then
			if on then
				if (atLeast and cur < want) or (not atLeast and cur ~= want) then
					if before[name] == nil then before[name] = cur end
					pcall(C_CVar.SetCVar, name, tostring(want))
				end
			elseif before[name] ~= nil then
				pcall(C_CVar.SetCVar, name, tostring(before[name]))
				before[name] = nil
			end
		end
	end
end

function Radar:PlateRange() return GetPlateRange() end
function Radar:ApplyPlateRange() ApplyPlateRange() end

-- ---------------------------------------------------------------------------
-- Entries
-- ---------------------------------------------------------------------------

local function Linger() return S().radarLinger or 30 end

local function InNearby(e, now)
	return e.visible or (now - (e.last or 0)) <= Linger()
end

local function Flags(e)
	local kos = ns.KOS:Check(e.name, e.guild)
	local bounty = ns.Bounties:Check(e.name, e.guild)
	local healer = e.guid and ns.Healers:IsHealer(e.guid)
	return kos, bounty, healer
end

--- When a Kill On Sight entry was last seen (time()), for the Kill On Sight page.
function Radar:LastSeen(kosEntry)
	local seen = ns.db.kosSeen
	return seen and seen[ns.KOS.Id(kosEntry.kind, kosEntry.name)]
end

local function NoteKosSeen(kos)
	if kos then ns.db.kosSeen[ns.KOS.Id(kos.kind, kos.name)] = time() end
end

function Radar:IsIgnored(name)
	return name and ignored and ignored[Norm(name)] or false
end

function Radar:ToggleIgnore(name)
	local key = Norm(name)
	if not key then return end
	if ignored[key] then
		ignored[key] = nil
		ns.Print("%s is no longer ignored by the radar.", name)
	else
		ignored[key] = true
		entries[key] = nil
		ns.Print("%s is ignored by the radar (no alerts, not listed). Undo with /wl radar unignore %s", name, name)
	end
	Radar:Refresh(true)
end

-- ---------------------------------------------------------------------------
-- Alerts
-- ---------------------------------------------------------------------------

local Share -- below
local QueueSeen -- below

local function Ping()
	if not S().radarSound or GetTime() - lastPing < PING_GAP then return end
	lastPing = GetTime()
	PlayAlert(S().radarSoundNew, "contact")
end

-- Kill On Sight alarm: when a whole Kill On Sight guild shows up at once, one klaxon and a few
-- warnings, not one per member stacked on top of each other.
local KOS_ALARM_GAP = 3
local KOS_LINES = 3 -- chat lines per burst; the rest are summed up in one line
local lastKosAlarm, kosWarnsInGap = -math.huge, 0
local kosLines, kosLinesAt, kosMore = 0, -math.huge, 0
local function KosAlarm(text)
	local now = GetTime()
	if now - lastKosAlarm >= KOS_ALARM_GAP then
		lastKosAlarm, kosWarnsInGap = now, 0
		PlayAlert(S().radarSoundKos, "kos")
	end
	if kosWarnsInGap < 2 then
		kosWarnsInGap = kosWarnsInGap + 1
		ns.Warn(text, 0.86, 0.2, 0.23)
	end
end

local function KosLine(fmt, ...)
	local now = GetTime()
	if now - kosLinesAt >= KOS_ALARM_GAP then kosLines, kosLinesAt = 0, now end
	if kosLines < KOS_LINES then
		kosLines = kosLines + 1
		ns.Print(fmt, ...)
		return
	end
	kosMore = kosMore + 1
	if kosMore == 1 then
		C_Timer.After(KOS_ALARM_GAP, function()
			if kosMore > 0 then
				ns.Print("|cffdc333bKill On Sight|r +%d more nearby - see the radar.", kosMore)
				kosMore = 0
			end
		end)
	end
end

local function ClassText(e)
	local bits = {}
	if e.level then bits[#bits + 1] = e.level > 0 and tostring(e.level) or "??" end
	if e.class then bits[#bits + 1] = LOCALIZED_CLASS_NAMES_MALE[e.class] or e.class end
	return table.concat(bits, " ")
end

-- A new enemy came into the nearby list.
local function Detected(e)
	local kos, bounty = Flags(e)
	if kos then
		NoteKosSeen(kos)
		if S().radarKosAlarm then
			KosAlarm(("Kill On Sight: %s%s"):format(e.name, kos.kind == "guild" and (" <" .. kos.name .. ">") or
				(kos.reason and (" - " .. kos.reason) or "")))
		end
		KosLine("|cffdc333bKill On Sight|r %s %s%s", ns.ClassColorName(e.name, e.class), ClassText(e),
			e.guild and (" <" .. e.guild .. ">") or "")
		Share(e, "kos")
	elseif bounty then
		Share(e, "bounty") -- Bounties.lua already warns about the target itself
	else
		Ping()
	end
	if S().radarAutoShow then Radar:Show(true) end
end

local function Stealthed(e, how)
	local now = GetTime()
	local again = e.stealthAt and now - e.stealthAt < STEALTH_REALERT
	e.stealthAt = now
	if again or not S().radarStealth or Radar:IsIgnored(e.name) then return end
	ns.Warn(("Stealth: %s %s"):format(e.name, how), 0.75, 0.45, 1)
	PlayAlert(S().radarSoundStealth, "stealth")
	ns.Print("|cffbf73ffstealth|r %s (%s) %s", ns.ClassColorName(e.name, e.class), ClassText(e), how)
	Radar:Refresh()
end

-- ---------------------------------------------------------------------------
-- Who each enemy is targeting
-- ---------------------------------------------------------------------------
-- An enemy we can see through a unit token (nameplate, target, focus, mouseover) has a "<unit>target"
-- token: whoever they have targeted. Checked when the game says their target changed (UNIT_TARGET)
-- and on every scan. e.tgt = { me, group, guild, name, class, friend } or nil (no player target); an
-- answer the game hides leaves it as it was, and one not confirmed for TARGET_STALE seconds lapses.

local TARGET_STALE = 3
local TARGET_REALERT = 8      -- the same enemy targeting you again: alert again only after this long
local TARGET_ALARM_GAP = 3    -- several enemies targeting you at once: one sound and two warnings per gap

local function Watching() return S().radarTargetAlert or S().radarShowTargets end

--- Who `unit` (an enemy) has targeted: a table, false for nobody / not a player, nil when hidden.
local function ReadTarget(unit)
	local tu = unit .. "target"
	local exists = Readable(UnitExists(tu))
	if exists == nil then return nil end
	if not exists then return false end
	local me = Readable(UnitIsUnit(tu, "player"))
	if me == nil then return nil end
	if me then return { me = true } end
	if Readable(UnitIsPlayer(tu)) ~= true then return false end -- a pet or NPC
	local friend = Readable(UnitIsFriend("player", tu))
	if friend ~= true then return false end -- one of their own (healing / buffing)
	local group = (Readable(UnitInRaid(tu)) and true) or (Readable(UnitInParty(tu)) and true) or false
	local guild = ns.GuildMarks and ns.GuildMarks.IsGuildMember and ns.GuildMarks.IsGuildMember(tu) or false
	local name = ns.UnitFullName(tu)
	if not name then return nil end
	local _, class = UnitClass(tu)
	return { name = name, class = Readable(class), group = group, guild = guild, raid = IsInRaid() }
end

local lastTargetAlarm, targetWarnsInGap = -math.huge, 0
local function TargetAlarm(e)
	local now = GetTime()
	if e.tgtAlertAt and now - e.tgtAlertAt < TARGET_REALERT then return end
	e.tgtAlertAt = now
	if now - lastTargetAlarm >= TARGET_ALARM_GAP then
		lastTargetAlarm, targetWarnsInGap = now, 0
		PlayAlert(S().radarSoundTarget, "bosswhisper")
	end
	if S().radarTargetWarn and targetWarnsInGap < 2 then
		targetWarnsInGap = targetWarnsInGap + 1
		ns.Warn(("%s (%s) is targeting you!"):format(e.name, ClassText(e)), 1, 0.45, 0.1)
	end
end

local function SameTarget(a, b)
	if not a or not b then return a == b end
	return a.me == b.me and a.name == b.name and a.group == b.group and a.guild == b.guild
end

--- Read and store what an enemy (entry e, seen as `unit`) is targeting; alert when it's you.
local function UpdateTarget(e, unit)
	if not e or not Watching() then return end
	local t = ReadTarget(unit)
	if t == nil then return end -- hidden by the game: keep what we had
	t = t or nil
	local was = e.tgt
	e.tgt, e.tgtAt = t, GetTime()
	if t and t.me and not (was and was.me) and S().radarTargetAlert and not e.dead and not Radar:IsIgnored(e.name) then
		TargetAlarm(e)
	end
	if not SameTarget(was, t) then
		-- the order changes when someone starts or stops targeting you
		Radar:Refresh(((was and was.me) or (t and t.me)) and true or nil)
	end
end

--- e.tgt if it's still current.
local function TargetOf(e, now)
	if e.tgt and now - (e.tgtAt or 0) <= TARGET_STALE and e.visible then return e.tgt end
end

local ME_C, GUILD_C, PARTY_C, RAID_C = { 1, 0.25, 0.2 }, { 0.25, 1, 0.25 }, { 0.67, 0.67, 1 }, { 1, 0.5, 0 }

--- "YOU", or the friendly player's name with (guild / party / raid) and its colour: guild green,
--- group party blue or raid orange, anyone else in their class colour.
local function TargetLabel(t)
	if t.me then return "YOU", ME_C end
	local bits = {}
	if t.guild then bits[#bits + 1] = "guild" end
	if t.group then bits[#bits + 1] = t.raid and "raid" or "party" end
	local short = Ambiguate and Ambiguate(t.name, "short") or t.name
	local text = #bits > 0 and (short .. " (" .. table.concat(bits, ", ") .. ")") or short
	if t.guild then return text, GUILD_C end
	if t.group then return text, t.raid and RAID_C or PARTY_C end
	local c = t.class and RAID_CLASS_COLORS[t.class]
	return text, c and { c.r, c.g, c.b } or { 0.85, 0.85, 0.85 }
end

-- ---------------------------------------------------------------------------
-- Seeing enemies
-- ---------------------------------------------------------------------------

local function Upsert(guid, info, visible, dead)
	if not info or not info.name then return nil end
	local key = Norm(info.name)
	if not key or ignored[key] then return nil end
	local now = GetTime()
	local e = entries[key]
	local fresh = not e or not InNearby(e, now)
	-- listed only from a guildmate's sighting so far: now that you see them yourself, alert
	local nowMine = e and not fresh and e.remote and not e.visible and visible
	if not e then
		e = { key = key, first = now }
		entries[key] = e
	elseif fresh then
		e.first = now
		e.dismissed = nil -- left and came back: list them again
	end
	e.name, e.guid = info.name, guid or e.guid
	e.class, e.race, e.guild = info.class or e.class, info.race or e.race, info.guild or e.guild
	e.raceName, e.guildRank = info.raceName or e.raceName, info.guildRank or e.guildRank
	e.pvpRank, e.title = info.pvpRank or e.pvpRank, info.title or e.title
	if type(info.level) == "number" and info.level ~= 0 then e.level = info.level end
	e.last, e.visible = now, visible
	if dead ~= nil then e.dead = dead end
	if visible then e.remote, e.remoteDist = nil, nil end
	e.zone = Readable(GetZoneText()) or e.zone
	e.sub = Readable(GetSubZoneText()) or e.sub
	if fresh then
		e.flashAt = now
		if not e.dead then Detected(e) end
		Radar:Refresh(true)
	elseif nowMine and not e.dead then
		e.flashAt = now
		Detected(e)
		Radar:Refresh(true)
	end
	return e
end

local stealthDebug = false
function Radar:ToggleStealthDebug()
	stealthDebug = not stealthDebug
	ns.Print("stealth debug %s.", stealthDebug and "on" or "off")
end

local function Debug(key, fmt, ...)
	if stealthDebug then ns.Print("|cffbf73ffstealth debug|r %s: " .. fmt, key or "?", ...) end
end

-- ---------------------------------------------------------------------------
-- Stealth
-- ---------------------------------------------------------------------------
-- Only real signs, as Spy does - never a nameplate merely disappearing (that is usually just range):
--   * the cast: Stealth, Prowl, Vanish or Shadowmeld (UNIT_SPELLCAST_SUCCEEDED, matched by name);
--   * spotting them in stealth: a Rogue, Druid or Night Elf whose nameplate shows a stealth aura
--     (your stealth detection picked them up). Auras can only be read when the game shows them,
--     mostly out of combat.

local stealthNames
local function StealthName(name)
	if not stealthNames then
		stealthNames = {}
		for _, id in ipairs(STEALTH_IDS) do
			local n = C_Spell and C_Spell.GetSpellName and Readable(C_Spell.GetSpellName(id))
			if n then stealthNames[n] = true end
		end
	end
	return name and stealthNames[name]
end

local function AurasHidden()
	if C_Secrets and C_Secrets.ShouldAurasBeSecret then
		local ok, v = pcall(C_Secrets.ShouldAurasBeSecret)
		if not ok or Readable(v) ~= false then return true end
	end
	return ns.IsRestricted("Combat") or ns.IsRestricted("PvPMatch")
end

-- The stealth aura on a unit, by name, or nil.
local function StealthAura(unit)
	if AurasHidden() or not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return nil end
	for i = 1, 40 do
		local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, i, "HELPFUL")
		aura = ok and ns.ReadableTable(aura)
		if not aura then return nil end
		local name = Readable(aura.name)
		if StealthName(name) then return name end
	end
end

local stealthSeen = {} -- guid -> GetTime() we last checked them for a stealth aura
local function CheckStealthed(e, unit, guid)
	if not e or e.dead then return end
	local now = GetTime()
	if stealthSeen[guid] and now - stealthSeen[guid] < 2 then return end
	stealthSeen[guid] = now
	local aura = StealthAura(unit)
	if aura then
		Debug(e.key, "seen with %s", aura)
		Stealthed(e, ("spotted in %s"):format(aura))
	end
end

-- WoWMentor: how far away a unit is, in yards (a number), or a string like "30+" when only a floor is known. WoW Feed's estimate
-- (nameplate size checked against the game's range checks) when it is loaded, else the game's own range checks alone.
local function Yards(unit)
	local feed = WoWFeedUI and WoWFeedUI.rangeNow
	if feed then
		local ok, r = pcall(feed, unit)
		if ok and type(r) == "table" then
			if r.live and type(r.d) == "number" then return math.floor(r.d + 0.5) end
			if type(r.hi) == "number" then return math.floor(((r.lo or 0) + r.hi) / 2 + 0.5) end
			if type(r.lo) == "number" and r.lo > 0 then return math.floor(r.lo) .. "+" end
		end
		return nil
	end
	if not CheckInteractDistance then return nil end
	for _, c in ipairs({ { 3, 10 }, { 2, 11 }, { 4, 28 } }) do
		local ok, v = pcall(CheckInteractDistance, unit, c[1])
		v = ok and Readable(v)
		if v == true or v == 1 then return c[2] end
	end
	return "28+"
end

local function Scan()
	if not active then return end
	local now = GetTime()
	local seenNow = {}
	for unit, guid in pairs(ns.Enemies:Tracked()) do
		if Readable(UnitGUID(unit)) == guid then
			local info = ns.Enemies:Get(guid)
			local isPlate = unit:find("^nameplate") ~= nil
			if info and info.name then
				local e = Upsert(guid, info, true, Readable(UnitIsDeadOrGhost(unit)) == true)
				if e then
					-- several tokens can show one enemy: a plain number (a real reading) beats a "30+" floor
					local d = Yards(unit)
					if d ~= nil and (not seenNow[e.key] or type(e.dist) ~= "number") then e.dist = d end
					seenNow[e.key] = true
					UpdateTarget(e, unit)
				end
				if isPlate and (STEALTH_CLASSES[info.class] or info.race == "NightElf") then
					local p = plates[unit]
					if not p or p.guid ~= guid then
						p = { guid = guid, key = Norm(info.name) }
						plates[unit] = p
					end
					CheckStealthed(entries[p.key], unit, guid)
				end
			end
		end
	end
	if QueueSeen then
		for key in pairs(seenNow) do QueueSeen(entries[key]) end
	end
	local changed = false
	for key, e in pairs(entries) do
		if e.visible and not seenNow[key] then
			e.visible = false
			changed = true
		end
		if now - (e.last or 0) > HOUR then entries[key] = nil end
	end
	for guid, t in pairs(diedAt) do
		if now - t > 10 then diedAt[guid] = nil end
	end
	Radar:Refresh(changed)
end

ns.Listen("ENEMY_SEEN", function(unit, guid, info)
	if active and Readable(UnitGUID(unit)) == guid then Upsert(guid, info, true, Readable(UnitIsDeadOrGhost(unit)) == true) end
end)

-- an enemy we can see changed target: check at once (the alert can't wait for the next scan)
ns.On("UNIT_TARGET", function(unit)
	if not active or not ns.db or not unit or not Watching() then return end
	local guid = ns.Enemies:Tracked()[unit]
	if not guid or Readable(UnitGUID(unit)) ~= guid then return end
	local info = ns.Enemies:Get(guid)
	local key = info and info.name and Norm(info.name)
	local e = key and entries[key]
	if e and e.visible then UpdateTarget(e, unit) end
end)

ns.On("UNIT_DIED", function(guid)
	guid = Readable(guid)
	if guid then diedAt[guid] = GetTime() end
end)
ns.On("LOADING_SCREEN_ENABLED", function() loadingAt = GetTime(); wipe(plates) end)
ns.On("PLAYER_LEAVING_WORLD", function() loadingAt = GetTime(); wipe(plates) end)

-- Far sightings from the combat log FILE (added 12 Dec 2026). The game writes every player it has loaded into its combat log file,
-- far past the 60-yard nameplate cap, but addons may not read the combat log. radarwatch (a small helper on this Mac) reads the
-- file and puts what it finds into the TOC of the data-only addon WLRadarFeed; the game re-reads TOC metadata while it runs.
-- Rows read "via combat log", with the distance when the log carried both positions.
local feedStamp, feedLoaded
local function ReadFeed()
	if not active then return end
	if not feedLoaded then             -- load the file-less feed addon once, so its metadata is readable however the client treats unloaded addons
		feedLoaded = true
		pcall((C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn, "WLRadarFeed")
	end
	local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
	local ok, v = pcall(get, "WLRadarFeed", "X-Radar")
	if not ok or type(v) ~= "string" then return end
	local stamp, lag, flags, body = v:match("^(%d+)|([^|]*)|([^|]*)|(.*)$")
	stamp = tonumber(stamp)
	if not stamp or stamp == feedStamp or math.abs(time() - stamp) > 30 then return end
	feedStamp = stamp
	Radar.feedLag = tonumber(lag)
	Radar.feedNoPump = flags:find("nopump") ~= nil
	for rec in body:gmatch("[^;]+") do
		local guid, name, dist, age = strsplit(",", rec)
		age, dist = tonumber(age) or 99, tonumber(dist)
		if guid and guid:find("^Player%-") and guid ~= ns.playerGUID and age <= 20 and not ns.Enemies:UnitFor(guid) then
			local entry = ns.Enemies:Learn(guid)
			if not (entry and entry.name) then
				local short = name and name:match("^([^%-]+)")
				entry = short and { name = short } or nil
			end
			if entry and not (entry.faction and entry.faction == ns.playerFaction) then
				local e = Upsert(guid, entry, false)
				if e and not e.visible then
					e.remote = "combat log"
					e.remoteDist = (dist and dist >= 0) and dist or nil
					e.last = GetTime() - age
				end
			end
		end
	end
end
C_Timer.NewTicker(1, function() pcall(ReadFeed) end)

-- Outside raids the game holds combat log lines back and writes them in batches, sometimes minutes late. Turning logging off and
-- on again makes it write what it holds. Only while logging is already on and outside instances, at most every 6 seconds (the
-- game allows 5 switches per 10 seconds); if the game refuses the switch back on, it is retried until logging is on again.
-- Off with: /run WarlordsForeverDB.settings.radarLogPump = false. radarwatch also stops it ("nopump") if switching ever starts
-- a new log file each time.
local pumpAt, pumpRestore = 0, false
local function Pump()
	if pumpRestore then
		if LoggingCombat() then pumpRestore = false else pcall(LoggingCombat, true) end
		return
	end
	if not active or S().radarLogPump == false or Radar.feedNoPump or not LoggingCombat or not LoggingCombat() then return end
	if IsInInstance() then return end
	if GetTime() - pumpAt < 6 then return end
	pumpAt = GetTime()
	pcall(LoggingCombat, false)
	pcall(LoggingCombat, true)
	if not LoggingCombat() then pumpRestore = true end
end
C_Timer.NewTicker(1, function() pcall(Pump) end)

-- Heard, not seen (added 12 Dec 2026): an enemy player who says, yells or emotes near you. A yell carries far beyond nameplate
-- range, and the chat line carries the speaker's id, so he can be named and listed before he is in sight. Enemy = the other faction
-- by race; for a race on both sides (Skyborne), a language you do not speak.
local myLangs
local function KnownLanguage(lang)
	if not myLangs then
		myLangs = {}
		local n = (GetNumLanguages and GetNumLanguages()) or 0
		for i = 1, n do local l = GetLanguageByIndex(i); if type(l) == "string" then myLangs[l] = true end end
	end
	return myLangs[lang] and true or false
end
local HEARD = { CHAT_MSG_SAY = "heard nearby", CHAT_MSG_YELL = "heard yelling", CHAT_MSG_EMOTE = "heard nearby", CHAT_MSG_TEXT_EMOTE = "heard nearby" }
for ev, how in pairs(HEARD) do
	ns.On(ev, function(_, _, lang, _, _, _, _, _, _, _, _, guid)
		if not active then return end
		pcall(function()
			guid = Readable(guid)
			if not guid or guid == ns.playerGUID or not ns.IsPlayerGUID(guid) then return end
			local entry = ns.Enemies:Learn(guid)
			if not entry or not entry.name then return end
			local enemy
			if entry.faction then enemy = entry.faction ~= ns.playerFaction
			else
				lang = Readable(lang)
				enemy = type(lang) == "string" and lang ~= "" and not KnownLanguage(lang)
			end
			if not enemy then return end
			if ns.Enemies:UnitFor(guid) then return end          -- already in sight: the normal scan has him
			local e = Upsert(guid, entry, false)
			if e and not e.visible then e.remote = how; e.last = GetTime() end
		end)
	end)
end

-- On Forever a rogue's nameplate goes *before* his Stealth / Vanish cast reaches us, so the cast
-- arrives on a nameplate token that no longer points at anyone. Who was on each plate is kept for
-- GONE_WINDOW seconds so the cast can still be put to its caster (as Spy's Forever port does).
-- A plate disappearing on its own raises nothing.
local GONE_WINDOW = 1.5
local gone = {}         -- nameplate unit -> { guid, key, at }

ns.On("NAME_PLATE_UNIT_ADDED", function(unit)
	if type(unit) ~= "string" then return end
	gone[unit] = nil
	-- a stealthed enemy your stealth detection just picked up: look straight away
	if not active then return end
	local guid = Readable(UnitGUID(unit))
	local info = guid and ns.Enemies:Get(guid)
	if info and info.name and (STEALTH_CLASSES[info.class] or info.race == "NightElf") then
		CheckStealthed(entries[Norm(info.name)], unit, guid)
	end
end)

ns.On("NAME_PLATE_UNIT_REMOVED", function(unit)
	local p = plates[unit]
	plates[unit] = nil
	if type(unit) ~= "string" then return end
	local guid = p and p.guid or ns.Enemies:Tracked()[unit]
	local info = guid and not p and ns.Enemies:Get(guid)
	local key = p and p.key or (info and info.name and Norm(info.name))
	gone[unit] = key and { guid = guid, key = key, at = GetTime() } or nil
end)

ns.On("UNIT_SPELLCAST_SUCCEEDED", function(unit, _, spellID)
	if not active or type(unit) ~= "string" then return end
	if not (unit == "target" or unit == "focus" or unit == "mouseover" or unit:find("^nameplate")) then return end
	-- whose cast: the unit's own, or whoever was on a nameplate that has just gone (see GONE_WINDOW)
	local key
	local guid = Readable(UnitGUID(unit))
	if guid then
		local info = ns.Enemies:Get(guid)
		key = info and info.name and Norm(info.name)
	else
		local g = gone[unit]
		if g and GetTime() - g.at <= GONE_WINDOW then key = g.key end
	end
	spellID = Readable(spellID)
	if type(spellID) ~= "number" then
		if stealthDebug and key then Debug(key, "cast something; the game hides which spell") end
		return
	end
	local name = C_Spell and C_Spell.GetSpellName and Readable(C_Spell.GetSpellName(spellID))
	if not StealthName(name) then return end
	local e = key and entries[key]
	if e then
		if stealthDebug then Debug(key, "STEALTH: cast %s%s", name, guid and "" or " (after the plate went)") end
		Stealthed(e, "used " .. name)
	elseif stealthDebug then
		ns.Print("|cffbf73ffstealth debug|r %s cast on %s, caster unknown", name, unit)
	end
end)

-- ---------------------------------------------------------------------------
-- Guild sightings
-- ---------------------------------------------------------------------------

local sharedAt, lastShare = {}, 0
local heardAt = {}           -- key -> GetTime() a guildmate last reported them
local remoteAlertAt = {}     -- key -> GetTime() we last announced a guildmate's Kill On Sight / bounty report
local REMOTE_ALERT_AGAIN = 60
local seenQueue = {}         -- keys waiting to go out ("share all sightings")

local function Clean(s) return (tostring(s or ""):gsub("[~|;,]", "")) end

local function CanShare()
	return S().radarShare and active and Guild:InGuild() and not ns.IsRestricted("PvPMatch") and not ns.InBattleground()
end

--- Where you are in world yards, when the game lets addons read it (open world).
local function MyPosition()
	if not UnitPosition then return nil end
	local ok, y, x = pcall(UnitPosition, "player")
	y, x = ok and Readable(y), ok and Readable(x)
	if type(x) == "number" and type(y) == "number" then return math.floor(x + 0.5), math.floor(y + 0.5) end
end

function Share(e, kind)
	if not CanShare() then return end
	local now = GetTime()
	if (sharedAt[e.key] and now - sharedAt[e.key] < SHARE_AGAIN) or now - lastShare < SHARE_GAP then return end
	-- a guildmate just reported them: the guild already knows (stops 40 people sending the same target)
	if heardAt[e.key] and now - heardAt[e.key] < SEEN_HEARD then return end
	sharedAt[e.key], lastShare = now, now
	local msg = table.concat({ "1", kind, Clean(e.name), Clean(e.class), tostring(e.level or ""), Clean(e.guild),
		Clean(e.zone), Clean(e.sub) }, "~")
	C_ChatInfo.SendAddonMessage(SHARE_PREFIX, msg:sub(1, 250), "GUILD")
end

--- "Share all sightings": every enemy you see goes to guildmates, a few per message, paced. Kill On
--- Sight and bounty targets already go out on their own (above).
QueueSeen = function(e)
	if not e or not e.visible or e.remote or not S().radarShareAll or not CanShare() then return end
	local now = GetTime()
	if sharedAt[e.key] and now - sharedAt[e.key] < SEEN_AGAIN then return end
	if heardAt[e.key] and now - heardAt[e.key] < SEEN_HEARD then return end
	local kos, bounty = Flags(e)
	if kos or bounty then return end
	for _, key in ipairs(seenQueue) do if key == e.key then return end end
	if #seenQueue >= SEEN_QUEUE_MAX then table.remove(seenQueue, 1) end
	seenQueue[#seenQueue + 1] = e.key
end

local function FlushSeen()
	if #seenQueue == 0 then return end
	if not CanShare() or not S().radarShareAll then
		wipe(seenQueue)
		return
	end
	local now = GetTime()
	if now - lastShare < SHARE_GAP then return end
	local x, y = MyPosition()
	local zone, sub = Readable(GetZoneText()), Readable(GetSubZoneText())
	local head = table.concat({ "2", x or "", y or "", Clean(zone), Clean(sub) }, "~") .. "~"
	local recs, len = {}, #head
	while #seenQueue > 0 do
		local e = entries[seenQueue[1]]
		if e and e.visible then
			local rec = table.concat({ Clean(e.name), Clean(e.class), tostring(e.level or ""), Clean(e.guild) }, ",")
			if len + #rec + 1 > 250 then break end
			recs[#recs + 1], len = rec, len + #rec + 1
			sharedAt[e.key] = now
		end
		table.remove(seenQueue, 1)
	end
	if #recs == 0 then return end
	lastShare = now
	C_ChatInfo.SendAddonMessage(SHARE_PREFIX, head .. table.concat(recs, ";"), "GUILD")
end
C_Timer.NewTicker(SHARE_GAP, FlushSeen)

--- A guildmate's ordinary sighting ("share all sightings"): listed as "via <name>" when they are in
--- your zone and within the range you set; the new-enemy sound only when it's close by.
local function ReceiveSeen(text, who)
	if not S().radarUseShared or not active then return end
	local _, sx, sy, zone, sub, body = strsplit("~", text, 6)
	if not body or zone == "" or zone ~= Readable(GetZoneText()) then return end
	local dist
	local mx, my = MyPosition()
	sx, sy = tonumber(sx), tonumber(sy)
	if mx and sx and sy then
		dist = math.floor(math.sqrt((mx - sx) ^ 2 + (my - sy) ^ 2) + 0.5)
		if dist > (S().radarShareRange or 300) then return end
	end
	local now, alerted, added = GetTime(), false, false
	for rec in body:gmatch("[^;]+") do
		local name, class, level, guild = strsplit(",", rec)
		if name and name ~= "" and not Radar:IsIgnored(name) and not Guild.SameName(name, Guild:Me()) then
			local key = Norm(name)
			heardAt[key] = now
			local e = entries[key]
			if not (e and e.visible) then
				local fresh = not e or not InNearby(e, now)
				if not e then
					e = { key = key, first = now, name = name }
					entries[key] = e
				elseif fresh then
					e.first, e.dismissed = now, nil
				end
				e.class = class ~= "" and class or e.class
				e.level = tonumber(level) or e.level
				e.guild = guild ~= "" and guild or e.guild
				e.zone, e.sub = zone, sub
				e.last, e.remote, e.remoteDist = now, who, dist
				if fresh then
					e.flashAt = now
					added = true
					local kos = ns.KOS:Check(e.name, e.guild)
					if kos and S().radarKosAlarm and not alerted then
						NoteKosSeen(kos)
						alerted = true
						KosAlarm(("Kill On Sight: %s - spotted by %s%s"):format(name, who, dist and (" " .. dist .. " yd away") or ""))
					elseif dist and dist <= SEEN_SOUND_YARDS then
						Ping()
					end
				end
			end
		end
	end
	if added then
		if S().radarAutoShow then Radar:Show(true) end
		Radar:Refresh(true)
	end
end

ns.On("CHAT_MSG_ADDON", function(prefix, text, channel, sender)
	if Readable(prefix) ~= SHARE_PREFIX or Readable(channel) ~= "GUILD" or not S().radarShare then return end
	text, sender = Readable(text), Readable(sender)
	if not text or not sender or Guild.SameName(sender, Guild:Me()) or Guild:RankOf(sender) == nil then return end
	local who = Ambiguate and Ambiguate(sender, "short") or sender
	if text:sub(1, 2) == "2~" then
		ReceiveSeen(text, who)
		return
	end
	local v, kind, name, class, level, guild, zone, sub = strsplit("~", text)
	if v ~= "1" or not name or name == "" or Radar:IsIgnored(name) then return end
	local key = Norm(name)
	local now = GetTime()
	heardAt[key] = now
	guild = guild ~= "" and guild or nil
	local kos = ns.KOS:Check(name, guild)
	local bounty = ns.Bounties:Check(name, guild)
	if not kos and not bounty then return end -- only what our own lists still want
	NoteKosSeen(kos)
	-- several guildmates reporting the same target: tell once a minute
	local announce = not (remoteAlertAt[key] and now - remoteAlertAt[key] < REMOTE_ALERT_AGAIN)
	if announce then remoteAlertAt[key] = now end
	local here = zone ~= "" and zone == Readable(GetZoneText())
	local where = (sub ~= "" and sub ~= zone) and (sub .. ", " .. zone) or zone
	if announce then
		ns.Print("|cffdc333b%s|r %s spotted by %s in %s", kos and "Kill On Sight" or "Bounty target",
			ns.ClassColorName(name, class ~= "" and class or nil), who, where ~= "" and where or "?")
	end
	if not here or not active then return end
	local e = entries[key]
	if not e then
		e = { key = key, first = now, name = name }
		entries[key] = e
	end
	if not e.visible then
		e.class = class ~= "" and class or e.class
		e.level = tonumber(level) or e.level
		e.guild = guild or e.guild
		e.zone, e.sub = zone, sub
		e.last, e.remote, e.flashAt = now, who, now
	end
	if S().radarKosAlarm and announce and not e.visible then
		ns.Warn(("%s spotted by %s%s"):format(name, who, sub ~= "" and (" - " .. sub) or ""), 0.86, 0.2, 0.23)
		PlaySound(SOUND_REMOTE, "Master")
	end
	if S().radarAutoShow then Radar:Show(true) end
	Radar:Refresh(true)
end)

-- ---------------------------------------------------------------------------
-- Actions (row clicks and menu)
-- ---------------------------------------------------------------------------

local lastCallout = 0

--- A plain chat line about an enemy, to guild (and group).
function Radar:Callout(e, chat)
	if GetTime() - lastCallout < CALLOUT_GAP then
		ns.Print("you just called one out - wait a few seconds.")
		return
	end
	lastCallout = GetTime()
	local where = e.sub and e.sub ~= "" and e.sub or e.zone or ns.ZoneName()
	local text = ns.PlainText(("[Warlords] Enemy: %s (%s)%s - %s"):format(e.name, ClassText(e),
		e.guild and (" <" .. e.guild .. ">") or "", where))
	C_ChatInfo.SendChatMessage(text, chat)
end

local function Extra(e)
	return { class = e.class, level = e.level, guild = e.guild }
end

local function AskBounty(kind, name, recurring)
	ns.UI.Prompt(("%s bounty on %s\nReward (optional, e.g. 50g):"):format(recurring and "Recurring" or "One-time",
		kind == "guild" and ("guild <" .. name .. ">") or name), function(reward)
		ns.Bounties:Add(kind, name, reward, recurring)
	end)
end

local function BountyMenu(root, kind, name)
	local label = kind == "guild" and ("<" .. name .. ">") or name
	local id = (kind == "guild" and "g:" or "p:") .. Norm(name)
	local b = Guild:Get("bounty", id)
	if b then
		b.id = id
		if Guild:CanEdit("bounty", id) then
			root:CreateButton(("Remove the bounty on %s"):format(label), function() ns.Bounties:Remove(id) end)
		end
		if ns.Bounties:IsOpen(b) then return end
	end
	if not Guild:CanWrite("bounty") then return end
	root:CreateButton(("Bounty on %s..."):format(label), function() AskBounty(kind, name, false) end)
	root:CreateButton(("Recurring bounty on %s..."):format(label), function() AskBounty(kind, name, true) end)
end

local function OpenMenu(row, e)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
	MenuUtil.CreateContextMenu(row, function(_, root)
		root:CreateTitle(e.name)
		local kosId = ns.KOS.Id("player", e.name)
		if Guild:Get("kos", kosId) then
			if Guild:CanEdit("kos", kosId) then
				root:CreateButton("Take off Kill On Sight", function() ns.KOS:TogglePlayer(e.name) end)
			end
		else
			root:CreateButton("Kill On Sight...", function()
				ns.UI.Prompt(("Why is %s Kill On Sight? (optional)"):format(e.name), function(reason)
					ns.KOS:Add("player", e.name, reason, Extra(e))
				end)
			end)
		end
		if e.guild and not Guild:Get("kos", ns.KOS.Id("guild", e.guild)) then
			root:CreateButton(("Kill On Sight: all of <%s>..."):format(e.guild), function()
				ns.UI.Prompt(("Why is the guild <%s> Kill On Sight? (optional)"):format(e.guild), function(reason)
					ns.KOS:Add("guild", e.guild, reason)
				end)
			end)
		end
		local bounty = root:CreateButton("Guild bounty")
		BountyMenu(bounty, "player", e.name)
		if e.guild then BountyMenu(bounty, "guild", e.guild) end
		root:CreateDivider()
		local call = root:CreateButton("Call out")
		if Guild:InGuild() then call:CreateButton("Guild", function() Radar:Callout(e, "GUILD") end) end
		if IsInGroup() then
			call:CreateButton(IsInRaid() and "Raid" or "Party", function() Radar:Callout(e, IsInRaid() and "RAID" or "PARTY") end)
		end
		call:CreateButton("Enemy Report (everyone around)", function() ns.EnemyReport:Send() end)
		root:CreateButton("Ignore", function() Radar:ToggleIgnore(e.name) end)
		root:CreateButton("Remove from the list", function()
			-- hidden while still around (the next scan would list them straight back); listed again
			-- once they've been gone for the "keep on the list" time and show up again
			e.dismissed = true
			Radar:Refresh(true)
		end)
	end)
end

-- ---------------------------------------------------------------------------
-- The window
-- ---------------------------------------------------------------------------
-- A slim instrument in the same war-room style as the main window: black glass, a crimson wash in
-- the header, Big Noodle caps for the title and the count, hairlines between rows. Each row: a class
-- colour stripe, the name, a muted second line (level, class, guild), tags on the right (KOS in
-- crimson, a gold coin for a bounty, the healer cross, STEALTH in violet) and how fresh the sighting
-- is. Enemies out of sight fade back; a new one flashes crimson as it lands.

local W, HEAD_H, ROW_H, FOOT_H = 240, 30, 32, 20
local STEALTH_C = { 0.75, 0.45, 1 }
local holder      -- positions the radar; parent of the secure click buttons (only touched out of combat)
local window      -- what you see, inside the holder; free to change in combat
local rows, clicks = {}, {} -- display rows (window) / secure click buttons over them (holder)
local secureCount = 0       -- rows with a click button armed at the last layout
local mode = "nearby"
local order = {} -- keys in display order

local function UIRef() return ns.UI, ns.UI.C, ns.UI.F end

local function ClassRGB(class)
	local c = class and RAID_CLASS_COLORS[class]
	if c then return c.r, c.g, c.b end
	local m = ns.UI.C.muted
	return m[1], m[2], m[3]
end

--- Point a texture at a class icon (the modern atlas, else the old class sheet). False when unknown.
local CLASS_SHEET = "Interface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES"
local function SetClassIcon(tex, class)
	if class then
		local atlas = "classicon-" .. class:lower()
		if C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(atlas) then
			tex:SetAtlas(atlas)
			tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
			return true
		end
		local c = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
		if c then
			tex:SetTexture(CLASS_SHEET)
			-- trim the sheet's rounded corners a little
			local dx, dy = (c[2] - c[1]) * 0.06, (c[4] - c[3]) * 0.06
			tex:SetTexCoord(c[1] + dx, c[2] - dx, c[3] + dy, c[4] - dy)
			return true
		end
	end
	tex:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
	tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	return false
end
ns.SetClassIcon = SetClassIcon -- also used by the Guild Stats page

local function TargetMacro(name)
	local first, second = name:match("^(%S+)%s+(.+)$")
	if not first then return "/targetexact " .. name end
	return table.concat({
		"/cleartarget",
		"/targetexact " .. first .. " " .. second,
		"/targetexact [noexists] " .. first .. "-" .. second,
		"/targetexact [noexists] " .. first,
		"/target [noexists] " .. name,
	}, "\n")
end

local function Tag(parent)
	local UI = UIRef()
	return UI.Chip(parent)
end

local function RowTooltip(row)
	local e = row.key and entries[row.key]
	if not e then return end
	local UI, C = UIRef()
	GameTooltip:SetOwner(row, "ANCHOR_LEFT")
	GameTooltip:AddLine(e.name, ClassRGB(e.class))
	-- Details: always all rows, "?" for what the game hasn't shown us yet.
	local known = e.guid and ns.Enemies:Get(e.guid) or {}
	local function Detail(label, value, r, g, b)
		if value then
			GameTooltip:AddDoubleLine(label, value, 0.55, 0.57, 0.62, r or 0.92, g or 0.92, b or 0.92)
		else
			GameTooltip:AddDoubleLine(label, "?", 0.55, 0.57, 0.62, 0.4, 0.4, 0.42)
		end
	end
	Detail("Level", e.level and (e.level > 0 and tostring(e.level) or "?? (skull)"))
	Detail("Class", e.class and (LOCALIZED_CLASS_NAMES_MALE[e.class] or e.class), ClassRGB(e.class))
	Detail("Race", e.raceName or known.raceName or e.race)
	if e.guild then
		Detail("Guild", "<" .. e.guild .. ">", 0.25, 1, 0.25)
		Detail("Guild rank", e.guildRank or known.guildRank)
	elseif e.visible then
		Detail("Guild", "none", 0.6, 0.62, 0.66)
	else
		Detail("Guild", nil)
	end
	local pvpRank = e.pvpRank or known.pvpRank
	local title = e.title or known.title
	if pvpRank then Detail("PvP rank", pvpRank, 1, 0.82, 0)
	elseif title then Detail("Title", title, 1, 0.82, 0)
	elseif UnitPVPRank then Detail("PvP rank", "none", 0.6, 0.62, 0.66)
	else Detail("PvP rank", nil) end
	GameTooltip:AddLine(" ")
	local kos, bounty, healer = Flags(e)
	if kos then
		GameTooltip:AddLine(UI.Hex(C.accent) .. "Kill On Sight|r  " .. ns.KOS.Label(kos), 1, 1, 1, true)
		GameTooltip:AddLine("added by " .. (kos.by or "?"), 0.5, 0.5, 0.5)
	end
	if bounty then
		GameTooltip:AddLine(UI.Hex(C.gold) .. "Bounty|r  " .. (bounty.kind == "guild" and ("<" .. bounty.name .. "> ") or "")
			.. (bounty.reward or "open") .. (bounty.recurring and " (recurring)" or ""), 1, 1, 1)
	end
	if healer then GameTooltip:AddLine("|cffff5050Healer|r") end
	local tgt = Watching() and TargetOf(e, GetTime())
	if tgt then
		local text, c = TargetLabel(tgt)
		GameTooltip:AddDoubleLine("Targeting", text, 0.55, 0.57, 0.62, c[1], c[2], c[3])
	end
	local rec = e.guid and ns.Kills:Record(e.guid)
	if rec and (rec.kills > 0 or rec.deaths > 0) then
		GameTooltip:AddLine(("You killed them %d  |  died to them %d"):format(rec.kills, rec.deaths), 1, 0.82, 0)
	end
	local where = (e.sub and e.sub ~= "") and e.sub or e.zone
	if e.remote then
		GameTooltip:AddLine(("Spotted by %s%s%s"):format(e.remote, e.remoteDist and (", " .. e.remoteDist .. " yards from you") or "",
			where and (" - " .. where) or ""), 0.6, 0.62, 0.66)
	elseif not e.visible then
		GameTooltip:AddLine(("Last seen %ds ago%s"):format(GetTime() - e.last, where and (" - " .. where) or ""), 0.6, 0.62, 0.66)
	end
	GameTooltip:AddLine(" ")
	if row.secure or not InCombatLockdown() then
		GameTooltip:AddLine("Click: target   Shift-click: Kill On Sight", 0.45, 0.47, 0.52)
	else
		GameTooltip:AddLine("Seen during combat: click-to-target after combat", 1, 0.82, 0)
		GameTooltip:AddLine("Shift-click: Kill On Sight", 0.45, 0.47, 0.52)
	end
	GameTooltip:AddLine("Right-click: bounty, call out, ignore", 0.45, 0.47, 0.52)
	GameTooltip:Show()
end

-- Shift-click and right-click need nothing secure, so they work on every row, in combat too.
local function RowClick(self, button)
	local e = self.key and entries[self.key]
	if not e then return end
	if button == "RightButton" then
		OpenMenu(self, e)
	elseif button == "LeftButton" and IsShiftKeyDown() then
		ns.KOS:TogglePlayer(e.name, Extra(e))
	elseif button == "LeftButton" then
		ns.Print("%s turned up during combat - click to target once combat ends (or /target).", e.name)
	end
end

-- The secure button over row i: a click targets whoever it was armed for at the last layout.
local function CreateClick(i)
	local b = CreateFrame("Button", "WarlordsForeverRadarRow" .. i, holder, "SecureActionButtonTemplate")
	b:SetSize(W - 2, ROW_H)
	b:SetPoint("TOPLEFT", holder, "TOPLEFT", 1, -HEAD_H - (i - 1) * ROW_H)
	b:SetFrameLevel(window:GetFrameLevel() + 20)
	b:RegisterForClicks("AnyDown", "AnyUp")
	b:SetAttribute("type1", "macro")
	b:SetAttribute("macrotext", "")
	b.secure = true
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.045)
	b:SetScript("OnEnter", RowTooltip)
	b:SetScript("OnLeave", GameTooltip_Hide)
	b:SetScript("PostClick", function(self, button, down)
		if down then return end
		if button == "LeftButton" and not IsShiftKeyDown() then return end -- the macro targeted
		RowClick(self, button)
	end)
	b:Hide()
	return b
end

local function CreateRow(i)
	local UI, C, F = UIRef()
	local row = CreateFrame("Button", nil, window)
	row:SetSize(W - 2, ROW_H)
	row:SetPoint("TOPLEFT", 1, -HEAD_H - (i - 1) * ROW_H)
	row:RegisterForClicks("AnyUp")
	local hl = row:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints()
	hl:SetColorTexture(1, 1, 1, 0.045)

	local face = CreateFrame("Frame", nil, row)
	face:SetAllPoints()
	row.face = face
	local line = UI.Line(face)
	line:SetPoint("BOTTOMLEFT", 8, 0)
	line:SetPoint("BOTTOMRIGHT", -8, 0)
	row.stripe = face:CreateTexture(nil, "ARTWORK")
	row.stripe:SetWidth(3)
	row.stripe:SetPoint("TOPLEFT", 6, -6)
	row.stripe:SetPoint("BOTTOMLEFT", 6, 6)
	row.stripe:SetTexture(UI.FLAT)
	-- class colour wash fading out from the left edge
	row.wash = face:CreateTexture(nil, "BACKGROUND", nil, 1)
	row.wash:SetPoint("TOPLEFT", 1, 0)
	row.wash:SetPoint("BOTTOMLEFT", 1, 1)
	row.wash:SetWidth(120)
	row.wash:SetTexture(UI.FLAT)
	-- class icon in a 1px class-colour frame
	local ICON = ROW_H - 10
	row.iconFrame = face:CreateTexture(nil, "BORDER")
	row.iconFrame:SetSize(ICON + 2, ICON + 2)
	row.iconFrame:SetPoint("LEFT", 7, 0)
	row.iconFrame:SetTexture(UI.FLAT)
	row.icon = face:CreateTexture(nil, "ARTWORK")
	row.icon:SetSize(ICON, ICON)
	row.icon:SetPoint("CENTER", row.iconFrame)
	row.flash = face:CreateTexture(nil, "BACKGROUND")
	row.flash:SetAllPoints()
	row.flash:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 0.32)
	row.flash:SetAlpha(0)
	row.flashAnim = row.flash:CreateAnimationGroup()
	local a = row.flashAnim:CreateAnimation("Alpha")
	a:SetFromAlpha(1)
	a:SetToAlpha(0)
	a:SetDuration(1.6)
	a:SetSmoothing("OUT")

	row.name = UI.Text(face, F.body)
	row.name:SetPoint("TOPLEFT", 16, -4)
	row.name:SetPoint("RIGHT", -70, 0)
	row.name:SetWordWrap(false)
	row.sub = UI.Text(face, F.small)
	row.sub:SetPoint("BOTTOMLEFT", 16, 4)
	row.sub:SetPoint("RIGHT", -68, 0) -- WoWMentor: room for the distance on the right
	row.sub:SetWordWrap(false)
	row.age = UI.Text(face, F.small, "RIGHT")
	row.age:SetPoint("BOTTOMRIGHT", -10, 4)
	row.tag = Tag(face)
	row.tag:SetPoint("TOPRIGHT", -10, -4)
	row.coin = face:CreateTexture(nil, "OVERLAY")
	row.coin:SetSize(12, 12)
	row.coin:SetTexture("Interface\\MoneyFrame\\UI-GoldIcon")
	row.heal = face:CreateTexture(nil, "OVERLAY")
	row.heal:SetSize(14, 14)
	row.heal:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-ROLES")
	row.heal:SetTexCoord(67 / 256, 132 / 256, 0, 65 / 256)

	row:SetScript("OnEnter", RowTooltip)
	row:SetScript("OnLeave", GameTooltip_Hide)
	row:SetScript("OnClick", RowClick)
	row:Hide()
	return row
end

local function Paint(row, e, now)
	local UI, C = UIRef()
	row.key = e.key
	local r, g, b = ClassRGB(e.class)
	local icons = S().radarClassIcons ~= false
	if row.iconMode ~= icons then
		row.iconMode = icons
		local x = icons and (ROW_H - 10 + 2 + 7 + 7) or 16
		row.name:SetPoint("TOPLEFT", x, -4)
		row.sub:SetPoint("BOTTOMLEFT", x, 4)
		row.stripe:SetShown(not icons)
		row.icon:SetShown(icons)
		row.iconFrame:SetShown(icons)
	end
	row.stripe:SetVertexColor(r, g, b)
	if icons then
		if row.iconClass ~= (e.class or false) then
			row.iconClass = e.class or false
			row.icon:SetDesaturated(not SetClassIcon(row.icon, e.class))
		end
		row.iconFrame:SetVertexColor(r, g, b, 0.9)
	end
	if row.wash.SetGradient and CreateColor then
		row.wash:SetGradient("HORIZONTAL", CreateColor(r, g, b, 0.16), CreateColor(r, g, b, 0))
	else
		row.wash:SetVertexColor(r, g, b, 0.08)
	end
	row.name:SetText(e.name)
	row.name:SetTextColor(r, g, b)
	local sub = ClassText(e)
	if e.guild then sub = sub .. (sub ~= "" and "  " or "") .. "<" .. e.guild .. ">" end
	local tgt = S().radarShowTargets and TargetOf(e, now)
	if tgt then -- who they're targeting goes first: it's what matters in a fight
		local text, c = TargetLabel(tgt)
		sub = UI.Hex(c) .. "> " .. text .. "|r" .. (sub ~= "" and ("  " .. sub) or "")
	end
	row.sub:SetText(sub)

	local kos, bounty, healer = Flags(e)
	local stealth = e.stealthAt and now - e.stealthAt < STEALTH_TAG
	local onMe = tgt and tgt.me
	if onMe then row.tag:Set("ON YOU", ME_C)
	elseif stealth then row.tag:Set("STEALTH", STEALTH_C)
	elseif kos then row.tag:Set("KOS", C.accent)
	elseif e.dead and e.visible then row.tag:Set("DEAD", C.faint)
	else row.tag:Set("", C.muted) end
	row.tag:SetShown(onMe or stealth or kos or (e.dead and e.visible) or false)

	local anchor = row.tag:IsShown() and row.tag or nil
	row.coin:ClearAllPoints()
	row.coin:SetShown(bounty ~= nil)
	if bounty then
		if anchor then row.coin:SetPoint("RIGHT", anchor, "LEFT", -4, 0) else row.coin:SetPoint("TOPRIGHT", -10, -6) end
		anchor = row.coin
	end
	row.heal:ClearAllPoints()
	row.heal:SetShown(healer and true or false)
	if healer then
		if anchor then row.heal:SetPoint("RIGHT", anchor, "LEFT", -4, 0) else row.heal:SetPoint("TOPRIGHT", -10, -5) end
	end

	-- WoWMentor: distance first, number only (last known while out of view; a guildmate's or the combat log's when that is all there is)
	local dist = (e.remote and e.remoteDist) or e.dist
	local pre = dist and (UI.Hex(C.text or C.good) .. dist .. "|r  ") or ""
	if e.remote then
		row.age:SetText(pre .. "via " .. e.remote)
		UI.Color(row.age, C.gold)
	elseif e.visible then
		row.age:SetText(pre .. "in view")
		UI.Color(row.age, C.good)
	else
		local s = math.floor(now - (e.last or now))
		row.age:SetText(pre .. (s < 60 and (s .. "s") or s < 3600 and (math.floor(s / 60) .. "m") or "1h"))
		UI.Color(row.age, C.faint)
	end
	row.face:SetAlpha((e.visible or e.remote) and 1 or 0.5)
	if e.flashAt and now - e.flashAt < 0.5 and not row.flashAnim:IsPlaying() then row.flashAnim:Play() end
end

local function Sorted(now)
	local list = {}
	for _, e in pairs(entries) do
		if not e.dismissed and (mode == "hour" or InNearby(e, now)) then list[#list + 1] = e end
	end
	local rank = {}
	for _, e in ipairs(list) do
		local kos, bounty = Flags(e)
		local stealth = e.stealthAt and now - e.stealthAt < STEALTH_TAG
		local tgt = Watching() and TargetOf(e, now)
		rank[e] = (tgt and tgt.me and 8 or 0) + (kos and 4 or 0) + (bounty and 2 or 0) + (stealth and 2 or 0)
			+ ((e.visible or e.remote) and 1 or 0)
	end
	table.sort(list, function(a, b)
		if mode == "nearby" and rank[a] ~= rank[b] then return rank[a] > rank[b] end
		if mode == "nearby" then return (a.first or 0) > (b.first or 0) end
		return (a.last or 0) > (b.last or 0)
	end)
	return list
end

local function Footer(list, shown)
	local UI, C = UIRef()
	local hidden = #list - shown
	if not active then
		if pausedWhy == "in a battleground" then
			return UI.Hex(C.gold) .. "Off in battlegrounds - right-click the header|r"
		end
		return UI.Hex(C.faint) .. "Paused - " .. (pausedWhy or "?") .. "|r"
	elseif NameplatesOn() == false then
		return UI.Hex(C.accent) .. "Enemy nameplates are off - press V|r"
	elseif pendingNew > 0 then
		return UI.Hex(C.gold) .. ("%d new - click-to-target after combat|r"):format(pendingNew)
	elseif hidden > 0 then
		return UI.Hex(C.muted) .. ("+%d more|r"):format(hidden)
	end
	return UI.Hex(C.faint) .. "Click target  -  Shift KoS  -  Right menu|r"
end

local function Count(now)
	local n = 0
	local recent = 0
	for _, e in pairs(entries) do
		if not e.dismissed then
			if e.visible then n = n + 1 end
			if InNearby(e, now) then recent = recent + 1 end
		end
	end
	return n, recent
end

local function WindowHeight(n)
	return HEAD_H + math.max(n, 1) * ROW_H + FOOT_H + 2
end

-- Lay out and paint the rows. Out of combat (relayout) the list is rebuilt in sorted order and every
-- row gets its secure click button armed for that enemy. In combat the click buttons can't change, so
-- the rows they cover keep their enemies (an enemy who left the list leaves a faded slot); everyone
-- else - new arrivals included - is listed below them, re-sorted on every draw, and the window grows.
local function Draw(relayout)
	if not holder or not holder:IsShown() then return end
	local now = GetTime()
	local UI, C = UIRef()
	local list = Sorted(now)
	local max = S().radarRows or 8
	local inCombat = InCombatLockdown()
	local rebuild = relayout and not inCombat

	if rebuild then
		wipe(order)
		for i = 1, math.min(#list, max) do order[i] = list[i].key end
		secureCount = #order
	else
		-- keep the armed slots; refill the rest from the current list
		for i = #order, secureCount + 1, -1 do order[i] = nil end
		local placed = {}
		for i = 1, secureCount do if order[i] then placed[order[i]] = true end end
		for _, e in ipairs(list) do
			if #order >= max then break end
			if not placed[e.key] then order[#order + 1] = e.key end
		end
	end

	local n = #order
	local shown = 0
	for i = 1, n do
		local row = rows[i]
		if not row then
			row = CreateRow(i)
			rows[i] = row
		end
		row:Show()
		local e = entries[order[i]]
		if e then
			Paint(row, e, now)
			shown = shown + 1
		else
			row.key = nil
			row.face:SetAlpha(0.15) -- gone; the slot is reused after combat
		end
	end
	for i = n + 1, #rows do
		rows[i]:Hide()
		rows[i].key = nil
	end
	window:SetHeight(WindowHeight(n))
	window.empty:SetShown(n == 0)

	if rebuild then
		for i = 1, n do
			local b = clicks[i]
			if not b then
				b = CreateClick(i)
				clicks[i] = b
			end
			local e = entries[order[i]]
			b.key = order[i]
			if b.macroFor ~= e.name then
				b:SetAttribute("macrotext", TargetMacro(e.name))
				b.macroFor = e.name
			end
			b:Show()
		end
		for i = n + 1, #clicks do
			clicks[i]:Hide()
			clicks[i].key = nil
		end
		holder:SetHeight(WindowHeight(n))
	end
	pendingNew = inCombat and math.max(0, n - secureCount) or 0

	local visible, recent = Count(now)
	window.count:SetText(mode == "hour" and tostring(#list) or tostring(recent))
	UI.Color(window.count, recent > 0 and C.gold or C.faint)
	if visible > 0 then
		window.dot:SetVertexColor(C.accent[1], C.accent[2], C.accent[3])
		if not window.pulse:IsPlaying() then window.pulse:Play() end
	else
		window.pulse:Stop()
		window.dot:SetAlpha(1)
		window.dot:SetVertexColor(C.faint[1], C.faint[2], C.faint[3])
	end
	window.empty:SetText(active and (mode == "hour" and "Nobody in the last hour." or "No hostiles in sight.")
		or pausedWhy == "in a battleground" and "Off in battlegrounds and arenas.\nRight-click the header to turn it on."
		or ("Radar paused - " .. (pausedWhy or "?") .. "."))
	window.foot:SetText(Footer(list, shown))
	for _, b in ipairs(window.modes) do
		local on = b.value == mode
		UI.Color(b.text, on and C.white or C.faint)
		b.under:SetShown(on)
	end
end

-- Where the window sits, kept in UIParent units: { left, top, bottom }. Growing down pins the top edge,
-- growing up pins the bottom edge, so the list extends away from wherever you anchored it. Moving the
-- window (or changing its scale) can't happen in combat: the holder carries the secure click buttons.
local geometryPending = false

local function SavePosition()
	local left, top, bottom = holder:GetLeft(), holder:GetTop(), holder:GetBottom()
	if not (left and top and bottom) then return end
	local s = holder:GetScale()
	ns.db.positions.radar = { left = left * s, top = top * s, bottom = bottom * s }
end

local function ApplyGeometry()
	if not holder then return end
	if InCombatLockdown() then
		geometryPending = true
		return
	end
	geometryPending = false
	local pos = ns.db.positions.radar
	if pos and pos.left then SavePosition() end -- pick up the current edges before re-anchoring
	local scale = math.max(0.5, math.min(2, (S().radarScale or 100) / 100))
	holder:SetScale(scale)
	pos = ns.db.positions.radar
	holder:ClearAllPoints()
	if pos and pos.left then
		if S().radarGrow == "up" then
			holder:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", pos.left / scale, pos.bottom / scale)
		else
			holder:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", pos.left / scale, pos.top / scale)
		end
		return
	end
	if pos and pos[1] then -- saved by 1.2 betas: a plain point
		holder:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
	else
		holder:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 24 / scale, -230 / scale)
	end
	-- convert to edges once the frame has a rect
	if holder:GetLeft() then
		SavePosition()
		if ns.db.positions.radar and ns.db.positions.radar.left then ApplyGeometry() end
	end
end

local function ModeButton(parent, value, label)
	local UI, C, F = UIRef()
	local b = CreateFrame("Button", nil, parent)
	b.value = value
	b.text = UI.Text(b, F.chip, "CENTER")
	b.text:SetPoint("CENTER", 0, 1)
	b.text:SetText(label)
	b:SetSize(math.max(b.text:GetStringWidth(), #label * 6) + 10, 20)
	b.under = b:CreateTexture(nil, "ARTWORK")
	b.under:SetHeight(2)
	b.under:SetPoint("BOTTOMLEFT", 4, 0)
	b.under:SetPoint("BOTTOMRIGHT", -4, 0)
	b.under:SetColorTexture(C.accent[1], C.accent[2], C.accent[3])
	b:SetScript("OnClick", function()
		mode = value
		Radar:Refresh(true)
	end)
	b:SetScript("OnEnter", function() UI.Color(b.text, C.white) end)
	b:SetScript("OnLeave", function() Draw(false) end)
	return b
end

-- Right-click on the header: the radar's own settings, so they're where you look for them.
local function OptionsMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		ns.OpenSettings()
		return
	end
	local function Set(key, value) ns.SetSetting(key, value) end
	MenuUtil.CreateContextMenu(owner, function(_, root)
		root:CreateTitle("Radar")
		local keep = root:CreateButton("Keep enemies listed for")
		for _, secs in ipairs({ 10, 15, 30, 45, 60, 120, 300 }) do
			keep:CreateRadio(secs < 60 and (secs .. " seconds") or ((secs / 60) .. (secs == 60 and " minute" or " minutes")),
				function() return Linger() == secs end, function() Set("radarLinger", secs) end)
		end
		local grow = root:CreateButton("Grow")
		grow:CreateRadio("Down - top edge fixed", function() return S().radarGrow ~= "up" end, function() Set("radarGrow", "down") end)
		grow:CreateRadio("Up - bottom edge fixed", function() return S().radarGrow == "up" end, function() Set("radarGrow", "up") end)
		local scale = root:CreateButton("Scale")
		for _, pct in ipairs({ 70, 80, 90, 100, 115, 130, 150 }) do
			scale:CreateRadio(pct .. " %", function() return (S().radarScale or 100) == pct end, function() Set("radarScale", pct) end)
		end
		local rowsMenu = root:CreateButton("Rows")
		for _, n in ipairs({ 3, 5, 8, 10, 12, 15 }) do
			rowsMenu:CreateRadio(tostring(n), function() return (S().radarRows or 8) == n end, function() Set("radarRows", n) end)
		end
		root:CreateDivider()
		local function Check(key, text)
			root:CreateCheckbox(text, function() return S()[key] and true or false end, function() Set(key, not S()[key]) end)
		end
		Check("radarSound", "Sound for new enemies")
		Check("radarStealth", "Stealth alarm")
		Check("radarKosAlarm", "Kill On Sight alarm")
		Check("radarTargetAlert", "Alert when an enemy targets you")
		Check("radarShowTargets", "Show who enemies are targeting")
		Check("radarInBattlegrounds", "Also in battlegrounds and arenas")
		Check("radarPlateRange", "Extend nameplate range")
		Check("radarShareAll", "Share all sightings with the guild")
		Check("radarUseShared", "Show guildmates' sightings")
		Check("radarClassIcons", "Class icons")
		Check("radarLocked", "Lock position")
		root:CreateButton("Test the sounds", function() Radar:TestSounds() end)
		root:CreateDivider()
		root:CreateButton("All settings", function() ns.OpenSettings() end)
	end)
end

local function CreateWindow()
	local UI, C, F = UIRef()
	holder = CreateFrame("Frame", "WarlordsForeverRadarHolder", UIParent)
	holder:Hide()
	holder:SetSize(W, WindowHeight(1))
	holder:SetFrameStrata("MEDIUM")
	holder:SetClampedToScreen(true)
	holder:SetMovable(true)
	-- the window hangs from the holder's top edge: in combat it grows downwards over the frozen holder,
	-- so the rows under the click buttons never move
	window = CreateFrame("Frame", "WarlordsForeverRadar", holder, "BackdropTemplate")
	window:SetSize(W, WindowHeight(1))
	window:SetPoint("TOPLEFT", holder, "TOPLEFT")
	window:EnableMouse(true)
	UI.Skin(window, C.window, { 0, 0, 0, 1 })
	ApplyGeometry()

	local head = CreateFrame("Frame", nil, window)
	head:SetPoint("TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", -1, -1)
	head:SetHeight(HEAD_H - 1)
	head:EnableMouse(true)
	head:RegisterForDrag("LeftButton")
	head:SetScript("OnMouseUp", function(self, button)
		if button == "RightButton" then
			GameTooltip:Hide()
			OptionsMenu(self)
		end
	end)
	head:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine("Radar")
		GameTooltip:AddLine("Drag to move. Right-click for options: how long enemies stay listed, grow direction, scale, sounds.", 0.8, 0.8, 0.8, true)
		GameTooltip:Show()
	end)
	head:SetScript("OnLeave", GameTooltip_Hide)
	head:SetScript("OnDragStart", function()
		if not InCombatLockdown() and not S().radarLocked then holder:StartMoving() end
	end)
	head:SetScript("OnDragStop", function()
		if InCombatLockdown() then return end
		holder:StopMovingOrSizing()
		if holder.SetUserPlaced then holder:SetUserPlaced(false) end
		SavePosition()
		ApplyGeometry() -- re-pin the edge the window grows away from
	end)
	local wash = head:CreateTexture(nil, "BACKGROUND")
	wash:SetAllPoints()
	wash:SetTexture(UI.FLAT)
	if wash.SetGradient and CreateColor then
		wash:SetGradient("HORIZONTAL", CreateColor(C.accent[1], C.accent[2], C.accent[3], 0.30), CreateColor(C.accent[1], C.accent[2], C.accent[3], 0))
	else
		wash:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], 0.1)
	end
	local hline = UI.Line(head)
	hline:SetPoint("BOTTOMLEFT")
	hline:SetPoint("BOTTOMRIGHT")

	window.dot = head:CreateTexture(nil, "ARTWORK")
	window.dot:SetSize(7, 7)
	window.dot:SetPoint("LEFT", 11, 0)
	window.dot:SetTexture(UI.FLAT)
	window.pulse = window.dot:CreateAnimationGroup()
	window.pulse:SetLooping("BOUNCE")
	local pa = window.pulse:CreateAnimation("Alpha")
	pa:SetFromAlpha(1)
	pa:SetToAlpha(0.25)
	pa:SetDuration(0.7)
	pa:SetSmoothing("IN_OUT")

	local title = UI.Text(head, F.heading)
	title:SetPoint("LEFT", window.dot, "RIGHT", 8, 0)
	title:SetText("RADAR")
	window.count = UI.Text(head, F.heading)
	window.count:SetPoint("LEFT", title, "RIGHT", 6, 0)

	local close = CreateFrame("Button", nil, head)
	close:SetSize(22, 22)
	close:SetPoint("RIGHT", -4, 0)
	close.x = close:CreateTexture(nil, "ARTWORK")
	close.x:SetSize(10, 10)
	close.x:SetPoint("CENTER")
	close.x:SetTexture("Interface\\Buttons\\UI-StopButton")
	UI.Color(close.x, C.muted)
	close:SetScript("OnEnter", function() UI.Color(close.x, C.white) end)
	close:SetScript("OnLeave", function() UI.Color(close.x, C.muted) end)
	close:SetScript("OnClick", function() Radar:Hide() end)

	window.modes = { ModeButton(head, "hour", "HOUR"), ModeButton(head, "nearby", "NEAR") }
	window.modes[1]:SetPoint("RIGHT", close, "LEFT", -2, 0)
	window.modes[2]:SetPoint("RIGHT", window.modes[1], "LEFT", 0, 0)

	window.empty = UI.Text(window, F.muted, "CENTER")
	window.empty:SetPoint("TOPLEFT", 10, -HEAD_H - 9)
	window.empty:SetPoint("TOPRIGHT", -10, -HEAD_H - 9)

	local fline = UI.Line(window)
	fline:SetPoint("BOTTOMLEFT", 1, FOOT_H)
	fline:SetPoint("BOTTOMRIGHT", -1, FOOT_H)
	window.foot = UI.Text(window, F.small)
	window.foot:SetPoint("BOTTOMLEFT", 10, 4)
	window.foot:SetPoint("BOTTOMRIGHT", -10, 4)
	window.foot:SetWordWrap(false)

	holder:SetScript("OnShow", function() Draw(true) end)
end

local wantShown -- a show/hide asked for during combat

function Radar:Show(auto)
	if not holder or not S().radar then return end
	if not auto then S().radarShown = true end
	if holder:IsShown() then return end
	if InCombatLockdown() then wantShown = true return end
	holder:Show()
end

function Radar:Hide()
	if not holder then return end
	if InCombatLockdown() then
		wantShown = false
		ns.Print("the radar closes when combat ends.")
		return
	end
	holder:Hide()
	S().radarShown = false
end

function Radar:Toggle()
	if holder and holder:IsShown() then Radar:Hide() else Radar:Show() end
end

-- Repaints are coalesced: in a big fight dozens of enemies can arrive in the same frame, and each
-- used to rebuild and re-sort the whole list. Now any number of Refresh calls make one Draw, on the
-- next frame and at most every DRAW_GAP seconds.
local DRAW_GAP = 0.2
local dirty, drawQueued, lastDraw = false, false, 0

local function DrawNow()
	drawQueued = false
	if not holder or not holder:IsShown() then return end
	lastDraw = GetTime()
	local inCombat = InCombatLockdown()
	Draw(dirty and not inCombat)
	if not inCombat then dirty = false end
end

--- Repaint; relayout = the set of rows may have changed (applied out of combat).
function Radar:Refresh(relayout)
	if relayout then dirty = true end
	if drawQueued or not holder or not holder:IsShown() then return end
	drawQueued = true
	C_Timer.After(math.max(0, DRAW_GAP - (GetTime() - lastDraw)), DrawNow)
end

-- ---------------------------------------------------------------------------
-- Life cycle
-- ---------------------------------------------------------------------------

local function UpdateActive()
	local was = active
	active, pausedWhy = ZoneState()
	if was and not active then
		for _, e in pairs(entries) do e.visible = false end
		wipe(plates)
	end
	if window then
		if not active and not InCombatLockdown() and S().radarAutoShow and holder:IsShown() and S().radarShown == false then
			holder:Hide()
		end
		Radar:Refresh(true)
	end
end

function Radar:SettingsChanged()
	UpdateActive()
	ApplyGeometry()
	ApplyPlateRange()
	if window and not InCombatLockdown() then
		if not S().radar then holder:Hide() end
		Radar:Refresh(true)
	end
end

ns.Listen("DB_READY", function()
	ns.db.radarIgnore = ns.db.radarIgnore or {}
	ns.db.kosSeen = ns.db.kosSeen or {}
	ignored = ns.db.radarIgnore
	-- 1.1: enemies stay listed 30 s by default (was 60 in test builds)
	if not ns.db.radarLinger30 then
		ns.db.radarLinger30 = true
		if S().radarLinger == 60 then S().radarLinger = 30 end
	end
	C_ChatInfo.RegisterAddonMessagePrefix(SHARE_PREFIX)
end)

ns.Listen("LOGIN", function()
	CreateWindow()
	UpdateActive()
	if S().radar and S().radarShown then Radar:Show() end
	ApplyPlateRange()
	C_Timer.NewTicker(SCAN_SECONDS, Scan)
	C_Timer.After(10, function()
		if active and NameplatesOn() == false then
			ns.Print("the radar sees enemies by their nameplates - switch enemy nameplates on (V).")
		end
	end)
end)

for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_FLAGS_CHANGED" }) do
	ns.On(event, function() if ns.db then UpdateActive() end end)
end
ns.On("UNIT_FACTION", function(unit) if unit == "player" and ns.db then UpdateActive() end end)

ns.On("PLAYER_REGEN_ENABLED", function()
	if not window then return end
	if geometryPending then ApplyGeometry() end
	if plateRangePending then ApplyPlateRange() end
	if wantShown ~= nil then
		local show = wantShown
		wantShown = nil
		if show then Radar:Show(true) else Radar:Hide() end
	end
	Radar:Refresh(true)
end)

ns.Listen("GUILD_DATA", function(coll)
	if coll == nil or coll == "kos" or coll == "bounty" then Radar:Refresh() end
end)

-- Key binding (Bindings.xml)
BINDING_NAME_WARLORDSFOREVER_RADAR = "Show / hide the enemy radar"
function WarlordsForever_ToggleRadar()
	Radar:Toggle()
end

function Radar:IsShown()
	return holder ~= nil and holder:IsShown()
end

--- For the minimap tooltip: enemies on the nearby list, how many in view, how many Kill On Sight;
--- nil when paused, with the reason.
function Radar:Nearby()
	if not active then return nil, pausedWhy end
	local now, n, inView, kos = GetTime(), 0, 0, 0
	for _, e in pairs(entries) do
		if not e.dead and not e.dismissed and InNearby(e, now) then
			n = n + 1
			if e.visible then inView = inView + 1 end
			if ns.KOS:Check(e.name, e.guild) then kos = kos + 1 end
		end
	end
	return n, inView, kos
end

--- Play one of the alert sounds by key (the settings preview).
function Radar:PlaySound(key) PlayAlert(key, "contact") end

--- /wl radar test: each alert sound in turn.
function Radar:TestSounds()
	local list = {
		{ "new enemy", S().radarSoundNew, "contact" },
		{ "stealth", S().radarSoundStealth, "stealth" },
		{ "Kill On Sight", S().radarSoundKos, "kos" },
		{ "targeting you", S().radarSoundTarget, "bosswhisper" },
	}
	for i, t in ipairs(list) do
		C_Timer.After((i - 1) * 1.6, function()
			local snd = t[2] == "none" and { "none (switched off)" } or SOUNDS[t[2]] or SOUNDS[t[3]]
			ns.Print("radar sound - %s: %s", t[1], snd[1])
			PlayAlert(t[2], t[3])
		end)
	end
end

--- For /wl status.
function Radar:Status()
	local n = 0
	for _ in pairs(entries) do n = n + 1 end
	local plates = NameplatesOn()
	local range = GetPlateRange()
	local h = ns.Enemies.hidden
	local hidden = (h.player + h.enemy + h.guid + h.name > 0)
		and ("; |cffff4040hidden by the game this session: %d player checks, %d friend/foe checks, %d GUIDs, %d names|r"):format(h.player, h.enemy, h.guid, h.name) or ""
	return ("%s, %d enem%s this hour, enemy nameplates %s, nameplate range %s"):format(active and "on" or ("paused (" .. (pausedWhy or "?") .. ")"),
		n, n == 1 and "y" or "ies", plates == nil and "?" or plates and "on" or "|cffff4040off|r",
		range and (range .. " yd") or "?") .. hidden
end
