-- APIAudit: read-only probe of the WoW: Forever (1.60.1) client API surface.
-- WoW Mentor audit, 27 Dec 2026. Nothing here casts, targets, moves, uses items, sends chat or writes files:
-- it only reads API presence/behaviour with pcall and stores the result in APIAuditDB (SavedVariables, written at
-- logout or /reload). Results are also printed; /apiaudit re-runs the probe and prints a compact summary.
-- Lua 5.1 only (Lua 5.3 operators make a whole file fail to load on the client).

local ADDON = ...
APIAuditDB = APIAuditDB or {}

local function kind(path)
	local cur = _G
	for part in string.gmatch(path, "[^%.]+") do
		if type(cur) ~= "table" then return "missing" end
		cur = cur[part]
	end
	return type(cur)
end

local function keys(t, limit)
	local out = {}
	if type(t) ~= "table" then return out end
	for k in pairs(t) do out[#out + 1] = tostring(k) end
	table.sort(out)
	if limit and #out > limit then
		local cut = {}
		for i = 1, limit do cut[i] = out[i] end
		cut[#cut + 1] = "..." .. (#out - limit) .. " more"
		return cut, #out
	end
	return out, #out
end

-- A secret value is a live value the game hides (health in combat, auras, cooldowns...). Never compare one:
-- issecretvalue is the only safe test.
local function is_secret(v)
	if type(issecretvalue) ~= "function" then return nil end
	local ok, r = pcall(issecretvalue, v)
	if not ok then return nil end
	return r and true or false
end

local function plain(v)
	if is_secret(v) then return "<secret>" end
	local tv = type(v)
	if tv == "table" then
		local n = 0
		for _ in pairs(v) do n = n + 1 end
		return "{table " .. n .. " keys}"
	elseif tv == "string" then
		return v:sub(1, 120)
	elseif tv == "number" or tv == "boolean" then
		return v
	end
	return tv
end

-- pcall result -> true/false, or "error: ..." on failure (never turn a false into an error string)
local function tri(ok, v)
	if not ok then return "error: " .. tostring(v):sub(1, 80) end
	if v then return true end
	return false
end

-- pcall a function and describe its results without ever touching a secret value.
local function call(desc, f, ...)
	if type(f) ~= "function" then return { ok = false, error = "not a function (" .. type(f) .. ")" } end
	local r = { ok = true, results = {} }
	local packed = { pcall(f, ...) }
	if not packed[1] then
		r.ok = false
		r.error = tostring(packed[2]):sub(1, 200)
		return r
	end
	for i = 2, #packed do r.results[#r.results + 1] = plain(packed[i]) end
	r.n = #packed - 1
	return r
end

local function collect()
	local R = {}

	-- 1. client identity
	local b = { pcall(GetBuildInfo) }
	R.build = { ok = b[1] and true or false, version = tostring(b[2] or ""), build = tostring(b[3] or ""), date = tostring(b[4] or ""), toc = tostring(b[5] or "") }
	R.time = time()
	R.screen = call("GetPhysicalScreenSize", GetPhysicalScreenSize)
	if UIParent and UIParent.GetEffectiveScale then R.ui_scale = plain(UIParent:GetEffectiveScale()) end

	-- 2. plain globals the audit asked about (present as globals, or only in the C_ namespace)
	R.globals = {}
	for _, n in ipairs({
		"GetAddOnMetadata", "IsAddOnLoaded", "GetNumAddOns", "LoadAddOn", "UIParentLoadAddOn",
		"GetItemInfo", "GetSpellInfo", "GetSpellCooldown", "GetContainerItemInfo", "UnitAura", "UnitBuff", "UnitDebuff",
		"CombatLogGetCurrentEventInfo", "SendAddonMessage", "GetMouseFocus", "GetMouseFoci", "GetRealmName",
		"GetActionInfo", "GetNumMacros", "GetMacroInfo", "GetMacroIndexByName", "CreateMacro", "EditMacro", "PickupMacro", "DeleteMacro",
		"RunMacro", "GetBindingKey", "SetBinding", "SaveBindings", "GetCurrentBindingSet", "LoadBindings",
		"ReloadUI", "StaticPopup_Show", "StaticPopupDialogs", "hooksecurefunc", "issecretvalue", "SetRaidTarget",
		"GetLootMethod", "UnitHealth", "UnitHealthMax", "UnitPower", "UnitPowerMax", "UnitPosition", "GetServerTime",
		"GetPhysicalScreenSize", "GetBestMapForUnit", "RegisterEventCallback", "UnitHealthPercent", "UnitPowerPercent",
		"GetRunningMacro", "SecureCmdOptionParse", "SendChatMessage", "CreateFrame", "C_Timer",
	}) do
		R.globals[n] = kind(n)
	end

	-- 3. namespaces and their functions (keys only for the ones we do not call)
	local NS = {
		"C_DeathRecap", "C_DamageMeter", "C_EncodingUtil", "C_CurveUtil", "C_DurationUtil", "C_RestrictedActions",
		"C_Secrets", "C_ActionBar", "C_UnitAuras", "C_CombatLogSecure", "C_EventUtils", "C_AddOns", "C_ChatInfo",
		"C_NamePlate", "C_Item", "C_Spell", "C_Map", "C_Timer", "C_Container", "C_Traits", "C_SpellBook",
		"C_QuestLog", "C_GossipInfo", "C_TooltipInfo",
	}
	R.namespaces = {}
	for _, n in ipairs(NS) do
		local t = _G[n]
		local ks, count = keys(t, 40)
		R.namespaces[n] = { type = type(t), count = type(t) == "table" and count or 0, keys = ks }
	end

	-- 4. events that matter (IsEventValid is non-destructive; RegisterEvent on an unknown event raises on this client)
	R.events = {}
	if C_EventUtils and type(C_EventUtils.IsEventValid) == "function" then
		for _, e in ipairs({
			"COMBAT_LOG_EVENT", "COMBAT_LOG_EVENT_UNFILTERED", "UNIT_COMBAT", "UNIT_DIED", "PLAYER_TARGET_DIED",
			"ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN", "ADDON_RESTRICTION_STATE_CHANGED", "NAME_PLATE_UNIT_ADDED",
			"CHAT_MSG_ADDON", "TRAINER_SHOW", "QUEST_COMPLETE", "MERCHANT_SHOW", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_AURA",
			"PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD", "PLAYER_LOGIN", "PLAYER_LOGOUT",
		}) do
			local ok, v = pcall(C_EventUtils.IsEventValid, e)
			R.events[e] = tri(ok, v)
		end
	else
		R.events._error = "C_EventUtils.IsEventValid missing"
	end

	-- 5. API behaviours the Forever report left untested (all pcall; results are descriptions, never secrets)
	R.death_recap = {
		exists = kind("C_DeathRecap.GetRecapEvents") == "function",
		call = kind("C_DeathRecap.GetRecapEvents") == "function" and call("GetRecapEvents", C_DeathRecap.GetRecapEvents) or nil,
	}
	R.encoding = {
		SerializeJSON = kind("C_EncodingUtil.SerializeJSON"),
		DeserializeJSON = kind("C_EncodingUtil.DeserializeJSON"),
		SerializeCBOR = kind("C_EncodingUtil.SerializeCBOR"),
		DeserializeCBOR = kind("C_EncodingUtil.DeserializeCBOR"),
	}
	if type(C_EncodingUtil) == "table" and type(C_EncodingUtil.SerializeJSON) == "function" then
		local ok, s = pcall(C_EncodingUtil.SerializeJSON, { a = 1, b = "x" })
		R.encoding.json_written = ok and plain(s) or ("error: " .. tostring(s):sub(1, 120))
		if ok and type(C_EncodingUtil.DeserializeJSON) == "function" then
			local ok2, v = pcall(C_EncodingUtil.DeserializeJSON, s)
			R.encoding.json_roundtrip = ok2 and (type(v) == "table" and v.a == 1 and v.b == "x") or ("error: " .. tostring(v):sub(1, 120))
		end
	end
	if type(C_EncodingUtil) == "table" and type(C_EncodingUtil.SerializeCBOR) == "function" then
		local ok, s = pcall(C_EncodingUtil.SerializeCBOR, { a = 1, b = "x" })
		R.encoding.cbor_written = ok and (#tostring(s) .. " chars") or ("error: " .. tostring(s):sub(1, 120))
		if ok and type(C_EncodingUtil.DeserializeCBOR) == "function" then
			local ok2, v = pcall(C_EncodingUtil.DeserializeCBOR, s)
			R.encoding.cbor_roundtrip = ok2 and (type(v) == "table" and v.a == 1 and v.b == "x") or ("error: " .. tostring(v):sub(1, 120))
		end
	end

	-- 6. secrets / restrictions (only booleans and names)
	R.restrictions = {
		IsAddOnRestrictionActive = kind("C_RestrictedActions.IsAddOnRestrictionActive"),
		GetAddOnRestrictionState = kind("C_RestrictedActions.GetAddOnRestrictionState"),
		ShouldAurasBeSecret = kind("C_Secrets.ShouldAurasBeSecret"),
	}
	if type(C_RestrictedActions) == "table" and type(C_RestrictedActions.IsAddOnRestrictionActive) == "function" and type(Enum) == "table" and type(Enum.AddOnRestrictionType) == "table" then
		for _, rr in ipairs({ "Combat", "Encounter", "ChallengeMode", "PvPMatch", "Map", "Chat" }) do
			local t = Enum.AddOnRestrictionType[rr]
			if t ~= nil then
				local ok, v = pcall(C_RestrictedActions.IsAddOnRestrictionActive, t)
				R.restrictions["active_" .. rr] = tri(ok, v)
			end
		end
	end
	if type(C_Secrets) == "table" and type(C_Secrets.ShouldAurasBeSecret) == "function" then
		local ok, v = pcall(C_Secrets.ShouldAurasBeSecret)
		R.restrictions.auras_secret_now = tri(ok, v)
	end
	R.secret_now = {
		health = is_secret(UnitHealth("player")),
		healthmax = is_secret(UnitHealthMax("player")),
		power = is_secret(UnitPower("player")),
		name = is_secret(UnitName("player")),
	}
	if type(C_ChatInfo) == "table" and type(C_ChatInfo.InChatMessagingLockdown) == "function" then
		local ok, v = pcall(C_ChatInfo.InChatMessagingLockdown)
		R.chat_lockdown = tri(ok, v)
	end
	R.chat = {
		SendAddonMessage = kind("C_ChatInfo.SendAddonMessage"),
		RegisterAddonMessagePrefix = kind("C_ChatInfo.RegisterAddonMessagePrefix"),
		AreOutgoingAddonChatMessagesRestricted = kind("C_ChatInfo.AreOutgoingAddonChatMessagesRestricted"),
	}

	-- 7. macros (read only): counts, constants, a sample of slots and action bar slots
	R.macros = {}
	if type(Constants) == "table" and type(Constants.MacroConsts) == "table" then
		R.macros.constants = { MAX_ACCOUNT_MACROS = plain(Constants.MacroConsts.MAX_ACCOUNT_MACROS), MAX_CHARACTER_MACROS = plain(Constants.MacroConsts.MAX_CHARACTER_MACROS) }
	end
	R.macros.get_num = type(GetNumMacros) == "function" and call("GetNumMacros", GetNumMacros) or nil
	R.macros.get_info_1 = type(GetMacroInfo) == "function" and call("GetMacroInfo", GetMacroInfo, 1) or nil
	R.macros.get_index_by_name = kind("GetMacroIndexByName")
	R.actionbar = {}
	if type(GetActionInfo) == "function" then
		local counts = { spell = 0, macro = 0, item = 0, other = 0 }
		local macros, firstSlots = {}, {}
		for slot = 1, 180 do
			local ok, atype, id, sub = pcall(GetActionInfo, slot)
			if ok and atype and not is_secret(atype) then
				if atype == "spell" then counts.spell = counts.spell + 1
				elseif atype == "macro" then
					counts.macro = counts.macro + 1
					if #macros < 10 and type(GetMacroInfo) == "function" then
						local okm, mn, mi, mb = pcall(GetMacroInfo, id)
						if okm then macros[#macros + 1] = { slot = slot, name = tostring(mn or ""):sub(1, 40), icon = plain(mi), body = tostring(mb or ""):sub(1, 255) } end
					end
				elseif atype == "item" then counts.item = counts.item + 1
				else counts.other = counts.other + 1 end
				if #firstSlots < 8 and atype ~= "spell" then firstSlots[#firstSlots + 1] = { slot = slot, kind = tostring(atype), sub = plain(sub) } end
			end
		end
		R.actionbar = { counts = counts, macros = macros, non_spell_slots = firstSlots }
	end
	R.bindings = {}
	if type(GetBindingKey) == "function" then
		R.bindings.sample = {
			RELOADUI = kind("GetBindingKey") == "function" and (call("GetBindingKey", GetBindingKey, "RELOADUI").results or {})[1] or nil,
			TOGGLEWORLDMAP = (call("GetBindingKey", GetBindingKey, "TOGGLEWORLDMAP").results or {})[1],
			QUESTIE_TOGGLE_JOURNEY = (call("GetBindingKey", GetBindingKey, "QUESTIE_TOGGLE_JOURNEY").results or {})[1],
		}
	end

	-- 8. addon metadata (the overlay "doorbell" question): read now and again after 20 s
	R.addon_meta = {}
	if type(C_AddOns) == "table" then
		if type(C_AddOns.GetAddOnInfo) == "function" then
			local ok, a, a2 = pcall(C_AddOns.GetAddOnInfo, "WFSlot000")
			if not ok then R.addon_meta.slot0_info = "error: " .. tostring(a):sub(1, 80)
			elseif type(a) == "table" then R.addon_meta.slot0_info = "table name=" .. tostring(plain(a.name))
			else R.addon_meta.slot0_info = tostring(plain(a)) .. (a2 and (" (" .. tostring(plain(a2)) .. ")") or "") end
			local okp, np = pcall(C_AddOns.GetNumAddOns)
			R.addon_meta.num_addons = okp and plain(np) or nil
		end
		if type(C_AddOns.GetAddOnMetadata) == "function" then
			local ok, v = pcall(C_AddOns.GetAddOnMetadata, "WFSlot000", "X-Door")
			R.addon_meta.xdoor_now = ok and plain(v) or ("error: " .. tostring(v):sub(1, 80))
		end
		-- Not loaded here any more (28 Dec 2026): loading WFSlot000 at login took WoW Feed's first overlay document, so WoWFeed
		-- found nothing and spent a slot to recover. Only whether it is loaded is recorded.
		if type(C_AddOns.IsAddOnLoaded) == "function" then
			local ok, loaded = pcall(C_AddOns.IsAddOnLoaded, "WFSlot000")
			R.addon_meta.load_slot0 = { ok = ok, loaded = plain(loaded), skipped = "not loaded by APIAudit" }
		end
	end
	if type(GetAddOnMetadata) == "function" then
		local ok, v = pcall(GetAddOnMetadata, "WFSlot000", "X-Door")
		R.addon_meta.global_getmetadata = ok and plain(v) or ("error: " .. tostring(v):sub(1, 80))
	end

	-- 9. other systems the report mentions
	R.other = {}
	if type(C_Map) == "table" and type(C_Map.GetPlayerMapPosition) == "function" then
		if type(C_Map.GetBestMapForUnit) == "function" then
			local okmap, mapId = pcall(C_Map.GetBestMapForUnit, "player")
			R.other.map_id = okmap and plain(mapId) or nil
			if okmap and mapId then
				local ok, pos = pcall(C_Map.GetPlayerMapPosition, mapId, "player")
				if ok then
					if pos == nil then R.other.player_map_position = "nil"
					elseif type(pos) == "table" and type(pos.GetXY) == "function" then
						local okxy, x, y = pcall(pos.GetXY, pos)
						R.other.player_map_position = okxy and ("x=" .. tostring(plain(x)) .. " y=" .. tostring(plain(y))) or "GetXY error"
					else R.other.player_map_position = plain(pos) end
				else R.other.player_map_position = "error: " .. tostring(pos):sub(1, 100) end
			end
		end
	end
	if type(UnitPosition) == "function" then
		local ok, x, y, z = pcall(UnitPosition, "player")
		R.other.unit_position = ok and { plain(x), plain(y), plain(z) } or ("error: " .. tostring(x):sub(1, 100))
	end
	if type(C_NamePlate) == "table" and type(C_NamePlate.GetNamePlates) == "function" then
		local ok, pl = pcall(C_NamePlate.GetNamePlates)
		R.other.nameplates = ok and (type(pl) == "table" and #pl or 0) or ("error: " .. tostring(pl):sub(1, 80))
	end
	if type(C_Spell) == "table" and type(C_Spell.IsSpellInRange) == "function" then
		R.other.spell_in_range = call("IsSpellInRange", C_Spell.IsSpellInRange, "Corruption", "target")
	end
	if type(C_UnitAuras) == "table" and type(C_UnitAuras.GetAuraDataByIndex) == "function" then
		local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, "player", 1, "HELPFUL")
		R.other.aura_1 = ok and (a == nil and "nil" or plain(a)) or ("error: " .. tostring(a):sub(1, 100))
	end
	if type(C_Item) == "table" and type(C_Item.GetItemInfo) == "function" then
		local r = call("GetItemInfo", C_Item.GetItemInfo, 2589)
		R.other.item_2589 = r.ok and (r.results[1] or "nil/not cached") or r
	end
	if type(C_Spell) == "table" and type(C_Spell.GetSpellInfo) == "function" then
		local r = call("GetSpellInfo", C_Spell.GetSpellInfo, 686)
		R.other.spell_686 = r.ok and (type(r.results[1]) == "string" and r.results[1] or "table/other") or r
	end
	if type(Enum) == "table" and type(Enum.AddOnRestrictionType) == "table" then
		R.other.restriction_enums = keys(Enum.AddOnRestrictionType, 20)
	end
	return R
end

local function run(quiet)
	local ok, R = pcall(collect)
	if not ok then
		APIAuditDB = APIAuditDB or {}
		APIAuditDB.t = time(); APIAuditDB.error = tostring(R):sub(1, 300)
		if not quiet then print("|cffffcc33APIAudit|r: probe failed: " .. tostring(R):sub(1, 200)) end
		return
	end
	-- mutate, never replace: APIAuditAdvanced keeps APIAuditDB.v2 / .death / .v2err in the same table
	APIAuditDB = APIAuditDB or {}
	APIAuditDB.t = time(); APIAuditDB.build = R.build; APIAuditDB.results = R
	if not quiet then
		local g = R.globals or {}
		local missing = {}
		for _, n in ipairs({ "GetItemInfo", "GetSpellInfo", "UnitAura", "GetContainerItemInfo", "CombatLogGetCurrentEventInfo", "SendAddonMessage", "GetAddOnMetadata", "IsAddOnLoaded" }) do
			if g[n] == "nil" then missing[#missing + 1] = n end
		end
		print("|cffffcc33APIAudit|r: build " .. tostring(R.build.version) .. " " .. tostring(R.build.build) .. " (toc " .. tostring(R.build.toc) .. "); old globals missing: " .. (#missing > 0 and table.concat(missing, ", ") or "none reported"))
		print("|cffffcc33APIAudit|r: C_DeathRecap.GetRecapEvents=" .. (R.death_recap.exists and "present" or "missing")
			.. ", C_DamageMeter=" .. tostring(R.namespaces.C_DamageMeter and R.namespaces.C_DamageMeter.type)
			.. ", C_EncodingUtil=" .. tostring(R.namespaces.C_EncodingUtil and R.namespaces.C_EncodingUtil.type)
			.. ", C_ActionBar=" .. (R.namespaces.C_ActionBar and R.namespaces.C_ActionBar.count or 0) .. " functions"
			.. ", X-Door=" .. tostring(R.addon_meta and R.addon_meta.xdoor_now))
		print("|cffffcc33APIAudit|r: results saved in APIAuditDB; full details with /apiaudit full")
	end
end

SLASH_APIAUDIT1 = "/apiaudit"
SlashCmdList["APIAUDIT"] = function(arg)
	if arg == "full" then
		run(false)
		-- Print a compact, secret-free flat line per probe.
		local R = (APIAuditDB or {}).results or {}
		local function line(k, v) print("  " .. k .. " = " .. tostring(v)) end
		if R.globals then for _, n in ipairs({ "GetItemInfo", "GetSpellInfo", "UnitAura", "GetContainerItemInfo", "CombatLogGetCurrentEventInfo", "SendAddonMessage", "GetAddOnMetadata", "IsAddOnLoaded", "GetAddOnMetadata" }) do line("global." .. n, R.globals[n]) end end
		if R.macros then line("macros.get_num", R.macros.get_num and table.concat(R.macros.get_num.results, "/") or "n/a"); if R.macros.constants then line("macros.account_max", R.macros.constants.MAX_ACCOUNT_MACROS); line("macros.char_max", R.macros.constants.MAX_CHARACTER_MACROS) end end
		if R.addon_meta then line("xdoor_now", R.addon_meta.xdoor_now); line("xdoor_t20", R.addon_meta.xdoor_t20); line("xdoor_reads", R.addon_meta.xdoor_reads) end
		if R.actionbar and R.actionbar.counts then line("actionbar.spell/macro/item/other", R.actionbar.counts.spell .. "/" .. R.actionbar.counts.macro .. "/" .. R.actionbar.counts.item .. "/" .. R.actionbar.counts.other) end
	else
		run(false)
	end
end

local f = CreateFrame("Frame")
pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
pcall(f.RegisterEvent, f, "PLAYER_LOGOUT")
f:SetScript("OnEvent", function(_, event)
	if event == "PLAYER_LOGOUT" then
		APIAuditDB.saved_at = time()
		return
	end
	run(false)
	-- Is TOC metadata re-read while the game runs? Read X-Door now, again in 20 s, and report whether it changed.
	APIAuditDB.results.addon_meta.xdoor_reads = { APIAuditDB.results.addon_meta.xdoor_now }
	C_Timer.After(20, function()
		if type(C_AddOns) == "table" and type(C_AddOns.GetAddOnMetadata) == "function" then
			local ok, v = pcall(C_AddOns.GetAddOnMetadata, "WFSlot000", "X-Door")
			local val = ok and plain(v) or "error"
			APIAuditDB.results.addon_meta.xdoor_t20 = val
			APIAuditDB.results.addon_meta.xdoor_reads[2] = val
			APIAuditDB.results.addon_meta.xdoor_changed = (tostring(APIAuditDB.results.addon_meta.xdoor_now) ~= tostring(val))
			APIAuditDB.t20 = time()
		end
	end)
end)
