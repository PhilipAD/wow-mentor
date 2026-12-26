-- top1: every recurring thing worth doing (daily, weekly, bi-weekly, monthly, events, lockouts, cooldowns), what is left this period,
-- when it resets and where to go. Minimap icon opens the window; /top1 too.
--
-- Data: Top1Data.items (Top1Data.lua). Each item:
--   id, name, cadence ("daily"|"weekly"|"biweekly"|"monthly"|"event"|"lockout"|"cooldown"), cat, prio (1 high .. 3 low),
--   minlevel, maxlevel, quests {ids} + questMode ("any"|"all"), spell / item (icon), icon (texture path, optional),
--   zone, x, y, npc, window {from,to} or windows {{from,to},...} ("YYYY-MM-DD"), when, reward, why, how {steps}, unlock,
--   instance (lockouts: name as GetSavedInstanceInfo reports it), confirmed, src {urls}
-- Done this period = a listed quest is flagged complete, the lockout is saved, the cooldown runs, or he ticked it by hand
-- (a hand tick remembers the period it was made in, so it clears itself at the reset).
-- Nothing here casts, targets, uses items or talks to other players.

local T = {}
Top1 = T
local floor, max, min, fmt = math.floor, math.max, math.min, string.format

---------------------------------------------------------------- small safe helpers (the client may hide values: "secret")
local function plain(v) if issecretvalue and issecretvalue(v) then return nil end return v end
local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g, h, i, j = pcall(f, ...); if not ok then return nil end return a, b, c, d, e, g, h, i, j end
local function truthy(v) v = plain(v); return v == true or (type(v) == "number" and v ~= 0) end
local function num(v) v = plain(v); return type(v) == "number" and v or nil end
local function str(v) v = plain(v); return type(v) == "string" and v or nil end

-- WoW has no os library: calendar maths by hand, in UTC
local function daysFromCivil(y, m, d)
	y = (m <= 2) and (y - 1) or y
	local era = floor(y / 400)
	local yoe = y - era * 400
	local doy = floor((153 * (m + (m > 2 and -3 or 9)) + 2) / 5) + d - 1
	local doe = yoe * 365 + floor(yoe / 4) - floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end
local function utcEpoch(y, m, d, h) return daysFromCivil(y, m, d) * 86400 + (h or 0) * 3600 end
local function civilFromEpoch(t)
	local z = floor(t / 86400) + 719468
	local era = floor(z / 146097)
	local doe = z - era * 146097
	local yoe = floor((doe - floor(doe / 1460) + floor(doe / 36524) - floor(doe / 146096)) / 365)
	local doy = doe - (365 * yoe + floor(yoe / 4) - floor(yoe / 100))
	local mp = floor((5 * doy + 2) / 153)
	local d = doy - floor((153 * mp + 2) / 5) + 1
	local m = mp + (mp < 10 and 3 or -9)
	return yoe + era * 400 + (m <= 2 and 1 or 0), m, d
end
T.utcEpoch, T.civilFromEpoch = utcEpoch, civilFromEpoch
-- realm clock offset from UTC (event dates are realm dates)
local function realmOffset() local r = Top1Data and Top1Data.resets; return ((r and num(r.realm_tz_utc_offset)) or 0) * 3600 end
function T.now() return num(call(GetServerTime)) or num(call(time)) or 0 end

---------------------------------------------------------------- resets
local DAY, WEEK = 86400, 7 * 86400
local function cfg() return (Top1Data and Top1Data.resets) or {} end

-- epoch of the next daily reset: the game's own countdown first, the data's hour otherwise
function T.nextDaily(now)
	now = now or T.now()
	local s = num(call(GetQuestResetTime))
	if s and s > 0 and s <= DAY + 60 then return now + s end
	local h = (cfg().daily_utc_hour or 4) * 3600
	local base = floor((now - h) / DAY) * DAY + h
	return base + DAY
end

function T.nextWeekly(now)
	now = now or T.now()
	local s = num(call(C_DateAndTime and C_DateAndTime.GetSecondsUntilWeeklyReset))
	if s and s > 0 and s <= WEEK + 60 then return now + s end
	-- 1970-01-01 was a Thursday (wday 5 with Sunday = 1)
	local wday, h = cfg().weekly_wday or 3, (cfg().weekly_utc_hour or 4) * 3600
	local anchor = (wday - 5) * DAY + h            -- an epoch on that weekday at that hour
	local k = floor((now - anchor) / WEEK)
	return anchor + (k + 1) * WEEK
end

-- a stable key for "this period": hand ticks store it and count only while it is still the current key
local function round10(t) return floor((t + 300) / 600) end
function T.periodKey(item, now)
	now = now or T.now()
	local c = item.cadence
	if c == "daily" then return "d" .. round10(T.nextDaily(now)) end
	if c == "weekly" or c == "lockout" then return "w" .. round10(T.nextWeekly(now)) end
	if c == "biweekly" then return "b" .. floor(round10(T.nextWeekly(now)) / (2 * WEEK / 600)) end
	if c == "monthly" then local y, m = civilFromEpoch(now); return "m" .. y .. "-" .. m end
	if c == "event" then local w = T.currentWindow(item, now); return "e" .. (w and w.from or "none") end
	return "x"
end

---------------------------------------------------------------- event windows
local function epochOf(ymd, endOfDay)
	local y, m, d = tostring(ymd or ""):match("^(%d+)%-(%d+)%-(%d+)$")
	if not y then return nil end
	-- realm midnight at the start of the day, or the end of the last day
	return utcEpoch(tonumber(y), tonumber(m), tonumber(d)) - realmOffset() + (endOfDay and 86399 or 0)
end
local function windowsOf(item)
	if type(item.windows) == "table" then return item.windows end
	if type(item.window) == "table" then return { item.window } end
	return {}
end
-- the window running now, else the next one; second value: "now" | "soon" | "over"
function T.currentWindow(item, now)
	now = now or T.now()
	local nextW, nextAt
	for _, w in ipairs(windowsOf(item)) do
		local a, b = epochOf(w.from), epochOf(w.to, true)
		if a and b then
			if now >= a and now <= b then return { from = w.from, to = w.to, a = a, b = b }, "now" end
			if a > now and (not nextAt or a < nextAt) then nextW, nextAt = { from = w.from, to = w.to, a = a, b = b }, a end
		end
	end
	if nextW then return nextW, "soon" end
	return nil, "over"
end

---------------------------------------------------------------- what is done
local function questDone(id)
	if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then return truthy(call(C_QuestLog.IsQuestFlaggedCompleted, id)) end
	if IsQuestFlaggedCompleted then return truthy(call(IsQuestFlaggedCompleted, id)) end
	return false
end
local function questsDone(item)
	local q = item.quests
	if type(q) ~= "table" or #q == 0 then return false end
	local all = item.questMode == "all"
	for _, id in ipairs(q) do
		local d = questDone(id)
		if all and not d then return false end
		if not all and d then return true end
	end
	return all
end
local function lockout(item)
	local want = item.instance or item.name
	local n = num(call(GetNumSavedInstances)) or 0
	for i = 1, n do
		local name, _, reset, _, locked = call(GetSavedInstanceInfo, i)
		name, reset = str(name), num(reset)
		if name and want and name:lower() == want:lower() and truthy(locked) and reset and reset > 0 then return reset end
	end
	return nil
end
-- when he last used it, as an epoch, read from the running spell or item cooldown (nil when nothing runs)
local function usedAt(item, now)
	local start, dur
	if item.spell then
		if C_Spell and C_Spell.GetSpellCooldown then
			local cd = call(C_Spell.GetSpellCooldown, item.spell)
			if type(cd) == "table" then start, dur = num(cd.startTime), num(cd.duration) end
		elseif GetSpellCooldown then
			start, dur = call(GetSpellCooldown, item.spell); start, dur = num(start), num(dur)
		end
	end
	if not (start and dur and dur > 1.6) and item.item then
		local f = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
		start, dur = call(f, item.item); start, dur = num(start), num(dur)
	end
	if start and dur and dur > 1.6 and start > 0 then
		local gt = num(call(GetTime)) or 0
		return now - (gt - start), dur
	end
	return nil
end
T.usedAt = usedAt

local function level() return num(call(UnitLevel, "player")) or 1 end

-- one item's state: "done" | "todo" | "locked" | "soon" | "over"; a short status text; seconds until it changes (or nil)
function T.state(item, now)
	now = now or T.now()
	local lv = level()
	if item.minlevel and lv < item.minlevel then return "locked", "Level " .. item.minlevel, nil end
	if item.maxlevel and lv > item.maxlevel then return "over", "Above level " .. item.maxlevel, nil end
	local c = item.cadence
	if c == "event" or (item.windows or item.window) then
		local w, when = T.currentWindow(item, now)
		if when == "soon" then return "soon", "Starts in " .. T.dur(w.a - now), w.a - now end
		if when == "over" then return "over", "No date known", nil end
	end
	if c == "lockout" and not item.instance then return "info", "Rule to keep in mind", nil end
	-- needs a spell he has not learned yet (a profession recipe): locked until he knows it
	if item.learn and item.spell then
		local f = IsPlayerSpell or IsSpellKnown
		if f and not truthy(call(f, item.spell)) then return "locked", "Not learned yet", nil end
	end
	if c == "cooldown" then
		-- used at: the game's cooldown first, his own tick otherwise; done until the buff runs out or the cooldown ends, whichever is later
		local at, dur = usedAt(item, now)
		local tick = T.db().cdTicks[item.id]
		if not at and type(tick) == "number" then at = tick end
		local span = max((item.cooldown_h or 0) * 3600, (item.buff_h or 0) * 3600, dur or 0)
		if at and span > 0 and now < at + span then
			local left = at + span - now
			if item.buff_h and now < at + item.buff_h * 3600 then return "done", "Buff up, " .. T.dur(at + item.buff_h * 3600 - now) .. " left", left end
			return "done", "Ready in " .. T.dur(left), left
		end
		return "todo", "Ready now", nil
	end
	if c == "lockout" then
		local r = lockout(item)
		if r then return "done", "Saved, " .. T.dur(r) .. " left", r end
	end
	local db = T.db()
	local manual = db.ticks[item.id] ~= nil and db.ticks[item.id] == T.periodKey(item, now)
	local auto = questsDone(item)
	local left = T.resetIn(item, now)
	if manual or auto then return "done", left and ("Resets in " .. T.dur(left)) or "Done", left end
	if c == "event" then local w = T.currentWindow(item, now); return "todo", "Ends in " .. T.dur(w.b - now), w.b - now end
	return "todo", left and ("Resets in " .. T.dur(left)) or "Available", left
end

function T.resetIn(item, now)
	now = now or T.now()
	local c = item.cadence
	if c == "daily" then return T.nextDaily(now) - now end
	if c == "weekly" or c == "lockout" then return T.nextWeekly(now) - now end
	if c == "biweekly" then return nil end
	if c == "monthly" then
		local y, m = civilFromEpoch(now)
		m = m + 1; if m > 12 then m = 1; y = y + 1 end
		return utcEpoch(y, m, 1) - now
	end
	if c == "event" then local w = T.currentWindow(item, now); return w and (w.b - now) or nil end
	return nil
end

function T.dur(s)
	s = max(0, floor(s or 0))
	if s >= DAY then return fmt("%dd %dh", floor(s / DAY), floor((s % DAY) / 3600)) end
	if s >= 3600 then return fmt("%dh %dm", floor(s / 3600), floor((s % 3600) / 60)) end
	if s >= 60 then return fmt("%dm", floor(s / 60)) end
	return fmt("%ds", s)
end

function T.toggle(id, now)
	local item = T.byId(id); if not item then return end
	now = now or T.now()
	if item.cadence == "cooldown" then
		local d = T.db()
		if T.state(item, now) == "done" and d.cdTicks[id] then d.cdTicks[id] = nil else d.cdTicks[id] = now end
		return
	end
	local db, key = T.db(), T.periodKey(item, now)
	if db.ticks[id] == key then db.ticks[id] = nil else db.ticks[id] = key end
end

---------------------------------------------------------------- data access, filters, summary
function T.db()
	Top1DB = type(Top1DB) == "table" and Top1DB or {}
	local d = Top1DB
	d.ticks = type(d.ticks) == "table" and d.ticks or {}
	d.minimap = type(d.minimap) == "table" and d.minimap or { angle = 200 }
	d.tab = d.tab or "now"
	d.folded = type(d.folded) == "table" and d.folded or {}
	d.cdTicks = type(d.cdTicks) == "table" and d.cdTicks or {}
	if d.hideDone == nil then d.hideDone = false end
	if d.showFuture == nil then d.showFuture = true end
	return d
end
function T.items() return (Top1Data and Top1Data.items) or {} end
function T.byId(id) for _, it in ipairs(T.items()) do if it.id == id then return it end end end

local RANK = { todo = 1, soon = 2, info = 3, done = 4, locked = 5, over = 6 }
-- what each line feeds: the list is grouped by these, in this order (his end goals first)
local GOALS = {
	{ key = "pvp-rank", label = "PvP rank", end_ = "top 1% PvP", icon = "Interface\\Icons\\INV_BannerPVP_02", c = { 1, 0.35, 0.3 } },
	{ key = "pvp-gear", label = "PvP gear and kit", end_ = "top 1% PvP", icon = "Interface\\Icons\\INV_Shield_05", c = { 1, 0.55, 0.3 } },
	{ key = "pve-gear", label = "PvE gear, keys and attunements", end_ = "top 1% Affliction", icon = "Interface\\Icons\\INV_Misc_Head_Dragon_01", c = { 0.65, 0.45, 1 } },
	{ key = "pve-dps", label = "PvE damage boosts", end_ = "top 1% Affliction", icon = "Interface\\Icons\\Spell_Shadow_ShadowBolt", c = { 0.8, 0.5, 1 } },
	{ key = "level60", label = "Reach 60", end_ = "60 ASAP", icon = "Interface\\Icons\\INV_Misc_Book_09", c = { 0.35, 0.8, 1 } },
	{ key = "legacy", label = "Legacy points", end_ = "account power", icon = "Interface\\Icons\\INV_Misc_Gem_Pearl_04", c = { 0.4, 0.9, 0.8 } },
	{ key = "gold", label = "Gold", end_ = "training, gear and consumables", icon = "Interface\\Icons\\INV_Misc_Coin_01", c = { 1, 0.82, 0 } },
	{ key = "profession", label = "Professions", end_ = "consumables and gadgets", icon = "Interface\\Icons\\Trade_Alchemy", c = { 0.5, 0.85, 0.4 } },
	{ key = "rep", label = "Reputation", end_ = "rewards and discounts", icon = "Interface\\Icons\\INV_Scroll_03", c = { 0.6, 0.75, 0.9 } },
	{ key = "fun", label = "Also worth it", end_ = "extras", icon = "Interface\\Icons\\INV_Misc_Gift_01", c = { 1, 0.45, 0.75 } },
}
T.GOALS = GOALS
local GOAL_OF_CAT = { pvp = "pvp-rank", leveling = "level60", pve = "pve-gear", gold = "gold", legacy = "legacy", profession = "profession", event = "fun", rep = "rep" }
function T.goalOf(it)
	local g = it.goal or GOAL_OF_CAT[it.cat or ""] or "fun"
	for i, x in ipairs(GOALS) do if x.key == g then return x, i end end
	return GOALS[#GOALS], #GOALS
end
local TABS = {
	{ key = "now", label = "Now" }, { key = "daily", label = "Daily" }, { key = "weekly", label = "Weekly" },
	{ key = "event", label = "Events" }, { key = "all", label = "All" },
}
T.TABS = TABS
function T.list(tab, now)
	now = now or T.now()
	local db, out = T.db(), {}
	for _, it in ipairs(T.items()) do
		local st, txt, left = T.state(it, now)
		local keep = true
		if tab == "now" then keep = st == "todo" or (st == "soon" and left and left < 3 * DAY)
		elseif tab == "daily" then keep = it.cadence == "daily" or it.cadence == "cooldown"
		elseif tab == "weekly" then keep = it.cadence == "weekly" or it.cadence == "biweekly" or it.cadence == "lockout" or it.cadence == "monthly"
		elseif tab == "event" then keep = it.cadence == "event"
		end
		if keep and db.hideDone and st == "done" then keep = false end
		if keep and not db.showFuture and (st == "locked" or st == "over") then keep = false end
		if keep and tab ~= "all" and st == "over" then keep = false end
		if keep then out[#out + 1] = { item = it, st = st, txt = txt, left = left } end
	end
	table.sort(out, function(a, b)
		local _, ga = T.goalOf(a.item); local _, gb = T.goalOf(b.item)
		if ga ~= gb then return ga < gb end
		if RANK[a.st] ~= RANK[b.st] then return RANK[a.st] < RANK[b.st] end
		if (a.item.prio or 3) ~= (b.item.prio or 3) then return (a.item.prio or 3) < (b.item.prio or 3) end
		return (a.item.name or "") < (b.item.name or "")
	end)
	-- a header before each goal: how much of that goal's current work is done, and whether it is folded
	local grouped, i = {}, 1
	while i <= #out do
		local g = T.goalOf(out[i].item)
		local j, done, total = i, 0, 0
		while j <= #out and T.goalOf(out[j].item) == g do
			if out[j].st == "done" or out[j].st == "todo" then total = total + 1; if out[j].st == "done" then done = done + 1 end end
			j = j + 1
		end
		local folded = db.folded and db.folded[g.key]
		grouped[#grouped + 1] = { header = g, done = done, total = total, count = j - i, folded = folded }
		if not folded then for k = i, j - 1 do grouped[#grouped + 1] = out[k] end end
		i = j
	end
	return grouped
end

-- counts for the header and the minimap tooltip
function T.summary(now)
	now = now or T.now()
	local s = { daily = { 0, 0 }, weekly = { 0, 0 }, events = 0, top = {} }
	for _, it in ipairs(T.items()) do
		local st = T.state(it, now)
		local bucket = ((it.cadence == "daily" or it.cadence == "cooldown") and s.daily) or ((it.cadence == "weekly" or it.cadence == "biweekly" or it.cadence == "lockout") and s.weekly) or nil
		if bucket and (st == "todo" or st == "done") then bucket[2] = bucket[2] + 1; if st == "done" then bucket[1] = bucket[1] + 1 end end
		if it.cadence == "event" and st == "todo" then s.events = s.events + 1 end
		if st == "todo" and (it.prio or 3) == 1 then s.top[#s.top + 1] = it.name end
	end
	return s
end

---------------------------------------------------------------- waypoints
local mapIds
local function mapIdOf(zone)
	if not zone then return nil end
	if not mapIds then
		mapIds = {}
		if C_Map and C_Map.GetMapInfo then
			for id = 1, 2600 do
				local info = call(C_Map.GetMapInfo, id)
				if type(info) == "table" and str(info.name) and (info.mapType == 3 or info.mapType == 4 or info.mapType == 5) then
					local k = info.name:lower()
					if not mapIds[k] or info.mapType == 3 then mapIds[k] = id end
				end
			end
		end
	end
	return mapIds[zone:lower()]
end
T.mapIdOf = mapIdOf
function T.waypoint(item)
	if not (item and item.zone and item.x and item.y) then return false, "no place known" end
	local m = mapIdOf(item.zone)
	if not m then return false, "unknown zone " .. item.zone end
	local title = "top1: " .. (item.name or "?") .. (item.npc and (" (" .. item.npc .. ")") or "")
	if TomTom and TomTom.AddWaypoint then
		local ok = pcall(TomTom.AddWaypoint, TomTom, m, item.x / 100, item.y / 100, { title = title, persistent = false, minimap = true, world = true, crazy = true })
		if ok then return true, "TomTom" end
	end
	if C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
		local ok = pcall(function() C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(m, item.x / 100, item.y / 100)) end)
		if ok then pcall(function() C_SuperTrack.SetSuperTrackedUserWaypoint(true) end); return true, "map pin" end
	end
	return false, "no waypoint addon"
end

---------------------------------------------------------------- look
local C = {
	gold = { 1, 0.82, 0 }, text = { 0.92, 0.92, 0.92 }, dim = { 0.6, 0.6, 0.62 }, green = { 0.35, 0.85, 0.4 }, red = { 1, 0.35, 0.3 },
	blue = { 0.4, 0.7, 1 }, bg = { 0.05, 0.05, 0.07, 0.94 }, row = { 1, 1, 1, 0.04 }, rowHi = { 1, 0.82, 0, 0.12 }, sel = { 1, 0.82, 0, 0.22 },
}
local CAD = { daily = { "Daily", 0.35, 0.75, 1 }, weekly = { "Weekly", 0.75, 0.5, 1 }, biweekly = { "Every 2 weeks", 0.75, 0.5, 1 },
	monthly = { "Monthly", 1, 0.6, 0.3 }, event = { "Event", 1, 0.45, 0.75 }, lockout = { "Lockout", 1, 0.35, 0.3 }, cooldown = { "Cooldown", 0.4, 0.9, 0.8 } }
local PRIO = { { 1, 0.5, 0.1 }, { 0.3, 0.6, 1 }, { 0.45, 0.45, 0.5 } }
local STATE = { done = C.green, todo = C.gold, soon = { 1, 0.45, 0.75 }, info = C.blue, locked = C.dim, over = C.dim }
local FONT = STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
local ICON = "Interface\\Icons\\INV_Crown_01"

local function hex(c) return fmt("|cff%02x%02x%02x", floor(c[1] * 255), floor(c[2] * 255), floor(c[3] * 255)) end
local function iconOf(item)
	if item.icon then return item.icon end
	if item.spell then
		local t = (C_Spell and C_Spell.GetSpellTexture and call(C_Spell.GetSpellTexture, item.spell)) or (GetSpellTexture and call(GetSpellTexture, item.spell))
		if plain(t) then return t end
	end
	if item.item then
		local t = (C_Item and C_Item.GetItemIconByID and call(C_Item.GetItemIconByID, item.item)) or (GetItemIcon and call(GetItemIcon, item.item))
		if plain(t) then return t end
	end
	local byCat = { pvp = "Interface\\Icons\\INV_BannerPVP_02", leveling = "Interface\\Icons\\INV_Misc_Book_09", pve = "Interface\\Icons\\INV_Misc_Head_Dragon_01",
		gold = "Interface\\Icons\\INV_Misc_Coin_01", legacy = "Interface\\Icons\\INV_Misc_Gem_Pearl_04", profession = "Interface\\Icons\\Trade_Alchemy",
		event = "Interface\\Icons\\INV_Misc_Gift_01", rep = "Interface\\Icons\\INV_Scroll_03" }
	return byCat[item.cat] or "Interface\\Icons\\INV_Misc_QuestionMark"
end
T.iconOf = iconOf

local function fs(parent, size, c, flags)
	local f = parent:CreateFontString(nil, "OVERLAY")
	f:SetFont(FONT, size, flags or "")
	if c then f:SetTextColor(c[1], c[2], c[3]) end
	f:SetJustifyH("LEFT")
	return f
end
-- one line, cut with "..." when too long (WoW wraps by default and lines then overlap)
local function numOf(f, m) local ok, v = pcall(f[m], f); return (ok and type(v) == "number") and v or 0 end
local function oneLine(f, w, h)
	f:SetWidth(w); f:SetHeight(h or 14)
	if f.SetWordWrap then f:SetWordWrap(false) end
	if f.SetNonSpaceWrap then f:SetNonSpaceWrap(false) end
	if f.SetMaxLines then f:SetMaxLines(1) end
	return f
end
local function solid(parent, layer, c)
	local t = parent:CreateTexture(nil, layer or "BACKGROUND")
	t:SetColorTexture(c[1], c[2], c[3], c[4] or 1)
	return t
end
local function backdrop(f, bg, edge)
	if f.SetBackdrop then
		f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", tile = false, edgeSize = 14,
			insets = { left = 3, right = 3, top = 3, bottom = 3 } })
		f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1)
		f:SetBackdropBorderColor(edge[1], edge[2], edge[3], edge[4] or 1)
	else
		local t = solid(f, "BACKGROUND", bg); t:SetAllPoints()
	end
end

---------------------------------------------------------------- the window

local ROWS, ROW_H = 10, 38
T.ui = {}

local function button(parent, text, w, onClick)
	local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
	b:SetSize(w, 22)
	backdrop(b, { 0.12, 0.12, 0.15, 1 }, { 0.35, 0.35, 0.4, 1 })
	b.label = fs(b, 11, C.text); b.label:SetPoint("CENTER"); b.label:SetJustifyH("CENTER"); b.label:SetText(text)
	b:SetScript("OnClick", onClick)
	b:SetScript("OnEnter", function(self) if self.SetBackdropBorderColor then self:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 1) end end)
	b:SetScript("OnLeave", function(self) if self.SetBackdropBorderColor and not self.active then self:SetBackdropBorderColor(0.35, 0.35, 0.4, 1) end end)
	return b
end
local function setActive(b, on)
	b.active = on
	if b.SetBackdropBorderColor then
		if on then b:SetBackdropBorderColor(C.gold[1], C.gold[2], C.gold[3], 1); b:SetBackdropColor(0.25, 0.2, 0.05, 1)
		else b:SetBackdropBorderColor(0.35, 0.35, 0.4, 1); b:SetBackdropColor(0.12, 0.12, 0.15, 1) end
	end
	b.label:SetTextColor(on and C.gold[1] or C.text[1], on and C.gold[2] or C.text[2], on and C.gold[3] or C.text[3])
end

local function pill(parent, w)
	local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
	p:SetSize(w, 24)
	backdrop(p, { 0.1, 0.1, 0.13, 1 }, { 0.3, 0.3, 0.35, 1 })
	p.text = fs(p, 11, C.text); p.text:SetPoint("CENTER"); p.text:SetJustifyH("CENTER")
	return p
end

function T.build()
	if T.ui.frame then return T.ui.frame end
	local ui = T.ui
	local f = CreateFrame("Frame", "Top1Frame", UIParent, "BackdropTemplate")
	ui.frame = f
	f:SetSize(780, 566); f:SetPoint("CENTER"); f:SetFrameStrata("HIGH"); f:SetClampedToScreen(true)
	f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); local p, _, rp, x, y = self:GetPoint(); T.db().pos = { p, rp, x, y } end)
	backdrop(f, C.bg, { 0.55, 0.45, 0.15, 1 })
	if UISpecialFrames then table.insert(UISpecialFrames, "Top1Frame") end      -- Escape closes it
	f:Hide()

	-- header
	local crest = f:CreateTexture(nil, "ARTWORK"); crest:SetSize(34, 34); crest:SetPoint("TOPLEFT", 14, -12); crest:SetTexture(ICON)
	if crest.SetTexCoord then crest:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
	local title = fs(f, 20, C.gold, "OUTLINE"); title:SetPoint("TOPLEFT", crest, "TOPRIGHT", 10, -1); title:SetText("top1")
	ui.sub = fs(f, 11, C.dim); ui.sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3)
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton"); close:SetPoint("TOPRIGHT", -4, -4)
	close:SetScript("OnClick", function() f:Hide() end)

	ui.weeklyPill = pill(f, 170); ui.weeklyPill:SetPoint("TOPRIGHT", -40, -14)
	ui.dailyPill = pill(f, 170); ui.dailyPill:SetPoint("RIGHT", ui.weeklyPill, "LEFT", -8, 0)
	local rule = solid(f, "ARTWORK", { C.gold[1], C.gold[2], C.gold[3], 0.35 }); rule:SetHeight(1)
	rule:SetPoint("TOPLEFT", 12, -50); rule:SetPoint("TOPRIGHT", -12, -50)

	-- progress bars for today and this week
	local function bar(label, y)
		local holder = CreateFrame("Frame", nil, f)
		holder:SetSize(360, 14); holder:SetPoint("TOPLEFT", 16, y)
		local l = fs(holder, 10, C.dim); l:SetPoint("LEFT"); l:SetText(label); l:SetWidth(60)
		local back = solid(holder, "BACKGROUND", { 1, 1, 1, 0.08 }); back:SetPoint("LEFT", 62, 0); back:SetSize(230, 8)
		local fill = solid(holder, "ARTWORK", { C.gold[1], C.gold[2], C.gold[3], 0.9 }); fill:SetPoint("LEFT", back, "LEFT"); fill:SetSize(1, 8)
		local n = fs(holder, 10, C.text); n:SetPoint("LEFT", back, "RIGHT", 8, 0)
		return { fill = fill, n = n, w = 230 }
	end
	ui.todayBar = bar("Today", -58)
	ui.weekBar = bar("This week", -74)
	-- the one thing to do next (top priority, open, nearest goal first)
	ui.nextLbl = fs(f, 10, C.dim); ui.nextLbl:SetPoint("TOPLEFT", 420, -60); ui.nextLbl:SetText("DO NEXT")
	ui.nextTxt = fs(f, 12, C.text); ui.nextTxt:SetPoint("TOPLEFT", ui.nextLbl, "TOPRIGHT", 8, 1); ui.nextTxt:SetWidth(290)
	ui.nextSub = fs(f, 10, { 0.67, 0.67, 0.67 }); ui.nextSub:SetPoint("TOPLEFT", ui.nextLbl, "BOTTOMLEFT", 0, -5); ui.nextSub:SetWidth(345)
	if ui.nextSub.SetWordWrap then ui.nextSub:SetWordWrap(false); ui.nextTxt:SetWordWrap(false) end
	ui.nextBtn = CreateFrame("Button", nil, f); ui.nextBtn:SetPoint("TOPLEFT", ui.nextLbl, "TOPLEFT"); ui.nextBtn:SetSize(345, 32)
	ui.nextBtn:SetScript("OnClick", function() if ui.nextId then ui.selected = ui.nextId; T.refresh() end end)

	-- tabs and toggles
	ui.tabs = {}
	local prev
	for i, t in ipairs(TABS) do
		local b = button(f, t.label, 74, function() T.db().tab = t.key; ui.offset = 0; T.refresh() end)
		if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 14, -96) end
		ui.tabs[t.key] = b; prev = b
	end
	ui.hideDone = button(f, "Hide done", 90, function() local d = T.db(); d.hideDone = not d.hideDone; T.refresh() end)
	ui.hideDone:SetPoint("TOPRIGHT", -112, -96)
	ui.future = button(f, "Show locked", 90, function() local d = T.db(); d.showFuture = not d.showFuture; T.refresh() end)
	ui.future:SetPoint("LEFT", ui.hideDone, "RIGHT", 6, 0)

	-- list (left)
	local list = CreateFrame("Frame", nil, f, "BackdropTemplate")
	list:SetPoint("TOPLEFT", 12, -124); list:SetSize(420, ROWS * ROW_H + 8)
	backdrop(list, { 0, 0, 0, 0.35 }, { 0.2, 0.2, 0.25, 1 })
	ui.list = list
	list:EnableMouseWheel(true)
	list:SetScript("OnMouseWheel", function(_, d) ui.offset = max(0, min((ui.offset or 0) - d, max(0, #(ui.data or {}) - ROWS))); T.drawRows() end)
	ui.rows = {}
	for i = 1, ROWS do
		local r = CreateFrame("Button", nil, list)
		r:SetSize(412, ROW_H - 2); r:SetPoint("TOPLEFT", 4, -4 - (i - 1) * ROW_H)
		r.bg = solid(r, "BACKGROUND", C.row); r.bg:SetAllPoints()
		r.stripe = solid(r, "ARTWORK", PRIO[3]); r.stripe:SetPoint("TOPLEFT"); r.stripe:SetPoint("BOTTOMLEFT"); r.stripe:SetWidth(3)
		r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(28, 28); r.icon:SetPoint("LEFT", 8, 0)
		if r.icon.SetTexCoord then r.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
		r.name = oneLine(fs(r, 12, C.text), 236, 15); r.name:SetPoint("TOPLEFT", 44, -4)
		r.meta = oneLine(fs(r, 10, C.dim), 236, 12); r.meta:SetPoint("BOTTOMLEFT", 44, 5)
		r.status = oneLine(fs(r, 10, C.gold), 96, 12); r.status:SetPoint("RIGHT", -32, 0); r.status:SetJustifyH("RIGHT")
		r.check = CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate"); r.check:SetSize(22, 22); r.check:SetPoint("RIGHT", -4, 0)
		r.check:SetScript("OnClick", function(self) if r.entry and r.entry.item then T.toggle(r.entry.item.id); T.refresh() end end)
		r:SetScript("OnClick", function()
			local e = r.entry
			if not e then return end
			if e.header then local f = T.db().folded; f[e.header.key] = not f[e.header.key] or nil; T.refresh(); return end
			ui.selected = e.item.id; T.refresh()
		end)
		r:SetScript("OnEnter", function() if r.entry and r.entry.item and r.entry.item.id ~= ui.selected then r.bg:SetColorTexture(C.rowHi[1], C.rowHi[2], C.rowHi[3], C.rowHi[4]) end end)
		r:SetScript("OnLeave", function() T.drawRows() end)
		ui.rows[i] = r
	end
	ui.empty = fs(list, 12, C.dim); ui.empty:SetPoint("CENTER"); ui.empty:SetJustifyH("CENTER")
	ui.scrollHint = fs(f, 10, C.dim); ui.scrollHint:SetPoint("TOPLEFT", list, "BOTTOMLEFT", 2, -4)

	-- details (right)
	local d = CreateFrame("Frame", nil, f, "BackdropTemplate")
	d:SetPoint("TOPLEFT", list, "TOPRIGHT", 10, 0); d:SetPoint("BOTTOMRIGHT", -12, 36)
	backdrop(d, { 0.08, 0.08, 0.1, 0.9 }, { 0.3, 0.27, 0.15, 1 })
	ui.detail = d
	d.icon = d:CreateTexture(nil, "ARTWORK"); d.icon:SetSize(44, 44); d.icon:SetPoint("TOPLEFT", 12, -12)
	if d.icon.SetTexCoord then d.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
	d.name = fs(d, 15, C.gold); d.name:SetPoint("TOPLEFT", d.icon, "TOPRIGHT", 10, -2); d.name:SetWidth(240)
	if d.name.SetMaxLines then d.name:SetMaxLines(2) end
	d.badge = fs(d, 10, C.dim); d.badge:SetPoint("TOPLEFT", d.name, "BOTTOMLEFT", 0, -4); d.badge:SetWidth(240)
	-- the body scrolls with the mouse wheel when it is longer than the pane
	d.scroll = CreateFrame("ScrollFrame", nil, d)
	d.scroll:SetPoint("TOPLEFT", 12, -78); d.scroll:SetPoint("BOTTOMRIGHT", -12, 46)
	d.inner = CreateFrame("Frame", nil, d.scroll); d.inner:SetSize(300, 10)
	d.scroll:SetScrollChild(d.inner)
	d.body = fs(d.inner, 11, C.text); d.body:SetPoint("TOPLEFT", 0, 0); d.body:SetWidth(300)
	if d.body.SetSpacing then d.body:SetSpacing(3) end
	if d.body.SetJustifyV then d.body:SetJustifyV("TOP") end
	d.more = fs(d, 10, C.dim); d.more:SetPoint("BOTTOMRIGHT", -14, 46); d.more:SetText("scroll for more")
	d.scroll:EnableMouseWheel(true)
	d.scroll:SetScript("OnMouseWheel", function(self, delta)
		local maxV = max(0, numOf(d.body, "GetStringHeight") - numOf(self, "GetHeight") + 6)
		local v = max(0, min(maxV, numOf(self, "GetVerticalScroll") - delta * 34))
		self:SetVerticalScroll(v)
		if v >= maxV - 1 then d.more:Hide() elseif maxV > 0 then d.more:Show() end
	end)
	d.way = button(d, "Set waypoint", 120, function() local it = T.byId(ui.selected); local ok, how = T.waypoint(it); T.say(ok and ("waypoint set (" .. how .. ")") or ("no waypoint: " .. how)) end)
	d.way:SetPoint("BOTTOMLEFT", 12, 12)
	d.tick = button(d, "Mark done", 110, function() if ui.selected then T.toggle(ui.selected); T.refresh() end end)
	d.tick:SetPoint("LEFT", d.way, "RIGHT", 8, 0)
	d.hint = fs(d, 12, C.dim); d.hint:SetPoint("CENTER"); d.hint:SetJustifyH("CENTER"); d.hint:SetText("Pick a line on the left")

	ui.foot = fs(f, 10, C.dim); ui.foot:SetPoint("BOTTOMLEFT", 16, 14); ui.foot:SetWidth(740)

	local p = T.db().pos
	if type(p) == "table" and p[1] then f:ClearAllPoints(); f:SetPoint(p[1], UIParent, p[2], p[3], p[4]) end
	f:SetScript("OnShow", function() T.refresh() end)
	return f
end

function T.say(msg) if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cffffd100top1|r: " .. tostring(msg)) end end

local function setBar(b, done, total)
	local w = (total > 0) and floor(b.w * done / total) or 0
	if w < 1 then b.fill:Hide() else b.fill:Show(); b.fill:SetWidth(w) end
	b.n:SetText(fmt("%d / %d", done, total))
end

function T.drawRows()
	local ui = T.ui
	if not ui.rows then return end
	local data = ui.data or {}
	for i, r in ipairs(ui.rows) do
		local e = data[(ui.offset or 0) + i]
		r.entry = e
		if e and e.header then
			local g = e.header
			r:Show(); r.check:Hide()
			r.icon:SetTexture(g.icon); r.icon:SetSize(18, 18); r.icon:SetPoint("LEFT", 13, 0)
			r.stripe:SetColorTexture(g.c[1], g.c[2], g.c[3], 1)
			r.bg:SetColorTexture(g.c[1], g.c[2], g.c[3], 0.09)
			r.name:SetText((e.folded and "+  " or "-  ") .. string.upper(g.label)); r.name:SetTextColor(g.c[1], g.c[2], g.c[3])
			r.meta:SetText("for " .. g.end_ .. "  ·  " .. e.count .. (e.count == 1 and " line" or " lines") .. (e.folded and "  ·  click to open" or ""))
			r.status:SetTextColor(C.text[1], C.text[2], C.text[3])
			r.status:SetText(e.total > 0 and fmt("%d / %d done", e.done, e.total) or "")
		elseif e then
			local it = e.item
			r:Show(); r.icon:SetSize(28, 28); r.icon:SetPoint("LEFT", 8, 0)
			r.icon:SetTexture(iconOf(it))
			local pc = PRIO[it.prio or 3] or PRIO[3]
			r.stripe:SetColorTexture(pc[1], pc[2], pc[3], 1)
			local cad = CAD[it.cadence] or { it.cadence or "?", 0.7, 0.7, 0.7 }
			r.name:SetText(it.name or it.id)
			local dim = e.st == "done" or e.st == "locked" or e.st == "over"
			r.name:SetTextColor(dim and 0.6 or C.text[1], dim and 0.6 or C.text[2], dim and 0.62 or C.text[3])
			r.meta:SetText(hex({ cad[2], cad[3], cad[4] }) .. cad[1] .. "|r  ·  " .. (it.contrib or it.reward or it.zone or ""))
			local sc = STATE[e.st] or C.text
			r.status:SetTextColor(sc[1], sc[2], sc[3]); r.status:SetText((e.st == "done" and "Done · " or "") .. (e.txt or ""))
			local canTick = (e.st == "todo" or e.st == "done") and it.cadence ~= "lockout"
			if canTick then r.check:Show(); r.check:SetChecked(e.st == "done") else r.check:Hide() end
			if it.id == ui.selected then r.bg:SetColorTexture(C.sel[1], C.sel[2], C.sel[3], C.sel[4])
			else r.bg:SetColorTexture(C.row[1], C.row[2], C.row[3], C.row[4]) end
		else
			r:Hide()
		end
	end
	ui.empty:SetText(#data == 0 and "Nothing here right now" or "")
	ui.scrollHint:SetText(#data > ROWS and fmt("%d-%d of %d  (mouse wheel to scroll)", (ui.offset or 0) + 1, min(#data, (ui.offset or 0) + ROWS), #data) or "")
end

function T.detailText(it, now)
	now = now or T.now()
	local st, txt = T.state(it, now)
	local L = {}
	local function add(label, v) if v and v ~= "" then L[#L + 1] = hex(C.gold) .. label .. "|r  " .. v end end
	local g = T.goalOf(it)
	L[#L + 1] = hex(g.c) .. g.label .. "|r  |cff888888for " .. g.end_ .. "|r"
	add("Helps", it.contrib)
	add("Why", it.why)
	add("Reward", it.reward)
	add("When", it.when)
	local ws = windowsOf(it)
	if #ws > 0 then
		local parts = {}
		for i = 1, min(4, #ws) do local w = ws[i]; local b = epochOf(w.to, true); if not b or b >= now then parts[#parts + 1] = w.from:sub(6) .. " to " .. w.to:sub(6) .. (w.label and (" (" .. w.label .. ")") or "") end end
		if #parts > 0 then add("Dates", table.concat(parts, "; ")) end
	end
	if not it.zone then add("Where", "anywhere") end
	if it.zone then add("Where", it.zone .. ((it.x and it.y) and fmt(" %.1f, %.1f", it.x, it.y) or "") .. (it.npc and (" · " .. it.npc) or "")) end
	add("Needs", it.unlock or (it.minlevel and ("level " .. it.minlevel)) or nil)
	if type(it.how) == "table" and #it.how > 0 then
		L[#L + 1] = hex(C.gold) .. "How|r"
		for i, s in ipairs(it.how) do L[#L + 1] = fmt("  %d. %s", i, s) end
	end
	if type(it.quests) == "table" and #it.quests > 0 then
		local q = {}
		for _, id in ipairs(it.quests) do q[#q + 1] = (questDone(id) and "|cff5fd35f" or "|cffbbbbbb") .. id .. "|r" end
		add("Quests", table.concat(q, ", ") .. (it.questMode == "all" and " (all)" or ""))
	end
	if type(it.src) == "table" and #it.src > 0 then
		local src = {}
		for i = 1, min(3, #it.src) do src[#src + 1] = (tostring(it.src[i]):gsub("^https?://", ""):gsub("^www%.", "")) end
		L[#L + 1] = "|cff777777Sources: " .. table.concat(src, "; ") .. "|r"
	end
	L[#L + 1] = (it.confirmed == false) and "|cffff9933Unconfirmed: sources disagree, check in game.|r" or "|cff888888Checked against two or more sources.|r"
	return table.concat(L, "\n"), st, txt
end

function T.drawDetail()
	local ui = T.ui
	local d = ui.detail
	if not d then return end
	local it = ui.selected and T.byId(ui.selected)
	if not it then
		d.icon:Hide(); d.name:SetText(""); d.badge:SetText(""); d.body:SetText(""); d.way:Hide(); d.tick:Hide(); d.more:Hide(); d.hint:Show()
		return
	end
	d.hint:Hide(); d.icon:Show(); d.icon:SetTexture(iconOf(it))
	local body, st, txt = T.detailText(it)
	d.name:SetText(it.name or it.id)
	local cad = CAD[it.cadence] or { it.cadence or "?", 0.7, 0.7, 0.7 }
	local sc = STATE[st] or C.text
	d.badge:SetText(hex({ cad[2], cad[3], cad[4] }) .. cad[1] .. "|r  ·  " .. hex(sc) .. (st == "done" and "Done, " or "") .. (txt or "") .. "|r" ..
		"  ·  priority " .. (it.prio or 3))
	d.body:SetText(body)
	local h = numOf(d.body, "GetStringHeight")
	d.inner:SetHeight(max(10, h + 6))
	-- the window refreshes every second: keep his scroll position, go to the top only for a new line
	local maxV = max(0, h - numOf(d.scroll, "GetHeight") + 6)
	local v = (d.shown == it.id) and min(numOf(d.scroll, "GetVerticalScroll"), maxV) or 0
	d.shown = it.id
	d.scroll:SetVerticalScroll(v)
	if maxV > 0 and v < maxV - 1 then d.more:Show() else d.more:Hide() end
	if it.zone and it.x then d.way:Show() else d.way:Hide() end
	if (st == "todo" or st == "done") and it.cadence ~= "lockout" then
		d.tick:Show(); d.tick.label:SetText(st == "done" and "Undo" or (it.cadence == "cooldown" and "Used it now" or "Mark done"))
	else d.tick:Hide() end
end

function T.refresh()
	local ui = T.ui
	if not (ui.frame and ui.frame:IsShown()) then T.updateButton(); return end
	local db, now = T.db(), T.now()
	ui.data = T.list(db.tab, now)
	ui.offset = min(ui.offset or 0, max(0, #ui.data - ROWS))
	for k, b in pairs(ui.tabs) do setActive(b, k == db.tab) end
	setActive(ui.hideDone, db.hideDone); setActive(ui.future, db.showFuture)
	local name = str(call(UnitName, "player")) or "you"
	ui.sub:SetText(fmt("%s, level %d  ·  everything that resets, ranked for your goals", name, level()))
	ui.dailyPill.text:SetText("Daily reset  " .. hex(C.gold) .. T.dur(T.nextDaily(now) - now) .. "|r")
	ui.weeklyPill.text:SetText("Weekly reset  " .. hex(C.gold) .. T.dur(T.nextWeekly(now) - now) .. "|r")
	local s = T.summary(now)
	setBar(ui.todayBar, s.daily[1], s.daily[2]); setBar(ui.weekBar, s.weekly[1], s.weekly[2])
	if not ui.selected then for _, e in ipairs(ui.data) do if e.item then ui.selected = e.item.id; break end end end
	T.drawRows(); T.drawDetail()
	local r = cfg()
	ui.foot:SetText(fmt("Left edge: |cffff8019orange|r top priority, |cff4d99ffblue|r worth it, |cff737380grey|r when convenient  ·  data %s, %d tracked  ·  resets %s  ·  /top1",
		(Top1Data and Top1Data.updated) or "?", #T.items(), (num(call(GetQuestResetTime)) and "from the game" or (r.confirmed and "researched" or "estimated"))))
	-- do next: the first open line of the highest priority
	local best
	for _, e in ipairs(T.list("all", now)) do
		if e.item and e.st == "todo" and (not best or (e.item.prio or 3) < (best.item.prio or 3)) then best = e end
	end
	ui.nextId = best and best.item.id or nil
	if best then
		local g = T.goalOf(best.item)
		ui.nextTxt:SetText(hex(C.gold) .. (best.item.name or "") .. "|r  " .. hex(g.c) .. g.label .. "|r")
		ui.nextSub:SetText(best.item.contrib or best.item.reward or "")
	else ui.nextTxt:SetText("|cff5fd35fAll caught up for now.|r"); ui.nextSub:SetText("") end
	T.updateButton()
end

function T.toggleWindow()
	local f = T.build()
	if f:IsShown() then f:Hide() else f:Show() end
end

---------------------------------------------------------------- minimap button
function T.buildButton()
	if T.ui.button or not Minimap then return end
	local b = CreateFrame("Button", "Top1MinimapButton", Minimap)
	T.ui.button = b
	b:SetSize(31, 31); b:SetFrameStrata("MEDIUM"); b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp"); b:RegisterForDrag("LeftButton")
	if b.SetHighlightTexture then b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight") end
	local icon = b:CreateTexture(nil, "BACKGROUND"); icon:SetSize(20, 20); icon:SetPoint("TOPLEFT", 7, -6); icon:SetTexture(ICON)
	if icon.SetTexCoord then icon:SetTexCoord(0.07, 0.93, 0.07, 0.93) end
	local border = b:CreateTexture(nil, "OVERLAY"); border:SetSize(53, 53); border:SetPoint("TOPLEFT"); border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	b.count = fs(b, 10, C.gold, "OUTLINE"); b.count:SetPoint("BOTTOMRIGHT", 2, 0); b.count:SetJustifyH("RIGHT")
	local function place()
		local a = math.rad(T.db().minimap.angle or 200)
		b:ClearAllPoints(); b:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * 80, math.sin(a) * 80)
	end
	place()
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local mx, my = Minimap:GetCenter()
			local cx, cy = GetCursorPosition()
			local sc = Minimap:GetEffectiveScale()
			if mx and cx then T.db().minimap.angle = math.deg(math.atan2(cy / sc - my, cx / sc - mx)); place() end
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnClick", function(_, btn)
		if btn == "RightButton" then local d = T.db(); d.tab = "now"; T.build():Show(); T.refresh() else T.toggleWindow() end
	end)
	b:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:AddLine("top1", C.gold[1], C.gold[2], C.gold[3])
		local now = T.now(); local s = T.summary(now)
		GameTooltip:AddDoubleLine("Daily reset", T.dur(T.nextDaily(now) - now), 0.8, 0.8, 0.8, 1, 1, 1)
		GameTooltip:AddDoubleLine("Weekly reset", T.dur(T.nextWeekly(now) - now), 0.8, 0.8, 0.8, 1, 1, 1)
		GameTooltip:AddDoubleLine("Today", fmt("%d / %d done", s.daily[1], s.daily[2]), 0.8, 0.8, 0.8, 1, 1, 1)
		GameTooltip:AddDoubleLine("This week", fmt("%d / %d done", s.weekly[1], s.weekly[2]), 0.8, 0.8, 0.8, 1, 1, 1)
		if s.events > 0 then GameTooltip:AddDoubleLine("Events on now", tostring(s.events), 0.8, 0.8, 0.8, 1, 0.45, 0.75) end
		if #s.top > 0 then
			GameTooltip:AddLine(" ")
			GameTooltip:AddLine("Top priority left:", 1, 0.5, 0.1)
			for i = 1, min(5, #s.top) do GameTooltip:AddLine("  " .. s.top[i], 1, 1, 1) end
		end
		GameTooltip:AddLine(" ")
		GameTooltip:AddLine("Click: open  ·  Right-click: what to do now  ·  Drag: move", 0.6, 0.6, 0.6)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
end

function T.updateButton()
	local b = T.ui.button
	if not b then return end
	local s = T.summary()
	b.count:SetText(#s.top > 0 and tostring(#s.top) or "")
end

---------------------------------------------------------------- events
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
for _, e in ipairs({ "QUEST_TURNED_IN", "PLAYER_LEVEL_UP", "UPDATE_INSTANCE_INFO", "QUEST_LOG_UPDATE" }) do pcall(ev.RegisterEvent, ev, e) end
local pending = false
ev:SetScript("OnEvent", function(_, e)
	if e == "PLAYER_LOGIN" then
		T.db()
		pcall(T.buildButton)
		if RequestRaidInfo then pcall(RequestRaidInfo) end
		if C_Timer and C_Timer.NewTicker then
			C_Timer.NewTicker(1, function() if T.ui.frame and T.ui.frame:IsShown() then pcall(T.refresh) end end)        -- live countdowns while open
			C_Timer.NewTicker(60, function() pcall(T.updateButton) end)
		end
		pcall(T.updateButton)
		return
	end
	if pending then return end
	pending = true
	local function go() pending = false; pcall(T.refresh) end
	if C_Timer and C_Timer.After then C_Timer.After(0.5, go) else go() end
end)

SLASH_TOP11 = "/top1"
SlashCmdList = SlashCmdList or {}
SlashCmdList.TOP1 = function(msg)
	msg = (msg or ""):lower()
	if msg == "reset" then Top1DB = nil; T.db(); T.say("hand ticks and window position cleared"); T.refresh(); return end
	T.toggleWindow()
end
