-- WarlockSense: read-only data collectors for the WoW Mentor stack (WoW Forever 1.60.1).
--  1) C_DamageMeter (Blizzard's server-side meter; the combat log is closed to addons):
--     - after combat: per-type source + per-spell breakdown (DamageTaken / EnemyDamageTaken = what enemies used),
--       waits up to ~10 s for the secret values to resolve, then pushes feed section "dmg_meter" (via WoWFeed_API.push);
--     - in combat: readable source ORDER + classFilename (NeverSecret) → feed section "dmg_order".
--  2) Inspect: on a player target out of combat: NotifyInspect → INSPECT_READY → spec id / PvP talents / ilvl /
--     trait import string, cached in WarlockSenseDB.inspect[Name]; pushes "inspect_player".
-- Nothing is cast, targeted, used or changed. Every game call is pcall-wrapped; secrets are never compared/printed
-- (issecretvalue check first). Lua 5.1 only.
-- Slash: /wsense (status) | dm | inspect | clear

WarlockSenseDB = WarlockSenseDB or {}
WarlockSenseDB.inspect = WarlockSenseDB.inspect or {}

local function isSecret(v)
	if type(issecretvalue) ~= "function" then return false end
	local ok, r = pcall(issecretvalue, v)
	return ok and r and true or false
end
local function plain(v) if isSecret(v) then return nil end return v end
local function num(v) v = plain(v); if type(v) ~= "number" then return nil end return v end
local function str(v) v = plain(v); if type(v) ~= "string" then return nil end return v end
local function safe(f, ...)
	if type(f) ~= "function" then return nil end
	local ok, a = pcall(f, ...)
	if ok then return a end
end

local function push(section, lines, maxAge)
	local api = rawget(_G, "WoWFeed_API")
	if api and type(api.push) == "function" then pcall(api.push, section, lines, maxAge or 60) end
end

local TYPES = {
	{ 0, "DamageDone" }, { 2, "HealingDone" }, { 4, "Absorbs" }, { 5, "Interrupts" }, { 6, "Dispels" },
	{ 7, "DamageTaken" }, { 9, "Deaths" }, { 10, "EnemyDamageTaken" },
}

local function spellName(id)
	local n = safe(function() return C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(id) end)
	n = str(n)
	if n then return n end
	return "spell#" .. tostring(id)
end

local function sourcesOf(sess)
	local out = {}
	if type(sess) ~= "table" then return out end
	pcall(function()
		local cs = sess.combatSources
		if type(cs) ~= "table" then return end
		for i = 1, #cs do out[#out + 1] = cs[i] end
	end)
	return out
end

-- Build lines for one session id + descriptor type; nil while its totals are still secret.
local function typeLines(sid, typ, label, maxSources, maxSpells)
	local dm = rawget(_G, "C_DamageMeter")
	if type(dm) ~= "table" then return nil end
	local ok, sess = pcall(dm.GetCombatSessionFromID, sid, typ)
	if not ok or type(sess) ~= "table" then return nil end
	local total = num(sess.totalAmount)
	if total == nil then return nil end
	local dur = num(sess.durationSeconds) or 0
	local L = { string.format("%s total=%.0f dur=%.0fs", label, total, dur) }
	local srcs = sourcesOf(sess)
	for i = 1, math.min(#srcs, maxSources or 6) do
		local s = srcs[i]
		if type(s) == "table" then
			local nm = str(s.name) or "?"
			local cls = str(s.classFilename) or "?"
			local amt = num(s.totalAmount) or 0
			local dps = num(s.amountPerSecond) or 0
			local mine = plain(s.isLocalPlayer) == true
			L[#L + 1] = string.format(" %d. %s | %s | %.0f | %.1f/s%s", i, nm, cls, amt, dps, mine and " | me" or "")
			if (maxSpells or 0) > 0 then
				local g, cr = str(s.sourceGUID), num(s.sourceCreatureID)
				local ok2, src = pcall(dm.GetCombatSessionSourceFromID, sid, typ, g, cr)
				if ok2 and type(src) == "table" and type(src.combatSpells) == "table" then
					local n = 0
					for j = 1, #src.combatSpells do
						if n >= maxSpells then break end
						local sp = src.combatSpells[j]
						if type(sp) == "table" then
							local idv, amt2 = num(sp.spellID), num(sp.totalAmount)
							if idv and amt2 then
								n = n + 1
								local label = idv == 0 and "physical/melee" or spellName(idv)
								L[#L + 1] = string.format("    %s #%d %.0f", label, idv, amt2)
							end
						end
					end
				end
			end
		end
	end
	return L
end

local collectGen = 0

local function collectDamage()
	local dm = rawget(_G, "C_DamageMeter")
	if type(dm) ~= "table" then return end
	local avail = safe(dm.GetAvailableCombatSessions)
	local sid
	if type(avail) == "table" then
		local best = -1
		for i = 1, #avail do
			local e = avail[i]
			local id = type(e) == "table" and num(e.sessionID) or num(e)
			if id and id > best then best, sid = id, id end
		end
	end
	if not sid then return end
	collectGen = collectGen + 1
	local gen = collectGen
	local tries = 0
	local function step()
		if gen ~= collectGen then return end
		tries = tries + 1
		local ready, blocks = true, {}
		for _, t in ipairs(TYPES) do
			local big = (t[1] == 0 or t[1] == 7 or t[1] == 10)
			local lines = typeLines(sid, t[1], t[2], big and 6 or 3, big and 6 or 0)
			if lines then blocks[#blocks + 1] = lines else ready = false end
		end
		if ready or tries >= 22 then
			local out = {}
			for _, b in ipairs(blocks) do for _, l in ipairs(b) do out[#out + 1] = l end end
			if #out > 0 then
				WarlockSenseDB.last_dmg = { t = time(), session = sid, lines = out }
				WarlockSenseDB.last_dmg_t = time()
				push("dmg_meter", out, 60)
			end
			return
		end
		C_Timer.After(0.5, step)
	end
	step()
end

local lastOrder = 0
local function pushOrder()
	local now = GetTime and GetTime() or 0
	if now - lastOrder < 3 then return end
	lastOrder = now
	local dm = rawget(_G, "C_DamageMeter")
	if type(dm) ~= "table" then return end
	local ok, sess = pcall(dm.GetCombatSessionFromType, 1, 0)
	if not ok or type(sess) ~= "table" then return end
	local srcs = sourcesOf(sess)
	if #srcs == 0 then return end
	local parts = {}
	for i = 1, math.min(#srcs, 8) do
		local s = srcs[i]
		if type(s) == "table" then
			local nm = str(s.name) or "?"
			local cls = str(s.classFilename) or "?"
			parts[#parts + 1] = string.format("%d:%s/%s%s", i, nm, cls, plain(s.isLocalPlayer) == true and "(me)" or "")
		end
	end
	if #parts > 0 then push("dmg_order", { table.concat(parts, " ") }, 5) end
end

-- ---------------------------------------------------------------- inspect (out of combat)
local lastInspect = 0
local function tryInspect()
	if InCombatLockdown and InCombatLockdown() then return end
	local ok, ex = pcall(function() return UnitExists("target") end)
	if not ok or not ex then return end
	local p = safe(UnitIsPlayer, "target")
	if not p then return end
	if safe(UnitIsUnit, "target", "player") then return end
	local now = time and time() or 0
	if now - lastInspect < 4 then return end
	lastInspect = now
	pcall(function() NotifyInspect("target") end)
end

local function onInspectReady(guid)
	local name = str(safe(UnitName, "target"))
	if not name then return end
	local tg = safe(UnitGUID, "target")
	local g1, g2 = plain(tg), plain(guid)
	if g1 and g2 and g1 ~= g2 then return end
	local spec = num(safe(function() return C_SpecializationInfo and C_SpecializationInfo.GetInspectSpecialization and C_SpecializationInfo.GetInspectSpecialization("target") end))
	local ilvl = num(safe(function() return C_PaperDollInfo and C_PaperDollInfo.GetInspectItemLevel and C_PaperDollInfo.GetInspectItemLevel("target") end))
	local talents
	local okv, valid = pcall(function() return C_Traits and C_Traits.HasValidInspectData and C_Traits.HasValidInspectData() end)
	if okv and valid then talents = str(safe(function() return C_Traits.GenerateInspectImportString("target") end)) end
	local pvp = {}
	for i = 1, 3 do
		local sel = num(safe(function() return C_SpecializationInfo and C_SpecializationInfo.GetInspectSelectedPvpTalent and C_SpecializationInfo.GetInspectSelectedPvpTalent("target", i) end))
		if sel and sel ~= 0 then pvp[#pvp + 1] = sel end
	end
	WarlockSenseDB.inspect[name] = { t = time(), spec = spec or 0, ilvl = ilvl or 0, talents = talents, pvp = pvp }
	local line = string.format("%s | spec %s | ilvl %s | pvp %s | talents %s", name, tostring(spec or "?"), tostring(ilvl or "?"), #pvp > 0 and table.concat(pvp, ",") or "-", talents and (#talents .. " chars") or "none")
	push("inspect_player", { line }, 120)
end

-- ---------------------------------------------------------------- secret digit readout (for the screen OCR sensor, sense.py)
-- The game lets an addon draw secret values it cannot read: FontString:SetFormattedText with a secret number/string
-- works (the widget gets a "secret aspect"; we never read it back - the pixels are captured by sense.py and OCR'd).
-- ONE thin line right under the WoWFeed strip: THP target health, TMP target power, ABS target absorbs, CT cast target,
-- PHP/PMP own health/power, TGT target exists, CAST target cast name, TNM target name, THR threat.
-- The line sits under a solid black rectangle that the boxmask helper covers on screen with the scene row just below
-- (the same trick as the WoWFeed strip), so the player sees nothing while playing; OCR reads the game window's pixels.
-- Keep DIGIT_RECT in sync with ~/.wowmentor/sense/boxmask.py.  Toggle: /wsense digits on|off
local DIGIT_RECT = { 8, 6, 440, 13 }
local DIGIT_FMT = "THP %s TMP %s ABS %s CT %s PHP %s PMP %s TGT %s CAST %s TNM %s THR %s"
local digitsFrame, digitsLine, digitsTick

-- A getter's value may be a secret number/string: only guard plain nil / errors, never inspect a secret value.
local function orDash(ok, v)
	if not ok then return "-" end
	local okNil, isNil = pcall(function() return v == nil end)
	if okNil and isNil == true then return "-" end
	return v
end
local function getv(fn, ...)
	return orDash(pcall(fn, ...))
end
local function getCast()
	-- Only when the target is really casting or channelling: the API returns 0 values otherwise (select("#", ...) is not a
	-- secret operation). The name comes straight from the API (it may be a secret string: the font string can still draw it,
	-- and it is never tested here). Channels too (Drain Life, Mind Flay, Arcane Missiles, Hurricane...). The old read of
	-- TargetFrame.spellbar.Text always gave "-": that frame does not exist on this client.
	for _, fn in ipairs({ UnitCastingInfo, UnitChannelInfo }) do
		if type(fn) == "function" then
			local okn, nvals = pcall(function() return select("#", fn("target")) end)
			if okn and type(nvals) == "number" and nvals > 0 then return orDash(pcall(fn, "target")) end
		end
	end
	return "-"
end
local function getTnm()
	local ok, tn = pcall(function() return rawget(_G, "TargetFrame").name:GetText() end)
	return orDash(ok, tn)
end
local function getThr()
	local ok, tank, status, scaled, raw, rawt = pcall(UnitDetailedThreatSituation, "player", "target")
	if ok and type(status) == "number" and type(raw) == "number" then
		local okf, s = pcall(string.format, "%s %.0f %.0f", tostring(status), raw, rawt or 0)
		if okf then return s end
	end
	return "-"
end
local function updateDigits()
	local fs = digitsLine
	if not fs then return end
	local ok = pcall(fs.SetFormattedText, fs, DIGIT_FMT,
		getv(UnitHealth, "target"), getv(UnitPower, "target"), getv(UnitGetTotalAbsorbs, "target"), getv(UnitSpellTargetName, "target"),
		getv(UnitHealth, "player"), getv(UnitPower, "player"), getv(function(u) return (UnitExists(u) and 1) or 0 end, "target"),
		getCast(), getTnm(), getThr())
	if not ok then pcall(fs.SetText, fs, "THP -") end
end
local function ensureDigits()
	if digitsFrame then return end
	local ok = pcall(function()
		local x, y, w, h = DIGIT_RECT[1], DIGIT_RECT[2], DIGIT_RECT[3], DIGIT_RECT[4]
		local f = CreateFrame("Frame", "WarlockSenseDigits", UIParent)
		f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", x, -y)
		f:SetSize(w, h)
		f:SetFrameStrata("TOOLTIP")
		local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0, 0, 0, 1)
		local fs = f:CreateFontString(nil, "OVERLAY")
		pcall(function() fs:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 7) end)
		fs:SetPoint("TOPLEFT", 2, -1)
		fs:SetJustifyH("LEFT"); fs:SetTextColor(1, 1, 1, 1)
		fs:SetSize(w - 4, h - 2)
		pcall(fs.SetWordWrap, fs, false)
		pcall(fs.SetMaxLines, fs, 1)
		digitsFrame, digitsLine = f, fs
	end)
	return ok
end
local function digitsOn()
	if WarlockSenseDB and WarlockSenseDB.digits == false then return end
	if not ensureDigits() then return end
	pcall(digitsFrame.Show, digitsFrame)
	updateDigits()
	if not digitsTick and C_Timer and C_Timer.NewTicker then digitsTick = C_Timer.NewTicker(0.5, function() pcall(updateDigits) end) end
end
local function digitsOff()
	if digitsFrame then pcall(digitsFrame.Hide, digitsFrame) end
end

-- ---------------------------------------------------------------- events / slash
local saHook        -- defined below; declared here so the login handler calls the real function (it used to call a nil global)
local f = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "DAMAGE_METER_COMBAT_SESSION_UPDATED", "DAMAGE_METER_CURRENT_SESSION_UPDATED", "PLAYER_TARGET_CHANGED", "INSPECT_READY" }) do
	pcall(f.RegisterEvent, f, e)
end
f:SetScript("OnEvent", function(_, event, a1)
	if event == "PLAYER_LOGIN" then
		-- SavedVariables replace WarlockSenseDB after this file runs: make sure the tables the code writes into exist
		WarlockSenseDB = WarlockSenseDB or {}
		WarlockSenseDB.inspect = WarlockSenseDB.inspect or {}
		C_Timer.After(2, function() pcall(saHook); pcall(digitsOn) end)
	elseif event == "PLAYER_REGEN_ENABLED" then
		C_Timer.After(0.7, function() pcall(collectDamage) end)
	elseif event == "DAMAGE_METER_COMBAT_SESSION_UPDATED" or event == "DAMAGE_METER_CURRENT_SESSION_UPDATED" then
		pcall(pushOrder)
	elseif event == "PLAYER_TARGET_CHANGED" then
		pcall(tryInspect)
	elseif event == "INSPECT_READY" then
		pcall(onInspectReady, a1)
	end
end)

-- ---------------------------------------------------------------- SoundAlerter mirror (alerts -> feed sa_alert)
local saHooked = false

local function saMirror(ctx)
	if type(ctx) ~= "table" then return end
	WarlockSenseDB = WarlockSenseDB or {}
	WarlockSenseDB.sa = WarlockSenseDB.sa or {}
	local src = str(ctx.source) or "?"
	local id = plain(ctx.spellID)
	if type(id) ~= "number" then id = nil end
	local nm = id and spellName(id) or "?"
	local unit = str(ctx.unit) or "-"
	local who = str(ctx.name) or "?"
	local cls = str(ctx["class"]) or "-"
	local school = str(ctx.school) or "-"
	local cat = str(ctx.category) or str(ctx.switch) or "-"
	local line = string.format("%s: %s%s | unit=%s | name=%s | class=%s | school=%s | cat=%s", src, nm, id and (" #" .. tostring(id)) or "", unit, who, cls, school, cat)
	local rec = { t = time(), source = src, spellID = id, spell = nm, unit = unit, name = who, class = cls, school = school, category = cat }
	WarlockSenseDB.sa[#WarlockSenseDB.sa + 1] = rec
	while #WarlockSenseDB.sa > 30 do table.remove(WarlockSenseDB.sa, 1) end
	push("sa_alert", { line }, 20)
	local api = rawget(_G, "WoWFeed_API")
	if api and type(api.logEvent) == "function" then pcall(api.logEvent, "sa_alert", line) end
end

function saHook()
	if saHooked then return end
	local SA = rawget(_G, "SoundAlerter")
	local em = type(SA) == "table" and SA.Emitter
	local mt = type(em) == "table" and getmetatable(em)
	if type(mt) ~= "table" or type(mt.Emit) ~= "function" or mt.__senseWrapped then return end
	local old = mt.Emit
	mt.Emit = function(self, ctx)
		local ok, played = old(self, ctx)
		if ok and played then pcall(saMirror, ctx) end
		return ok, played
	end
	mt.__senseWrapped = true
	saHooked = true
end

local saFrame = CreateFrame("Frame")
pcall(saFrame.RegisterEvent, saFrame, "ADDON_LOADED")
pcall(saFrame.RegisterEvent, saFrame, "PLAYER_LOGIN")
saFrame:SetScript("OnEvent", function(_, event, a1)
	if event == "ADDON_LOADED" and a1 ~= "SoundAlerter" then return end
	pcall(saHook)
end)
pcall(saHook)

SLASH_WARLOCKSENSE1 = "/wsense"
SlashCmdList["WARLOCKSENSE"] = function(arg)
	arg = string.lower(arg or "")
	if arg == "dm" then
		local d = WarlockSenseDB.last_dmg
		if d and d.lines then for _, l in ipairs(d.lines) do print("|cff99ccffSense|r " .. l) end else print("Sense: no damage summary yet (finish a fight first).") end
	elseif arg == "inspect" then
		local n = 0
		for name, r in pairs(WarlockSenseDB.inspect) do
			n = n + 1
			print(string.format("|cff99ccffSense|r %s spec=%s ilvl=%s pvp=%s talents=%s", name, tostring(r.spec), tostring(r.ilvl), r.pvp and table.concat(r.pvp, ",") or "-", r.talents and (#r.talents .. " chars") or "none"))
		end
		if n == 0 then print("Sense: no inspected players yet (target a player out of combat; inspect is automatic, 4 s throttle).") end
	elseif arg == "sa" then
		local sa = WarlockSenseDB.sa or {}
		if #sa == 0 then
			print("Sense: no SoundAlerter alerts mirrored yet (hook " .. (saHooked and "active" or "not installed") .. ").")
		end
		for i = math.max(1, #sa - 9), #sa do
			local r = sa[i]
			print(string.format("|cff99ccffSense|r %s %s %s #%s %s | %s (%s) | %s", date("%H:%M:%S", r.t or 0), tostring(r.source), tostring(r.spell), tostring(r.spellID or "?"), tostring(r.name), tostring(r.unit), tostring(r.class), tostring(r.category)))
		end
	elseif arg:match("^digits") then
		local on = arg:match("^digits%s+(%S+)")
		if on == "off" then WarlockSenseDB.digits = false; digitsOff(); print("Sense: digit readout off.")
		else WarlockSenseDB.digits = true; digitsOn(); print("Sense: digit readout on.") end
	elseif arg == "clear" then
		WarlockSenseDB.inspect = {}
		print("Sense: inspect cache cleared.")
	elseif arg == "scan" then
		lastInspect = 0
		tryInspect()
		print("Sense: inspect requested.")
	else
		local ds = WarlockSenseDB.last_dmg_t and date("%H:%M:%S", WarlockSenseDB.last_dmg_t) or "never"
		local n = 0; for _ in pairs(WarlockSenseDB.inspect) do n = n + 1 end
		print(string.format("Sense: last damage summary %s, %d inspected players, SoundAlerter hook %s, digit readout %s. /wsense dm | inspect | sa | digits on|off | clear | scan", ds, n, saHooked and "active" or "off", (WarlockSenseDB.digits ~= false) and "on" or "off"))
	end
end
