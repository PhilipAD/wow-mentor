-- WoW Mentor addon tidy-up (28 Dec 2026 audit). Once per account, switch off addons the saved settings show are unused or
-- that can never load on this client. Uses the game's own addon switch (the AddOns list at character select can turn any of
-- them back on), so nothing is deleted and a CurseForge update cannot undo or break it.
--   /wowfeed tidy        what was switched off, and the current state of each
--   /wowfeed tidy undo   switch them all back on (takes effect at the next /reload)
local TIDY_VERSION = 1
local LIST = {
	{ "DBM-Midnight", "retail-only DBM module (Interface 12.x, standard game type): can never load here" },
	{ "DBM-Raids-Midnight", "retail-only DBM module: can never load here" },
	{ "DBM-Lairs-Midnight", "retail-only DBM module: can never load here" },
	{ "DBM-Brawlers", "retail-only DBM module: can never load here" },
	{ "QuestieTrace", "collects data for Questie's developers only" },
	{ "ForeverAuras", "no auras set up (its saved displays list is empty); 7.8 MB at login" },
	{ "ForeverAurasOptions", "ForeverAuras' options" },
	{ "ForeverAurasTemplates", "ForeverAuras' templates" },
	{ "ForeverAurasModelPaths", "ForeverAuras' model list" },
	{ "ForeverAurasArchive", "ForeverAuras' archive" },
	{ "Details_Streamer", "the plugin is switched off in its own settings" },
}

local A = C_AddOns or {}
local function exists(n)
	local ok, name = pcall(A.GetAddOnInfo or GetAddOnInfo, n)
	return ok and name ~= nil
end
local function state(n)
	local f = A.GetAddOnEnableState or GetAddOnEnableState
	if not f then return nil end
	local ok, v = pcall(f, n, UnitName and UnitName("player") or nil)
	if ok and type(v) == "number" then return v end
	ok, v = pcall(f, UnitName and UnitName("player") or nil, n)          -- older argument order
	return ok and v or nil
end
local function setAll(on)
	local f = on and (A.EnableAddOn or EnableAddOn) or (A.DisableAddOn or DisableAddOn)
	local changed = {}
	for _, it in ipairs(LIST) do
		if exists(it[1]) then
			local before = state(it[1])
			if pcall(f, it[1]) then
				if (on and before == 0) or (not on and before ~= 0) then changed[#changed + 1] = it[1] end
			end
		end
	end
	return changed
end

local function report()
	print("|cff00ff00WoWFeed|r addon tidy-up (version " .. TIDY_VERSION .. "): 0 = off, 2 = on")
	for _, it in ipairs(LIST) do
		if exists(it[1]) then print(("  %s: %s  - %s"):format(it[1], tostring(state(it[1])), it[2])) end
	end
end

local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
	WoWFeedDB = WoWFeedDB or {}
	if (WoWFeedDB.tidyApplied or 0) >= TIDY_VERSION then return end
	WoWFeedDB.tidyApplied = TIDY_VERSION
	local changed = setAll(false)
	if #changed > 0 then
		C_Timer.After(6, function()
			print("|cff00ff00WoWFeed|r switched off unused addons: " .. table.concat(changed, ", ") ..
				". They unload at your next /reload. /wowfeed tidy to see why, /wowfeed tidy undo to switch them back on.")
		end)
	end
end)

WoWFeedTidy = { report = report, undo = function() local c = setAll(true); print("|cff00ff00WoWFeed|r switched back on: " .. (#c > 0 and table.concat(c, ", ") or "nothing to change") .. ". /reload to load them.") end, list = LIST }
