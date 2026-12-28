-- APIAudit v2 (advanced): probes the data the client hides in combat (secret values), frame text, nameplate frames,
-- cooldown/threat/aura APIs and the built-in damage meter. Read-only. Results go to APIAuditDB.v2[tag].
-- Auto snapshots: "login" 3 s after login, "combat" 2 s into the first 3 fights (with a target), "death" 1.5 s after you die
-- (C_DeathRecap.GetRecapEvents + what was secret), and "manual" with /apiaudit snap (use in a fight). Lua 5.1 only.

APIAuditDB = APIAuditDB or {}
APIAuditDB.v2 = APIAuditDB.v2 or {}

local function secret(v)
	if type(issecretvalue) ~= "function" then return nil end
	local ok, r = pcall(issecretvalue, v)
	if not ok then return nil end
	return r and true or false
end
local function kind(v)
	if secret(v) then return "secret:" .. type(v) end
	if v == nil then return "nil" end
	local t = type(v)
	if t == "string" then return "string(" .. #v .. "):" .. v:sub(1, 48) end
	if t == "number" or t == "boolean" then return t .. ":" .. tostring(v) end
	if t == "table" then local n = 0; local ok = pcall(function() for _ in pairs(v) do n = n + 1; if n > 60 then break end end end); return "table(" .. n .. (ok and "" or "?") .. ")" end
	return t
end
local function pack(...) return { n = select("#", ...), ... } end
-- pcall a function and return its first value, or nil on error (for calls that may be illegal on this client)
local function pget(f, ...)
	if type(f) ~= "function" then return nil end
	local ok, a = pcall(f, ...)
	if ok then return a end
	return nil
end
-- pcall a function, describe every returned value (never compare a secret)
local function callfields(f, ...)
	if type(f) ~= "function" then return { "missing" } end
	local r = pack(pcall(f, ...))
	if not r[1] then return { "error: " .. tostring(r[2]):sub(1, 100) } end
	local out = {}
	for i = 2, r.n do out[#out + 1] = kind(r[i]) end
	if #out == 0 then out[1] = "no values" end
	return out
end
local function keysOf(t, limit)
	local out = {}
	if type(t) ~= "table" then return out end
	local ok = pcall(function()
		for k in pairs(t) do
			out[#out + 1] = tostring(k)
			if #out >= (limit or 40) then break end
		end
	end)
	return ok and out or out
end
local function inspectTable(t, limit)
	local out = {}
	if type(t) ~= "table" then return out end
	local n = 0
	pcall(function()
		for k, v in pairs(t) do
			n = n + 1
			if n > (limit or 30) then break end
			out[tostring(k)] = kind(v)
		end
	end)
	return out
end

-- A frame's text if it exists: returns kind(text) and the text (through kind(); secret becomes "secret:string:...")
local function frameText(t, path)
	local cur = t
	for part in tostring(path):gmatch("[^%.]+") do
		if type(cur) ~= "table" then return nil end
		local ok, nxt = pcall(function() return cur[part] end)
		if not ok then return nil end
		cur = nxt
	end
	if type(cur) == "table" then
		local ok, s = pcall(cur.GetText, cur)
		return ok and kind(s) or "no GetText"
	end
	return nil
end

local function findFrameTexts(rootName, paths)
	local root = _G[rootName]
	if type(root) ~= "table" then return { root = type(root) } end
	local out = {}
	for _, p in ipairs(paths) do out[p] = frameText(root, p) or "missing" end
	return out
end

local function snap(tag)
	local R = {}
	local flags = {}
	for _, f in ipairs({ "InCombatLockdown", "UnitAffectingCombat" }) do
		flags[f] = callfields(_G[f], "player")
	end
	R.flags = flags
	R.build = callfields(GetBuildInfo)
	R.secrets_api = {
		ShouldAurasBeSecret = callfields(C_Secrets and C_Secrets.ShouldAurasBeSecret),
		HasSecretRestrictions = callfields(C_Secrets and C_Secrets.HasSecretRestrictions),
		ShouldUnitSpellCastingBeSecret_target = callfields(C_Secrets and C_Secrets.ShouldUnitSpellCastingBeSecret, "target"),
		ShouldUnitSpellCastBeSecret_target = callfields(C_Secrets and C_Secrets.ShouldUnitSpellCastBeSecret, "target"),
		ShouldUnitHealthMaxBeSecret_target = callfields(C_Secrets and C_Secrets.ShouldUnitHealthMaxBeSecret, "target"),
		ShouldUnitPowerMaxBeSecret_target = callfields(C_Secrets and C_Secrets.ShouldUnitPowerMaxBeSecret, "target"),
	}
	R.units = {}
	local units = { "player", "target", "focus", "pet", "targettarget", "mouseover", "nameplate1", "nameplate2" }
	for _, u in ipairs(units) do
		if callfields(UnitExists, u)[1] == true or (callfields(UnitExists, u)[1] or ""):find("true") then
			local e = {}
			e.exists = callfields(UnitExists, u)
			e.health = callfields(UnitHealth, u)
			e.healthmax = callfields(UnitHealthMax, u)
			e.power = callfields(UnitPower, u)
			e.powermax = callfields(UnitPowerMax, u)
			e.healthpct = callfields(UnitHealthPercent, u)
			e.casting = callfields(UnitCastingInfo, u)
			e.channel = callfields(UnitChannelInfo, u)
			e.class = callfields(UnitClass, u)
			e.level = callfields(UnitLevel, u)
			e.enemy = callfields(UnitIsEnemy, "player", u)
			e.combat = callfields(UnitAffectingCombat, u)
			e.player = callfields(UnitIsPlayer, u)
			e.threat = callfields(UnitDetailedThreatSituation, "player", u)
			e.distance = callfields(UnitDistanceSquared, u)
			e.health_missing = callfields(UnitHealthMissing, u)
			e.power_missing = callfields(UnitPowerMissing, u)
			e.partial_power = callfields(UnitPartialPower, u)
			e.total_absorbs = callfields(UnitGetTotalAbsorbs, u)
			e.in_range = callfields(UnitInRange, u)
			e.threat_pct_lead = callfields(UnitThreatPercentageOfLead, u)
			e.spell_target_name = callfields(UnitSpellTargetName, u)
			do local gok, g = pcall(UnitGUID, u); e.guid_kind = kind(g); e.pct_from_guid = callfields(UnitPercentHealthFromGUID, g) end
			local ga = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex
			local ok, aura = pcall(ga or function() return nil end, u, 1, "HELPFUL")
			e.aura_helpful_1 = ok and (aura == nil and "nil" or inspectTable(aura, 24)) or "error"
			local okh, aurah = pcall(ga or function() return nil end, u, 1, "HARMFUL")
			e.aura_harmful_1 = okh and (aurah == nil and "nil" or inspectTable(aurah, 24)) or "error"
			e.find_fear_ward = callfields(AuraUtil and AuraUtil.FindAuraByName, "Fear Ward", u, "HELPFUL")
			R.units[u] = e
		end
	end
	-- own cooldown / usable functions in this state
	R.cooldowns = {
		spell_cooldown_686 = callfields(C_Spell and C_Spell.GetSpellCooldown, 686),
		spell_charges_686 = callfields(C_Spell and C_Spell.GetSpellCharges, 686),
		spell_usable_686 = callfields(C_Spell and C_Spell.IsSpellUsable, 686),
		spell_range_686_target = callfields(C_Spell and C_Spell.IsSpellInRange, 686, "target"),
		inventory_item_cooldown_13 = callfields(GetInventoryItemCooldown, "player", 13),
		container_item_cooldown = callfields(C_Container and C_Container.GetItemCooldown, 5509),
		pet_action_cooldown_1 = callfields(GetPetActionCooldown, 1),
		pet_action_1 = callfields(GetPetActionInfo, 1),
	}
	-- 28 Dec 2026: the three checks that decide how DoT timers, the DoT-fell-off sound and per-plate range get built
	do
		local UA = C_UnitAuras or {}
		local P = {}
		local okI, ids = pcall(UA.GetUnitAuraInstanceIDs or function() error("missing") end, "target", "HARMFUL|PLAYER")
		P.target_dot_ids = okI and (type(ids) == "table" and inspectTable(ids, 8) or kind(ids)) or ("error: " .. tostring(ids):sub(1, 80))
		if okI and type(ids) == "table" and ids[1] ~= nil then
			P.first_dot_duration = callfields(UA.GetAuraDuration, "target", ids[1])
			local okD, d = pcall(UA.GetAuraDataByAuraInstanceID or function() error("missing") end, "target", ids[1])
			P.first_dot_data = okD and (type(d) == "table" and inspectTable(d, 16) or kind(d)) or ("error: " .. tostring(d):sub(1, 80))
		end
		P.add_aura_sound_exists = type(UA.AddAuraSound) == "function" or (C_Sound and type(C_Sound.AddAuraSound) == "function") or false
		P.spell_cooldown_duration_686 = callfields(C_Spell and C_Spell.GetSpellCooldownDuration, 686)
		for i = 1, 3 do P["range_corruption_nameplate" .. i] = callfields(C_Spell and C_Spell.IsSpellInRange, "Corruption", "nameplate" .. i) end
		R.probe_dec28 = P
	end
	-- nameplates & frames: can we read positions / castbar text?
	R.frames = {}
	do
		local plates = {}
		pcall(function() plates = C_NamePlate and C_NamePlate.GetNamePlates and C_NamePlate.GetNamePlates() or {} end)
		R.frames.nameplate_count = type(plates) == "table" and #plates or ("type:" .. type(plates))
		local p1 = plates and plates[1]
		if p1 then
			R.frames.plate1_keys = keysOf(p1, 20)
			R.frames.plate1_unitframe_keys = keysOf(p1.UnitFrame, 30)
			R.frames.plate1_center = callfields(p1.GetCenter, p1)
			R.frames.plate1_left_right = { callfields(p1.GetLeft, p1), callfields(p1.GetRight, p1) }
			for _, path in ipairs({ "UnitFrame.castBar.Text", "UnitFrame.CastBar.Text", "UnitFrame.castbar.Text", "UnitFrame.spellbar.Text", "UnitFrame.name", "UnitFrame.healthbar" }) do
				R.frames["plate1_" .. path:gsub("%.", "_")] = frameText(p1, path) or "missing"
			end
		end
		R.frames.targetframe_keys = keysOf(_G.TargetFrame, 40)
		for _, path in ipairs({ "spellbar.Text", "SpellBar.Text", "castbar.Text", "CastBar.Text", "name", "healthbar" }) do
			R.frames["targetframe_" .. path:gsub("%.", "_")] = frameText(_G.TargetFrame, path) or "missing"
		end
		R.frames.nameplate_for_target = callfields(C_NamePlate and C_NamePlate.GetNamePlateForUnit, "target")
	end
	-- built-in damage meter / misc APIs
		R.misc = {
			damage_meter_available = callfields(C_DamageMeter and C_DamageMeter.IsDamageMeterAvailable),
			damage_sessions = callfields(C_DamageMeter and C_DamageMeter.GetAvailableCombatSessions),
			get_specialization = callfields(GetSpecialization),
			notify_inspect = kind(_G.NotifyInspect),
			C_Inspect = kind(_G.C_Inspect),
			C_SpecializationInfo = kind(_G.C_SpecializationInfo),
			regen = callfields(UnitAffectingCombat, "player"),
			loot_method = callfields(GetLootMethod),
			inspect = {
				can_inspect = callfields(CanInspect, "target", true),
				check_interact_dist_1 = callfields(CheckInteractDistance, "target", 1),
				notify_inspect = kind(_G.NotifyInspect),
				get_inspect_spec = callfields(C_SpecializationInfo and C_SpecializationInfo.GetInspectSpecialization, "target"),
				get_inspect_ilvl = callfields(C_PaperDollInfo and C_PaperDollInfo.GetInspectItemLevel, "target"),
				traits_valid_inspect = callfields(C_Traits and C_Traits.HasValidInspectData),
				traits_import_string = callfields(C_Traits and C_Traits.GenerateInspectImportString, "target"),
				inspect_selected_pvp = callfields(C_SpecializationInfo and C_SpecializationInfo.GetInspectSelectedPvpTalent, "target", 1),
			},
			secrecy = {
				aura_fear = callfields(C_Secrets and C_Secrets.GetSpellAuraSecrecy, 5782),
				aura_shadow_mastery = callfields(C_Secrets and C_Secrets.GetSpellAuraSecrecy, 18271),
				cooldown_deathcoil = callfields(C_Secrets and C_Secrets.GetSpellCooldownSecrecy, 6789),
				cast_fear = callfields(C_Secrets and C_Secrets.GetSpellCastSecrecy, 5782),
				now_fear_ward = callfields(C_Secrets and C_Secrets.ShouldSpellAuraBeSecret, 6346),
				now_ice_block = callfields(C_Secrets and C_Secrets.ShouldSpellAuraBeSecret, 45438),
				now_divine_shield = callfields(C_Secrets and C_Secrets.ShouldSpellAuraBeSecret, 642),
				now_pws = callfields(C_Secrets and C_Secrets.ShouldSpellAuraBeSecret, 17),
				now_berserker_rage = callfields(C_Secrets and C_Secrets.ShouldSpellAuraBeSecret, 18499),
				now_ice_barrier = callfields(C_Secrets and C_Secrets.ShouldSpellAuraBeSecret, 11426),
				now_innervate = callfields(C_Secrets and C_Secrets.ShouldSpellAuraBeSecret, 29166),
				now_bestial_wrath = callfields(C_Secrets and C_Secrets.ShouldSpellAuraBeSecret, 19574),
				now_auras = callfields(C_Secrets and C_Secrets.ShouldAurasBeSecret),
				now_cooldowns = callfields(C_Secrets and C_Secrets.ShouldCooldownsBeSecrecy or C_Secrets and C_Secrets.ShouldCooldownsBeSecret),
			},
		}
		-- deep damage-meter enumeration: can we read the built-in meter's sessions (who hit whom, healing, sources)?
		do
			local dm = C_DamageMeter
			local function try(name, ...)
				if type(dm) ~= "table" then return { "no C_DamageMeter" } end
				return callfields(dm[name], ...)
			end
			local ok, sess = pcall(function() return type(dm) == "table" and dm.GetAvailableCombatSessions and dm.GetAvailableCombatSessions() end)
			local sinfo = {}
			if ok and type(sess) == "table" then
				sinfo.count = #sess
				local first = sess[1]
				sinfo.element_type = type(first)
				if type(first) == "table" then sinfo.first_keys = keysOf(first, 24) end
				for i = 1, math.min(#sess, 4) do
					local el = sess[i]
					local id = type(el) == "table" and el.sessionID or el
					sinfo["session_" .. tostring(i)] = { id = kind(id), name = type(el) == "table" and kind(el.name) or nil, from_id = try("GetCombatSessionFromID", id, 0), enemy_taken = try("GetCombatSessionFromID", id, 10) }
				end
			elseif ok then
				sinfo.result = kind(sess)
			else
				sinfo.error = true
			end
			-- current session by type: list count and read the first few sources' field kinds (works in/after combat)
			local function sess_detail(sessionType, typ)
				if type(dm) ~= "table" or type(dm.GetCombatSessionFromType) ~= "function" then return "no fn" end
				local okS, ss = pcall(dm.GetCombatSessionFromType, sessionType, typ)
				if not okS then return "error" end
				if type(ss) ~= "table" then return kind(ss) end
				local o = { maxAmount = kind(ss.maxAmount), totalAmount = kind(ss.totalAmount), duration = kind(ss.durationSeconds), n = kind(#ss.combatSources) }
				local srcs = {}
				pcall(function()
					for i = 1, math.min(#ss.combatSources, 6) do
						local c = ss.combatSources[i]
						if type(c) == "table" then srcs[i] = { name = kind(c.name), cls = kind(c.classFilename), spec = kind(c.specIconID), total = kind(c.totalAmount), dps = kind(c.amountPerSecond), localp = kind(c.isLocalPlayer), disp = kind(c.sourceDisplayType), guid = kind(c.sourceGUID) } end
					end
				end)
				o.sources = srcs
				return o
			end
			R.damage_deep = { available = try("IsDamageMeterAvailable"), sessions = sinfo,
				cur_damage_done = sess_detail(1, 0), cur_damage_taken = sess_detail(1, 7), cur_enemy_taken = sess_detail(1, 10),
				cur_healing = sess_detail(1, 2), cur_absorb = sess_detail(1, 4), cur_interrupts = sess_detail(1, 5), cur_deaths = sess_detail(1, 9),
				from_type = try("GetCombatSessionFromType", 0), duration_of_last = try("GetSessionDurationSeconds") }
		end
		-- secret-value widget sinks (always-secret values work even out of combat): can we draw exact digits/names/bools?
		do
			local okW, f, fs = pcall(function()
				local fr = CreateFrame("Frame", nil, UIParent)
				fr:SetSize(4, 4); fr:SetPoint("TOPLEFT", UIParent, "TOPLEFT", -4000, 0)
				local t = fr:CreateFontString(nil, "OVERLAY", "GameFontNormal"); t:SetPoint("TOPLEFT", 0, 0); return fr, t
			end)
			local hp0 = pget(UnitHealth, "player")
			local sinks = { frame = okW and true or false, health_secret = secret(hp0) }
			if okW and fs and f then
				local hp = hp0 or pget(UnitHealth, "player")
				sinks.setformattedtext_pctd = callfields(fs.SetFormattedText, fs, "%d", hp)
				local stn = pget(UnitSpellTargetName, "player")
				sinks.spell_target_name_secret = secret(stn)
				sinks.setformattedtext_pcts = callfields(fs.SetFormattedText, fs, "%s", stn or "unit")
				sinks.settext_name = callfields(fs.SetText, fs, pget(UnitName, "player") or "player")
				sinks.gettext_after = callfields(fs.GetText, fs)
				sinks.setalpha_from_bool = callfields(fs.SetAlphaFromBoolean, fs, pget(UnitInRange, "player"))
				local sb = CreateFrame("StatusBar"); sb:SetSize(4, 2); sb:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0)
				sinks.statusbar_setvalue = callfields(sb.SetValue, sb, hp)
				local cd = CreateFrame("Cooldown", nil, f)
				local dur
				pcall(function() dur = C_Spell and C_Spell.GetSpellCooldownDuration and C_Spell.GetSpellCooldownDuration(686) end)
				sinks.spell_cooldown_duration_obj = kind(dur)
				sinks.cooldown_from_duration = callfields(cd.SetCooldownFromDurationObject, cd, dur)
				pcall(f.Hide)
			end
			R.sinks = sinks
		end
		-- enemy names we may see on loss-of-control, and nameplate geometry helpers
		R.deep_frames = {
			loc_count = kind(_G.C_LossOfControl) == "table" and "#?" or nil,
			nameplate_size = callfields(C_NamePlate and C_NamePlate.GetNamePlateSize),
			unit_health_percent_player = callfields(UnitHealthPercent, "player", true),
		}
		APIAuditDB = APIAuditDB or {}
		APIAuditDB.v2 = APIAuditDB.v2 or {}
		APIAuditDB.v2[tag] = { t = time(), when = time and date and date("%m-%d %H:%M:%S") or "", data = R }
	return R
end

local function snapSafe(tag)
	local ok, err = pcall(snap, tag)
	if not ok then
		APIAuditDB = APIAuditDB or {}
		APIAuditDB.v2err = { t = time(), tag = tag, err = tostring(err):sub(1, 300) }
		if not APIAuditDB.v2errShown then APIAuditDB.v2errShown = true; print("|cffffcc33APIAudit|r: v2 snapshot error: " .. tostring(err):sub(1, 200)) end
	end
	return ok
end

local combatN = 0
local f = CreateFrame("Frame")
pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
pcall(f.RegisterEvent, f, "PLAYER_REGEN_DISABLED")
pcall(f.RegisterEvent, f, "PLAYER_DEAD")
f:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGIN" then
		C_Timer.After(3, function() snapSafe("login") end)
	elseif event == "PLAYER_REGEN_DISABLED" then
		if combatN < 3 then
			C_Timer.After(2, function()
				if UnitExists("target") then combatN = combatN + 1; snapSafe("combat" .. combatN) end
			end)
		end
	elseif event == "PLAYER_DEAD" then
		C_Timer.After(1.5, function()
			local ok, rec = pcall(function() return C_DeathRecap and C_DeathRecap.GetRecapEvents and C_DeathRecap.GetRecapEvents() end)
			local info = { ok = ok, type = ok and type(rec) or "error" }
			if ok and type(rec) == "table" then
				info.count = #rec
				info.first = inspectTable(rec[1], 20)
			elseif ok then info.value = kind(rec) end
			APIAuditDB.death = { t = time(), recap = info }
			snapSafe("death")
		end)
	end
end)

local old = SlashCmdList["APIAUDIT"]
SlashCmdList["APIAUDIT"] = function(arg)
	if arg == "snap" then
		snapSafe("manual")
		print("|cffffcc33APIAudit|r: snapshot 'manual' saved (log in/out or /reload writes APIAuditDB)")
	elseif old then
		old(arg)
	end
end
