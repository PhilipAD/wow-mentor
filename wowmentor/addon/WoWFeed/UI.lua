-- Mentor overlay: renders a validated document (see server/uidoc.py) that the bridge delivers.
--   inbound : bridge rewrites pre-created load-on-demand slot addons (WFSlot###/Inbox.lua) and advertises the newest
--             revision as X-Door in WFSlot000.toc; the addon polls (loads the next slot on demand) and reads
--             WoWFeedInbox. This client does not re-read TOC metadata live, so the poll is the channel. No input is injected.
--   outbound: UI.kv() and the "ui_state" section ride the existing pixel strip back to the agent.
-- Everything is non-secure, click-through by default, and dims in combat. Lua 5.1 only (WoW runtime).
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local strfmt, tconcat = string.format, table.concat
-- (pcall, type, pairs, ipairs, tostring, tonumber, select are used as the globals they are: no local copies, so this file
-- keeps room under Lua's 200-locals limit for the main chunk)

-- SavedVariables are applied AFTER this file runs and replace the global table, so DB is (re)bound at PLAYER_LOGIN.
local DB = { user = {}, locked = false, alpha = 1, scale = 1 }
local function bindDB()
	WoWFeedDB = WoWFeedDB or {}
	WoWFeedDB.ui = WoWFeedDB.ui or {}
	DB = WoWFeedDB.ui
	DB.user = DB.user or {}
	if DB.lockedVer ~= 2 then DB.locked = false; DB.lockedVer = 2 end
	if DB.comboOpenVer ~= 1 then DB.comboOpenVer = 1; if DB.user["sys-combo"] then DB.user["sys-combo"].collapsed = false end end   -- folded by an accidental click
	DB.alpha = DB.alpha or 1
	DB.scale = DB.scale or 1
end

local API = WoWFeed_API or {}
local JSON = WoWFeedJSON
local UI = {}
WoWFeedUI = UI

local PANEL_CAP = 60   -- panel frames ever created (they are never freed)
local POOL = 5000   -- folders exist up to this; the client only knows the ones present at launch (S.poolMax shrinks to match)
local SIG_PATH = "Interface\\AddOns\\WoWFeed\\sig\\%s.wav"
local SLOT_FMT = "WFSlot%03d"

local S = {
	rev = 0, theme = {}, panels = {}, order = {}, toastId = 0, actionId = 0, wps = {}, errors = {}, tickSeq = 0, ticks = {},
	slot = 0, door = 0, doorMode = "?", hidden = false, boot = true, docTime = 0, selftest = "", lastLoad = "", docs = 0,
	bootId = (time and time() or 0), builtin = {}, autoY = 0, dirtyState = true, backoff = 5, nextPoll = 0, poolMax = 2000, lastCombat = -999, refreshWanted = false, refreshing = false, meta = nil, metaMode = "unknown", metaChanges = 0, lastApply = -999, lastMetaLoad = -999,
	wpDismissed = {}, wpOrder = {}, wpNote = {}, override = {}, rules = {}, inbox = {}, docNow = 0,
}
UI.state = S

---------------------------------------------------------------- helpers
local function now() return GetTime and GetTime() or 0 end
local function lerr(msg) S.errors[#S.errors + 1] = tostring(msg):sub(1, 160); if #S.errors > 5 then table.remove(S.errors, 1) end end

-- call an API that may be missing or raise: its first result, or nil
local function call(f, ...)
	if type(f) ~= "function" then return nil end
	local ok, a = pcall(f, ...)
	if ok then return a end
end
-- numbers / strings the game may hide: nil when secret or of another type
local function plainNum(v) if type(v) ~= "number" or (issecretvalue and issecretvalue(v)) then return nil end return v end
local function plainStr(v) if type(v) ~= "string" or (issecretvalue and issecretvalue(v)) then return nil end return v end
-- a value that may be a secret boolean (boolean-testing one raises): secret counts as false
local function truthy(v)
	if v == nil or (issecretvalue and issecretvalue(v)) then return false end
	return v and true or false
end

local DEFAULT_THEME = {
	font = "default", size = 12, accent = "#f5c518", bg = "#0b0d12", bgAlpha = 0.55, border = "#ffffff", borderAlpha = 0.10,
	text = "#e9ecf2", muted = "#9aa3b2", good = "#5bd37a", warn = "#ffb020", bad = "#ff5c5c", padding = 8, gap = 4,
	shadow = true, outline = false, cornerAccent = true,
}
local FONT_PATHS = { friz = "Fonts\\FRIZQT__.TTF", arial = "Fonts\\ARIALN.TTF", morpheus = "Fonts\\MORPHEUS.TTF", skurri = "Fonts\\SKURRI.TTF" }

local function hex(c)
	if type(c) ~= "string" then return 1, 1, 1, 1 end
	local h = c:gsub("^#", "")
	local r, g, b = tonumber(h:sub(1, 2), 16), tonumber(h:sub(3, 4), 16), tonumber(h:sub(5, 6), 16)
	local a = tonumber(h:sub(7, 8), 16)
	return (r or 255) / 255, (g or 255) / 255, (b or 255) / 255, a and a / 255 or 1
end
local function hexcode(c)
	local r, g, b = hex(c)
	return strfmt("%02x%02x%02x", floor(r * 255 + 0.5), floor(g * 255 + 0.5), floor(b * 255 + 0.5))
end

local function resolveTheme(pd)
	local t = {}
	for k, v in pairs(DEFAULT_THEME) do t[k] = v end
	for k, v in pairs(S.theme or {}) do t[k] = v end
	for _, k in ipairs({ "font", "bg", "bgAlpha", "border", "borderAlpha", "accent", "padding", "gap" }) do
		if pd[k] ~= nil then t[k] = pd[k] end
	end
	if pd.fontSize then t.size = pd.fontSize end
	return t
end

---------------------------------------------------------------- live variables and text markup
local V, Vt = {}, -10
local function refreshVars()
	local t = now()
	if t - Vt < 0.5 then return V end
	Vt = t
	pcall(function()
		V.player = plainStr(UnitName("player")) or ""; V.class = plainStr((UnitClass("player"))) or ""; V.race = plainStr((UnitRace("player"))) or ""
		-- level and XP are never shown on the overlay: these placeholders expand to nothing (the coach still gets them in the feed)
		V.level, V.xp, V.xpmax, V.xppct = "", "", "", ""
		V.zone = plainStr(GetZoneText()) or ""; V.subzone = plainStr(GetSubZoneText()) or ""
		local x, y
		if API.coords then x, y = API.coords() end
		V.x = x and strfmt("%.1f", x) or "?"; V.y = y and strfmt("%.1f", y) or "?"
		local g = plainNum(GetMoney()) or 0; V.gold = strfmt("%dg %ds", floor(g / 10000), floor(g / 100) % 100)
		local total, free = 0, 0
		for b = 0, 4 do
			local n = plainNum(C_Container.GetContainerNumSlots(b)) or 0
					total = total + n; free = free + (plainNum((C_Container.GetContainerNumFreeSlots(b))) or 0)
		end
		V.bags = strfmt("%d/%d", total - free, total)
		V.bagsUsed, V.bagsTotal = total - free, total
	end)
	return V
end

-- Inline spell icons: a spell name in overlay text gets its small icon in front ("[icon] Corruption"), so advice reads at a glance.
-- Names and spell ids are fixed here; the texture comes from the game. /wfui icons off turns it off.
local SPELL_IDS = {
	["Corruption"] = 172, ["Bane of Agony"] = 980, ["Curse of Agony"] = 980, ["Siphon Life"] = 18265, ["Immolate"] = 348, ["Shadow Bolt"] = 686, ["Drain Life"] = 689,
	["Drain Soul"] = 1120, ["Drain Mana"] = 5138, ["Life Tap"] = 1454, ["Fear"] = 5782, ["Death Coil"] = 6789, ["Howl of Terror"] = 5484, ["Hellfire"] = 1949, ["Rain of Fire"] = 5740,
	["Wrack"] = 1316697, ["Demon Armor"] = 706, ["Demon Skin"] = 687, ["Curse of Exhaustion"] = 18223, ["Curse of Tongues"] = 1714, ["Curse of the Elements"] = 440892,
	["Curse of Weakness"] = 702, ["Curse of Recklessness"] = 704, ["Bane of Doom"] = 603, ["Amplify Curse"] = 18288, ["Searing Pain"] = 5676, ["Shadowburn"] = 17877,
	["Conflagrate"] = 17962, ["Soul Link"] = 19028, ["Healthstone"] = 6201, ["Soulstone"] = 693, ["Spell Lock"] = 19244, ["Banish"] = 710, ["Shadow Ward"] = 6229,
	["Fel Domination"] = 18708, ["Health Funnel"] = 755, ["Nightfall"] = 18094, ["Shadow Trance"] = 17941, ["Improved Life Tap"] = 18182, ["Improved Corruption"] = 17810,
	["Improved Drains"] = 17804, ["Pandemic"] = 427712, ["Fel Concentration"] = 17783, ["Soul Siphon"] = 17804, ["Shadow Mastery"] = 18271, ["Suppression"] = 18174,
	["Will to Survive"] = 1259718, ["Shoot"] = 5019, ["Seduction"] = 6358, ["Lash of Pain"] = 7814, ["Soothing Kiss"] = 6360, ["Create Firestone"] = 6366, ["Eye of Kilrogg"] = 126, ["Ritual of Summoning"] = 698, ["Detect Invisibility"] = 132, ["Unending Breath"] = 5697, ["Sense Demons"] = 5500, ["Torment"] = 3716, ["Sacrifice"] = 7812, ["Phase Shift"] = 4511, ["Blood Pact"] = 6307, ["Fire Shield"] = 2947, ["Consume Shadows"] = 17767, ["Suffering"] = 17735, ["Firebolt"] = 3110,
	["Imp"] = 688, ["Voidwalker"] = 697, ["Succubus"] = 712, ["Felhunter"] = 691, ["Felsteed"] = 5784, ["Soul Fire"] = 6353, ["Incinerate"] = 29722, ["Hearthstone"] = 8690,
}
local SPELL_NAMES, iconCache, iconCacheN = nil, {}, 0
local function spellTexture(id)
	local ok, tex = pcall(function() return (C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(id)) or (GetSpellTexture and GetSpellTexture(id)) end)
	if ok and (type(tex) == "number" or type(tex) == "string") and not (issecretvalue and issecretvalue(tex)) then return tex end
end
local function addIcons(s)
	if DB.noIcons or type(s) ~= "string" or #s < 4 then return s end
	local hit = iconCache[s]
	if hit then return hit end
	if not SPELL_NAMES then
		SPELL_NAMES = {}
		for n in pairs(SPELL_IDS) do SPELL_NAMES[#SPELL_NAMES + 1] = n end
		table.sort(SPELL_NAMES, function(a, b) return #a > #b end)          -- longest first: "Improved Corruption" before "Corruption"
	end
	local out, marks = s, {}
	for _, name in ipairs(SPELL_NAMES) do
		if out:find(name, 1, true) then
			local tex = spellTexture(SPELL_IDS[name])
			if tex then
				local pat = "%f[%a]" .. name:gsub("%p", "%%%0") .. "%f[%A]"
				out = out:gsub(pat, function()
					marks[#marks + 1] = "|T" .. tostring(tex) .. ":0|t " .. name
					return "\1" .. string.char(64 + #marks) .. "\2"       -- a placeholder, so a shorter name inside this one is not matched again
				end)
				if #marks >= 26 then break end
			end
		end
	end
	if #marks > 0 then out = out:gsub("\1(.)\2", function(ch) return marks[ch:byte() - 64] end) end
	if iconCacheN > 400 then iconCache, iconCacheN = {}, 0 end
	iconCache[s] = out; iconCacheN = iconCacheN + 1
	return out
end
UI.addIcons = addIcons

local function expand(s)
	if s == nil or s == "" then return "" end
	s = tostring(s):gsub("|", "||")
	local v = refreshVars()
	s = s:gsub("%[c=(#?%x+)%](.-)%[/c%]", function(col, inner) return "|cff" .. hexcode(col) .. inner .. "|r" end)
	s = s:gsub("{item:(%d+)}", function(id)
		local ok, link = pcall(function() return select(2, (C_Item and C_Item.GetItemInfo or GetItemInfo)(tonumber(id))) end)
		return (ok and link) or ("item " .. id)
	end)
	s = s:gsub("{spell:(%d+)}", function(id)
		local ok, link = pcall(function() return C_Spell.GetSpellLink(tonumber(id)) end)
		return (ok and link) or ("spell " .. id)
	end)
	s = s:gsub("{quest:(%d+):([^}]*)}", function(id, name) return strfmt("|cffffff00|Hquest:%d:0|h[%s]|h|r", tonumber(id), name) end)
	s = s:gsub("{(%a+)}", function(k) local x = v[k]; if x ~= nil then return tostring(x) end end)
	return s
end
local function hasVars(s) return type(s) == "string" and (s:find("{%a+}") ~= nil) end

local function sigOf(t)
	if type(t) ~= "table" then return tostring(t) end
	local entries = {}
	for k, v in pairs(t) do entries[#entries + 1] = { tostring(k), v } end
	table.sort(entries, function(x, y) return x[1] < y[1] end)
	local out = {}
	for _, e in ipairs(entries) do out[#out + 1] = e[1] .. "=" .. sigOf(e[2]) end
	return "{" .. tconcat(out, ",") .. "}"
end

---------------------------------------------------------------- per-player overrides
local function userFor(pid)
	local u = DB.user[pid]
	if not u then u = { done = {}, seen = {} }; DB.user[pid] = u end
	u.done = u.done or {}; u.seen = u.seen or {}
	return u
end

local function itemDone(pid, it)
	local u = DB.user[pid]
	if u and u.done and u.done[it.id] ~= nil then return u.done[it.id] end
	return it.done == true
end

local function syncVersions(pd)
	for _, c in ipairs(pd.children or {}) do
		if c.type == "checklist" then
			local u = userFor(pd.id)
			for _, it in ipairs(c.items or {}) do
				if it.ver and it.ver > (u.seen[it.id] or 0) then u.seen[it.id] = it.ver; u.done[it.id] = nil; S.ticks[pd.id .. "/" .. it.id] = nil end
			end
		end
	end
end

---------------------------------------------------------------- panel frames
local render = {}
local layout

local function setFont(fs, P, size)
	local t = P.t
	local flags = t.outline and "OUTLINE" or ""
	local ok, res = pcall(fs.SetFont, fs, FONT_PATHS[t.font] or STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size, flags)
	if not ok or res == false then pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", size, flags) end
	if t.shadow then fs:SetShadowColor(0, 0, 0, 0.9); fs:SetShadowOffset(1, -1) else fs:SetShadowOffset(0, 0) end
end

local function nextFS(P)
	P.n.fs = P.n.fs + 1
	local fs = P.fs[P.n.fs]
	if not fs then fs = P.body:CreateFontString(nil, "OVERLAY"); P.fs[P.n.fs] = fs end
	fs:Show(); fs:ClearAllPoints(); fs:SetWordWrap(true); fs:SetJustifyH("LEFT"); fs:SetJustifyV("TOP")
	fs:SetTextColor(1, 1, 1, 1); fs:SetAlpha(1)
	return fs
end
local function nextTex(P, layer)
	P.n.tex = P.n.tex + 1
	local tx = P.tex[P.n.tex]
	if not tx then tx = P.body:CreateTexture(nil, layer or "ARTWORK"); P.tex[P.n.tex] = tx end
	tx:Show(); tx:ClearAllPoints(); tx:SetTexCoord(0, 1, 0, 1); tx:SetColorTexture(1, 1, 1, 1); tx:SetAlpha(1); tx:SetDrawLayer(layer or "ARTWORK")
	if tx.SetDesaturated then tx:SetDesaturated(false) end
	return tx
end
local function nextRow(P)
	P.n.rows = P.n.rows + 1
	local r = P.rows[P.n.rows]
	if not r then r = CreateFrame("Button", nil, P.body); P.rows[P.n.rows] = r end
	r:Show(); r:ClearAllPoints(); r:EnableMouse(false); r:SetScript("OnClick", nil); r:SetScript("OnEnter", nil); r:SetScript("OnLeave", nil); r.wfFold = nil
	return r
end
-- creature squares: a secure button so the player's own click targets the nearest living mob of that name (like Guidelime's previews).
-- Secure frames cannot be created, moved or hidden in combat, so every touch is out-of-combat only (otherwise the plain hover button is used).
local function nextSecure(P)
	if truthy(call(InCombatLockdown)) then S.secureStale = true; return nil end
	P.secN = (P.secN or 0) + 1
	P.secure = P.secure or {}
	local b = P.secure[P.secN]
	if not b then
		local ok, bb = pcall(CreateFrame, "Button", nil, P.body, "SecureActionButtonTemplate")
		if not ok or not bb then return nil end
		bb:RegisterForClicks("AnyUp", "AnyDown"); bb:SetAttribute("useOnKeyDown", false); bb:SetAttribute("type", "macro"); bb.isSecure = true
		if bb.SetMouseClickEnabled then bb:SetMouseClickEnabled(true) end
		b = bb; P.secure[P.secN] = b
	end
	if b.GetParent and b:GetParent() ~= P.body and b.SetParent then b:SetParent(P.body) end   -- back from UIParent after combat
	b:Show(); b:ClearAllPoints(); b:EnableMouse(true)
	return b
end
local function nextBar(P)
	P.n.bars = P.n.bars + 1
	local b = P.bars[P.n.bars]
	if not b then
		b = CreateFrame("StatusBar", nil, P.body)
		b:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
		b.back = b:CreateTexture(nil, "BACKGROUND"); b.back:SetAllPoints()
		P.bars[P.n.bars] = b
	end
	b:Show(); b:ClearAllPoints(); b:EnableMouse(false)
	return b
end
local function endPool(P)
	for i = P.n.fs + 1, #P.fs do P.fs[i]:Hide() end
	for i = P.n.tex + 1, #P.tex do P.tex[i]:Hide() end
	for i = P.n.rows + 1, #P.rows do P.rows[i]:Hide(); P.rows[i]:EnableMouse(false) end
	for i = P.n.bars + 1, #P.bars do P.bars[i]:Hide() end
	if P.secure then
		if truthy(call(InCombatLockdown)) then
			-- a secure button left over (its quest finished mid-fight) cannot be hidden now: redo the layout when combat ends
			for i = (P.secN or 0) + 1, #P.secure do if P.secure[i]:IsShown() then S.secureStale = true end end
		else
			for i = (P.secN or 0) + 1, #P.secure do P.secure[i]:Hide(); P.secure[i]:EnableMouse(false) end
		end
	end
end

local function measure(fs, w, text, size)
	fs:SetWidth(w); fs:SetText(text)
	local h = fs:GetStringHeight()
	if not h or h <= 0 then
		local _, n = text:gsub("\n", "")
		h = size * 1.25 * (n + 1)
	end
	return h
end

local function col(P, spec, fallbackKey)
	if spec then return hex(spec) end
	return hex(P.t[fallbackKey or "text"])
end

local function dyn(P, d) P.dyn[#P.dyn + 1] = d end

local function placeText(P, c, x, w, y, template, size, colorSpec)
	local fs = nextFS(P)
	setFont(fs, P, size)
	local r, g, b = hex(colorSpec)
	fs:SetTextColor(r, g, b, 1)
	if c.align then fs:SetJustifyH(c.align:upper()) end
	fs:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y)
	local txt = addIcons(expand(template))                    -- icons only in panel text: chat, banners and speech stay plain
	local h = measure(fs, w, txt, size)
	if hasVars(template) then dyn(P, { kind = "text", fs = fs, src = template, w = w, size = size, h = h, last = txt }) end
	return h, fs
end

-- A heading with fold=true is a dropdown: a click opens or closes everything up to the next heading. Closed, it shows `short` on one
-- line; the player's choice is kept per heading (saved variables) and wins over the document's `open`.
render.heading = function(P, c, x, w, y)
	local size = (c.size or P.t.size) + 2
	local text = c.text
	local fold = c.fold and c.id
	local open = fold and P.foldOpen and P.foldOpen[c.id]
	if fold then text = (open and "- " or "+ ") .. ((not open and c.short) or c.text) end
	local h = placeText(P, c, x, w, y, (c.icon and (c.icon .. " ") or "") .. text, size, c.color or (fold and not open and P.t.text) or P.t.accent)
	if fold then
		local r = nextRow(P)
		r:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); r:SetSize(w, max(h, 12)); r:EnableMouse(true)
		r.wfFold = c.id
		local pid, cid = P.id, c.id
		r:SetScript("OnClick", function()
			local u = userFor(pid)
			u.fold = u.fold or {}
			u.fold[cid] = not open
			P.dirty = true; S.dirtyState = true
		end)
	end
	return h
end

render.text = function(P, c, x, w, y)
	local size = c.size or P.t.size
	local colorSpec = c.color or (c.muted and P.t.muted or P.t.text)
	return (placeText(P, c, x, w, y, c.text, size, colorSpec))
end

local function toggleItem(P, it)
	local u = userFor(P.id)
	local val = not itemDone(P.id, it)
	u.done[it.id] = val
	S.tickSeq = S.tickSeq + 1
	S.ticks[P.id .. "/" .. it.id] = { val = val, seq = S.tickSeq }
	P.dirty = true; S.dirtyState = true; P.lastActivity = now()
end

-- Item lookup for the coach (auto-complete, waypoint tasks, rule "check" actions). Ticks go through toggleItem, so
-- an automatic tick is recorded and reported exactly like a player click.
local function findItem(pid, iid)
	local P = S.panels[pid]
	if not P or not P.data or P.removed then return nil end
	local function scan(list)
		for _, c in ipairs(list or {}) do
			if c.type == "checklist" then
				for _, it in ipairs(c.items or {}) do if it.id == iid then return it end end
			elseif c.type == "row" then
				local it = scan(c.children)
				if it then return it end
			end
		end
	end
	local it = scan(P.data.children)
	if it then return P, it end
end
function UI.itemDone(pid, iid)
	local P, it = findItem(pid, iid)
	if not P then return nil end
	return itemDone(pid, it)
end
function UI.setItem(pid, iid, val)
	local P, it = findItem(pid, iid)
	if not P then return false end
	if itemDone(pid, it) == (val and true or false) then return false end
	toggleItem(P, it)
	return true
end
-- calls fn(panelId, item) for every checklist item that carries an "auto" rule
function UI.eachAutoItem(fn)
	local function scan(P, list)
		for _, c in ipairs(list or {}) do
			if c.type == "checklist" then
				for _, it in ipairs(c.items or {}) do if type(it.auto) == "table" then fn(P.id, it, itemDone(P.id, it)) end end
			elseif c.type == "row" then scan(P, c.children) end
		end
	end
	for id, P in pairs(S.panels) do
		if P.data and not P.removed then scan(P, P.data.children) end
	end
end

render.checklist = function(P, c, x, w, y)
	local size = c.size or P.t.size
	local cur = y
	if c.title then
		local h = placeText(P, c, x, w, cur, c.title, size - 1, P.t.muted)
		cur = cur + h + 2
	end
	local interactive = P.data.interactive ~= false
	local box = max(10, size)
	for idx, it in ipairs(c.items or {}) do
		local done = itemDone(P.id, it)
		local tx = x + box + 6
		local text = (c.numbered and (idx .. ". ") or "") .. it.text
		local fs = nextFS(P); setFont(fs, P, size)
		local r, g, b = hex(done and P.t.muted or (c.color or P.t.text)); fs:SetTextColor(r, g, b, done and 0.75 or 1)
		fs:SetPoint("TOPLEFT", P.body, "TOPLEFT", tx, -cur)
		local th = measure(fs, w - (tx - x), expand(text), size)
		local total = max(th, box)
		if it.note and it.note ~= "" then
			local nf = nextFS(P); setFont(nf, P, size - 1)
			local nr, ng, nb = hex(P.t.muted); nf:SetTextColor(nr, ng, nb, 0.9)
			nf:SetPoint("TOPLEFT", P.body, "TOPLEFT", tx, -(cur + th + 1))
			local nh = measure(nf, w - (tx - x), expand(it.note), size - 1)
			total = max(th + 1 + nh, box)
		end
		-- checkbox: outline in the priority colour, dark inside, filled when done
		local pc = it.priority == "high" and P.t.bad or it.priority == "med" and P.t.warn or P.t.muted
		local o = nextTex(P, "ARTWORK"); o:SetColorTexture(hex(pc)); o:SetSize(box, box); o:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -cur - 1)
		local inn = nextTex(P, "ARTWORK"); inn:SetColorTexture(0.04, 0.05, 0.07, 0.95); inn:SetSize(box - 2, box - 2); inn:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + 1, -cur - 2)
		inn:SetDrawLayer("ARTWORK", 1)
		if done then
			local f = nextTex(P, "ARTWORK"); f:SetColorTexture(hex(P.t.good)); f:SetSize(box - 6, box - 6); f:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + 3, -cur - 4)
			f:SetDrawLayer("ARTWORK", 2)
		end
		if interactive then
			local row = nextRow(P)
			row:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -cur); row:SetSize(w, total + 2); row:EnableMouse(true)
			row:SetScript("OnClick", function() toggleItem(P, it) end)
		end
		cur = cur + total + 3
	end
	return cur - y
end

local function dura(slot)
	if not GetInventoryItemDurability then return nil end
	local ok, a, b = pcall(GetInventoryItemDurability, slot)
	a, b = plainNum(a), plainNum(b)
	if ok and a and b then return a, b end
end

local function resolveProgress(c)
	local v, m = c.value or 0, c.max or 100
	if c.bind == "bags" then local r = refreshVars(); v, m = r.bagsUsed or 0, r.bagsTotal or 1
	elseif c.bind == "durability" then
		local cur, mx = 0, 0
		for slot = 1, 19 do local a, b = dura(slot); if a and b and b > 0 then cur = cur + a; mx = mx + b end end
		v, m = cur, (mx > 0 and mx or 1)
	end
	return v, (m and m > 0) and m or 1
end

local function hiddenBind(c) return c.bind == "xp" or c.bind == "xpmax" or c.bind == "xppct" or c.bind == "level" end

render.progress = function(P, c, x, w, y)
	if hiddenBind(c) then return 0 end   -- XP and level are never drawn
	local size = (c.size or P.t.size) - 1
	local cur = y
	local left, right
	if c.label or c.showText ~= false then
		left = nextFS(P); setFont(left, P, size)
		local r, g, b = hex(P.t.muted); left:SetTextColor(r, g, b, 1)
		left:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -cur); left:SetWidth(w * 0.6); left:SetText(expand(c.label or ""))
		right = nextFS(P); setFont(right, P, size)
		right:SetTextColor(hex(P.t.text)); right:SetJustifyH("RIGHT")
		right:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + w * 0.4, -cur); right:SetWidth(w * 0.6)
		cur = cur + size + 3
	end
	local bar = nextBar(P)
	local h = c.height or 8
	bar:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -cur); bar:SetSize(w, h)
	bar.back:SetColorTexture(0, 0, 0, 0.45)
	bar:SetStatusBarColor(hex(c.fill or c.color or P.t.accent))
	local d = { kind = "progress", c = c, bar = bar, right = right }
	local function update()
		local v, m = resolveProgress(c)
		bar:SetMinMaxValues(0, m); bar:SetValue(min(v, m))
		if right and c.showText ~= false then right:SetText(strfmt("%d / %d  (%d%%)", floor(v), floor(m), floor(v / m * 100 + 0.5))) end
	end
	d.update = update; update(); dyn(P, d)
	return (cur + h) - y
end

render.kv = function(P, c, x, w, y)
	local size = c.size or P.t.size
	local kw = floor(w * 0.38)
	local cur = y
	for _, row in ipairs(c.rows or {}) do
		local k = nextFS(P); setFont(k, P, size); k:SetTextColor(hex(c.keyColor or P.t.muted)); k:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -cur)
		local kh = measure(k, kw - 4, expand(row[1]), size)
		local v = nextFS(P); setFont(v, P, size); v:SetTextColor(hex(c.color or P.t.text)); v:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + kw, -cur)
		local vtxt = expand(row[2])
		local vh = measure(v, w - kw, vtxt, size)
		if hasVars(row[2]) then dyn(P, { kind = "text", fs = v, src = row[2], w = w - kw, size = size, h = vh, last = vtxt }) end
		cur = cur + max(kh, vh) + 2
	end
	return cur - y
end

local LEVEL_COLOR = { info = "accent", tip = "accent", good = "good", warn = "warn", bad = "bad" }
-- pager: pages of {title, text} with < and > to flip through them (page 1 is the newest). The page is remembered per panel in the game.
render.pager = function(P, c, x, w, y)
	local size = c.size or P.t.size
	local pages = type(c.pages) == "table" and c.pages or {}
	local n = #pages
	if n == 0 then return 0 end
	P.page = P.page or {}
	local key = c.id or "pager"
	local idx = max(1, min(n, P.page[key] or 1))
	local pg = pages[idx]
	local r, g, b = hex(P.t.accent)
	local function arrow(label, ax, delta, on)
		local row = nextRow(P)
		row:SetPoint("TOPLEFT", P.body, "TOPLEFT", ax, -y); row:SetSize(18, size + 4)
		local fs = nextFS(P); setFont(fs, P, size + 1); fs:SetPoint("TOPLEFT", P.body, "TOPLEFT", ax + 4, -y)
		fs:SetText(label); if on then fs:SetTextColor(r, g, b, 1) else fs:SetTextColor(0.4, 0.4, 0.4, 1) end
		if on then
			row:EnableMouse(true)
			row:SetScript("OnClick", function() P.page[key] = idx + delta; P.dirty = true; P.lastActivity = now() end)
		end
	end
	arrow("<", x, -1, idx > 1)
	arrow(">", x + w - 18, 1, idx < n)
	local head = nextFS(P); setFont(head, P, size); head:SetTextColor(r, g, b, 1)
	head:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + 22, -y)
	local hh = measure(head, w - 44, strfmt("%s  (%d of %d)", expand(pg.title or c.title or ""), idx, n), size)
	local body = nextFS(P); setFont(body, P, size); body:SetTextColor(hex(c.color or P.t.text))
	body:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -(y + hh + 3))
	local th = measure(body, w, addIcons(expand(pg.text or "")), size)
	return hh + 3 + th
end
render.callout = function(P, c, x, w, y)
	local size = c.size or P.t.size
	local key = LEVEL_COLOR[c.level or "info"] or "accent"
	local pad = 6
	local bgt = nextTex(P, "BACKGROUND"); local r, g, b = hex(P.t[key]); bgt:SetColorTexture(r, g, b, 0.12)
	local bar = nextTex(P, "ARTWORK"); bar:SetColorTexture(r, g, b, 0.9)
	local cur = y + pad
	if c.title and c.title ~= "" then                     -- an empty title must not leave a blank line
		local fs = nextFS(P); setFont(fs, P, size); fs:SetTextColor(r, g, b, 1)
		fs:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + pad + 4, -cur)
		cur = cur + measure(fs, w - pad * 2 - 4, expand(c.title), size) + 1
	end
	local fs = nextFS(P); setFont(fs, P, size)
	fs:SetTextColor(hex(c.color or P.t.text)); fs:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + pad + 4, -cur)
	local txt = addIcons(expand(c.text))
	local th = measure(fs, w - pad * 2 - 4, txt, size)
	if hasVars(c.text) then dyn(P, { kind = "text", fs = fs, src = c.text, w = w - pad * 2 - 4, size = size, h = th, last = txt }) end
	cur = cur + th + pad
	bgt:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); bgt:SetSize(w, cur - y)
	bar:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); bar:SetSize(3, cur - y)
	return cur - y
end

local function fmtTime(sec, mode)
	sec = max(0, floor(sec))
	if mode == "words" then
		if sec >= 3600 then return strfmt("%dh %02dm", floor(sec / 3600), floor(sec / 60) % 60) end
		if sec >= 60 then return strfmt("%dm %02ds", floor(sec / 60), sec % 60) end
		return strfmt("%ds", sec)
	end
	return strfmt("%d:%02d", floor(sec / 60), sec % 60)
end
render.timer = function(P, c, x, w, y)
	local size = c.size or P.t.size
	local fs = nextFS(P); setFont(fs, P, size); fs:SetTextColor(hex(c.color or P.t.text)); fs:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y)
	local doc0 = S.docTime
	local function text()
		local remain = c["until"] and (c["until"] - (time and time() or 0)) or ((c.seconds or 0) - (now() - doc0))
		local label = c.text and expand(c.text) .. "  " or ""
		return label .. (remain <= 0 and ("|cff" .. hexcode(P.t.good) .. "now|r") or fmtTime(remain, c.format))
	end
	local h = measure(fs, w, text(), size)
	dyn(P, { kind = "timer", fs = fs, text = text, w = w, size = size, h = h })
	return h
end

-- squares tied to a quest disappear as soon as the quest's objectives are complete or it is turned in (no wait for the agent)
local function questSquareDone(q)
	if not q then return false end
	if C_QuestLog and truthy(call(C_QuestLog.IsQuestFlaggedCompleted, q)) then return true end
	if C_QuestLog and truthy(call(C_QuestLog.IsComplete, q)) then return true end
	return false                                    -- (Forever runs the retail quest API: no GetQuestLogIndexByID / GetQuestLogTitle)
end
local function scanQuestSquares(P, kids, done)
	for _, k in ipairs(kids or {}) do
		if k.type == "icon" and k.quest then
			P.hasQuestSquares = true
			if questSquareDone(k.quest) then
				done.ids[k.quest] = true
				if k.npc and k.tip then done.names[k.tip] = true end
			elseif k.npc and k.tip then
				done.alive[k.tip] = true          -- another open quest still wants this creature
			end
		elseif k.type == "icon" and k.npc and k.tip then
			done.alive[k.tip] = true              -- a profession or rare square still wants this creature: keep it in Target any
		elseif k.type == "row" then scanQuestSquares(P, k.children, done) end
	end
end

-- target macro text: names are stripped to plain characters so nothing can add another macro line (/run etc.)
local function cleanName(n) return (tostring(n or ""):gsub("[^%w ',%.:%-\128-\255]", "")) end
-- One macro per group of names that fits the 255-character macrotext limit. Inside a group the FIRST living match wins:
-- /targetexact keeps the current target when nothing matches, and each later line runs only while there is no target or it is dead
-- ([noexists][dead] is an OR of the two). Names come most important first. A corpse left at the end is cleared.
local MACRO_MAX = 255
local function targetMacros(names)
	local out, cur, len = {}, nil, 0
	-- a miss (out of range, gone) must not leave him without a target: the cleared target comes back
	local tail = "\n/targetlasttarget [noexists]\n/cleartarget [dead]"
	for _, n in ipairs(names) do
		local nm = cleanName(n)
		if nm ~= "" then
			local line = cur and ("\n/targetexact [noexists][dead]" .. nm) or ("/cleartarget\n/targetexact " .. nm)
			if cur and len + #line + #tail > MACRO_MAX then
				out[#out + 1] = table.concat(cur) .. tail
				cur, line = nil, "/cleartarget\n/targetexact " .. nm
			end
			if not cur then cur, len = {}, 0 end
			cur[#cur + 1] = line; len = len + #line
		end
	end
	if cur then out[#out + 1] = table.concat(cur) .. tail end
	return out
end
-- After a click (the button-up half, so after the macro ran whichever half runs it): a living listed target resets to the first
-- group; nothing found moves the next click on to the next group. Out of combat only (attributes are locked in combat).
local function targetPostClick(self, _, down)
	if down or not self.wfChunks or truthy(call(InCombatLockdown)) then return end
	if self.wfCycled == true then                                     -- the nameplate pick ran: put the name macro back for a combat click
		self.wfCycled = false
		pcall(self.SetAttribute, self, "macrotext", self.wfChunks[self.wfChunk or 1] or self.wfChunks[1])
		return
	end
	if #self.wfChunks < 2 then return end
	local hit = false
	if truthy(call(UnitExists, "target")) and not truthy(call(UnitIsDead, "target")) then
		local okN, nm = pcall(UnitName, "target")
		hit = okN and type(nm) == "string" and self.wfNames[nm] == true
	end
	self.wfChunk = hit and 1 or ((self.wfChunk or 1) % #self.wfChunks + 1)
	pcall(self.SetAttribute, self, "macrotext", self.wfChunks[self.wfChunk])
end

-- Cycling (out of combat): each click targets the NEXT listed creature among the enemy nameplates in view, so repeated clicks walk
-- through every one nearby instead of landing on the same nearest match. Listed names keep their priority (rare first), units
-- already picked in this round are skipped, and the round restarts once all were visited. In combat, with enemy nameplates hidden,
-- or when the game hides names, the plain macro above runs instead.
local function plain(v) return v ~= nil and not (issecretvalue and issecretvalue(v)) end
-- Distance bucket of a hostile unit, nearest = 1. CheckInteractDistance works on enemies (Forever, and since the 10.2 hotfix also in
-- combat); spell ranges fill the gaps: Fear 20 yd, Shadow Bolt 30 yd. Unknown or far = 9.
local FEAR, SHADOW_BOLT = 5782, 686
local function inSpellRange(spell, u)
	if not (C_Spell and C_Spell.IsSpellInRange) then return nil end
	local ok, r = pcall(C_Spell.IsSpellInRange, spell, u)
	if not ok or not plain(r) then return nil end
	return r == true or r == 1
end
local function interact(u, idx)
	if not CheckInteractDistance then return nil end
	local ok, r = pcall(CheckInteractDistance, u, idx)
	if not ok or not plain(r) then return nil end
	return truthy(r)
end
local function distanceBucket(u)
	if interact(u, 3) then return 1 end                 -- about 8 yards
	if inSpellRange(FEAR, u) then return 2 end          -- 20 yards
	if interact(u, 4) then return 3 end                 -- 28 yards
	if inSpellRange(SHADOW_BOLT, u) then return 4 end   -- 30 yards
	return 9
end
UI.distanceBucket = distanceBucket
local function cycleCandidates(names, order)
	local out = {}
	for i = 1, 40 do
		local u = "nameplate" .. i
		if truthy(call(UnitExists, u)) and not truthy(call(UnitIsDead, u)) and truthy(call(UnitCanAttack, "player", u)) then
			local okN, nm = pcall(UnitName, u)
			if okN and plain(nm) and type(nm) == "string" and names[nm] then
				local okG, g = pcall(UnitGUID, u)
				-- inside a distance band the nameplate itself tells who is closer: a nearer unit's plate draws larger (distance scaling)
				-- and lower on screen (perspective). Both are plain frame geometry, never secret.
				local sc, low = 0, 1e9
				pcall(function()
					local f = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(u)
					if f then
						local e = f.GetEffectiveScale and f:GetEffectiveScale(); if type(e) == "number" then sc = e end
						local b = f.GetBottom and f:GetBottom(); if type(b) == "number" then low = b end
					end
				end)
				out[#out + 1] = { unit = u, guid = (okG and plain(g)) and g or u, rank = order[nm] or 99, i = i, d = distanceBucket(u), sc = sc, low = low }
			end
		end
	end
	-- nearest first; within the same distance band the list order decides (rares and quest creatures lead)
	table.sort(out, function(a, b)
		if a.d ~= b.d then return a.d < b.d end
		if math.abs(a.sc - b.sc) > 0.02 then return a.sc > b.sc end          -- larger plate = nearer
		if math.abs(a.low - b.low) > 4 then return a.low < b.low end         -- lower on screen = nearer
		if a.rank ~= b.rank then return a.rank < b.rank end
		return a.i < b.i
	end)
	return out
end
-- Mentor tab: every Mentor chat line goes to a chat tab named "Mentor" (made once, out of combat). Right-click the tab for
-- Settings or drag it out into its own window. `/wfui mentortab off` sends them to the main chat window again.
function UI.mentorFrame()
	if DB.mentorTab == false or not DEFAULT_CHAT_FRAME then return DEFAULT_CHAT_FRAME end
	local f = S.mentorFrame
	if f and f.GetName and f:GetName() then
		local ok, name = pcall(GetChatWindowInfo, tonumber((f:GetName():match("(%d+)$"))) or 0)
		if ok and name == "Mentor" then return f end
	end
	for i = 1, (NUM_CHAT_WINDOWS or 10) do
		local ok, name = pcall(GetChatWindowInfo, i)
		local cf = ({ ChatFrame1, ChatFrame2, ChatFrame3, ChatFrame4, ChatFrame5, ChatFrame6, ChatFrame7, ChatFrame8, ChatFrame9, ChatFrame10 })[i]
		if ok and name == "Mentor" and cf then S.mentorFrame = cf; return cf end
	end
	if not FCF_OpenNewWindow then S.mentorWhy = "this client has no FCF_OpenNewWindow"; return DEFAULT_CHAT_FRAME end
	if truthy(call(InCombatLockdown)) then S.mentorWhy = "in combat"; return DEFAULT_CHAT_FRAME end
	if S.mentorTryAt and GetTime() - S.mentorTryAt < 30 then return DEFAULT_CHAT_FRAME end
	S.mentorTryAt = GetTime()
	local ok, nf = pcall(FCF_OpenNewWindow, "Mentor")
	if not (ok and type(nf) == "table") then S.mentorWhy = "FCF_OpenNewWindow failed: " .. tostring(nf):sub(1, 80) end
	if ok and type(nf) == "table" and nf.AddMessage then
		pcall(ChatFrame_RemoveAllMessageGroups, nf)
		pcall(ChatFrame_RemoveAllChannels, nf)
		if FCF_SelectDockFrame then pcall(FCF_SelectDockFrame, DEFAULT_CHAT_FRAME) end
		S.mentorFrame = nf
		if not DB.mentorTabNoted then
			DB.mentorTabNoted = true
			DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffMentor|r: Mentor messages now appear in the Mentor chat tab. Right-click the tab to move it to its own window.")
		end
		return nf
	end
	return DEFAULT_CHAT_FRAME
end
-- The "Mentor" / "Coach" word in every Mentor chat line is a link. Click it (right-click or shift-click, like a player name) for a
-- menu: open the Mentor tab, pop it out into its own window, or send Mentor lines to General or back to the tab.
function UI.mentorTag(label)
	return "|cff33ccff|Hwfui:mentor|h" .. tostring(label) .. "|h|r"
end
function UI.mentorMenuItems()
	local function withFrame(fn) return function() local f = UI.mentorFrame(); if f and f ~= DEFAULT_CHAT_FRAME then pcall(fn, f) end end end
	return {
		{ text = "Open the Mentor tab", fn = withFrame(function(f) if FCF_SelectDockFrame then FCF_SelectDockFrame(f) end end) },
		{ text = "Move Mentor to its own window", fn = withFrame(function(f) if FCF_PopOutChat then FCF_PopOutChat(f) end end) },
		{ text = DB.mentorTab == false and "Send Mentor messages to the Mentor tab" or "Send Mentor messages to General",
		  fn = function() DB.mentorTab = (DB.mentorTab == false) and nil or false; if DB.mentorTab ~= false then UI.mentorFrame() end
			UI.mentorSay("Mentor messages now go to " .. (DB.mentorTab == false and "General" or "the Mentor tab")) end },
	}
end
function UI.mentorLinkClicked(link)
	if type(link) ~= "string" or not link:find("^wfui:mentor") then return false end
	local items = UI.mentorMenuItems()
	if MenuUtil and MenuUtil.CreateContextMenu then
		pcall(MenuUtil.CreateContextMenu, UIParent, function(_, root)
			root:CreateTitle("Mentor")
			for _, it in ipairs(items) do root:CreateButton(it.text, it.fn) end
		end)
	elseif EasyMenu and CreateFrame then
		local list = { { text = "Mentor", isTitle = true, notCheckable = true } }
		for _, it in ipairs(items) do list[#list + 1] = { text = it.text, func = it.fn, notCheckable = true } end
		UI.menuFrame = UI.menuFrame or CreateFrame("Frame", "WoWFeedMentorMenu", UIParent, "UIDropDownMenuTemplate")
		pcall(EasyMenu, list, UI.menuFrame, "cursor", 0, 0, "MENU")
	end
	return true
end
if hooksecurefunc and SetItemRef then pcall(hooksecurefunc, "SetItemRef", function(link) UI.mentorLinkClicked(link) end) end
function UI.mentorSay(text)
	local f = UI.mentorFrame()
	if f and f.AddMessage then f:AddMessage(UI.mentorTag("Mentor") .. ": " .. tostring(text)) end
end
-- Target any reads the enemy nameplates; with them off it can only fall back to the name macro (list order, not distance). Turn
-- them on once, out of combat, and say so in chat (V hides them again; the fallback still works then).
function UI.ensureEnemyPlates()
	if truthy(call(InCombatLockdown)) or S.platesChecked then return false end
	S.platesChecked = true
	if not (GetCVar and SetCVar) then return false end
	-- nameplateShowEnemies: enemy plates at all; nameplateShowAll ("Always Show Nameplates"): without it the client only draws plates
	-- for mobs already in combat with him, so Target any saw one creature while skeletons and spiders stood around (16 Nov).
	local changed = false
	for _, cv in ipairs({ "nameplateShowEnemies", "nameplateShowAll" }) do
		local ok, v = pcall(GetCVar, cv)
		if not (ok and tostring(v) == "1") and pcall(SetCVar, cv, "1") then changed = true end
	end
	if changed then
		UI.mentorSay("enemy nameplates now always show, so Target any can cycle through every listed creature around you (V hides them again)")
	end
	return changed
end
-- Seeing enemy players early. Addons cannot read the combat log here, so a player exists for an addon only once a unit points at
-- him: his nameplate (drawn to 60 yards at most, the client's cap, and only when "always show" is on), or somebody's target.
-- This keeps the nameplate settings at their widest, every time he leaves combat (settings cannot change in combat).
local RANGE_CVARS = { { "nameplateShowEnemies", "1" }, { "nameplateShowAll", "1" }, { "nameplateShowEnemyPets", "1" }, { "nameplateShowEnemyGuardians", "1" },
	{ "nameplateShowEnemyMinions", "1" }, { "nameplateShowEnemyTotems", "1" } }
function UI.radarRange()
	if DB.noRadarRange or truthy(call(InCombatLockdown)) or not (GetCVar and SetCVar) then return nil end
	local fixed = {}
	for _, cv in ipairs(RANGE_CVARS) do
		local ok, v = pcall(GetCVar, cv[1])
		if ok and v ~= nil and tostring(v) ~= cv[2] and pcall(SetCVar, cv[1], cv[2]) then fixed[#fixed + 1] = cv[1] end
	end
	local okd, d = pcall(GetCVar, "nameplateMaxDistance")
	local dist = okd and tonumber(d) or nil
	if dist and dist < 60 then
		for _, want in ipairs({ 60, 41 }) do                    -- the client keeps what it allows and refuses the rest
			pcall(SetCVar, "nameplateMaxDistance", tostring(want))
			local ok2, d2 = pcall(GetCVar, "nameplateMaxDistance")
			if ok2 and tonumber(d2) and tonumber(d2) >= want then
				if tonumber(d2) > dist then fixed[#fixed + 1] = "nameplateMaxDistance" end
				dist = tonumber(d2); break
			end
		end
	end
	S.radarDiag = { dist = dist, fixed = fixed, t = now() }
	if #fixed > 0 and not S.radarSaid then
		S.radarSaid = true
		UI.mentorSay("enemy nameplates set to always show at " .. tostring(dist or "?") .. " yards so enemy players are seen as early as the game allows (/wfui range off to stop this)")
	end
	return fixed
end
local function targetPreClick(self, _, down)
	if truthy(call(InCombatLockdown)) or type(self.wfNames) ~= "table" then return end
	pcall(UI.ensureEnemyPlates)
	local t = now()
	if type(self.wfPickT) == "number" and t - self.wfPickT < 0.4 then return end        -- one pick per physical click (the down and up halves both call this)
	local cands = cycleCandidates(self.wfNames, type(self.wfOrder) == "table" and self.wfOrder or {})
	local platesOn = false
	do local okc, v = pcall(GetCVar, "nameplateShowEnemies"); platesOn = okc and tostring(v) == "1" end
	if #cands == 0 then
		self.wfCycled = false
		S.targetDiag = strfmt("fallback name macro (no listed creature on a visible enemy nameplate; plates %s)", platesOn and "on" or "off")
		return
	end
	if type(self.wfSeen) ~= "table" then self.wfSeen = {} end
	local pick
	for _, c in ipairs(cands) do
		if not self.wfSeen[c.guid] and not truthy(call(UnitIsUnit, c.unit, "target")) then pick = c; break end
	end
	if not pick then                                                  -- everyone in view was visited: start a new round
		self.wfSeen = {}
		for _, c in ipairs(cands) do if not truthy(call(UnitIsUnit, c.unit, "target")) then pick = c; break end end
		pick = pick or cands[1]
	end
	self.wfSeen[pick.guid] = true
	self.wfPickT, self.wfCycled = t, true
	do
		local nm; pcall(function() local n = UnitName(pick.unit); if plain(n) then nm = n end end)
		local seen = 0; for _ in pairs(self.wfSeen) do seen = seen + 1 end
		S.targetDiag = strfmt("cycle: %d listed in view, picked %s (band %d), %d visited this round", #cands, tostring(nm or pick.unit), pick.d or 9, seen)
	end
	-- The game engine refuses /target nameplateN from an addon button (measured here 29 Nov; warcraft.wiki.gg UnitToken), so the pick
	-- above only steers which NAME the macro tries first: the listed name of the picked creature leads this click.
	local nmP; pcall(function() local n = UnitName(pick.unit); if plain(n) then nmP = n end end)
	self.wfPickUnit = pick.unit                                       -- (for the tests and the diagnostics line)
	if nmP and type(self.wfChunks) == "table" then
		local cn = cleanName(nmP)
		pcall(self.SetAttribute, self, "macrotext", "/cleartarget\n/targetexact " .. cn .. "\n/targetlasttarget [noexists]\n/cleartarget [dead]")
	else self.wfCycled = false end
end
UI.targetPreClick, UI.cycleCandidates = targetPreClick, cycleCandidates

-- hover helpers for icon squares: item/spell tooltip, or a model preview for a creature (npc id)
local function hoverTip(owner, c)
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	if c.item then
		if GameTooltip.SetItemByID then GameTooltip:SetItemByID(c.item) else GameTooltip:SetHyperlink("item:" .. c.item) end
		if c.tip and c.tip ~= "" then GameTooltip:AddLine(c.tip, 0.6, 0.8, 1, true) end      -- where to get it, who drops it
	elseif c.spell then
		if GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(c.spell) else GameTooltip:SetHyperlink("spell:" .. c.spell) end
	elseif c.targets then
		GameTooltip:SetText(c.tip or "Target the nearest of these")
		for _, n in ipairs(c.targets) do GameTooltip:AddLine(cleanName(n), 1, 1, 1) end
		GameTooltip:AddLine("Click (out of combat): targets the nearest one in view; keep clicking to cycle through every one nearby, nearest first", 0.6, 0.8, 1, true)
		local b = owner
		if b and b.wfChunks and #b.wfChunks > 1 then
			GameTooltip:AddLine(("Nothing targeted? Click again for the next group (%d of %d)"):format(b.wfChunk or 1, #b.wfChunks), 0.6, 0.8, 1, true)
		end
	else
		GameTooltip:SetText(c.tip or c.text or "")
	end
	GameTooltip:Show()
end
local function hoverModel(owner, c)
	GameTooltip:SetOwner(owner, "ANCHOR_LEFT")
	GameTooltip:SetText(c.tip or c.text or "")
	GameTooltip:AddLine("Click: target the nearest living one", 0.6, 0.8, 1, true)
	for _ = 1, 12 do GameTooltip:AddLine(" ") end          -- room for the model (the tooltip sizes itself from its lines)
	if GameTooltip.SetMinimumWidth then GameTooltip:SetMinimumWidth(146) end
	local m = S.modelTip
	if not m then
		local ok, mm = pcall(CreateFrame, "PlayerModel", nil, GameTooltip)
		if ok and mm then
			mm:SetSize(130, 150); mm:SetPoint("BOTTOM", GameTooltip, "BOTTOM", 0, 8)
			mm:SetScript("OnModelLoaded", function(self) S.modelLoaded = S.modelWanted; if GameTooltip:IsShown() then self:SetAlpha(1) end end)
			S.modelTip = mm; m = mm
			if GameTooltip.HookScript then GameTooltip:HookScript("OnHide", function() mm:Hide() end) end
		end
	end
	if m then
		if S.modelLoaded == c.npc then m:SetAlpha(1)
		else
			S.modelWanted = c.npc; m:SetAlpha(0)
			local ok, res = pcall(m.SetCreature, m, c.npc)
			if (not ok or res == false) and UnitExists and UnitExists("target") and UnitName("target") == (c.tip or c.text) then pcall(m.SetUnit, m, "target") end
		end
		m:Show()
	end
	GameTooltip:Show()
end
local function hoverOff()
	if S.modelTip then S.modelTip:Hide() end
	pcall(function() GameTooltip:Hide() end)
end

-- Reacting to health the game hides. Health numbers are secret to addons here, but the game will evaluate a curve on them and
-- accept the result for drawing: a step curve turns "health at or under 25%" into an alpha of 1 or 0, so an icon appears or
-- fades at that point without the addon ever learning the number. Every step is checked; when the client refuses one, the
-- icon falls back to a fixed alpha and S.hpDiag says which step failed (/wfui hp).
S.hpDiag = { made = 0, applied = 0, failed = 0, err = nil }
local hpCurves = {}
function UI.hpCurve(mode, thr, peak)
	peak = peak or 1
	local key = mode .. ":" .. tostring(thr) .. ":" .. tostring(peak)
	if hpCurves[key] ~= nil then return hpCurves[key] or nil end
	local curve
	local ok, err = pcall(function()
		curve = C_CurveUtil.CreateCurve()
		if curve.SetType and Enum and Enum.LuaCurveType and Enum.LuaCurveType.Step then curve:SetType(Enum.LuaCurveType.Step) end
		if mode == "below" then curve:AddPoint(0, peak); curve:AddPoint(thr, 0); curve:AddPoint(1, 0)      -- shown at or under the threshold
		else curve:AddPoint(0, 0.25); curve:AddPoint(thr, 1); curve:AddPoint(1, 1) end                  -- faded at or under it
	end)
	if not ok or not curve then S.hpDiag.err = "curve: " .. tostring(err):sub(1, 90); hpCurves[key] = false; return nil end
	S.hpDiag.made = S.hpDiag.made + 1
	hpCurves[key] = curve
	return curve
end
function UI.hpApply(e)
	if e.bar then
		if e.power then return pcall(function() e.bar:SetMinMaxValues(0, UnitPowerMax(e.unit)); e.bar:SetValue(UnitPower(e.unit)) end) end
		return pcall(function() e.bar:SetMinMaxValues(0, UnitHealthMax(e.unit)); e.bar:SetValue(UnitHealth(e.unit)) end)
	end
	local curve = UI.hpCurve(e.mode, e.thr, e.peak)
	local ok, err = false, "no curve support"
	if curve and (e.power and UnitPowerPercent or UnitHealthPercent) then
		ok, err = pcall(function()
			local v
			if e.power then v = UnitPowerPercent(e.unit, nil, true, curve) else v = UnitHealthPercent(e.unit, true, curve) end
			for _, r in ipairs(e.regions) do r:SetAlpha(v) end
		end)
	end
	if ok then S.hpDiag.applied = S.hpDiag.applied + 1
	else
		S.hpDiag.failed = S.hpDiag.failed + 1; S.hpDiag.err = "apply: " .. tostring(err):sub(1, 90)
		for _, r in ipairs(e.regions) do pcall(r.SetAlpha, r, e.fallback) end
	end
	return ok
end
function UI.hpRefresh(unit)
	for _, P in pairs(S.panels) do
		for _, e in ipairs(P.hpList or {}) do if not unit or e.unit == unit then UI.hpApply(e) end end
	end
end
do
	local hf = CreateFrame("Frame")
	for _, ev in ipairs({ "UNIT_HEALTH", "UNIT_MAXHEALTH", "PLAYER_TARGET_CHANGED", "UNIT_POWER_UPDATE", "UNIT_MAXPOWER" }) do pcall(hf.RegisterEvent, hf, ev) end
	hf:SetScript("OnEvent", function(_, ev, unit)
		if ev == "PLAYER_TARGET_CHANGED" then UI.hpRefresh("target") elseif unit == "target" or unit == "player" or unit == "pet" then UI.hpRefresh(unit) end
		if S.board and type(unit) == "string" and unit:sub(1, 9) == "nameplate" then
			for _, row in ipairs(S.board.row) do
				if row.hpUnit == unit then pcall(function() row.hp:SetMinMaxValues(0, UnitHealthMax(unit)); row.hp:SetValue(UnitHealth(unit)) end) end
			end
		end
	end)
end
-- a thin health bar the game fills itself from the hidden number, with a mark at the threshold
render.hpbar = function(P, c, x, w, y)
	local b = nextBar(P)
	b:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); b:SetSize(w, c.height or 5)
	b:SetStatusBarColor(hex(c.color or "#c0392b")); b.back:SetColorTexture(0, 0, 0, 0.6)
	local unit = c.unit or "target"
	local e = { unit = unit, bar = b, power = c.power }         -- refilled on every health (or power) event of that unit (UI.hpRefresh)
	P.hpList[#P.hpList + 1] = e
	UI.hpApply(e)
	if c.mark then
		local m = nextTex(P, "OVERLAY"); m:SetColorTexture(hex("#f5c518")); m:SetSize(2, (c.height or 5) + 4)
		m:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + floor(w * c.mark), -y + 2)
	end
	return (c.height or 5) + 3
end
-- The range ruler (added 12 Dec 2026): 0 to 40 yards, coloured by what each distance means against this target's class
-- (Range.lua), a white marker where he is now, and under it the distance and which way to step. It redraws itself ten times a
-- second from UI.rangeNow, so it moves while the window stands still; in his danger zone the whole ruler pulses red.
do   -- own block: the file is at Lua's 200 top-level locals limit
local RCOL = { red = { 0.86, 0.2, 0.18 }, gold = { 0.96, 0.77, 0.09 }, green = { 0.3, 0.8, 0.3 } }
-- creatures: walking away from a mob in melee costs casts (idle time) and it follows, so the advice is to hold and deal with it
local GENERIC = { { 0, 6, "red", "hold", "in melee: pet taunt or Fear it" }, { 6, 20, "green", "hold", "Fear and Drain Life range" },
	{ 20, 30, "green", "hold", "DoTs and Drain Soul range" }, { 30, 40, "gold", "in", "out of your range" } }
local RMAX = 40
local function rangeFrame(P)
	if P.range then return P.range end
	local f = CreateFrame("Frame", nil, P.body)
	f.bg = f:CreateTexture(nil, "BACKGROUND"); f.bg:SetColorTexture(0, 0, 0, 0.6)
	f.zone = {}
	for i = 1, 6 do f.zone[i] = f:CreateTexture(nil, "BORDER") end
	f.tick, f.tickT = {}, {}
	for i, yd in ipairs({ 10, 20, 30 }) do
		f.tick[i] = f:CreateTexture(nil, "ARTWORK"); f.tick[i]:SetColorTexture(0, 0, 0, 0.7)
		f.tickT[i] = f:CreateFontString(nil, "OVERLAY"); f.tickT[i]:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 8, "OUTLINE"); f.tickT[i]:SetText(yd)
	end
	f.span = f:CreateTexture(nil, "ARTWORK"); f.span:SetColorTexture(1, 1, 1, 0.28)
	f.mark = f:CreateTexture(nil, "OVERLAY"); f.mark:SetColorTexture(1, 1, 1, 1)
	f.edge = {}
	for i = 1, 4 do f.edge[i] = f:CreateTexture(nil, "OVERLAY"); f.edge[i]:SetColorTexture(1, 0.15, 0.1, 1) end
	f.dist = f:CreateFontString(nil, "OVERLAY"); f.dist:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 14, "OUTLINE")
	f.adv = f:CreateFontString(nil, "OVERLAY"); f.adv:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 12, "OUTLINE"); f.adv:SetJustifyH("LEFT")
	f.near = f:CreateFontString(nil, "OVERLAY"); f.near:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 11, "OUTLINE"); f.near:SetJustifyH("LEFT")
	f.acc, f.nearAt = 0, 0
	f:SetScript("OnUpdate", function(self, el)
		self.acc = self.acc + el
		if self.acc < 0.1 then return end
		self.acc = 0
		if not S.rangeWanted then self:Hide() return end
		pcall(UI.rangeDraw, self)
	end)
	P.range = f
	return f
end
-- How many live enemies on nameplates each of your spells reaches (added 28 Dec 2026). The game's per-spell range check on a
-- plate is a plain yes/no even in combat (APIAudit, 28 Dec). Howl of Terror (10 yd) falls back to the 10-yard interact check
-- until it is learned (level 40).
local NEAR = { { "Howl", "Howl of Terror", 10 }, { "Fear", "Fear", 20 }, { "DoTs", "Corruption", 30 } }
local function inRangeOf(spell, yd, u)
	local ok, r = pcall(C_Spell.IsSpellInRange, spell, u)
	if ok and type(r) == "boolean" and not (issecretvalue and issecretvalue(r)) then return r end
	if yd == 10 then
		local ok2, r2 = pcall(CheckInteractDistance, u, 3)
		if ok2 and type(r2) == "boolean" and not (issecretvalue and issecretvalue(r2)) then return r2 end
	end
	return nil
end
function UI.nearbyCounts()
	if not (C_Spell and C_Spell.IsSpellInRange) then return nil end
	local n, seen = { 0, 0, 0 }, 0
	for i = 1, 40 do
		local u = "nameplate" .. i
		if truthy(call(UnitExists, u)) and truthy(call(UnitCanAttack, "player", u)) and not truthy(call(UnitIsDead, u)) then
			seen = seen + 1
			for k, s in ipairs(NEAR) do if inRangeOf(s[2], s[3], u) then n[k] = n[k] + 1 end end
		end
	end
	return n, seen
end
function UI.rangeDraw(f)
	local w, barH = f.w, 12
	local now = GetTime()
	if f.near and now >= (f.nearAt or 0) then                       -- twice a second is plenty for a count
		f.nearAt = now + 0.5
		local n, seen = UI.nearbyCounts()
		if n and seen > 0 then
			local parts = {}
			for k, s in ipairs(NEAR) do
				local c = n[k] > 0 and ((k == 1 and n[k] >= 2) and "|cff4cd94c" or "|cffffffff") or "|cff6f6f6f"
				parts[#parts + 1] = c .. s[1] .. " " .. n[k] .. "|r"
			end
			f.near:SetText("|cff9a9a9ain reach of " .. seen .. " enemies:|r  " .. table.concat(parts, "  "))
		else f.near:SetText("") end
	end
	local hostile = truthy(call(UnitExists, "target")) and truthy(call(UnitCanAttack, "player", "target")) and not truthy(call(UnitIsDead, "target"))
	local zones = GENERIC
	if hostile and truthy(call(UnitIsPlayer, "target")) then
		local _, cls = UnitClass("target")
		if not (issecretvalue and issecretvalue(cls)) then zones = (UI.rangeZones and UI.rangeZones(cls)) or GENERIC end
	end
	if f.zonesFor ~= zones then                                    -- lay the coloured zones out once per class
		f.zonesFor = zones
		for i, t in ipairs(f.zone) do
			local z = zones[i]
			if z then
				local a, b = floor(w * z[1] / RMAX), floor(w * min(RMAX, z[2]) / RMAX)
				local c = RCOL[z[3]] or RCOL.gold
				t:SetColorTexture(c[1], c[2], c[3], 0.55); t:ClearAllPoints(); t:SetPoint("TOPLEFT", f, "TOPLEFT", a, 0); t:SetSize(max(1, b - a), barH); t:Show()
			else t:Hide() end
		end
	end
	local r = hostile and UI.rangeNow and UI.rangeNow("target")
	if not r then
		f.mark:Hide(); f.span:Hide(); for _, e in ipairs(f.edge) do e:Hide() end
		f.dist:SetText(""); f.adv:SetText("|cff9a9a9arange: no enemy targeted|r")
		return
	end
	local d = min(RMAX, r.d or RMAX)
	f.mark:ClearAllPoints(); f.mark:SetPoint("TOPLEFT", f, "TOPLEFT", floor(w * d / RMAX) - 1, 3); f.mark:SetSize(3, barH + 6); f.mark:Show()
	local hi = min(RMAX, r.hi or RMAX)
	if r.live then f.span:Hide()
	else                                                           -- only the game's bracket: show where he can be
		local a = floor(w * min(RMAX, r.lo) / RMAX)
		f.span:ClearAllPoints(); f.span:SetPoint("TOPLEFT", f, "TOPLEFT", a, 0); f.span:SetSize(max(2, floor(w * hi / RMAX) - a), barH); f.span:Show()
	end
	local z = UI.rangeZoneAt(zones, d)
	local c = RCOL[z and z[3] or "gold"]
	local hexc = ("%02x%02x%02x"):format(floor(c[1] * 255), floor(c[2] * 255), floor(c[3] * 255))
	local yd = r.live and ("%d yd"):format(floor(d + 0.5)) or (r.hi and ("%d-%d yd"):format(r.lo, r.hi) or (">%d yd"):format(r.lo))
	f.dist:SetText("|cff" .. hexc .. yd .. "|r")
	local step = (z and z[4] == "out") and "<< BACK UP  " or ((z and z[4] == "in") and "CLOSE IN >>  " or "HOLD  ")
	f.adv:SetText("|cff" .. hexc .. step .. "|r|cffffffff" .. (z and z[5] or "") .. "|r")
	local danger = z and z[3] == "red"
	local a = danger and (0.55 + 0.45 * math.sin(GetTime() * 10)) or 0
	for _, e in ipairs(f.edge) do e:SetShown(danger); e:SetAlpha(a) end
end
render.rangebar = function(P, c, x, w, y)
	local f = rangeFrame(P)
	f:ClearAllPoints(); f:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); f:SetSize(w, 34); f.w = w
	f.bg:SetAllPoints(f); f.bg:SetHeight(12); f.bg:ClearAllPoints(); f.bg:SetPoint("TOPLEFT", f, "TOPLEFT", 0, 0); f.bg:SetSize(w, 12)
	for i, yd in ipairs({ 10, 20, 30 }) do
		local px = floor(w * yd / RMAX)
		f.tick[i]:ClearAllPoints(); f.tick[i]:SetPoint("TOPLEFT", f, "TOPLEFT", px, 0); f.tick[i]:SetSize(1, 12)
		f.tickT[i]:ClearAllPoints(); f.tickT[i]:SetPoint("TOP", f, "TOPLEFT", px, -1)
	end
	local e = f.edge
	e[1]:ClearAllPoints(); e[1]:SetPoint("BOTTOMLEFT", f, "TOPLEFT", -2, 0); e[1]:SetSize(w + 4, 2)
	e[2]:ClearAllPoints(); e[2]:SetPoint("TOPLEFT", f, "TOPLEFT", -2, -12); e[2]:SetSize(w + 4, 2)
	e[3]:ClearAllPoints(); e[3]:SetPoint("TOPRIGHT", f, "TOPLEFT", 0, 2); e[3]:SetSize(2, 16)
	e[4]:ClearAllPoints(); e[4]:SetPoint("TOPLEFT", f, "TOPLEFT", w, 2); e[4]:SetSize(2, 16)
	f.dist:ClearAllPoints(); f.dist:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -16)
	f.adv:ClearAllPoints(); f.adv:SetPoint("LEFT", f.dist, "RIGHT", 8, 0); f.adv:SetPoint("RIGHT", f, "RIGHT", 0, 0)
	f.near:ClearAllPoints(); f.near:SetPoint("TOPLEFT", f.dist, "BOTTOMLEFT", 0, -2); f.near:SetPoint("RIGHT", f, "RIGHT", 0, 0)
	f.zonesFor, f.nearAt = nil, 0
	f:SetSize(w, 48)
	f:Show()
	pcall(UI.rangeDraw, f)
	return 50
end
end
-- a plain filled bar (0 to 1) drawn from a number the window already holds (the idle meter)
render.meter = function(P, c, x, w, y)
	local b = nextBar(P)
	b:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); b:SetSize(w, c.height or 5)
	b:SetStatusBarColor(hex(c.color or "#5fd35f")); b.back:SetColorTexture(0, 0, 0, 0.6)
	b:SetMinMaxValues(0, 1); b:SetValue(max(0, min(1, c.value or 0)))
	return (c.height or 5) + 3
end
render.icon = function(P, c, x, w, y)
	local size = c.iconSize or 24
	local qd = P.questDone or { ids = {}, names = {}, alive = {} }
	if c.quest and qd.ids[c.quest] then return 0 end
	if c.targets then
		local left = {}
		for _, n in ipairs(c.targets) do if not qd.names[n] or (qd.alive and qd.alive[n]) then left[#left + 1] = n end end
		if #left == 0 then return 0 end
		if #left ~= #c.targets then local cc = {}; for k, v in pairs(c) do cc[k] = v end; cc.targets = left; c = cc end
	end
	local hover = (c.item or c.spell or c.npc or c.targets) and true or false
	local bd
	if hover then
		local edge = c.glow and 3 or 1                          -- glow: the one to press next gets a thick bright frame
		bd = nextTex(P, "ARTWORK"); bd:SetColorTexture(hex(c.glow or P.t.accent)); bd:SetAlpha(c.glow and 1 or (c.dim and 0.2 or 0.7)); bd:SetDrawLayer("ARTWORK", 0)
		bd:SetSize(size + 2 * edge, size + 2 * edge); bd:SetPoint("TOPLEFT", P.body, "TOPLEFT", x - edge, -y + edge)
	end
	local tex = nextTex(P, "ARTWORK")
	local path
	pcall(function()
		if c.spell then path = (C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(c.spell)) or GetSpellTexture(c.spell)
		elseif c.item then path = (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(c.item)) or GetItemIcon(c.item)
		elseif c.texture then
			local tname = c.texture
			path = tonumber(tname) or (tname:find("\\") and tname or ("Interface\\Icons\\" .. tname))
		end
	end)
	if not path and c.texture then
		local tname = c.texture
		path = tonumber(tname) or (tname:find("\\") and tname or ("Interface\\Icons\\" .. tname))
	end
	tex:SetTexture(path or "Interface\\Icons\\INV_Misc_QuestionMark")
	if c.portrait and SetPortraitTexture then                  -- the unit's own face (works for any unit in view)
		local okp = pcall(SetPortraitTexture, tex, c.portrait)
		if okp then tex:SetTexCoord(0, 1, 0, 1) end
	end
	if c.dim then tex:SetAlpha(0.35); if tex.SetDesaturated then tex:SetDesaturated(true) end end
	if c.tick then                                             -- done: a green tick in the corner
		local tk = nextTex(P, "OVERLAY"); tk:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready")
		tk:SetSize(floor(size * 0.6), floor(size * 0.6)); tk:SetPoint("BOTTOMRIGHT", tex, "BOTTOMRIGHT", 4, -4)
	end
	if c.over and c.over.spell then                            -- the spell being cast on this one, small, in the corner of its picture
		local sp = c.over.texture or spellTexture(SPELL_IDS[c.over.spell]) or spellTexture(c.over.spell)
		if sp then
			local ob = nextTex(P, "OVERLAY"); ob:SetColorTexture(hex(c.over.color or "#f5c518")); local os = max(12, floor(size * 0.62))
			ob:SetSize(os + 2, os + 2); ob:SetPoint("BOTTOMRIGHT", tex, "BOTTOMRIGHT", 4, -4)
			local ot = nextTex(P, "OVERLAY"); ot:SetDrawLayer("OVERLAY", 2); ot:SetTexture(sp); ot:SetTexCoord(0.07, 0.93, 0.07, 0.93)
			ot:SetSize(os, os); ot:SetPoint("CENTER", ob, "CENTER", 0, 0)
		end
	end
	if c.badge then                                            -- a short mark on the icon itself: seconds left
		local bf = nextFS(P); pcall(bf.SetFont, bf, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", max(9, floor(size * 0.48)), "OUTLINE")
		bf:SetWordWrap(false); bf:SetJustifyH("CENTER"); bf:SetJustifyV("MIDDLE"); bf:SetTextColor(hex(c.badgeColor or "#ffffff"))
		bf:SetPoint("CENTER", tex, "CENTER", 0, 0); bf:SetText(tostring(c.badge))
	end
	if hover then tex:SetTexCoord(0.07, 0.93, 0.07, 0.93); tex:SetDrawLayer("ARTWORK", 2) end
	tex:SetSize(size, size); tex:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y)
	if c.glowHp then                                           -- gold frames the game itself shows while that unit's health is under thr
		for _, h in ipairs(c.glowHp) do
			local g = nextTex(P, "ARTWORK"); g:SetColorTexture(hex(c.glowHp.color or "#f5c518")); g:SetDrawLayer("ARTWORK", 1)
			g:SetSize(size + 6, size + 6); g:SetPoint("TOPLEFT", P.body, "TOPLEFT", x - 3, -y + 3)
			local e = { unit = h.unit, mode = "below", thr = h.thr, fallback = 0, regions = { g } }
			P.hpList[#P.hpList + 1] = e; UI.hpApply(e)
		end
	end
	if c.castOf and UI.castPaint then                          -- what that unit is casting, small in the corner (ComboCast.lua)
		local o = nextTex(P, "OVERLAY"); o:SetTexCoord(0.07, 0.93, 0.07, 0.93); o:SetSize(floor(size * 0.55), floor(size * 0.55)); o:SetPoint("BOTTOMRIGHT", tex, "BOTTOMRIGHT", 4, -4)
		if not UI.castPaint(c.castOf, o, bd) then o:SetAlpha(0) end
	end
	if c.castSlot then S.castTex = S.castTex or {}; S.castTex[c.castSlot] = tex end      -- where ComboCast.lua puts its click-to-cast button
	local secRow
	if hover then
		local targets = c.targets or (c.npc and (c.tip or c.text) and { c.tip or c.text }) or nil
		local row = (targets and nextSecure(P)) or nextRow(P)
		row:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); row:SetSize(size, size); row:EnableMouse(true)
		if targets and row.isSecure and not truthy(call(InCombatLockdown)) then
			local key = table.concat(targets, "|")
			if row.wfKey ~= key then                   -- a new list starts at its first group; a relayout keeps the group reached
				row.wfKey, row.wfChunks, row.wfChunk, row.wfNames, row.wfOrder, row.wfSeen = key, targetMacros(targets), 1, {}, {}, {}
				for k, n in ipairs(targets) do row.wfNames[cleanName(n)] = true; row.wfOrder[cleanName(n)] = row.wfOrder[cleanName(n)] or k end
			end
			row:SetScript("PreClick", targetPreClick)
			if #targets > 1 then pcall(UI.ensureEnemyPlates) end
			row:SetScript("PostClick", targetPostClick)
			pcall(row.SetAttribute, row, "macrotext", row.wfChunks[row.wfChunk] or row.wfChunks[1])
			if c.text then secRow = row end            -- the label becomes part of the button below
		end
		row:SetScript("OnEnter", function(self) pcall(function() if c.npc then hoverModel(self, c) else hoverTip(self, c) end end) end)
		row:SetScript("OnLeave", hoverOff)
		-- never SetScript("OnClick") on the secure button: that replaces the template's handler and the target macro stops running
		if not row.isSecure then
			row:SetScript("OnClick", function()
				pcall(function()
					if c.item and IsModifiedClick and IsModifiedClick("CHATLINK") then
						local _, link = GetItemInfo(c.item)
						if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
					end
				end)
			end)
		end
	end
	if c.hp then                                               -- { unit, mode = "below" | "above", thr, fallback }: alpha follows that unit's health
		local e = { unit = c.hp.unit or "target", mode = c.hp.mode or "below", thr = c.hp.thr or 0.25, fallback = c.hp.fallback or 0, power = c.hp.power, regions = { tex } }
		if bd then e.regions[2] = bd end
		P.hpList[#P.hpList + 1] = e
		UI.hpApply(e)
		P.hpLast = e
	else P.hpLast = nil end
	if c.mask then                                             -- a cover over the icon that the game shows while that unit's health is at or under thr
		local m = nextTex(P, "OVERLAY"); m:SetColorTexture(hex(c.mask.color or "#3a0a0a"))
		local out = c.mask.frame and 3 or 0                    -- frame: covers the gold edge too
		m:SetSize(size + 2 * out, size + 2 * out); m:SetPoint("TOPLEFT", P.body, "TOPLEFT", x - out, -y + out)
		local e = { unit = c.mask.unit or "player", mode = "below", thr = c.mask.thr or 0.5, peak = c.mask.peak or 0.8, fallback = 0, regions = { m } }
		P.hpList[#P.hpList + 1] = e
		UI.hpApply(e)
	end
	local th = 0
	if c.text then
		local fsz = c.size or P.t.size
		local fs = nextFS(P); setFont(fs, P, fsz); fs:SetTextColor(hex(c.color or P.t.text)); fs:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + size + 6, -y)
		th = measure(fs, w - size - 6, expand(c.text), fsz)
		if P.hpLast and c.hp and c.hp.withText then P.hpLast.regions[#P.hpLast.regions + 1] = fs; UI.hpApply(P.hpLast) end
		if secRow then
			local okW, tw = pcall(fs.GetStringWidth, fs)
			secRow:SetSize(min(w, size + 6 + ((okW and tonumber(tw)) or 0)), max(size, th))
		end
	end
	return max(size + (hover and 2 or 0), th)
end

render.divider = function(P, c, x, w, y)
	local t = nextTex(P, "ARTWORK"); t:SetColorTexture(hex(P.t.muted)); t:SetAlpha(0.35)
	local th = c.thickness or 1
	t:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -(y + 2)); t:SetSize(w, th)
	return th + 4
end

render.spacer = function(P, c, x, w, y) return c.height or 6 end

-- Rules can replace the text of a component (action panel_text). Position, size and alpha are never touched.
local function withOverride(P, c)
	local o = c.id and S.override[P.id .. "/" .. c.id]
	if o == nil then return c end
	local copy = {}
	for k, v in pairs(c) do copy[k] = v end
	copy.text = o
	return copy
end
function UI.panelText(pid, cid, text)
	local P = S.panels[pid]
	if not P or not P.data or P.removed then return false end
	local found = false
	local function scan(list)
		for _, c in ipairs(list or {}) do
			if c.id == cid and c.type ~= "checklist" then found = true elseif c.type == "row" then scan(c.children) end
		end
	end
	scan(P.data.children)
	if not found then return false end
	S.override[pid .. "/" .. cid] = tostring(text)
	P.dirty = true
	return true
end

render.row = function(P, c, x, w, y)
	local kids = c.children or {}
	local n = #kids
	if n == 0 then return 0 end
	local gap = c.gap or 8
	local cw = floor((w - gap * (n - 1)) / n)
	local hmax = 0
	for i, k0 in ipairs(kids) do
		local k = withOverride(P, k0)
		local f = render[k.type]
		if f then
			local ok, h = pcall(f, P, k, x + (i - 1) * (cw + gap), cw, y)
			if ok then hmax = max(hmax, h or 0) else lerr("row child: " .. tostring(h)) end
		end
	end
	return hmax
end

local function componentVisible(c)
	if c.type == "progress" and hiddenBind(c) then return false end
	if c.when == "combat" then return truthy(call(UnitAffectingCombat, "player")) end
	if c.when == "outofcombat" then return not truthy(call(UnitAffectingCombat, "player")) end
	return true
end

layout = function(P)
	local d, t = P.data, P.t
	P.n = { fs = 0, tex = 0, rows = 0, bars = 0 }; P.secN = 0
	P.hpList = {}
	P.hasQuestSquares = false; P.questDone = { ids = {}, names = {}, alive = {} }; pcall(scanQuestSquares, P, d.children, P.questDone)
	P.dyn = {}
	local pad = t.padding
	local w = d.w or 300
	local u = DB.user[P.id]
	local collapsed = (u and u.collapsed ~= nil) and u.collapsed or (d.collapsed == true)
	local headerH = 0
	local showHeader = d.header ~= false and (d.title ~= nil or d.collapsible ~= false)
	local hs = t.size + 1
	if showHeader then
		P.title:Show(); setFont(P.title, P, hs)
		P.title:SetTextColor(hex(t.accent))
		P.title:SetText(expand(d.title or "") .. (d.subtitle and ("  |cff" .. hexcode(t.muted) .. expand(d.subtitle) .. "|r") or ""))
		P.title:ClearAllPoints(); P.title:SetPoint("TOPLEFT", P.frame, "TOPLEFT", pad, -pad); P.title:SetWidth(w - pad * 2 - 14)
		P.chev:Show(); setFont(P.chev, P, hs); P.chev:SetTextColor(hex(t.muted)); P.chev:SetText(collapsed and "+" or "-")
		P.chev:ClearAllPoints(); P.chev:SetPoint("TOPRIGHT", P.frame, "TOPRIGHT", -pad, -pad)
		headerH = hs + 4
		P.header:ClearAllPoints(); P.header:SetPoint("TOPLEFT", P.frame, "TOPLEFT", 0, 0); P.header:SetSize(w, pad + headerH)
		P.header:EnableMouse(true); P.header:Show()
	else
		P.title:Hide(); P.chev:Hide(); P.header:EnableMouse(false); P.header:Hide()
	end
	P.body:ClearAllPoints(); P.body:SetPoint("TOPLEFT", P.frame, "TOPLEFT", pad, -(pad + headerH))
	P.body:SetWidth(w - pad * 2)
	local y = 0
	if collapsed then
		P.body:Hide()
	else
		P.body:Show()
		local innerW = w - pad * 2
		local folded = false
		P.foldOpen = {}
		for _, c0 in ipairs(d.children or {}) do
			local c = withOverride(P, c0)
			local f = render[c.type]
			local skip = false
			if c.type == "heading" then
				folded = false
				if c.fold and c.id then
					local open = c.open == true
					if u and u.fold and u.fold[c.id] ~= nil then open = u.fold[c.id] == true end
					P.foldOpen[c.id] = open
					folded = not open
				end
			elseif folded then skip = true end
			if f and not skip and componentVisible(c) then
				local ok, h = pcall(f, P, c, c.indent or 0, innerW - (c.indent or 0), y)
				if ok then y = y + (h or 0) + t.gap else lerr(c.type .. ": " .. tostring(h)) end
			end
		end
	end
	endPool(P)
	local total = pad * 2 + headerH + max(0, y - (collapsed and 0 or t.gap))
	if d.maxH and total > d.maxH then total = d.maxH end
	P.body:SetHeight(max(1, total - pad * 2 - headerH))
	pcall(P.body.SetClipsChildren, P.body, true)
	P.frame:SetSize(w, total)
	P.frame.bg:SetColorTexture(hex(t.bg)); P.frame.bg:SetAlpha(t.bgAlpha)
	local br, bg_, bb = hex(t.border)
	for _, e in ipairs(P.frame.edges) do e:SetColorTexture(br, bg_, bb, t.borderAlpha) end
	P.frame.accent:SetColorTexture(hex(t.accent)); P.frame.accent:SetAlpha(t.cornerAccent and 0.9 or 0)
	P.height = total
	P.dirty = false
end

local editMode, manualEdit = false, false      -- Blizzard Edit Mode open / /wfui edit
local function startMove(P)
	if P.data and P.data.draggable ~= false and (editMode or manualEdit or not DB.locked) then P.frame:StartMoving(); P.moving = true end
end
local function stopMove(P)
	P.frame:StopMovingOrSizing()
	if P.moving then
		P.moving = false
		local point, _, rel, px, py = P.frame:GetPoint()
		userFor(UI.stackHost(P.id)).pos = { point, rel, px, py }
		P.auto = nil; P.lastActivity = now(); S.dirtyState = true
		pcall(UI.stackDrop, P)
	end
end

local function newPanel(id)
	local f = CreateFrame("Frame", "WoWFeedPanel_" .. id, UIParent)
	f:SetFrameStrata("MEDIUM"); f:SetClampedToScreen(true); f:EnableMouse(false); f:SetMovable(true)
	f.bg = f:CreateTexture(nil, "BACKGROUND"); f.bg:SetAllPoints()
	f.edges = {}
	for i = 1, 4 do f.edges[i] = f:CreateTexture(nil, "BORDER") end
	f.edges[1]:SetPoint("TOPLEFT"); f.edges[1]:SetPoint("TOPRIGHT"); f.edges[1]:SetHeight(1)
	f.edges[2]:SetPoint("BOTTOMLEFT"); f.edges[2]:SetPoint("BOTTOMRIGHT"); f.edges[2]:SetHeight(1)
	f.edges[3]:SetPoint("TOPLEFT"); f.edges[3]:SetPoint("BOTTOMLEFT"); f.edges[3]:SetWidth(1)
	f.edges[4]:SetPoint("TOPRIGHT"); f.edges[4]:SetPoint("BOTTOMRIGHT"); f.edges[4]:SetWidth(1)
	f.hl = f:CreateTexture(nil, "OVERLAY"); f.hl:SetAllPoints(); f.hl:SetColorTexture(1, 1, 1, 0.12); f.hl:Hide()
	f.accent = f:CreateTexture(nil, "BORDER", nil, 1)
	f.accent:SetPoint("TOPLEFT"); f.accent:SetPoint("TOPRIGHT"); f.accent:SetHeight(2)
	local P = { id = id, frame = f, n = { fs = 0, tex = 0, rows = 0, bars = 0 }, fs = {}, tex = {}, rows = {}, bars = {}, dyn = {}, dirty = true, alpha = 0, lastActivity = now() }
	P.body = CreateFrame("Frame", nil, f); P.body:EnableMouse(false)
	P.title = f:CreateFontString(nil, "OVERLAY"); P.title:SetJustifyH("LEFT"); P.title:SetWordWrap(false)
	P.chev = f:CreateFontString(nil, "OVERLAY")
	P.header = CreateFrame("Button", nil, f); P.header:EnableMouse(true)
	P.header:RegisterForDrag("LeftButton")
	P.header:SetScript("OnClick", function()
		-- the combo window's title sits right above its click-to-cast row: a plain click there folded it by accident (28 Dec 2026),
		-- so it folds only with Shift-click
		if P.id == "sys-combo" and not (IsShiftKeyDown and IsShiftKeyDown()) then return end
		if P.data and P.data.collapsible ~= false then
			local u = userFor(P.id)
			local cur = (u.collapsed ~= nil) and u.collapsed or (P.data.collapsed == true)
			u.collapsed = not cur; P.dirty = true; S.dirtyState = true
		end
	end)
	P.header:SetScript("OnDragStart", function() startMove(P) end)
	P.header:SetScript("OnDragStop", function() stopMove(P) end)
	-- hold Shift (or open Edit Mode / /wfui edit) and the whole panel can be grabbed; see the driver below
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function() startMove(P) end)
	f:SetScript("OnDragStop", function() stopMove(P) end)
	return P
end

local function placePanel(P)
	if P.pinned then return end                                -- held in place for a fight (ComboCast.lua: its buttons cannot move)
	local d = P.data
	local f = P.frame
	f:SetScale(max(0.3, (d.scale or 1) * DB.scale))
	local hostId = UI.stackHost(P.id)
	local u = DB.user[hostId]
	if hostId ~= P.id and S.panels[hostId] and S.panels[hostId].data then d = S.panels[hostId].data end
	P.auto = nil
	f:ClearAllPoints()
	if u and u.pos then
		f:SetPoint(u.pos[1], UIParent, u.pos[2], u.pos[3], u.pos[4])
	elseif d.anchor or d.x or d.y then
		local a = d.anchor or "TOPRIGHT"
		f:SetPoint(a, UIParent, a, d.x or 0, d.y or 0)
	else
		P.auto = true
	end
end

local function autoStack()
	local y = -250
	for _, id in ipairs(S.order) do
		local P = S.panels[id]
		if P and P.auto and P.shown and not P.pinned and not (DB.user[id] and DB.user[id].pos) then
			P.frame:ClearAllPoints()
			P.frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -20, y)
			y = y - (P.height or 100) * (P.frame:GetScale() or 1) - 10
		end
	end
end

---------------------------------------------------------------- stacked panels (tabs)
-- Drop a panel on another panel's title and the two become one window with tabs. Click a tab to show that panel; drag a tab away
-- to pull its panel out again. DB.stacks[host] = { ids = { host, ... }, active = id }; every member sits where the host sits.
local function stacks() DB.stacks = DB.stacks or {}; return DB.stacks end
local function findStack(pid)
	for host, st in pairs(stacks()) do
		for i, id in ipairs(st.ids) do if id == pid then return host, st, i end end
	end
end
function UI.stackHost(pid) local h = findStack(pid); return h or pid end
-- In a fight the click-to-cast buttons cannot move, so the combo window moves instead: by (dx, dy) screen units, held there
-- (no auto-stacking or re-placing) until the fight ends. (28 Dec 2026: other panels changing height slid the window away.)
function UI.pinCombo(dx, dy)
	local P = S.panels["sys-combo"]
	if not P or not P.frame then return end
	local f = P.frame
	local l, t = f:GetLeft(), f:GetTop()
	if not l or not t then return end
	local k = (f:GetEffectiveScale() or 1) / ((UIParent and UIParent:GetEffectiveScale()) or 1)
	f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", l + dx / k, t + dy / k)
	P.pinned = true
	S.castPinMoves = (S.castPinMoves or 0) + 1
end
function UI.unpinCombo()
	local P = S.panels["sys-combo"]
	if P and P.pinned then P.pinned = nil; if P.data then placePanel(P); P.dirty = true end end
end
local function replaceStacked(st)
	for _, id in ipairs(st.ids) do local Q = S.panels[id]; if Q and Q.data then placePanel(Q); Q.dirty = true; Q.lastActivity = now() end end
end
function UI.stackActive(pid)
	local _, st = findStack(pid)
	if not st then return true end
	local act = st.active
	if not (S.panels[act] and S.panels[act].data and not S.panels[act].removed) then
		for _, id in ipairs(st.ids) do if S.panels[id] and S.panels[id].data and not S.panels[id].removed then act = id; break end end
	end
	return act == pid
end
function UI.stackPicked(pid)
	local _, st = findStack(pid)
	return st ~= nil and st.active == pid
end
-- a window opened or closed: a stacked panel tied to that window comes to the front, and the earlier one returns afterwards
function UI.stackWindow(win, open)
	S.stackPrev = S.stackPrev or {}
	for host, st in pairs(stacks()) do
		for _, id in ipairs(st.ids) do
			local Q = S.panels[id]
			if Q and Q.data and Q.data.visibility and Q.data.visibility.window == win then
				if open and st.active ~= id then S.stackPrev[host] = st.active; UI.stackShow(id)
				elseif not open and st.active == id and S.stackPrev[host] then UI.stackShow(S.stackPrev[host]); S.stackPrev[host] = nil end
			end
		end
	end
end
function UI.stackShow(pid)
	local _, st = findStack(pid)
	if st then st.active = pid; replaceStacked(st); S.stackSig = nil; S.dirtyState = true end
end
function UI.stackLeave(pid)
	local host, st, i = findStack(pid)
	if not st then return false end
	local hostPos = DB.user[host] and DB.user[host].pos
	table.remove(st.ids, i)
	stacks()[host] = nil
	if pid == host and st.ids[1] then
		host = st.ids[1]
		if hostPos then userFor(host).pos = { hostPos[1], hostPos[2], hostPos[3], hostPos[4] } end
	end
	if #st.ids >= 2 then
		if st.active == pid then st.active = st.ids[1] end
		stacks()[host] = st
	end
	if pid ~= host and hostPos then userFor(pid).pos = { hostPos[1], hostPos[2], hostPos[3] + 30, hostPos[4] - 30 } end
	replaceStacked(st)
	local P = S.panels[pid]; if P and P.data then placePanel(P); P.dirty = true; P.lastActivity = now() end
	S.stackSig = nil; S.dirtyState = true
	return true
end
function UI.stackJoin(pid, targetId)
	if pid == targetId or not (S.panels[pid] and S.panels[targetId]) then return false end
	local h1 = findStack(pid)
	local host, st = findStack(targetId)
	if h1 and h1 == host then return false end
	if h1 then UI.stackLeave(pid) end
	host, st = findStack(targetId)
	if not st then host = targetId; st = { ids = { targetId }, active = targetId }; stacks()[host] = st end
	st.ids[#st.ids + 1] = pid
	st.active = pid
	replaceStacked(st)
	S.stackSig = nil; S.dirtyState = true
	return true
end
function UI.unstackAll()
	local n = 0
	for host, st in pairs(stacks()) do n = n + 1; stacks()[host] = nil; replaceStacked(st) end
	S.stackSig = nil
	return n
end
local function cursorOnTitle(Q)
	local f = Q.frame
	if not (GetCursorPosition and f.GetLeft and f.GetEffectiveScale) then return false end
	local cx, cy = GetCursorPosition()
	local es = f:GetEffectiveScale()
	local l, r, t = f:GetLeft(), f:GetRight(), f:GetTop()
	if type(cx) ~= "number" or type(l) ~= "number" or type(r) ~= "number" or type(t) ~= "number" or type(es) ~= "number" or es <= 0 then return false end
	cx, cy = cx / es, cy / es
	return cx >= l - 26 and cx <= r and cy <= t + 4 and cy >= t - 28
end
-- called when a drag ends: a single panel released over another panel's title joins that panel's stack
function UI.stackDrop(P)
	if findStack(P.id) then return false end
	for id, Q in pairs(S.panels) do
		if Q ~= P and Q.data and Q.shown and not Q.removed and UI.stackActive(id) and cursorOnTitle(Q) then return UI.stackJoin(P.id, id) end
	end
	return false
end
local function shortTitle(Q)
	local t = (Q.data and Q.data.title and expand(Q.data.title)) or Q.id
	t = tostring(t):gsub(":.*$", "")
	if #t > 14 then t = t:sub(1, 13) .. "." end
	return t
end
local TAB_ICONS = { next = "INV_Misc_Note_01", gear = "INV_Chest_Cloth_17", playbook = "INV_Misc_Book_09", upkeep = "Trade_BlackSmithing", crafts = "Trade_Alchemy",
	here = "INV_Misc_Map_01", squares = "INV_Misc_Bag_08", fights = "Ability_DualWield", points = "Ability_Marksmanship", pvp = "INV_BannerPVP_02", ah = "INV_Misc_Coin_01",
	["sys-inbox"] = "INV_Letter_15", ["sys-me"] = "INV_Misc_Head_Human_01" }
local TAB = 22
local function tabButton(strip, i)
	local b = strip.tabs[i]
	if b then return b end
	b = CreateFrame("Button", nil, strip)
	b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints()
	b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetPoint("TOPLEFT", 2, -2); b.icon:SetPoint("BOTTOMRIGHT", -2, 2)
	pcall(b.icon.SetTexCoord, b.icon, 0.08, 0.92, 0.08, 0.92)
	b.txt = b:CreateFontString(nil, "OVERLAY"); b.txt:SetPoint("CENTER")
	pcall(b.txt.SetFont, b.txt, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 10, "OUTLINE")
	b:RegisterForDrag("LeftButton")
	b:SetScript("OnClick", function(self) if self.pid then UI.stackShow(self.pid) end end)
	b:SetScript("OnEnter", function(self)
		if GameTooltip and self.label then
			pcall(function() GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:SetText(self.label, 1, 0.82, 0); GameTooltip:AddLine("Click to show. Drag away to separate.", 0.8, 0.8, 0.8); GameTooltip:Show() end)
		end
	end)
	b:SetScript("OnLeave", function() if GameTooltip then pcall(GameTooltip.Hide, GameTooltip) end end)
	b:SetScript("OnDragStart", function(self)
		local pid = self.pid
		if not pid or DB.locked then return end
		UI.stackLeave(pid)
		local P = S.panels[pid]
		if P and P.data then P.frame:Show(); P.frame:StartMoving(); P.moving = true; S.tabDrag = P end
	end)
	b:SetScript("OnDragStop", function()
		local P = S.tabDrag; S.tabDrag = nil
		if P then stopMove(P) end
	end)
	strip.tabs[i] = b
	return b
end
local function arrowButton(strip, key, label, delta)
	local b = strip.arrows[key]
	if b then return b end
	b = CreateFrame("Button", nil, strip)
	b.bg = b:CreateTexture(nil, "BACKGROUND"); b.bg:SetAllPoints(); b.bg:SetColorTexture(0, 0, 0, 0.75)
	b.txt = b:CreateFontString(nil, "OVERLAY"); b.txt:SetPoint("CENTER")
	pcall(b.txt.SetFont, b.txt, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 10, "")
	b.txt:SetText(label); b.txt:SetTextColor(0.96, 0.77, 0.09)
	b:SetScript("OnClick", function() strip.offset = (strip.offset or 0) + delta; strip.sig = nil end)
	strip.arrows[key] = b
	return b
end
-- Which tabs fit: widths = natural tab widths, avail = the window width. All fit -> offset 0 and no arrows. Otherwise two arrows take
-- ARROWS px and the window of tabs starts at `offset` (kept in range; moved so `mustShow` is inside when given). Returns first, last, arrows.
function UI.tabWindow(widths, avail, offset, mustShow)
	local GAP, ARROWS = 2, 32
	local total = 0
	for _, w in ipairs(widths) do total = total + w + GAP end
	if total - GAP <= avail or #widths <= 1 then return 1, #widths, false end
	local room = max(40, avail - ARROWS)
	local function span(first)
		local used, last = 0, first - 1
		for i = first, #widths do
			if used + widths[i] > room and last >= first then break end
			used = used + widths[i] + GAP; last = i
		end
		return last
	end
	local first = max(1, min(#widths, (offset or 0) + 1))
	if mustShow then
		if mustShow < first then first = mustShow end
		while span(first) < mustShow and first < mustShow do first = first + 1 end
	end
	while first > 1 and span(first - 1) == #widths do first = first - 1 end      -- no empty space at the end
	return first, span(first), true
end
-- One small icon per stacked panel, in a column on the left of the window.
-- Every panel is one click away however many are stacked. The tooltip names the panel.
-- If a stack has nothing on screen although the overlay is on, bring its active window back and tell the mentor what state it was in.
function UI.stackWatch()
	if S.hidden or editMode or manualEdit then return end
	S.stackLost = S.stackLost or {}
	for host, st in pairs(stacks()) do
		local act
		for _, id in ipairs(st.ids) do if UI.stackActive(id) then act = S.panels[id] end end
		if act and act.data and not act.removed then
			local seen = act.shown and (act.alpha or 0) > 0.05
			if seen then S.stackLost[host] = nil
			else
				S.stackLost[host] = (S.stackLost[host] or 0) + 1
				if S.stackLost[host] == 4 then                                   -- gone for 4 seconds: not a fade in progress
					local u = DB.user[act.id]
					act.forceShow = true; act.forceUntil = now() + 30; act.dirty = true; S.dirtyState = true
					local was = u and u.collapsed or false
					if u and u.collapsed then u.collapsed = false end
					S.stackRescued = (S.stackRescued or 0) + 1
					if S.stackRescued <= 10 then
						pcall(function() WoWFeedCoach.event("stack_vanished", { host = host, active = act.id, shown = act.shown and true or false, alpha = act.alpha,
							collapsed = was, combat = truthy(call(UnitAffectingCombat, "player")), members = #st.ids, vis = act.data.visibility and WoWFeedJSON.encode(act.data.visibility) or "none" }) end)
					end
				end
			end
		end
	end
end
local function refreshStacks()
	S.strips = S.strips or {}
	local used = {}
	for host, st in pairs(stacks()) do
		local act
		for _, id in ipairs(st.ids) do if UI.stackActive(id) then act = S.panels[id] end end
		if act and act.data then
			used[host] = true
			local strip = S.strips[host]
			if not strip then strip = CreateFrame("Frame", nil, UIParent); strip.tabs = {}; strip.arrows = {}; strip:SetFrameStrata("HIGH"); pcall(strip.SetClampedToScreen, strip, true); S.strips[host] = strip end
			local side = "L"                                   -- always left of the window; clamped so it stays on screen at the left edge
			local sig = act.id .. side
			for _, id in ipairs(st.ids) do sig = sig .. "|" .. id .. (S.panels[id] and S.panels[id].data and "1" or "0") end
			if strip.sig ~= sig then
				strip.sig = sig
				strip:ClearAllPoints()
				if side == "L" then strip:SetPoint("TOPRIGHT", act.frame, "TOPLEFT", -2, 0) else strip:SetPoint("TOPLEFT", act.frame, "TOPRIGHT", 2, 0) end
				local n = 0
				for _, id in ipairs(st.ids) do
					local Q = S.panels[id]
					if Q and Q.data and not Q.removed then
						n = n + 1
						local b = tabButton(strip, n)
						b.pid = id
						b.label = (Q.data.title and expand(Q.data.title)) or id
						local icon = TAB_ICONS[id]
						if icon then
							b.icon:SetTexture("Interface\\Icons\\" .. icon); b.icon:Show(); b.txt:SetText("")
						else
							b.icon:Hide(); b.txt:SetText(tostring(b.label):sub(1, 2)); b.txt:SetTextColor(1, 0.82, 0)
						end
						b:ClearAllPoints(); b:SetPoint("TOPLEFT", strip, "TOPLEFT", 0, -(n - 1) * (TAB + 2)); b:SetSize(TAB, TAB)
						if id == act.id then b.bg:SetColorTexture(0.96, 0.77, 0.09, 1); b.icon:SetAlpha(1) else b.bg:SetColorTexture(0, 0, 0, 0.7); b.icon:SetAlpha(0.75) end
						b:Show()
					end
				end
				for i = n + 1, #strip.tabs do strip.tabs[i]:Hide() end
				strip:SetSize(TAB, max(1, n * (TAB + 2) - 2))
				strip.count = n
			end
			strip:SetScale(act.frame:GetScale() or 1)
			strip:SetAlpha(max(0.6, act.alpha or 1))
			if S.hidden then strip:Hide() else strip:Show() end      -- the icons stay even if the picked panel has nothing to show right now
		end
	end
	for host, strip in pairs(S.strips) do if not used[host] then strip:Hide(); strip.sig = nil end end
end
UI.refreshStacks = refreshStacks

---------------------------------------------------------------- visibility driver
local function computeTarget(P)
	if S.hidden or P.removed then return 0 end
	if not UI.stackActive(P.id) then return 0 end
	local d = P.data
	if P.forceShow then
		if P.forceUntil and now() > P.forceUntil then P.forceShow = nil; P.forceUntil = nil
		else return max(0.9, (d.alpha or 1) * DB.alpha) end
	end
	if editMode or manualEdit or P.moving then return max(0.9, (d.alpha or 1) * DB.alpha) end
	local v = d.visibility or {}
	local lvl = plainNum(call(UnitLevel, "player")) or 1
	local inStack = findStack(P.id) ~= nil
	-- a window he stacked and picked is shown whatever the context rules say (level, mount, instance, place): a tab he clicked must show
	if not inStack then
		if (v.minLevel and lvl < v.minLevel) or (v.maxLevel and lvl > v.maxLevel) then return 0 end
		if v.hideWhenMounted and truthy(call(IsMounted)) then return 0 end
		if v.hideInInstance and truthy(call(IsInInstance)) then return 0 end
	end
	if v.window then
		-- shown while its window is open; also when he picked it himself in a stack (a click must never make the stack vanish)
		if not (S.winOpen and S.winOpen[v.window]) and not UI.stackPicked(P.id) then return 0 end
		return max(0.95, (d.alpha or 1) * DB.alpha)                -- a window panel is meant to be seen: never dimmed or faded
	end
	if v.ctx and not inStack then local cx, okc = UI.context(), false; for _, x in ipairs(v.ctx) do if x == cx then okc = true end end; if not okc then return 0 end end
	local full = (d.alpha or 1) * DB.alpha
	local a = full
	local inCombat = truthy(call(UnitAffectingCombat, "player")) or truthy(call(InCombatLockdown))
	if inCombat and not d.pin then
		local mode = v.combat or "dim"
		if mode == "hide" then return 0 elseif mode == "dim" then a = a * (v.dim or 0.3) end
	end
	local hover = false
	if v.mouseover ~= false and MouseIsOver then
		local ok, res = pcall(MouseIsOver, P.frame)
		hover = ok and res
	end
	if hover then P.lastActivity = now(); return max(a, full) end
	if v.idleFade and v.idleFade > 0 and (now() - P.lastActivity) > v.idleFade then a = a * (v.idleAlpha or 0.35) end
	-- a minimised window is only a title bar: it must stay findable, so in a stack it never fades below 0.65
	local u = DB.user[P.id]
	local mini = (u and u.collapsed ~= nil) and u.collapsed or (d.collapsed == true)
	if mini and inStack then a = max(a, 0.65 * full) end
	return a
end

-- A frame holding a secure button becomes protected: it could not move, resize, show or hide in combat. So, like NeedRoll, as combat
-- starts (PLAYER_REGEN_DISABLED fires just before the lockdown) every secure square goes onto UIParent, hidden; the squares then work
-- as plain hover squares until combat ends, when the layout puts the secure buttons back.
local combatEv = CreateFrame("Frame")
pcall(combatEv.RegisterEvent, combatEv, "PLAYER_REGEN_DISABLED")
combatEv:SetScript("OnEvent", function()
	for _, P in pairs(S.panels) do
		for _, b in ipairs(P.secure or {}) do
			pcall(function() b:Hide(); b:ClearAllPoints(); if b.SetParent then b:SetParent(UIParent) end end)
		end
		if P.secure and #P.secure > 0 then S.secureStale = true end
	end
	if S.modelTip then S.modelTip:Hide() end
end)

-- which game windows are open (visibility.window panels show only then)
S.winOpen = {}
local winEv = CreateFrame("Frame")
local WIN_EVENTS = { AUCTION_HOUSE_SHOW = { "auction", true }, AUCTION_HOUSE_CLOSED = { "auction", false }, MERCHANT_SHOW = { "merchant", true }, MERCHANT_CLOSED = { "merchant", false },
	TRAINER_SHOW = { "trainer", true }, TRAINER_CLOSED = { "trainer", false }, BANKFRAME_OPENED = { "bank", true }, BANKFRAME_CLOSED = { "bank", false },
	MAIL_SHOW = { "mail", true }, MAIL_CLOSED = { "mail", false } }
for e in pairs(WIN_EVENTS) do pcall(winEv.RegisterEvent, winEv, e) end
winEv:SetScript("OnEvent", function(_, e)
	local w = WIN_EVENTS[e]
	if w then S.winOpen[w[1]] = w[2]; pcall(UI.stackWindow, w[1], w[2]); if w[1] == "auction" then pcall(function() UI.gearWindow(w[2]) end) end; for _, P in pairs(S.panels) do if P.data and P.data.visibility and P.data.visibility.window == w[1] then P.lastActivity = now() end end end
end)

local questEv = CreateFrame("Frame")
for _, e in ipairs({ "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_REMOVED", "QUEST_ACCEPTED" }) do pcall(questEv.RegisterEvent, questEv, e) end
questEv:SetScript("OnEvent", function() S.questSquaresDirty = true end)

local driver = CreateFrame("Frame")
local acc = 0
driver:SetScript("OnUpdate", function(_, dt)
	acc = acc + dt
	if acc < 0.1 then return end
	local step = acc; acc = 0
	if S.questSquaresDirty then
		S.questSquaresDirty = false
		for _, P in pairs(S.panels) do if P.data and P.hasQuestSquares then P.dirty = true end end
	end
	if S.secureStale and not truthy(call(InCombatLockdown)) then
		S.secureStale = false
		for _, P in pairs(S.panels) do if P.data then P.dirty = true end end
	end
	local edit = manualEdit
	if EditModeManagerFrame and EditModeManagerFrame.IsShown then
		local okE, shownE = pcall(EditModeManagerFrame.IsShown, EditModeManagerFrame)
		if okE and shownE then edit = true end
	end
	editMode = edit
	local grab = edit or (IsShiftKeyDown and IsShiftKeyDown() and not DB.locked) or false
	for id, P in pairs(S.panels) do
		if P.data and P.grab ~= grab then P.grab = grab; P.frame:EnableMouse(grab); if grab then P.frame.hl:Show() else P.frame.hl:Hide() end end
		if P.data then
			if P.dirty and not P.removed then
				local ok, err = pcall(layout, P)
				if not ok then lerr("layout " .. id .. ": " .. tostring(err)); P.dirty = false end
				autoStack()
			end
			local okT, target = pcall(computeTarget, P)
			if not okT then target = P.alpha > 0.01 and P.alpha or 1; lerr("visibility " .. id .. ": " .. tostring(target)); target = 1 end
			local a = P.alpha + (target - P.alpha) * min(1, step * 8)
			if abs(a - target) < 0.01 then a = target end
			P.alpha = a
			if a ~= P.setAlpha then P.setAlpha = a; P.frame:SetAlpha(a) end
			local show = a > 0.01
			if show ~= P.shown then P.shown = show; if show then P.frame:Show() else P.frame:Hide() end; autoStack() end
		end
	end
	if S.gear and S.gear.state == "scanning" and ((S.winOpen and S.winOpen.auction) or not truthy(call(InCombatLockdown))) then   -- goes on after he closes it
		local before = S.gear.state
		pcall(UI.gearScanStep, 60)
		S.gearTick = (S.gearTick or 0) + 1
		if S.gear.state ~= before or S.gearTick % 10 == 0 then pcall(UI.refreshBuiltin) end   -- (the panel itself also redraws twice a second)
	end
	-- the auction gear panel redraws by itself twice a second while the auction house is open (progress, "rated 12 s ago"), so nothing
	-- has to be closed and reopened to see what it is doing; an unchanged panel costs nothing (the drawing is skipped)
	if S.winOpen and S.winOpen.auction and now() - (S.gearBeat or 0) >= 0.5 then
		S.gearBeat = now()
		if UI.refreshGearPanel then pcall(UI.refreshGearPanel) end
	end
	pcall(UI.gearTick)
	pcall(UI.comboTick)
	if S.gear and S.gear.needNames and S.winOpen and S.winOpen.auction then          -- item names arrive a moment after they are asked for
		S.gearTick = (S.gearTick or 0) + 1
		if S.gearTick % 10 == 0 then pcall(UI.refreshBuiltin) end
	end
	if DB.stacks and next(DB.stacks) then local okS, errS = pcall(refreshStacks); if not okS then lerr("stacks: " .. tostring(errS)) end end
end)

---------------------------------------------------------------- toasts
local toastFrames = {}
local SOUND_IDS = { ping = 3175, warning = 8959, quest = 878, levelup = 888, ready = 8960 }
local function playSound(name)
	local id = SOUND_IDS[name]
	if id and PlaySound then pcall(PlaySound, id, "Master") end
end

-- pool: frames are never freed in WoW: at most this many exist, the oldest one is reused when all are busy
-- (one local for the toasts' settings and helpers: the main chunk is at Lua's 200-locals cap)
local TS = { pool = 6, top = -110, gap = 6, seq = 0 }
-- Toasts in a column, oldest on top, each new one under the last (user 12-27: "should appear one below one that just
-- appeared and should shuffle up as the top most disappears"); each slides to its place (TS.step).
function TS.restack()
	local list = {}
	for _, f in ipairs(toastFrames) do if f.busy then list[#list + 1] = f end end
	table.sort(list, function(a, b) return (a.seq or 0) < (b.seq or 0) end)
	local y = TS.top
	for _, f in ipairs(list) do
		f.ty = y
		if not f.cy then f.cy = y end
		y = y - (f:GetHeight() or 40) - TS.gap
	end
end
function TS.step(f, dt)
	if not (f.ty and f.cy) then return end
	if f.placed == f.ty and f.cy == f.ty then return end
	local c = f.cy + (f.ty - f.cy) * min(1, (dt or 0.04) * 12)
	if abs(c - f.ty) < 0.5 then c = f.ty end
	f.cy, f.placed = c, f.ty
	f:ClearAllPoints(); f:SetPoint("TOP", UIParent, "TOP", 0, c)
end
local function showToast(t)
	if type(t) ~= "table" or type(t.text) ~= "string" then return false end
	local theme = S.theme
	local pt = { t = {} }
	for k, v in pairs(DEFAULT_THEME) do pt.t[k] = v end
	for k, v in pairs(theme or {}) do pt.t[k] = v end
	local key = LEVEL_COLOR[t.level or "info"] or "accent"
	local f
	for _, cand in ipairs(toastFrames) do if not cand.busy then f = cand; break end end
	if not f and #toastFrames >= TS.pool then
		f = toastFrames[1]                                  -- reuse the longest-shown toast
		table.remove(toastFrames, 1); toastFrames[#toastFrames + 1] = f
	end
	if not f then
		f = CreateFrame("Frame", nil, UIParent); f:SetFrameStrata("HIGH"); f:EnableMouse(false)
		f.bg = f:CreateTexture(nil, "BACKGROUND"); f.bg:SetAllPoints()
		f.bar = f:CreateTexture(nil, "ARTWORK"); f.bar:SetPoint("TOPLEFT"); f.bar:SetPoint("BOTTOMLEFT"); f.bar:SetWidth(4)
		f.title = f:CreateFontString(nil, "OVERLAY"); f.text = f:CreateFontString(nil, "OVERLAY")
		toastFrames[#toastFrames + 1] = f
	end
	f.busy = true
	local size = pt.t.size + 1
	local pcall_ = function(fs, sz) pcall(fs.SetFont, fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", sz, pt.t.outline and "OUTLINE" or "") fs:SetShadowColor(0, 0, 0, 0.9); fs:SetShadowOffset(1, -1) end
	pcall_(f.title, size); pcall_(f.text, size)
	local r, g, b = hex(pt.t[key])
	f.bar:SetColorTexture(r, g, b, 1); f.bg:SetColorTexture(0.04, 0.05, 0.08, 0.82)
	local w = 360
	f.title:ClearAllPoints(); f.text:ClearAllPoints()
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -8); f.title:SetWidth(w - 24); f.title:SetTextColor(r, g, b); f.title:SetJustifyH("LEFT")
	f.text:SetWordWrap(true); f.text:SetJustifyH("LEFT"); f.text:SetWidth(w - 24); f.text:SetTextColor(hex(pt.t.text))
	local y = 8
	if t.title then f.title:SetText(expand(t.title)); f.title:Show(); y = y + (f.title:GetStringHeight() or 14) + 2 else f.title:Hide() end
	f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -y); f.text:SetText(expand(t.text))
	y = y + (f.text:GetStringHeight() or 14) + 8
	f:SetSize(w, y)
	TS.seq = TS.seq + 1
	f.seq, f.cy, f.placed = TS.seq, nil, nil
	TS.restack()
	f.cy = f.ty                                        -- (a new toast starts in its place; the others slide)
	f:ClearAllPoints(); f:SetPoint("TOP", UIParent, "TOP", 0, f.cy); f.placed = f.ty
	f:SetAlpha(0); f:Show()
	local start, ttl = now(), t.ttl or 8
	local tacc = 0
	f:SetScript("OnUpdate", function(self, dt)
		tacc = tacc + (dt or 0.05)
		if tacc < 0.04 then return end          -- ~25 fps is plenty for a fade
		TS.step(self, tacc)
		tacc = 0
		local e = now() - start
		local a = 1
		if e < 0.25 then a = e / 0.25 elseif e > ttl then a = max(0, 1 - (e - ttl) / 0.6) end
		self:SetAlpha(a)
		if e > ttl + 0.6 then
			self:Hide(); self:SetScript("OnUpdate", nil); self.busy = false
			TS.restack()                       -- the ones under it move up
			for _, o in ipairs(toastFrames) do
				if o.busy and o.ty ~= o.cy and not o:GetScript("OnUpdate") then TS.step(o, 1) end
			end
		end
	end)
	playSound(t.sound)
	return true
end

---------------------------------------------------------------- waypoints and actions
local function clearWaypoint(id)
	local w = S.wps[id]
	if not w then return end
	if w.via == "TomTom" and TomTom and TomTom.RemoveWaypoint and w.uid then pcall(TomTom.RemoveWaypoint, TomTom, w.uid)
	elseif w.via == "native" and C_Map and C_Map.ClearUserWaypoint then pcall(C_Map.ClearUserWaypoint) end
	S.wps[id] = nil
end

-- A waypoint the coach HUD cleared (reached, or its task is done) stays cleared until the agent changes it:
-- the document still lists it, so the same signature must not bring it back on the next document revision.
local function dismissWaypoint(id, reason)
	local w = S.wps[id]
	if not w then return end
	S.wpDismissed[id] = w.sig
	S.wpNote[id] = reason or "cleared"
	clearWaypoint(id)
	S.dirtyState = true
end

-- Focus a quest the way the player would: Questie's tracker focus (fades the other pins, supertracks the quest) when Questie
-- is loaded, the Blizzard watch and supertrack otherwise. Advice-level helper: it only changes what is highlighted.
local function focusQuest(id)
	id = tonumber(id)
	if not id then return false end
	if QuestieLoader and QuestieLoader.ImportModule then
		local ok, done = pcall(function()
			local TU = QuestieLoader:ImportModule("TrackerUtils")
			return TU and TU.FocusQuest and TU:FocusQuest(id)
		end)
		if ok and done then return true end
	end
	pcall(function() C_QuestLog.AddQuestWatch(id) end)
	return (pcall(function() C_SuperTrack.SetSuperTrackedQuestID(id) end))
end

-- Guide edits without /reload. The bridge writes the edited guide file to disk AND sends its text here; we register it with the running
-- Guidelime (Guidelime.registerGuide is its public API) and then run the same refresh Guidelime runs when a player toggles a map option
-- (re-parse the current guide, re-match ticks by step text, redraw). Everything is guarded: if Guidelime changes shape the edit stays on
-- disk, nothing is acknowledged, and the server falls back to its "type /reload" prompt.
local function limeOptionsFrame()
	if S.limeContent and S.limeContent.options then return S.limeContent end
	if not EnumerateFrames then return nil end
	local f = EnumerateFrames()
	while f do
		local ok, o = pcall(function() return f.options end)
		if ok and type(o) == "table" and o.showMapMarkersGOTO then S.limeContent = f; return f end
		f = EnumerateFrames(f)
	end
	return nil
end
local function refreshLime()
	local c = limeOptionsFrame()
	local cb = c and c.options and c.options.showMapMarkersGOTO
	local h = cb and cb.GetScript and cb:GetScript("OnClick")
	if not h then return false end
	h(cb)           -- Guidelime's handler stores the checkbox's current value again, then loadCurrentGuide(false), updateFromQuestLog, updateMainFrame
	return true
end
function UI.applyGuideLive(list)
	if not (Guidelime and Guidelime.registerGuide) then return end
	S.gliveTried = S.gliveTried or {}
	local pending = {}
	for _, g in ipairs(list) do
		if type(g) == "table" and type(g.id) == "number" and g.id > (DB.glive or 0) and not S.gliveTried[g.id] and type(g.text) == "string" and type(g.group) == "string" then
			pending[#pending + 1] = g
		end
	end
	if #pending == 0 then return end
	table.sort(pending, function(a, b) return a.id < b.id end)
	local maxid, registered = 0, 0
	for _, g in ipairs(pending) do
		S.gliveTried[g.id] = true
		local ok, err = pcall(Guidelime.registerGuide, g.text, g.group)
		if ok then registered = registered + 1; maxid = g.id
		else S.gliveErr = tostring(err):sub(1, 90); lerr("guide live: " .. tostring(err)) end
	end
	if registered == 0 then return end
	local ok, refreshed = pcall(refreshLime)
	if ok and refreshed then
		DB.glive = maxid; S.glive = maxid; S.gliveErr = nil; S.gliveAt = now()
	else
		S.gliveErr = "registered " .. registered .. " guide(s) but could not refresh Guidelime's current guide"
	end
end

-- Where the player is, in the words panels use: town, wild, contested, instance, battleground, city_pvp. Cached for half a second.
function UI.context()
	local t = now()
	if S.ctxAt and t - S.ctxAt < 0.5 then return S.ctx end
	local ok, inInst, itype = pcall(IsInInstance)
	local cx = "wild"
	if ok and inInst then
		cx = (itype == "pvp" or itype == "arena") and "battleground" or "instance"
	else
		local okz, zt = pcall(GetZonePVPInfo)
		local resting = truthy(call(IsResting))
		if resting then cx = (okz and (zt == "hostile" or zt == "contested")) and "city_pvp" or "town"
		elseif okz and (zt == "contested" or zt == "hostile" or zt == "combat") then cx = "contested"
		elseif okz and zt == "sanctuary" then cx = "town" end
	end
	S.ctx, S.ctxAt = cx, t
	return cx
end

-- Spoken advice (opt-in): the game's own text to speech through C_VoiceChat.SpeakText. The agent turns it on with `wowui builtin --voice on`;
-- the player can always override with /wfui voice on|off. Throttled, short, never in a loop.
local function voiceOn()
	if DB.voiceMode == "off" then return false end
	if DB.voiceMode == "on" then return true end
	return S.voice == true
end
function UI.speak(text)
	if not voiceOn() or type(text) ~= "string" or text == "" then return false end
	local t = now()
	if t - (S.speakAt or 0) < 4 then return false end
	if not (C_VoiceChat and C_VoiceChat.SpeakText) then return false end
	local voice = 0
	pcall(function()
		if C_TTSSettings and C_TTSSettings.GetVoiceOptionID then voice = C_TTSSettings.GetVoiceOptionID((Enum and Enum.TtsVoiceType and Enum.TtsVoiceType.Standard) or 0) or 0 end
	end)
	text = expand(text):sub(1, 220)
	-- 12.x: (voiceID, text, rate, volume, overlap); older clients take a destination before the rate
	local ok = pcall(C_VoiceChat.SpeakText, voice, text, 0, 100, false)
	if not ok then ok = pcall(C_VoiceChat.SpeakText, voice, text, (Enum and Enum.VoiceTtsDestination and Enum.VoiceTtsDestination.LocalPlayback) or 1, 0, 100) end
	if ok then S.speakAt = t end
	return ok
end

-- Mentor verdicts in item tooltips (doc.verdicts: itemId -> short text).
local function hookTooltips()
	if S.tooltipHooked then return end
	if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType) then return end
	local ok = pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Item, function(tt, data)
		local id = type(data) == "table" and data.id or nil
		if id == nil or (issecretvalue and issecretvalue(id)) then return end
		local v = S.verdicts and S.verdicts[tostring(id)]
		if v and tt and tt.AddLine then tt:AddLine("|cff33ccffMentor:|r " .. v, 1, 1, 1, true) end
	end)
	if ok then S.tooltipHooked = true end
end
-- "What to get here" in creature tooltips: the squares panel lists profession droppers and rares with a one-line `why` from the server.
-- Hovering such a creature (or one Target any picked) adds that line, so the player sees why it was listed or targeted. Quest
-- creatures are left out: Questie already names their quest in the tooltip.
local function npcIdOf(guid)
	if type(guid) ~= "string" or (issecretvalue and issecretvalue(guid)) then return nil end
	local kind, id = guid:match("^(%a+)%-[^%-]*%-[^%-]*%-[^%-]*%-[^%-]*%-(%d+)%-")   -- Creature-0-server-instance-zone-npcId-spawn
	if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
	return tonumber(id)
end
UI.npcIdOf = npcIdOf
local function collectWhy(list, byId, byName)
	for _, c in ipairs(list or {}) do
		if type(c) == "table" then
			if c.type == "icon" and c.npc and type(c.why) == "string" and c.why ~= "" and not c.quest then
				local cur = byId[c.npc]
				if not cur then byId[c.npc] = c.why elseif not cur:find(c.why, 1, true) then byId[c.npc] = cur .. "\n" .. c.why end
				if type(c.tip) == "string" and c.tip ~= "" then byName[c.tip] = byId[c.npc] end
			end
			if type(c.children) == "table" then collectWhy(c.children, byId, byName) end
		end
	end
end
function UI.buildUnitWhy(doc)
	local byId, byName = {}, {}
	for _, p in ipairs(type(doc) == "table" and doc.panels or {}) do
		if type(p) == "table" and p.id == "squares" then collectWhy(p.children, byId, byName) end
	end
	S.unitWhy, S.unitWhyName = byId, byName
	return byId, byName
end
function UI.unitWhy(guid, name)
	local id = npcIdOf(guid)
	local w = id and S.unitWhy and S.unitWhy[id]
	if not w and type(name) == "string" and not (issecretvalue and issecretvalue(name)) and S.unitWhyName then w = S.unitWhyName[name] end
	return w
end
local function hookUnitTooltips()
	if S.unitTipHooked then return end
	if not (TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit) then return end
	local ok = pcall(TooltipDataProcessor.AddTooltipPostCall, Enum.TooltipDataType.Unit, function(tt, data)
		if not (tt and tt.AddLine) then return end
		local guid = type(data) == "table" and data.guid or nil
		local name
		if not guid and tt.GetUnit then local okn, n = pcall(tt.GetUnit, tt); if okn then name = n end end
		local okw, w = pcall(UI.unitWhy, guid, name)
		if not (okw and w) then return end
		local n, more = 0, 0
		for line in tostring(w):gmatch("[^\n]+") do
			n = n + 1
			if n <= 3 then tt:AddLine("|cff33ccffWhat to get here:|r " .. line, 1, 1, 1, true) else more = more + 1 end
		end
		if more > 0 then tt:AddLine(strfmt("|cff33ccffWhat to get here:|r and %d more (open the panel)", more), 0.7, 0.7, 0.7, true) end
	end)
	if ok then S.unitTipHooked = true end
end
UI.hookUnitTooltips = hookUnitTooltips
function UI.watchSpells() return S.watchSpells or {} end

-- owner "rule" marks a waypoint created by a rule action: a new document revision does not sweep it away.
local function setWaypoint(w, owner)
	local sig = strfmt("%s:%s:%s:%s:%s:%s:%s", w.map, w.x, w.y, w.title or "", tostring(w.clear_yards or ""), tostring(w.task or ""), tostring(w.quest or ""))
	if S.wpDismissed[w.id] == sig then return end
	S.wpDismissed[w.id] = nil; S.wpNote[w.id] = nil
	local cur = S.wps[w.id]
	if cur and cur.sig == sig then return end
	if cur then clearWaypoint(w.id) end
	local x, y = w.x / 100, w.y / 100
	local rec = { sig = sig, data = w, owner = owner, t = now() }
	if w.quest then focusQuest(w.quest) end
	if TomTom and TomTom.AddWaypoint then
		local ok, uid = pcall(TomTom.AddWaypoint, TomTom, w.map, x, y, { title = w.title or "Mentor", persistent = false, minimap = true, world = true, crazy = w.track and true or false, silent = true, from = "WoWFeed" })
		if ok and uid then rec.uid = uid; rec.via = "TomTom"; S.wps[w.id] = rec; return end
	end
	if C_Map and C_Map.SetUserWaypoint and UiMapPoint then
		local ok = pcall(function()
			if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(w.map) then error("map not allowed") end
			C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(w.map, x, y))
			if w.track and C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then C_SuperTrack.SetSuperTrackedUserWaypoint(true) end
		end)
		if ok then rec.via = "native"; S.wps[w.id] = rec; return end
		lerr("waypoint " .. w.id .. " failed")
	end
	rec.via = "hud"      -- no map pin possible: the coach HUD (distance and arrow) still guides
	S.wps[w.id] = rec
end

-- Drop one quest from the log (the player asked the mentor to clear old quests). Out of combat only; a quest that is not in the
-- log is left alone. Says what it dropped in chat. Returns the title it abandoned, or nil.
function UI.abandonQuest(qid)
	qid = tonumber(qid)
	if not qid or truthy(call(InCombatLockdown)) then return nil end
	local title
	local ok = pcall(function()
		if C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.SetAbandonQuest then
			local idx = C_QuestLog.GetLogIndexForQuestID(qid)
			if not idx then return end
			local info = C_QuestLog.GetInfo and C_QuestLog.GetInfo(idx)
			title = (type(info) == "table" and info.title) or ("quest " .. qid)
			if C_QuestLog.SetSelectedQuest then C_QuestLog.SetSelectedQuest(qid) end
			C_QuestLog.SetAbandonQuest(); C_QuestLog.AbandonQuest()
		elseif GetNumQuestLogEntries and GetQuestLogTitle and SelectQuestLogEntry and SetAbandonQuest and AbandonQuest then
			for i = 1, (GetNumQuestLogEntries()) do
				local t, _, _, header, _, _, _, id = GetQuestLogTitle(i)
				if not header and id == qid then title = t; SelectQuestLogEntry(i); SetAbandonQuest(); AbandonQuest(); break end
			end
		end
	end)
	if ok and title then UI.mentorSay("abandoned " .. title .. " (you asked to clear old quests)") end
	return ok and title or nil
end

-- Bring windows back. rescue: every stack expanded and its active window shown. restore: one window, back at the agent's own position
-- (his moved position is dropped: a window dragged under the action bars is the usual reason it seems gone), expanded, in front.
function UI.rescueStacks()
	local n = 0
	for host, st in pairs(stacks()) do
		for _, id in ipairs(st.ids) do local u = DB.user[id]; if u and u.collapsed then u.collapsed = false end; local Q = S.panels[id]; if Q and Q.data then Q.dirty = true end end
		local P = S.panels[st.active]; if P then P.forceShow = true; P.forceUntil = now() + 30; P.dirty = true; n = n + 1 end
	end
	for _, P in pairs(S.panels) do if P.data then P.lastActivity = now() end end
	S.hidden = false
	return n
end
function UI.restorePanel(pid)
	local P = S.panels[pid]
	if not (P and P.data) then return false, "no window called " .. tostring(pid) end
	local host, st = findStack(pid)
	local ids = st and st.ids or { pid }
	for _, id in ipairs(ids) do
		local u = DB.user[id]
		if u then u.collapsed = false; u.pos = nil end
	end
	-- in the middle of the screen, where nothing else sits: the stack's host carries the position for every member
	userFor(host or pid).pos = { "CENTER", "CENTER", 0, 0 }
	for _, id in ipairs(ids) do
		local Q = S.panels[id]
		if Q and Q.data then placePanel(Q); Q.dirty = true; Q.lastActivity = now() end
	end
	if st then UI.stackShow(pid) end
	P.forceShow = true; P.forceUntil = now() + 30; P.dirty = true
	S.hidden = false; S.dirtyState = true
	return true
end
local function runAction(a)
	if a.name == "flash" then if FlashClientIcon then pcall(FlashClientIcon) end
	elseif a.name == "sound" then playSound(a.sound or "ping")
	elseif a.name == "chat" then
		UI.mentorSay(expand(a.text or ""))
		playSound(a.sound)
	elseif a.name == "track_quest" and a.quest then
		focusQuest(a.quest)
	elseif a.name == "abandon_quest" and a.quest then
		UI.abandonQuest(a.quest)
	elseif a.name == "ui" then
		if a.cmd == "restore" and a.panel then
			local ok, why = UI.restorePanel(tostring(a.panel))
			UI.mentorSay(ok and ("the " .. tostring(a.panel) .. " window is back, expanded, in the middle of the screen") or ("could not restore: " .. tostring(why)))
		elseif a.cmd == "rescue" then UI.mentorSay(("%d stack(s) expanded and brought back"):format(UI.rescueStacks()))
		elseif a.cmd == "unstack" then UI.mentorSay(UI.unstackAll() .. " stack(s) separated") end
	elseif a.name == "speak" then UI.speak(a.text)
	elseif a.name == "ah_list" and type(a.items) == "table" then
		-- an Auctionator shopping list of what to buy (a list only: nothing is searched or bought until he clicks it)
		local okL, errL = pcall(function()
			local v1 = Auctionator and Auctionator.API and Auctionator.API.v1
			if not (v1 and v1.CreateShoppingList) then error("Auctionator is not loaded") end
			local terms = {}
			for _, n in ipairs(a.items) do if type(n) == "string" then terms[#terms + 1] = '"' .. n .. '"' end end
			v1.CreateShoppingList("WoWFeed", tostring(a.text or "Mentor"), terms)
		end)
		UI.mentorSay(okL and ("shopping list \"" .. tostring(a.text) .. "\" is ready in Auctionator (Shopping tab)") or ("could not make the shopping list: " .. tostring(errL):sub(1, 80)))
	elseif a.name == "tomtom_poi" then
		-- TomTom's own "closest quest objective" arrow follows the super-tracked quest and fights Guidelime's arrow; on/off here
		pcall(function()
			local tt = rawget(_G, "TomTom")
			if tt and tt.db and tt.db.profile then
				tt.db.profile.poi = tt.db.profile.poi or {}
				tt.db.profile.poi.setClosest = (a.on == true)
				if tt.ReloadOptions then tt:ReloadOptions() end
				-- ReloadOptions does not re-evaluate TomTom's modules: ask the quest-objectives module itself to start or stop, which
				-- also clears the arrow it set (TomTom shares its internals as TomTom.private)
				local pv = tt.private
				local mod = pv and pv.GetModule and pv.GetModule("QuestObjectives")
				if mod and pv.UpdateModule then pv.UpdateModule(mod) end
				-- disabling the module leaves its last arrow behind; its own setting-changed hook removes that waypoint
				if mod and a.on ~= true and mod.enabled then mod.enabled = false; pcall(mod.OnDisable, mod) end      -- still running: stop it by hand
				if mod and a.on ~= true and mod.OnSettingChanged then pcall(mod.OnSettingChanged, mod, "target") end
			end
		end)
	elseif a.name == "unfocus_quest" then
		pcall(function()
			local TU = QuestieLoader and QuestieLoader:ImportModule("TrackerUtils")
			if TU and TU.UnFocus then TU:UnFocus() end
			if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then C_SuperTrack.SetSuperTrackedQuestID(0) end
		end)
	elseif a.name == "guidelime" then
		local gc, gd = rawget(_G, "GuidelimeDataChar"), rawget(_G, "GuidelimeData")
		local c = a.cmd
		S.lastGuideAction = strfmt("%s%s applied (action #%s)", tostring(c), a.step and (" " .. a.step) or "", tostring(a.id or "?"))
		if c == "skip" or c == "complete" then
			if SlashCmdList and SlashCmdList.Guidelime then pcall(SlashCmdList.Guidelime, c) end
		elseif c == "toggle_window" then
			if Guidelime and Guidelime.toggleMainFrame then pcall(Guidelime.toggleMainFrame) end
		elseif c == "arrow_tomtom" or c == "arrow_builtin" then
			-- Guidelime reads this flag on every arrow update, so it takes effect at once (no /reload)
			if gd then gd.useTomTomArrow = (c == "arrow_tomtom") end
		elseif c == "arrow_show" or c == "arrow_hide" then
			if gc then gc.showArrow = (c == "arrow_show") end
		elseif c == "skip_to" and a.step and gc then
			-- skip the unresolved steps before a step number with Guidelime's own skip (current steps), stopping at the target
			local target = tonumber(a.step)
			local function hiBelow()
				local prog = gc.progress and gc.progress[gc.currentGuide]
				local hi = 0
				if type(prog) == "table" then
					for i, st in pairs(prog) do
						if type(i) == "number" and i < target and type(st) == "table" and (st.completed or st.skip) and i > hi then hi = i end
					end
				end
				return hi
			end
			local n = 0
			while SlashCmdList and SlashCmdList.Guidelime and n < 60 and hiBelow() < target - 1 do
				local before = hiBelow()
				pcall(SlashCmdList.Guidelime, "skip")
				n = n + 1
				if hiBelow() == before then break end
			end
			S.skipToResult = strfmt("skip_to %s: %d skip(s), steps up to %d resolved", tostring(target), n, hiBelow())
		elseif c == "open_guide" and gc and a.guide then
			local name = a.guide
			if not name:find("^TUGs ") then name = "TUGs The Ultimate (Leveling) Guides " .. name:gsub("^%a+/", "") end
			gc.currentGuide = name
			-- Guidelime's refresh (loadCurrentGuide + updateFromQuestLog) loads the new guide and ticks the steps the quest log proves done
			local okr, did = pcall(refreshLime)
			if okr and did then showToast({ text = "Guide switched to " .. name, level = "good", ttl = 6 })
			else showToast({ text = "Guide set to " .. name .. ": type /reload to load it.", level = "info", ttl = 12 }) end
		elseif (c == "skip_step" or c == "complete_step") and a.step and a.text and gc then
			gc.progress = gc.progress or {}
			gc.progress[gc.currentGuide] = gc.progress[gc.currentGuide] or {}
			local st = gc.progress[gc.currentGuide][tonumber(a.step)] or {}
			st.stepText = a.text
			if c == "skip_step" then st.skip = true else st.completed = true end
			gc.progress[gc.currentGuide][tonumber(a.step)] = st
			pcall(refreshLime)
		elseif c == "unskip" and a.step and gc then
			local prog = gc.progress and gc.progress[gc.currentGuide]
			local st = type(prog) == "table" and prog[tonumber(a.step)]
			if type(st) == "table" and st.skip then st.skip = nil; pcall(refreshLime) end
		elseif c == "refresh" then
			pcall(refreshLime)     -- re-load the current guide and tick what the quest log shows is done
		end
	end
end

---------------------------------------------------------------- unit marks (doc.marks): an icon over the units the guide is about
-- The agent lists the units a guide step is about (quest giver, turn-in NPC, kill target) by npc id and/or name. When one of them gets a
-- nameplate (comes into view) it gets an icon above it. Names and ids that the game hides from addons ("secret" values) are skipped,
-- never guessed. Friendly NPCs only get nameplates when the nameplateShowFriendlyNPCs setting is on, so it is switched on while marks
-- with a quest, turn-in or talk icon exist, and put back when they are gone.
local MARK_TEX = { quest = "Interface\\GossipFrame\\AvailableQuestIcon", turnin = "Interface\\GossipFrame\\ActiveQuestIcon", talk = "Interface\\GossipFrame\\ChatBubbleGossipIcon" }
local RAID = { star = 1, circle = 2, diamond = 3, triangle = 4, moon = 5, square = 6, cross = 7, skull = 8 }
S.markFrames, S.markUnits, S.markSeen = S.markFrames or {}, S.markUnits or {}, S.markSeen or {}

local function readable(v) return v ~= nil and not (issecretvalue and issecretvalue(v)) end

local function npcIdOf(unit)
	local ok, g = pcall(UnitGUID, unit)
	if not ok or type(g) ~= "string" or not readable(g) then return nil end
	local kind, id = g:match("^(%a+)%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-(%d+)")
	if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
	return nil
end

local function matchMark(unit)
	if type(S.marks) ~= "table" or #S.marks == 0 then return nil end
	local okp, isPlayer = pcall(UnitIsPlayer, unit)
	if okp and readable(isPlayer) and isPlayer then return nil end
	local okd, dead = pcall(UnitIsDead, unit)
	if okd and readable(dead) and dead then return nil end
	local id = npcIdOf(unit)
	local okn, nm = pcall(UnitName, unit)
	nm = (okn and type(nm) == "string" and readable(nm)) and nm:lower() or nil
	for _, m in ipairs(S.marks) do
		if (m.npc and id and m.npc == id) or (m.name and nm and m.name:lower() == nm) then return m end
	end
	if not id and not nm then return nil, "unreadable" end      -- the game hid both: say so, do not read it as "not a match"
	return nil
end

local function markFrameFor(plate)
	local f = S.markFrames[plate]
	if f then return f end
	local ok, fr = pcall(CreateFrame, "Frame", nil, plate)
	if ok and fr then S.markParent = "plate"
	else ok, fr = pcall(CreateFrame, "Frame", nil, UIParent); S.markParent = "UIParent (the nameplate refused a child frame)" end
	f = fr
	f:SetSize(28, 28)
	f:SetFrameStrata("HIGH")
	f.tex = f:CreateTexture(nil, "OVERLAY")
	f.tex:SetAllPoints()
	f.txt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.txt:SetPoint("BOTTOM", f, "TOP", 0, 1)
	S.markFrames[plate] = f
	return f
end

S.markDiag = S.markDiag or { scanned = 0, matched = 0, shown = 0 }
local function applyMarkInner(unit)
	if not (C_NamePlate and C_NamePlate.GetNamePlateForUnit) then S.markDiag.err = "no C_NamePlate.GetNamePlateForUnit"; return end
	local okp, plate = pcall(C_NamePlate.GetNamePlateForUnit, unit)
	S.markDiag.scanned = S.markDiag.scanned + 1
	if not okp or not plate then S.markDiag.err = "no nameplate frame for " .. tostring(unit); return end
	S.markUnits[unit] = plate
	local m, why = matchMark(unit)
	local f = S.markFrames[plate]
	if not m then
		if why == "unreadable" then S.markDiag.hidden = (S.markDiag.hidden or 0) + 1; return end      -- keep whatever the icon shows now (names go secret in combat)
		if f then f:Hide() end
		return
	end
	S.markDiag.matched = S.markDiag.matched + 1
	f = markFrameFor(plate)
	local tex = MARK_TEX[m.icon]
	if tex then
		f.tex:SetTexture(tex); f.tex:SetTexCoord(0, 1, 0, 1)
	else
		local i = RAID[m.icon] or 1
		f.tex:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons")
		local col, row = (i - 1) % 4, floor((i - 1) / 4)
		f.tex:SetTexCoord(col * 0.25, (col + 1) * 0.25, row * 0.25, (row + 1) * 0.25)
	end
	f.txt:SetText(m.text or "")
	f:ClearAllPoints()
	local oka, erra = pcall(f.SetPoint, f, "BOTTOM", plate, "TOP", 0, 14)
	if not oka then S.markDiag.err = "anchor to nameplate failed: " .. tostring(erra):sub(1, 80); pcall(f.SetPoint, f, "CENTER", UIParent, "CENTER", 0, 0) end
	f:Show()
	S.markDiag.shown = S.markDiag.shown + 1
	S.markDiag.lastShown = strfmt("%s on %s shown=%s alpha=%.2f size=%dx%d parentShown=%s", tostring(m.id), tostring(unit), tostring(f:IsShown()), f:GetAlpha() or -1, f:GetWidth() or 0, f:GetHeight() or 0, tostring(plate:IsShown()))
	S.markSeen[m.id] = (S.docNow or 0)
end

local function applyMark(unit)
	local ok, err = pcall(applyMarkInner, unit)
	if not ok then S.markDiag.err = tostring(err):sub(1, 120) end
end

local function refreshMarks()
	if not (C_NamePlate and C_NamePlate.GetNamePlates) then return end
	local okl, plates = pcall(C_NamePlate.GetNamePlates)
	if not okl or type(plates) ~= "table" then return end
	for _, pl in ipairs(plates) do
		local unit = pl.namePlateUnitToken or (pl.UnitFrame and pl.UnitFrame.unit)
		if unit then applyMark(unit) end
	end
end

local function markCvars(wantFriendly, wantEnemies)
	if not (GetCVar and SetCVar) then return end
	if truthy(call(UnitAffectingCombat, "player")) or truthy(call(InCombatLockdown)) then return end
	S.markCvarOrig = S.markCvarOrig or {}
	local function want(name, on)
		local cur = GetCVar(name)
		if on then
			if cur ~= "1" then if S.markCvarOrig[name] == nil then S.markCvarOrig[name] = cur end; pcall(SetCVar, name, "1") end
		elseif S.markCvarOrig[name] ~= nil then
			pcall(SetCVar, name, S.markCvarOrig[name]); S.markCvarOrig[name] = nil
		end
	end
	want("nameplateShowFriendlyNPCs", wantFriendly)
	want("nameplateShowEnemies", wantEnemies)
end

function UI.applyMarks(list)
	S.marks = type(list) == "table" and list or {}
	local friendly = false
	local enemies = false
	for _, m in ipairs(S.marks) do
		if m.icon == "quest" or m.icon == "turnin" or m.icon == "talk" then friendly = true else enemies = true end
	end
	pcall(markCvars, friendly, enemies)
	for _, f in pairs(S.markFrames) do f:Hide() end
	if #S.marks > 0 then
		if not S.markEv then
			S.markEv = CreateFrame("Frame")
			pcall(S.markEv.RegisterEvent, S.markEv, "NAME_PLATE_UNIT_ADDED")
			pcall(S.markEv.RegisterEvent, S.markEv, "NAME_PLATE_UNIT_REMOVED")
			S.markEv:SetScript("OnEvent", function(_, event, unit)
				if event == "NAME_PLATE_UNIT_ADDED" then pcall(applyMark, unit)
				else local pl = S.markUnits[unit]; local f = pl and S.markFrames[pl]; if f then f:Hide() end; S.markUnits[unit] = nil end
			end)
			if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(2, function() if type(S.marks) == "table" and #S.marks > 0 then pcall(refreshMarks) end end) end
		end
		pcall(refreshMarks)
	end
end

function UI.lastGuideAction() return S.lastGuideAction or "(none yet)" end

function UI.markLines()
	local L = {}
	local n = type(S.marks) == "table" and #S.marks or 0
	local vis = {}
	for plate, f in pairs(S.markFrames) do if f:IsShown() and f.txt then vis[#vis + 1] = (f.txt:GetText() or "?") end end
	L[#L + 1] = strfmt("marks loaded: %d | icons visible now: %d%s", n, #vis, #vis > 0 and (" (" .. tconcat(vis, ", ") .. ")") or "")
	local d = S.markDiag or {}
	if d.lastShown then L[#L + 1] = "marks last icon shown: " .. d.lastShown end
	do      -- the first icon frame's real state, to tell "hidden" from "attached but invisible"
		for plate, f in pairs(S.markFrames) do
			local okf, info = pcall(function() return strfmt("shown=%s alpha=%.2f size=%dx%d strata-order=%s parentShown=%s", tostring(f:IsShown()), f:GetAlpha() or -1, f:GetWidth() or 0, f:GetHeight() or 0, tostring(f:GetFrameLevel()), tostring(plate:IsShown())) end)
			L[#L + 1] = "marks frame sample: " .. (okf and info or "unreadable")
			break
		end
	end
	L[#L + 1] = strfmt("marks debug: plates scanned=%d matched=%d shown=%d unreadable=%d parent=%s%s", d.scanned or 0, d.matched or 0, d.shown or 0, d.hidden or 0, tostring(S.markParent or "-"), d.err and (" | last error: " .. d.err) or "")
	for _, m in ipairs(S.marks or {}) do L[#L + 1] = strfmt("  %s %s%s%s", m.id, m.icon, m.name and (" " .. m.name) or "", m.npc and (" #" .. m.npc) or "") end
	return L
end

-- item ids the agent asked to have reported (ITEM_WATCH in WoWFeed.lua)
function UI.watchList() return S.watch or {} end

-- what Coach.lua needs from this file
UI.showToast = showToast
UI.runAction = runAction
UI.playSound = playSound
UI.expand = expand
UI.setWaypoint = setWaypoint
UI.clearWaypoint = clearWaypoint
UI.dismissWaypoint = dismissWaypoint
UI.toggleItem = toggleItem
function UI.panelVisible(id)
	local P = S.panels[id]
	if not P or not P.data or P.removed or S.hidden then return false end
	return (P.shown and P.alpha >= 0.2) and true or false
end

---------------------------------------------------------------- built-in character panel (no agent needed)
-- Professions and skills as bars, weapon/armour skills, empty gear slots, durability, talents, XP, gold. Written by the
-- addon from live game data and drawn by the same engine; the agent can hide it ({"op":"builtin","me":false}) and /wfui me toggles it.
local EQUIP = { { 1, "Head" }, { 2, "Neck" }, { 3, "Shoulder" }, { 5, "Chest" }, { 6, "Waist" }, { 7, "Legs" }, { 8, "Feet" }, { 9, "Wrist" }, { 10, "Hands" },
	{ 11, "Ring 1" }, { 12, "Ring 2" }, { 13, "Trinket 1" }, { 14, "Trinket 2" }, { 15, "Back" }, { 16, "Main hand" }, { 17, "Off hand" }, { 18, "Wand/ranged" } }

local function collectSkills()
	local profs, secondary, weapons, armor = {}, {}, {}, {}
	local n = (C_SkillInfo and C_SkillInfo.GetNumSkillLines and C_SkillInfo.GetNumSkillLines()) or 0
	local group, seen = "", {}
	for i = 1, n do
		local info = C_SkillInfo.GetSkillLineInfo(i)
		if type(info) == "table" then
			if info.isHeader then group = (info.name or ""):lower()
			elseif seen[group .. "/" .. tostring(info.name)] then -- the client sometimes lists a skill twice
			else
				seen[group .. "/" .. tostring(info.name)] = true
				local it = { name = info.name or "?", rank = info.rank or 0, max = info.maxRank or 0 }
				if group:find("secondary") then secondary[#secondary + 1] = it
				elseif group:find("profession") then profs[#profs + 1] = it
				elseif group:find("weapon") then weapons[#weapons + 1] = it
				elseif group:find("armor") then armor[#armor + 1] = it end
			end
		end
	end
	return profs, secondary, weapons, armor
end

local function buildMe()
	local profs, secondary, weapons, armor = collectSkills()
	local kids = {}
	local function add(c) kids[#kids + 1] = c end
	add({ type = "heading", text = "Professions", size = 10 })
	if #profs == 0 then add({ type = "text", text = "No primary profession yet", muted = true, size = 11 }) end
	for _, p in ipairs(profs) do add({ type = "progress", label = p.name, value = p.rank, max = max(p.max, 1), height = 6, size = 11 }) end
	for _, p in ipairs(secondary) do add({ type = "progress", label = p.name, value = p.rank, max = max(p.max, 1), height = 6, size = 11, fill = "#8fa3bf" }) end
	local function list(items)
		local out = {}
		for _, it in ipairs(items) do out[#out + 1] = (it.max > 1) and strfmt("%s %d/%d", it.name, it.rank, it.max) or it.name end
		return tconcat(out, ", ")
	end
	-- only weapon skills still below their cap are worth a line (a maxed skill or armour proficiency is noise for a caster)
	local raise = {}
	for _, it in ipairs(weapons) do if it.max > 1 and it.rank < it.max then raise[#raise + 1] = it end end
	if #raise > 0 then add({ type = "text", text = "Weapons: " .. list(raise), muted = true, size = 11 }) end
	add({ type = "divider" })
	local empty, cur, mx = {}, 0, 0
	local mainId = plainNum(call(GetInventoryItemID, "player", 16))
	local twoHand = false
	if mainId then
		local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
		local ok, _, _, _, loc = pcall(getInstant, mainId)
		twoHand = ok and (plainStr(loc) == "INVTYPE_2HWEAPON")
	end
	for _, e in ipairs(EQUIP) do
		local id = GetInventoryItemID and GetInventoryItemID("player", e[1])
		if not id and not (e[1] == 17 and twoHand) then empty[#empty + 1] = e[2] end   -- a staff fills both hands
	end
	local low, lowName = nil, nil
	for _, e in ipairs(EQUIP) do
		local a, b = dura(e[1])
		if a and b and b > 0 then
			cur = cur + a; mx = mx + b
			if not low or a / b < low then low, lowName = a / b, e[2] end
		end
	end
	add({ type = "text", size = 11, color = (#empty > 0) and "#ffb020" or nil,
		text = (#empty > 0) and ("Empty slots: " .. tconcat(empty, ", ")) or "All gear slots filled" })
	if mx > 0 then
		-- the worst item is what breaks first (a broken item gives no stats), so it is named when it is well below the rest
		local pct, lowPct = floor(cur / mx * 100 + 0.5), floor((low or 1) * 100 + 0.5)
		local txt = (lowName and lowPct < pct - 5) and strfmt("Durability %d%%, lowest %s %d%%", pct, lowName, lowPct) or strfmt("Durability %d%%", pct)
		add({ type = "text", size = 11, muted = lowPct > 30, color = (lowPct <= 30) and "#ffb020" or nil, text = txt .. ((lowPct <= 30) and ": repair soon" or "") })
	end
	local okp, pts = pcall(function() return UnitCharacterPoints and UnitCharacterPoints("player") end)
	pts = plainNum(pts)
		if okp and pts and pts > 0 then add({ type = "text", size = 11, color = "#5bd37a", text = strfmt("%d unspent talent point%s", pts, pts == 1 and "" or "s") }) end
	-- a warlock's soul shards (Soul Shard 6265): Healthstone, Soulstone, Voidwalker and Succubus all cost one
	local shards = ""
	local okcl, _, cls = pcall(UnitClass, "player")
	if okcl and plainStr(cls) == "WARLOCK" then
		local okc, n = pcall((C_Item and C_Item.GetItemCount) or GetItemCount, 6265)
		n = okc and plainNum(n)
		if n then shards = strfmt("   Shards %d", n) end
	end
	add({ type = "text", size = 11, muted = true, text = "Gold {gold}   Bags {bags}" .. shards })
	return { id = "sys-me", title = "Character", anchor = "TOPRIGHT", x = -20, y = -330, w = 250, fontSize = 11, bgAlpha = 0.45,
		visibility = { combat = "dim", idleFade = 60, idleAlpha = 0.35 }, children = kids }
end

-- Built-in panels (no agent needed): { id, key (doc.builtin flag), hide (DB flag), build = function() -> panel data or nil }.
-- Coach.lua registers "sys-inbox". A builder that returns nil means "nothing to show right now".
local BUILTINS = { { id = "sys-me", key = "me", hide = "hideMe", build = buildMe } }
function UI.registerBuiltin(spec) BUILTINS[#BUILTINS + 1] = spec end

local function refreshOne(spec)
	local want = (S.builtin[spec.key] ~= false) and not DB[spec.hide]
	local P = S.panels[spec.id]
	local data
	if want then
		local okb, res = pcall(spec.build)
		if not okb then lerr(spec.id .. ": " .. tostring(res)); return end
		data = res
	end
	if not data then
		if P then P.removed = true end
		return
	end
	local sig = sigOf(data) .. sigOf(S.theme)
	if not P then P = newPanel(spec.id); P.builtin = true; S.panels[spec.id] = P end
	if P.removed or P.sig ~= sig then
		P.removed = false; P.sig = sig; P.data = data; P.t = resolveTheme(data); P.dirty = true; P.lastActivity = P.lastActivity or now()
		placePanel(P)
	end
end

local function refreshBuiltin()
	for _, spec in ipairs(BUILTINS) do
		local ok, err = pcall(refreshOne, spec)
		if not ok then lerr("builtin " .. spec.id .. ": " .. tostring(err)) end
	end
end
UI.refreshBuiltin = refreshBuiltin
function UI.refreshGearPanel() for _, spec in ipairs(BUILTINS) do if spec.id == "sys-ahgear" then pcall(refreshOne, spec) end end end

---------------------------------------------------------------- gear upgrades on the auction house (built in the game, shown only there)
-- Every item in Crafter's Journal's newest auction scan is rated with Forever Leveling BiS (the same gain its tooltip shows for the
-- spec picked there). The best upgrade per slot is listed with its lowest price. Read only: nothing is searched or bought.
local GEAR_SLOT = { INVTYPE_HEAD = "Head", INVTYPE_NECK = "Neck", INVTYPE_SHOULDER = "Shoulders", INVTYPE_CHEST = "Chest", INVTYPE_ROBE = "Chest", INVTYPE_WAIST = "Waist",
	INVTYPE_LEGS = "Legs", INVTYPE_FEET = "Feet", INVTYPE_WRIST = "Wrists", INVTYPE_HAND = "Hands", INVTYPE_FINGER = "Ring", INVTYPE_TRINKET = "Trinket", INVTYPE_CLOAK = "Back",
	INVTYPE_WEAPON = "Weapon", INVTYPE_2HWEAPON = "Weapon", INVTYPE_WEAPONMAINHAND = "Weapon", INVTYPE_HOLDABLE = "Off hand", INVTYPE_RANGEDRIGHT = "Wand", INVTYPE_RANGED = "Wand" }
local GEAR_ORDER = { "Head", "Neck", "Shoulders", "Back", "Chest", "Wrists", "Hands", "Waist", "Legs", "Feet", "Ring", "Trinket", "Weapon", "Off hand", "Wand" }
S.gear = { state = "idle", best = {} }
local function coin(c)
	c = floor((plainNum(c) or 0) + 0.5)
	if c >= 10000 then return strfmt("%dg %ds", floor(c / 10000), floor(c % 10000 / 100)) end
	if c >= 100 then return strfmt("%ds %dc", floor(c / 100), c % 100) end
	return strfmt("%dc", c)
end
-- The scan to rate: the newest one Crafter's Journal keeps for HIS auction house (realm group and faction), never another one's.
function UI.gearScan()
	local cj, ES = rawget(_G, "CraftersJournalDB"), rawget(_G, "CraftersJournal")
	if not (type(cj) == "table" and type(cj.scans) == "table") then return nil end
	local key
	pcall(function() key = plainStr(ES:RealmKey()) end)
	local function good(sc) return type(sc) == "table" and type(sc.items) == "table" and (plainNum(sc.time) or 0) > 0 end
	if key then return good(cj.scans[key]) and cj.scans[key] or nil, key end
	local best
	for _, sc in pairs(cj.scans) do if good(sc) and (not best or sc.time > best.time) then best = sc end end
	return best
end
-- is Crafter's Journal scanning, reading or saving right now? (the game's auction list is being replaced then)
function UI.gearBusy()
	local ES, b = rawget(_G, "CraftersJournal"), nil
	pcall(function() b = ES.Scanner:IsBusy() end)
	return b == true
end
function UI.gearScanStart()
	local FLB = rawget(_G, "ForeverLevelingBiS_API")
	if not (type(FLB) == "table" and FLB.GetGain) then S.gear = { state = "noflb", best = {} }; return false end
	local scan = UI.gearScan()
	if not scan then S.gear = { state = "noscan", best = {} }; return false end
	local items, newest = scan.items, plainNum(scan.time)
	if not S.gearForce and S.gear.state == "done" and S.gear.scanT == newest and S.gear.doneAt and now() - S.gear.doneAt < 600 then return true end
	S.gearForce = nil
	if not S.gearHooked then                                   -- once: the other addons tell us when their answers change
		S.gearHooked = true
		pcall(function() if FLB.OnChanged then FLB.OnChanged(function() UI.gearInvalidate("bis") end) end end)
		pcall(function()
			local v1 = Auctionator and Auctionator.API and Auctionator.API.v1
			if v1 and v1.RegisterForDBUpdate then v1.RegisterForDBUpdate("WoWFeed", function() UI.gearInvalidate("prices") end) end
		end)
	end
	-- what he browsed before this scan is older than it; what was "no better" may be better with the gear worn now
	for link, v in pairs(S.gearSeen) do if not v or (v.at or 0) < newest then S.gearSeen[link] = nil end end
	local ids = {}
	for id, r in pairs(items) do if type(id) == "number" and type(r) == "table" and plainNum(r.minUnit) then ids[#ids + 1] = id end end
	local G = { state = "scanning", ids = ids, i = 0, total = #ids, prices = items, best = {}, cands = {}, pending = {}, scanT = newest, rated = 0, startAt = now(), baseN = #ids }
	S.gear = G
	-- The exact auctions are read first and kept in memory: the game drops its list when the auction house closes or at a /reload.
	local cap = S.gearCapture
	if cap and cap.scanT ~= newest then cap, S.gearCapture = nil, nil end
	local nrep = 0
	pcall(function() nrep = plainNum(C_AuctionHouse.GetNumReplicateItems()) or 0 end)
	G.nrep = nrep
	if not cap or cap.partial then
		local want = plainNum(scan.total)
		if UI.gearBusy() then S.gearAfterBusy = true; G.noList = "busy"
		elseif nrep > 0 and want and abs(nrep - want) > max(5, want * 0.01) then G.noList = "other"     -- not the list this scan was made from
		elseif nrep > 0 then UI.gearReadStart(G, nrep) end
	end
	return true
end
-- Random-stat items ("of the Channeler", "of the Owl"). Crafter's Journal stores prices by base item only, so the suffix, and with it
-- the real stats, is lost there. While the auction window is open the game still holds the full list of his last scan with every
-- auction's exact link; those links are rated here. Nothing is searched or asked of the server: it only reads what his scan fetched.
-- can he wear it at his level? unknown (item data not loaded yet) counts as yes
function UI.gearLevelOk(item)
	local ok, _, _, _, _, minLevel = pcall((C_Item and C_Item.GetItemInfo) or GetItemInfo, item)
	minLevel = ok and plainNum(minLevel) or nil
	local lvl = plainNum(call(UnitLevel, "player"))
	return not (minLevel and lvl and minLevel > lvl)
end
-- An exact item seen while he browses or searches (not only after a full scan): rated once per link, kept for this visit, and merged
-- into the list. Links come from the search results; a browse row has no link, so its link is built from the item and its suffix.
S.gearSeen = S.gearSeen or {}
-- What an exact link is, apart from who looks at it: item, random suffix and bonus numbers. nil for a plain item without either.
function UI.gearIdent(link)
	local body = link:match("item:([^|]+)") or ""
	local f, n = {}, 0
	for v in (body .. ":"):gmatch("([^:]*):") do n = n + 1; f[n] = v end
	local suf, nb = tonumber(f[7] or "") or 0, tonumber(f[13] or "") or 0
	if suf == 0 and nb <= 0 then return nil end
	local out = { f[1], tostring(suf) }
	for i = 1, min(nb, 10) do out[#out + 1] = f[13 + i] or "" end
	return tconcat(out, ":")
end
-- the best of one slot: the biggest gain, and the cheapest of equals
function UI.gearPick(G, slot)
	local best
	for _, c in ipairs(G.cands[slot] or {}) do if not best or c.gain > best.gain or (c.gain == best.gain and c.price < best.price) then best = c end end
	G.best[slot] = best
end
function UI.gearConsider(link, id, price, usable)
	if not (link and id and price and price > 0) or usable == false then return false end
	local FLB = rawget(_G, "ForeverLevelingBiS_API")
	local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	if not (FLB and FLB.GetGain and instant) then return false end
	local seen = S.gearSeen[link]
	if seen then seen.at = time(); if price ~= seen.price then seen.price = price; S.gearSeenDirty = true end; return true end   -- the newest look wins, up or down
	if seen == false then return false end
	local ok, _, _, _, equipLoc, _, classID = pcall(instant, id)
	local slot = ok and GEAR_SLOT[equipLoc or ""]
	if not (slot and (classID == 4 or classID == 2)) or not UI.gearLevelOk(link) then S.gearSeen[link] = false; return false end
	local okg, gain, loading = pcall(FLB.GetGain, link)
	if okg and loading then return false end                    -- asked again the next time it is seen
	gain = okg and plainNum(gain) or nil
	if not (gain and gain > 0) then S.gearSeen[link] = false; return false end
	S.gearSeen[link] = { id = id, slot = slot, gain = gain, price = price, at = time() }
	S.gearSeenDirty = true
	return true
end
function UI.gearMergeSeen()
	local G = S.gear
	if G.state ~= "done" then return end
	G.cands = G.cands or {}
	G.fromSeen = G.fromSeen or {}
	local FLB = rawget(_G, "ForeverLevelingBiS_API")
	for link, v in pairs(S.gearSeen) do
		if v then
			if not G.fromSeen[link] then                          -- seen before this rating: its gain again, with the gear worn now
				G.fromSeen[link] = true
				local ok, gain, loading = pcall(FLB.GetGain, link)
				if ok and not loading then v.gain = plainNum(gain) or 0 end
			end
			if v.gain > 0 then
				local ident, list, found = UI.gearIdent(link), G.cands[v.slot], false
				if not list then list = {}; G.cands[v.slot] = list end
				for _, c in ipairs(list) do
					if c.id == v.id and (c.link == link or (c.link and UI.gearIdent(c.link)) == ident) then c.price, c.seen, found = v.price, true, true end
				end
				if not found then
					list[#list + 1] = { id = v.id, link = link, gain = v.gain, price = v.price, seen = true }
					G.browsed = (G.browsed or 0) + 1
				end
				UI.gearPick(G, v.slot)
			end
		end
	end
	S.gearSeenDirty = nil
end
do
	local af = CreateFrame("Frame")
	for _, ev in ipairs({ "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" }) do pcall(af.RegisterEvent, af, ev) end
	af:SetScript("OnEvent", function(_, ev, itemKey)
		pcall(function()
			local AH = C_AuctionHouse
			local low = {}                                         -- one price per item in this answer: its cheapest row
			local function see(link, id, price)
				if link and id and price and price > 0 and (not low[link] or price < low[link].price) then low[link] = { id = id, price = price } end
			end
			if ev == "ITEM_SEARCH_RESULTS_UPDATED" and type(itemKey) == "table" then
				local n = plainNum(AH.GetNumItemSearchResults(itemKey)) or 0
				for i = 1, min(n, 60) do
					local r = AH.GetItemSearchResultInfo(itemKey, i)
					if type(r) == "table" then see(plainStr(r.itemLink), plainNum(itemKey.itemID), plainNum(r.buyoutAmount)) end   -- a bid is not a price he can buy at
				end
			else
				local rows = AH.GetBrowseResults()
				for i = 1, min(#(rows or {}), 400) do
					local k = rows[i].itemKey
					local id, suf = k and plainNum(k.itemID), k and plainNum(k.itemSuffix) or 0
					if id then
						local link = (suf and suf > 0) and strfmt("item:%d::::::::::::1:%d", id, suf) or strfmt("item:%d::::::::::::", id)
						see(link, id, plainNum(rows[i].minPrice))
					end
				end
			end
			for link, v in pairs(low) do UI.gearConsider(link, v.id, v.price, nil) end
		end)
		if S.gearSeenDirty then pcall(UI.gearMergeSeen); pcall(UI.refreshBuiltin) end
	end)
end
-- Cache key for an exact auction link: the link without its unique ID (the 9th field, which differs per auction while the item and its
-- random suffix stay the same), so the same "of the Channeler" staff is rated once however many copies are listed.
function UI.gearKey(link)
	local body = link:match("item:[^|]+") or link
	local parts, n = {}, 0
	for f in (body .. ":"):gmatch("([^:]*):") do n = n + 1; parts[n] = f end
	if n >= 9 then parts[9] = ""; return tconcat(parts, ":") end
	return body
end
-- Work is spent by time, not by count: a few ms of each frame, so a fast stretch costs nothing and a slow one never freezes the game.
-- Without a clock (tests) it falls back to n auctions per call.
UI.VARIANT_BUDGET_MS, UI.VARIANT_MAX = 6, 6000
function UI.gearReadStart(G, nrep)
	G.state, G.repI, G.repN = "reading", 0, nrep
	G.cap = { scanT = G.scanT, items = {}, rows = 0, total = nrep, cached = 0, filtered = 0, later = {}, t0 = now(), partial = true,
		cap = max((plainNum(call(GetMoney)) or 0) * 10, 50000) }   -- a price he will not pay for a long time is not rated at all
end
-- one auction into the capture. false = the game has not loaded it yet (asked for, tried again); last = take it as it is
function UI.gearReadRow(C, i, last)
	local AH = C_AuctionHouse
	local r = { pcall(AH.GetReplicateItemInfo, i) }
	local id = r[1] and plainNum(r[18])
	if not id or id == 0 then return last or false end
	local slot = C.slots and C.slots[id]
	C.slots = C.slots or {}
	if slot == nil then                                         -- gear or not is known from the item number alone, without its link
		local ok, _, _, _, equipLoc, _, classID = pcall((C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant, id)
		slot = ok and (classID == 4 or classID == 2) and GEAR_SLOT[equipLoc or ""] or false
		C.slots[id] = slot
	end
	if not slot then return true end
	local buyout, count, usable, full = plainNum(r[11]), plainNum(r[4]) or 1, r[6], r[19]
	if issecretvalue and issecretvalue(usable) then usable = nil end
	if issecretvalue and issecretvalue(full) then full = nil end
	if full == false then                                       -- its "you can use this" is not to be trusted before the item has loaded
		if not last then if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end; return false end
		usable = nil
	end
	if not (buyout and buyout > 0) or usable == false then return true end
	local unit = buyout / max(1, count)
	if unit > C.cap then C.filtered = C.filtered + 1; return true end
	local okL, link = pcall(AH.GetReplicateItemLink, i)
	link = okL and plainStr(link) or nil
	if not link then return last or false end
	if not UI.gearIdent(link) then return true end              -- a plain item: step 1 has it at its cheapest auction
	local key = UI.gearKey(link)
	local seen = C.items[key]
	if seen then C.cached = C.cached + 1; if unit < seen.price then seen.price = unit end
	else C.items[key] = { id = id, slot = slot, link = link, price = unit } end
	return true
end
function UI.gearReadStep(n)
	local G = S.gear
	local C = G.cap
	local clockMs = rawget(_G, "debugprofilestop")
	local started, done = clockMs and clockMs(), 0
	local have = 0
	pcall(function() have = plainNum(C_AuctionHouse.GetNumReplicateItems()) or 0 end)
	local lost = have < G.repN or UI.gearBusy()                 -- closed, or a new scan is replacing the list: keep what was read
	if lost and UI.gearBusy() then S.gearAfterBusy = true end
	while not lost do
		if C.wait then if now() < C.wait then return end; C.wait = nil end
		if (clockMs and done % 32 == 0 and clockMs() - started > UI.VARIANT_BUDGET_MS) or done >= (clockMs and UI.VARIANT_MAX or n) then return end
		done = done + 1
		if G.repI < G.repN then
			local i = G.repI
			G.repI = i + 1
			C.rows = C.rows + 1
			if not UI.gearReadRow(C, i) then C.later[#C.later + 1] = i end
		elseif C.again and #C.again > 0 then
			local i = table.remove(C.again)
			if not UI.gearReadRow(C, i, (C.rounds or 0) >= 10) then C.later[#C.later + 1] = i end
		elseif #C.later > 0 then
			C.again, C.later, C.rounds, C.wait = C.later, {}, (C.rounds or 0) + 1, now() + 1
		else break end
	end
	C.partial = lost or nil
	C.again, C.later, C.slots = nil, nil, nil
	C.secs = now() - C.t0
	local old = S.gearCapture
	if not (old and old.scanT == C.scanT and C.partial and old.rows > C.rows) then S.gearCapture = C end
	G.cap = nil
	G.state = "scanning"
end
-- step 2: rate the exact auctions that were read (or saved from this same scan before a /reload)
function UI.gearVariantStart(G)
	local C, sv = S.gearCapture, DB.gearVar
	if not (C and C.scanT == G.scanT) then C = nil end
	if type(sv) == "table" and sv.scanT == G.scanT and type(sv.list) == "table" and (not C or (C.partial and not sv.partial)) then
		C = { scanT = sv.scanT, items = {}, rows = sv.rows or 0, secs = sv.secs, total = sv.total, cached = sv.cached or 0, filtered = sv.filtered or 0, saved = true, partial = sv.partial }
		for i, v in ipairs(sv.list) do C.items[i] = { id = v.id, slot = v.slot, link = v.link, price = v.price } end
	end
	if not C then return false end
	local q = {}
	for _, v in pairs(C.items) do q[#q + 1] = v end
	G.state, G.cap, G.queue, G.repI, G.repN, G.later, G.vround = "variants", C, q, 0, #q, {}, 0
	G.timing = { rows = C.rows, total = C.total, cached = C.cached, filtered = C.filtered, saved = C.saved, partial = C.partial, rated = 0, keys = #q, frames = 0, ratedMs = 0, t0 = now() }
	return true
end
function UI.gearFinish(G)
	G.queue, G.later, G.cap = nil, nil, nil
	G.state, G.doneAt = "done", now()
	pcall(UI.gearMergeSeen)
	pcall(UI.gearSnapshot)
end
function UI.gearVariantStep(n)
	local G = S.gear
	local FLB = rawget(_G, "ForeverLevelingBiS_API")
	if not FLB then return UI.gearFinish(G) end
	if G.vwait then if now() < G.vwait then return end; G.vwait = nil end
	local clockMs = rawget(_G, "debugprofilestop")
	local T, C = G.timing, G.cap
	T.frames = T.frames + 1
	local started, done = clockMs and clockMs(), 0
	while done < (clockMs and UI.VARIANT_MAX or n) do
		if started and done % 4 == 0 and clockMs() - started > UI.VARIANT_BUDGET_MS then break end
		done = done + 1
		G.repI = G.repI + 1
		local v = G.queue[G.repI]
		if not v then
			if #G.later > 0 and G.vround < 15 then                 -- "still loading" is not "no better": tried again
				G.queue, G.later, G.repI, G.vround, G.vwait = G.later, {}, 0, G.vround + 1, now() + 1
				G.repN = #G.queue
				return
			end
			T.unloaded = #G.later
			T.secs = (C.secs or 0) + (C.saved and 0 or now() - T.t0)
			-- kept across /reload and the 15-minute scan cooldown: the game drops its auction list on reload, so without this the work is lost
			if not C.saved then pcall(function()
				local keep = {}
				for slot, list in pairs(G.cands) do
					local sorted = {}
					for _, c in ipairs(list) do if c.link then sorted[#sorted + 1] = c end end
					table.sort(sorted, function(a, c) if a.gain ~= c.gain then return a.gain > c.gain end return a.price < c.price end)
					for i = 1, min(80, #sorted) do local c = sorted[i]; keep[#keep + 1] = { slot = slot, id = c.id, link = c.link, gain = c.gain, price = c.price } end
				end
				DB.gearVar = { scanT = G.scanT, rows = T.rows, total = T.total, secs = T.secs, rated = T.rated, cached = T.cached, filtered = T.filtered, partial = T.partial, list = keep }
			end) end
			UI.gearFinish(G)
			pcall(function() WoWFeedCoach.event("ah_gear_timing", { scan_t = G.scanT, rows = T.rows, total = T.total, partial = T.partial and true or false, saved = T.saved and true or false, keys = T.keys, rated = T.rated,
				cached = T.cached, filtered = T.filtered, unloaded = T.unloaded, frames = T.frames, secs = floor(T.secs * 100 + 0.5) / 100, rate_ms = floor(T.ratedMs * 10 + 0.5) / 10 }) end)
			return
		end
		local t1 = clockMs and clockMs()
		local ok, gain, loading = pcall(FLB.GetGain, v.link)
		if t1 then T.ratedMs = T.ratedMs + (clockMs() - t1) end
		if ok and loading then
			G.later[#G.later + 1] = v
			if G.vround == 0 and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, v.id) end
		else
			T.rated = T.rated + 1
			gain = ok and plainNum(gain) or nil
			if gain and gain > 0 and UI.gearLevelOk(v.link) then
				G.rated = G.rated + 1
				G.variants = (G.variants or 0) + 1
				local list = G.cands[v.slot]; if not list then list = {}; G.cands[v.slot] = list end
				local c = { id = v.id, link = v.link, gain = gain, price = v.price }
				list[#list + 1] = c
				local cur = G.best[v.slot]
				if not cur or gain > cur.gain or (gain == cur.gain and c.price < cur.price) then G.best[v.slot] = c end
			end
		end
	end
end
function UI.gearScanStep(n)
	local G = S.gear
	if G.state == "reading" then return UI.gearReadStep(n * 4) end
	if G.state == "variants" then return UI.gearVariantStep(n * 4) end
	if G.state ~= "scanning" then return end
	if G.wait and now() < G.wait then return end
	local FLB = rawget(_G, "ForeverLevelingBiS_API")
	local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	if not (FLB and instant) then G.state = "noflb"; return end
	for _ = 1, n do
		G.i = G.i + 1
		local id = G.ids[G.i]
		if not id then
			-- Item data the game has not loaded yet cannot be rated (Forever Leveling BiS answers "still loading"). The old rule gave up after
			-- three tries, about 5 seconds, and dropped everything still unloaded, so a scan of thousands of items was rated on the few the client
			-- already knew: only a handful of slots ever showed an upgrade. Now each one is asked for from the game and tried again for as
			-- long as the number still loading keeps falling (12 rounds, 2 s apart, more while it keeps falling, at most 30), and what is left is reported.
			local left = #G.pending
			if left > 0 and (G.retries or 0) < 30 and (G.retries or 0) < 12 + (G.progressRounds or 0) then
				if G.lastLeft and left < G.lastLeft then G.progressRounds = (G.progressRounds or 0) + 2 end
				G.lastLeft = left
				if C_Item and C_Item.RequestLoadItemDataByID then
					G.asked = G.asked or {}
					for _, pid in ipairs(G.pending) do if not G.asked[pid] then G.asked[pid] = true; pcall(C_Item.RequestLoadItemDataByID, pid) end end
				end
				G.ids, G.pending, G.i, G.retries, G.wait = G.pending, {}, 0, (G.retries or 0) + 1, now() + 2
				G.total, G.round = #G.ids, G.retries
				return
			end
			G.unloaded = left
			if C_Item and C_Item.RequestLoadItemDataByID then for _, b in pairs(G.best) do pcall(C_Item.RequestLoadItemDataByID, b.id) end end
			if UI.gearVariantStart(G) then return end
			UI.gearFinish(G)
			return
		end
		local ok, _, _, _, equipLoc, _, classID = pcall(instant, id)
		local slot = ok and GEAR_SLOT[equipLoc or ""]
		if slot and (classID == 4 or classID == 2) then
			local okg, gain, loading = pcall(FLB.GetGain, "item:" .. id)
			if okg and loading then
				G.pending[#G.pending + 1] = id
			else
				if okg and plainNum(gain) then       -- what was checked in each slot, also what was no better (shown, so a quiet slot can be trusted)
					G.slotN = G.slotN or {}; G.slotN[slot] = (G.slotN[slot] or 0) + 1
				end
			end
			if okg and not loading and plainNum(gain) and gain > 0 and UI.gearLevelOk(id) then
				G.rated = G.rated + 1
				local price = plainNum(G.prices[id] and G.prices[id].minUnit) or 0
				-- every upgrade is kept, not only the biggest: a cheaper, smaller one is often the one worth buying
				G.cands = G.cands or {}
				local c, list = { id = id, gain = gain, price = price }, G.cands[slot]
				if not list then list = {}; G.cands[slot] = list end
				list[#list + 1] = c
				local cur = G.best[slot]
				if not cur or gain > cur.gain then G.best[slot] = c end
			end
		end
	end
end
-- Something the ratings depend on changed (gear worn, spec or weights, a new scan, new prices): rate again, shortly, once.
function UI.gearInvalidate(why)
	-- Re-rating on every change of gear, gold or prices made the panel jump while he was reading it. The rating is made when he opens the
	-- auction house and at once when a new scan arrives (the game allows one every 15 minutes); anything else only marks it stale: /wfui gear rate to refresh.
	if why ~= "scan" and why ~= "open" and why ~= "manual" then S.gearStale = why; return end
	S.gearDirtyAt, S.gearWhy = now(), why
end
-- every finished rating is kept (the best and two alternatives per slot), also across /reload, so he can read the previous one later
function UI.gearSnapshot()
	local G = S.gear
	if not (G and G.state == "done") then return end
	local snap = { scanT = G.scanT, at = (rawget(_G, "time") and time() or 0), money = plainNum(call(GetMoney)) or 0, slots = {} }
	for slot, b in pairs(G.best or {}) do
		local e = { best = { id = b.id, link = b.link, gain = b.gain, price = b.price }, alts = {} }
		local list = {}
		for _, c in ipairs((G.cands and G.cands[slot]) or {}) do if (c.link or c.id) ~= (b.link or b.id) then list[#list + 1] = c end end
		table.sort(list, function(a, c) if a.gain ~= c.gain then return a.gain > c.gain end return a.price < c.price end)
		for i = 1, min(3, #list) do e.alts[i] = { id = list[i].id, link = list[i].link, gain = list[i].gain, price = list[i].price } end
		snap.slots[slot] = e
	end
	local T = G.timing
	if T and T.secs then snap.scan = { rows = T.rows, secs = T.secs, rated = T.rated, cached = T.cached, filtered = T.filtered } end
	DB.gearHist = DB.gearHist or {}
	table.insert(DB.gearHist, 1, snap)
	while #DB.gearHist > 6 do table.remove(DB.gearHist) end
	S.gearView, S.gearStale = nil, nil
end
function UI.gearView(arg)
	arg = (arg or ""):lower()
	local h = DB.gearHist or {}
	if arg == "rate" then S.gearForce = true; UI.gearInvalidate("manual"); UI.mentorSay("rating the auction house again"); return end
	if arg == "latest" then S.gearView = nil
	elseif arg == "previous" or arg == "old" or arg == "history" then S.gearView = (#h >= 2) and 2 or nil
	elseif S.gearView then S.gearView = nil
	else S.gearView = (#h >= 2) and 2 or nil end
	UI.mentorSay(S.gearView and ("auction gear: showing the previous rating (" .. #h .. " kept). /wfui gear latest to go back.") or ("auction gear: showing the latest rating." .. (#h >= 2 and " /wfui gear previous for the one before." or "")))
	pcall(UI.refreshBuiltin)
end
function UI.gearTick()
	if not (S.winOpen and S.winOpen.auction) then return end
	local G = S.gear
	local scan = UI.gearScan()
	local newest = scan and plainNum(scan.time)
	-- a scan that is not the one on screen is rated at once: also the very first one, and one that lands while the old one is being rated
	if newest and G.state ~= "noflb" and newest ~= G.scanT and not S.gearDirtyAt then UI.gearInvalidate("scan") end
	if S.gearAfterBusy and not UI.gearBusy() then S.gearAfterBusy = nil; if not S.gearDirtyAt then UI.gearInvalidate("scan") end end
	if S.gearDirtyAt and now() - S.gearDirtyAt >= 1.5 then
		S.gearDirtyAt = nil
		S.gearForce = true
		local ok, err = pcall(UI.gearScanStart)
		if not ok then lerr("gear rating: " .. tostring(err)) end
		pcall(UI.refreshBuiltin)
	end
end
-- reading and rating the exact auctions: a few ms at a time, up to 60 times a second, so the list is read before he can close the auction house
do
	local f, acc = CreateFrame("Frame"), 0
	f:SetScript("OnUpdate", function(_, dt)
		acc = acc + dt
		if acc < 0.015 then return end                         -- at most about 60 times a second, whatever the frame rate
		acc = 0
		local st = S.gear.state
		if st ~= "reading" and st ~= "variants" then return end
		if not (S.winOpen and S.winOpen.auction) and truthy(call(InCombatLockdown)) then return end
		local ok, err = pcall(UI.gearScanStep, 60)
		if not ok then lerr("gear rating: " .. tostring(err)); UI.gearFinish(S.gear) end
		if S.gear.state ~= st then pcall(UI.refreshBuiltin) end
	end)
end
-- Auctionator's price replaces the scan's only when it is certainly newer. Auctionator knows the day of its price, not the hour, so a
-- price from the day of the scan could be from hours before it.
local function livePrice(id, fallback, scanT)
	local v1 = Auctionator and Auctionator.API and Auctionator.API.v1
	if v1 and v1.GetAuctionPriceByItemID and v1.GetAuctionAgeByItemID and scanT then
		local okA, age = pcall(v1.GetAuctionAgeByItemID, "WoWFeed", id)
		age = okA and plainNum(age) or nil
		if not age or time() - scanT <= (age + 1) * 86400 then return fallback end
		local ok, p = pcall(v1.GetAuctionPriceByItemID, "WoWFeed", id)
		p = ok and plainNum(p) or nil
		if p and p > 0 then return p end
	end
	return fallback
end
-- Forever Leveling BiS's GetGain is score points (the green number on its tooltip), not a percent. The window turns it into a
-- percent of his whole worn gear's score, so a gain means the same thing at level 20 and at 60 (points grow with the gear).
-- (kept on UI, not as file locals: this file is at Lua 5.1's limit of 200 locals in one chunk)
UI.GEAR_WORN = { 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }
UI.GEAR_NOMINAL_TOTAL = 220         -- used only while the worn gear cannot be scored yet (a level 37 caster's total)
function UI.gearTotal()
	local F = rawget(_G, "ForeverLevelingBiS_API")
	if not (type(F) == "table" and F.ScoreItem) then return nil end
	local sum = 0
	for _, slot in ipairs(UI.GEAR_WORN) do
		local ok, link = pcall(GetInventoryItemLink, "player", slot)
		if ok and type(link) == "string" then
			local okS, sc = pcall(F.ScoreItem, link, slot == 17)
			sc = okS and plainNum(sc) or nil
			if sc and sc > 0 then sum = sum + sc end
		end
	end
	return sum > 0 and sum or nil
end
function UI.gearPct(points, total) return (plainNum(points) or 0) * 100 / ((total and total > 0) and total or UI.GEAR_NOMINAL_TOTAL) end
function UI.gearPctText(pct, points)
	return strfmt(pct < 10 and "+%.1f%% (+%d)" or "+%d%% (+%d)", pct < 10 and pct or floor(pct + 0.5), floor((plainNum(points) or 0) + 0.5))
end
function UI.gearWindow(open)
	if open then
		S.gearView = nil
		local G, scan = S.gear, UI.gearScan()
		local going = (G.state == "scanning" or G.state == "variants") and scan and scan.time == G.scanT
		if not going then S.gearForce = true; pcall(UI.gearScanStart) end      -- one already being made from the newest scan just goes on
	end
	pcall(UI.refreshBuiltin)
end
-- The verdict for one upgrade, from two numbers: the gain as a percent of his whole gear's score (UI.gearPct) and the price as a
-- share of his gold. Leveling gear is replaced within a few levels, so no single item should take most of the purse.
--   BUY         a real gain for small money:  gain >= 2% and price <= 10% of gold, or gain >= 4% and price <= 25%
--   CHEAP WIN   a gain of 1% or more for pocket change (price <= 3% of gold)
--   WORTH IT    1.5% or more for 15% of gold or less
--   BIG, PRICEY gain >= 4% but it takes 25% to 60% of his gold: his call
--   TOO DEAR    price above 60% of his gold (or more than he has)
--   SKIP        gain under 1%, or a small gain that is not cheap
function UI.gearVerdict(pct, price, money)
	local share = (money and money > 0) and (price / money) or 99
	if share > 0.6 then return "TOO DEAR", "#ff5a36" end
	if (pct >= 2 and share <= 0.10) or (pct >= 4 and share <= 0.25) then return "BUY", "#5bd37a" end
	if pct >= 1 and share <= 0.03 then return "CHEAP WIN", "#5bd37a" end
	if pct >= 1.5 and share <= 0.15 then return "WORTH IT", "#9be36a" end
	if pct >= 4 then return "BIG, PRICEY", "#f5c518" end
	return "SKIP", "#8a8a8a"
end
local QUALITY_HEX = { [0] = "#9d9d9d", [1] = "#ffffff", [2] = "#1eff00", [3] = "#0070dd", [4] = "#a335ee", [5] = "#ff8000" }
local function itemLabel(id, link)
	local ok, name, _, quality = pcall((C_Item and C_Item.GetItemInfo) or GetItemInfo, link or id)
	if link and not (ok and plainStr(name)) then                 -- the link's own text carries the full name
		local nm = link:match("%[(.-)%]")
		if nm then return strfmt("[c=%s]%s[/c]", "#1eff00", nm) end
	end
	name = ok and plainStr(name) or nil
	if not name and C_Item and C_Item.GetItemNameByID then            -- a second source: the name alone is often known before the full record
		local ok2, n2 = pcall(C_Item.GetItemNameByID, id)
		name = ok2 and plainStr(n2) or nil
	end
	if not name then
		if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
		return nil
	end
	return strfmt("[c=%s]%s[/c]", QUALITY_HEX[plainNum(quality) or 1] or "#ffffff", name)
end
local function buildAhGear()
	if not (S.winOpen and S.winOpen.auction) then return nil end
	local live = S.gear
	local G, state = live, live.state
	local hist = DB.gearHist or {}
	local kids = {}
	local function add(c) kids[#kids + 1] = c end
	-- what is on screen: the live rating when it is finished; an earlier one when he asked for it, or while the new one is still being made
	local showSnap, note
	local busy = (state == "scanning" or state == "variants" or state == "reading" or state == "idle")
	-- which scan the prices come from, how old it is, and whether a newer one is running or did not finish
	local scan, key = UI.gearScan()
	local function ago(t)
		local m = max(0, floor((time() - t) / 60))
		return m < 1 and "just now" or m < 60 and strfmt("%d min ago", m) or m < 1440 and strfmt("%d h ago", floor(m / 60)) or strfmt("%d days ago", floor(m / 1440))
	end
	if UI.gearBusy() then
		add({ type = "text", size = 11, text = "[c=#f5c518]Crafter's Journal is scanning now.[/c] Keep the auction house open: the new prices are rated by themselves when it finishes." })
	elseif scan then
		local cj = rawget(_G, "CraftersJournalDB")
		local fail = key and type(cj.lastScanFail) == "table" and cj.lastScanFail[key]
		if type(fail) == "table" and (plainNum(fail.time) or 0) > scan.time then
			add({ type = "text", size = 11, text = strfmt("[c=#ff5a36]Your last scan (%s) did not finish[/c], so these are the prices of the one before it.", ago(fail.time)) })
		end
	end
	if scan and not S.gearView then
		local okD, at = pcall(function() return date("%H:%M", scan.time) end)
		local old = time() - scan.time > 6 * 3600
		add({ type = "text", size = 11, text = strfmt("[c=%s]Prices: your scan of %s (%s)[/c]%s", old and "#f5c518" or "#5bd37a", okD and at or "now", ago(scan.time), live.scanT == scan.time and "" or ", being loaded") })
	end
	if S.gearView and hist[S.gearView] then showSnap = hist[S.gearView]
	elseif busy and hist[1] then showSnap = hist[1]; note = "The new rating is being made (above); this one is the previous." end
	-- a working line that always says what the rating is doing right now, with a bar, how long it has run and a moving dot
	if busy then
		local dots = string.rep(".", 1 + floor(now() * 2) % 3)
		local done, total, what
		if state == "scanning" and (live.round or 0) > 0 then done, total, what = min(live.i or 0, live.total or 0), live.total or 0, "items the game is still loading (round " .. live.round .. ")"
		elseif state == "scanning" then done, total, what = min(live.i or 0, live.total or 0), live.total or 0, "items of the scan"
		elseif state == "reading" then done, total, what = min(live.repI or 0, live.repN or 0), live.repN or 0, "auctions read. Keep the auction house open"
		elseif state == "variants" then done, total, what = min(live.repI or 0, live.repN or 0), live.repN or 0, "random-stat items"
		end
		local el = live.startAt and floor(now() - live.startAt) or nil
		if what and total > 0 then
			add({ type = "text", size = 11, text = strfmt("[c=#f5c518]%s%s[/c] %d of %d %s (%d%%)%s", state == "reading" and "READING" or state == "variants" and "STEP 2 OF 2" or "STEP 1 OF 2", dots, done, total, what, floor(100 * done / total), el and (", " .. el .. " s") or "") })
			if state == "scanning" and (live.round or 0) == 0 then
				add({ type = "text", size = 10, muted = true, text = strfmt("Step 1: each different item once, at its cheapest auction. Step 2: every single auction, for the random-stat ones (of the Owl and so on).") })
			end
			add({ type = "meter", height = 5, value = done / total, color = "#f5c518" })
		else
			add({ type = "text", size = 11, text = "[c=#f5c518]STARTING" .. dots .. "[/c] reading the auction scan" })
		end
	elseif state == "done" and live.doneAt and not S.gearView then
		local T = live.timing
		add({ type = "text", size = 10, text = strfmt("[c=#5bd37a]RATED[/c] %d s ago%s", floor(now() - live.doneAt), (T and T.secs) and strfmt(" (took %.1f s, %d auctions)", T.secs, T.rows or 0) or "") , muted = true })
	end
	if showSnap then
		local best, cands = {}, {}
		for slot, e in pairs(showSnap.slots or {}) do best[slot] = e.best; cands[slot] = e.alts end
		G = { best = best, cands = cands, needNames = false, variants = 0, browsed = 0 }
		state = "done"
		local ago = (rawget(_G, "time") and showSnap.at and showSnap.at > 0) and floor((time() - showSnap.at) / 60) or nil
		add({ type = "text", size = 10, muted = true, text = (S.gearView and "Earlier rating" or "Last rating") .. (ago and strfmt(" from %d min ago", ago) or "") .. (note and (". " .. note) or ". /wfui gear latest for the newest.") })
	elseif state == "done" and #hist >= 2 then
		add({ type = "text", size = 10, muted = true, text = "/wfui gear previous shows the rating before this one." })
	end
	if state == "done" and S.gearStale and not showSnap then
		add({ type = "text", size = 10, muted = true, text = "Gear, gold or prices changed since this rating. /wfui gear rate to refresh it." })
	end
	G.needNames = false
	if state == "noflb" then
		add({ type = "text", text = "Forever Leveling BiS is not loaded, so items cannot be rated.", muted = true })
	elseif state == "noscan" then
		add({ type = "text", text = "No auction scan yet. Type /cj scan and keep this window open." })
	elseif state == "reading" then
		add({ type = "text", text = "Reading the auctions of your scan...", muted = true })
	elseif state == "scanning" then
		add({ type = "text", text = strfmt("Rating the scan: %d of %d items...", min(G.i, G.total), G.total), muted = true })
	elseif state == "variants" then
		add({ type = "text", text = strfmt("Rating random-stat items: %d of %d...", min(G.repI or 0, G.repN or 0), G.repN or 0), muted = true })
	else
		local money = plainNum(call(GetMoney)) or 0
		local pricesT = showSnap and (showSnap.scanT or showSnap.at) or live.scanT
		local total = UI.gearTotal()
		local function pct(g) return UI.gearPct(g, total) end
		local buyN, buyCost, none = 0, 0, {}
		local deals = {}                                       -- what the Buy all button walks through, in this order
		S.gearBought = S.gearBought or {}
		for _, slot in ipairs(GEAR_ORDER) do
			local b = G.best[slot]
			if b and not b.link and not b.seen then b.price = livePrice(b.id, b.price, pricesT) end   -- Auctionator's newest price (by base item: not for an exact random-stat link)
			if b and pct(b.gain) >= 0.5 then
				local verdict, hex = UI.gearVerdict(pct(b.gain), b.price, money)
				local label = itemLabel(b.id, b.link)
				if not label then G.needNames = true; label = "loading..." end
				local GOOD = { BUY = 3, ["CHEAP WIN"] = 2, ["WORTH IT"] = 1 }
				local bought = S.gearBought[b.link or b.id]
				if GOOD[verdict] then buyN = buyN + 1; buyCost = buyCost + b.price; if not bought then deals[#deals + 1] = { id = b.id, link = b.link, gain = b.gain, price = b.price, slot = slot } end end
				add({ type = "text", size = 11, text = strfmt("[c=%s]%s[/c]  %s: %s  %s  %s%s", hex, verdict, slot, label, UI.gearPctText(pct(b.gain), b.gain), coin(b.price), bought and "  [c=#5bd37a]bought[/c]" or "") })
				-- the best one is not a buy: the biggest upgrade for this slot that IS (any quality), so a cheap green is not missed
				if not GOOD[verdict] then
					local alt, altV, altHex
					for _, c in ipairs((G.cands and G.cands[slot]) or {}) do
						if c ~= b and (c.link or c.id) ~= (b.link or b.id) and pct(c.gain) >= 1 then
							local cv, ch = UI.gearVerdict(pct(c.gain), c.price, money)
							if GOOD[cv] and (not alt or c.gain > alt.gain or (c.gain == alt.gain and c.price < alt.price)) then alt, altV, altHex = c, cv, ch end
						end
					end
					if alt then
						if not alt.link and not alt.seen then alt.price = livePrice(alt.id, alt.price, pricesT) end
						altV, altHex = UI.gearVerdict(pct(alt.gain), alt.price, money)
						if GOOD[altV] then
							local al = itemLabel(alt.id, alt.link)
							if not al then G.needNames = true; al = "loading..." end
							buyN = buyN + 1; buyCost = buyCost + alt.price
							local altBought = S.gearBought[alt.link or alt.id]
							if not altBought then deals[#deals + 1] = { id = alt.id, link = alt.link, gain = alt.gain, price = alt.price, slot = slot } end
							add({ type = "text", size = 11, indent = 10, text = strfmt("[c=%s]%s[/c]  instead: %s  %s  %s%s", altHex, altV, al, UI.gearPctText(pct(alt.gain), alt.gain), coin(alt.price), altBought and "  [c=#5bd37a]bought[/c]" or "") })
						end
					end
				end
			else
				none[#none + 1] = slot
			end
		end
		if #none > 0 then add({ type = "text", size = 11, muted = true, text = "None: " .. tconcat(none, ", ") }) end
		if live.slotN and not showSnap then   -- how many items were really checked per slot: a quiet slot is a checked slot, not a missed one
			local parts = {}
			for _, slot in ipairs(GEAR_ORDER) do if live.slotN[slot] then parts[#parts + 1] = slot .. " " .. live.slotN[slot] end end
			if #parts > 0 then add({ type = "text", size = 10, muted = true, text = "Items checked: " .. tconcat(parts, ", ") .. "." }) end
		end
		if (live.unloaded or 0) > 0 and not showSnap then
			add({ type = "text", size = 10, text = strfmt("[c=#f5c518]%d items were still not loaded by the game and could not be rated.[/c] /wfui gear rate tries again once they have loaded.", live.unloaded) })
		end
		add({ type = "divider" })
		if buyN > 0 then
			add({ type = "text", size = 11, text = strfmt("[c=#5bd37a]Buy list: %d item%s for %s[/c] (%d%% of your gold).", buyN, buyN == 1 and "" or "s", coin(buyCost), floor(buyCost / max(money, 1) * 100 + 0.5)) })
		end
		S.gearDeals, S.gearDealsMoney = deals, money
		if #deals > 0 or (S.gearBuy and S.gearBuy.state ~= "idle") then
			add({ type = "ahbuy" })
		end
		if buyN == 0 then
			add({ type = "text", size = 11, muted = true, text = "Nothing here is worth buying right now." })
		end
		local T = (not showSnap) and G.timing or (showSnap and showSnap.scan)
		if not showSnap and live.baseN then
			add({ type = "text", size = 10, muted = true, text = strfmt("Step 1: %d different items rated, each at its cheapest auction%s.", live.baseN, (live.nrep and live.nrep > 0) and strfmt(" (together they are %d auctions)", live.nrep) or "") })
		end
		if T and T.secs then
			add({ type = "text", size = 10, muted = true, text = strfmt("Step 2, random-stat: %d auctions read%s in %.1f s (%d different exact items rated, %d repeats skipped, %d too dear to bother).", T.rows, T.saved and " (saved from the scan)" or "", T.secs, T.rated, T.cached, T.filtered) })
			if T.partial then add({ type = "text", size = 10, text = strfmt("[c=#f5c518]Only %d of %d auctions were read before the list was gone[/c], so random-stat items may be missing.", T.rows or 0, T.total or 0) }) end
			if (T.unloaded or 0) > 0 then add({ type = "text", size = 10, text = strfmt("[c=#f5c518]%d random-stat items never loaded and are not rated.[/c]", T.unloaded) }) end
		elseif not showSnap and live.baseN then
			local why = live.noList == "busy" and "a scan is running; they are rated when it finishes" or live.noList == "other" and "the game's auction list is not the one this scan was made from"
				or "the game no longer holds this scan's auctions (a /reload or closing the auction house clears them)"
			add({ type = "text", size = 10, text = "[c=#f5c518]Step 2, random-stat, did not run: " .. why .. ".[/c] The next /cj scan brings them: keep the auction house open until READING is done." })
		end
		local okT, clock = pcall(function() return date("%H:%M") end)
		add({ type = "text", size = 10, muted = true, text = strfmt("Updated %s. It rates when you open the auction house and after a new scan; /wfui gear rate rates now. Gold changes only change the verdicts.", okT and clock or "now") })
		add({ type = "text", size = 10, muted = true, text = total and strfmt("Gains are a share of your whole gear's score (%d points in Forever Leveling BiS), with the points in brackets. Its tooltip's %% compares only with the one item replaced, so it reads higher.", floor(total + 0.5))
			or strfmt("[c=#f5c518]Your worn gear could not be scored yet, so the %% assumes a gear score of %d.[/c]", UI.GEAR_NOMINAL_TOTAL) })
		add({ type = "text", size = 10, muted = true, text = "BUY: 2% or more for under a tenth of your gold, or 4% for under a quarter. CHEAP WIN: 1% or more for pocket change (3% of your gold). WORTH IT: 1.5% or more for under 15%. When the best item for a slot is not a buy, the line under it is the biggest upgrade that is. BIG, PRICEY: 4% or more but a quarter or more of your gold. TOO DEAR: over 60% of your gold. " ..
			(((G.variants or 0) + (G.browsed or 0)) > 0 and strfmt("Random-stat items (of the Owl and so on): %d rated from this visit's scan, %d from what you browsed.", G.variants or 0, G.browsed or 0)
				or "Random-stat items (of the Owl and so on) are rated from exact auctions: run the Crafter's Journal scan this visit, or search or browse for an item, and they join this list.") })
	end
	live.needNames = G.needNames
	return { id = "sys-ahgear", title = "Gear upgrades at the auction house", anchor = "TOP", x = 400, y = -110, w = 320, fontSize = 11, bgAlpha = 0.7, accent = "#5bd37a", pin = true,
		visibility = { window = "auction" }, children = kids }
end
UI.registerBuiltin({ id = "sys-ahgear", key = "ahgear", hide = "hideAhGear", build = buildAhGear })
---------------------------------------------------------------- Buy all: the deals in the auction gear window, one click each
-- The game lets an addon buy an auction only inside the player's own click (PlaceBid needs a hardware event), so one click can
-- buy one auction. Buy all walks the list for him: it finds the next deal's live auction by itself (a search by name, then the
-- item's auctions), and the button then reads "CLICK: buy <item> <price>". Each found auction is rated again before it is
-- offered: Forever Leveling BiS gain, and the price against the gold he had when he pressed Buy all. Only a BUY, CHEAP WIN or
-- WORTH IT he can pay for is offered; anything gone, dearer or weaker is skipped with a line in chat. Right-click stops.
do
	local GOOD = { BUY = true, ["CHEAP WIN"] = true, ["WORTH IT"] = true }
	S.gearBuy = { state = "idle" }
	local function sorts()
		local po = (Enum and Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price) or 0
		return { { sortOrder = po, reverseSort = false } }
	end
	local function nameOf(id, link)
		local ok, n = pcall((C_Item and C_Item.GetItemInfo) or GetItemInfo, id)
		n = ok and plainStr(n) or nil
		if not n and C_Item and C_Item.GetItemNameByID then local ok2, n2 = pcall(C_Item.GetItemNameByID, id); n = ok2 and plainStr(n2) or nil end
		if not n and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
		return n
	end
	local function shown(d) return (d and (d.link and d.link:match("%[(.-)%]") or nameOf(d.id))) or ("item " .. tostring(d and d.id)) end
	-- the random suffix a deal's link carries: a real link's 7th field, or the number a browse-built link ends with
	local function suffixOf(link)
		if not link then return nil end
		local body = link:match("item:[^|]+") or link
		local parts, n = {}, 0
		for f in (body .. ":"):gmatch("([^:]*):") do n = n + 1; parts[n] = f end
		local s = tonumber(parts[8] or "")
		if s and s ~= 0 then return math.abs(s) end
		s = tonumber(body:match(":1:(%-?%d+)$") or "")
		return s and math.abs(s) or nil
	end
	local function redraw() pcall(UI.refreshBuiltin) end
	function UI.gearBuyStop(why)
		local B = S.gearBuy
		if B.state ~= "idle" and why then UI.mentorSay(why) end
		S.gearBuy = { state = "idle" }
		redraw()
	end
	local function skip(why)
		local B = S.gearBuy
		B.skipped = (B.skipped or 0) + 1
		UI.mentorSay(strfmt("skipped %s: %s", shown(B.list[B.i]), why))
		UI.gearBuyNext()
	end
	-- sends the query the current step needs; waits (the pump retries) while the auction house is throttled or the name is not loaded
	local function send()
		local B, AH = S.gearBuy, C_AuctionHouse
		if not AH then return UI.gearBuyStop("the auction house is not available") end
		if AH.IsThrottledMessageSystemReady and not AH.IsThrottledMessageSystemReady() then B.waitSend = true; return end
		local d = B.list[B.i]
		if B.state == "browse" then
			local name = nameOf(d.id)
			if not name then B.waitSend = true; return end
			B.waitSend = nil
			local ok, err = pcall(AH.SendBrowseQuery, { searchString = name, sorts = sorts(), filters = {}, itemClassFilters = {} })
			if not ok then return skip("the search failed (" .. tostring(err):sub(1, 60) .. ")") end
		elseif B.state == "search" then
			B.waitSend = nil
			local ok, err = pcall(AH.SendSearchQuery, B.keys[B.ki], sorts(), true)
			if not ok then return skip("the search failed (" .. tostring(err):sub(1, 60) .. ")") end
		end
		B.sentAt, B.reAt = now(), nil
	end
	function UI.gearBuyNext()
		local B = S.gearBuy
		B.i = (B.i or 0) + 1
		B.cand, B.keys, B.ki, B.waitSend, B.reAt = nil, nil, nil, nil, nil
		if B.i > #B.list then
			B.state, B.doneAt = "done", now()
			UI.mentorSay(strfmt("Buy all finished: %d bought for %s, %d skipped. The items are in your mailbox.", B.bought or 0, coin(B.spent or 0), B.skipped or 0))
			redraw(); return
		end
		B.state = "browse"
		send(); redraw()
	end
	function UI.gearBuyStart()
		local deals = S.gearDeals or {}
		local list = {}
		for _, d in ipairs(deals) do if not (S.gearBought and S.gearBought[d.link or d.id]) then list[#list + 1] = d end end
		if #list == 0 then UI.mentorSay("nothing left to buy"); return end
		S.gearBuy = { state = "browse", list = list, i = 0, money = S.gearDealsMoney or plainNum(call(GetMoney)) or 0, total = UI.gearTotal(), bought = 0, spent = 0, skipped = 0 }
		UI.gearBuyNext()
	end
	-- the browse answer: every row of this item (each random suffix is its own row); the deal's own suffix is searched first
	local function onBrowse()
		local B, AH = S.gearBuy, C_AuctionHouse
		local d = B.list[B.i]
		local rows = AH.GetBrowseResults() or {}
		local want, first, rest = suffixOf(d.link), {}, {}
		for _, r in ipairs(rows) do
			local k = r.itemKey
			if k and plainNum(k.itemID) == d.id then
				local suf = math.abs(plainNum(k.itemSuffix) or 0)
				if want and suf == want then first[#first + 1] = k else rest[#rest + 1] = k end
			end
		end
		for _, k in ipairs(rest) do first[#first + 1] = k end
		if #first == 0 then return skip("not on the auction house any more") end
		B.keys, B.ki, B.state = first, 1, "search"
		send()
	end
	-- the item's auctions: the cheapest one that is still a deal (rated again, same or better stats) and that he can pay for
	local function onSearch(itemKey)
		local B, AH = S.gearBuy, C_AuctionHouse
		local d = B.list[B.i]
		local key = B.keys[B.ki]
		if type(itemKey) == "table" and plainNum(itemKey.itemID) ~= d.id then return end
		local FLB = rawget(_G, "ForeverLevelingBiS_API")
		local money = plainNum(call(GetMoney)) or 0
		local n = plainNum(AH.GetNumItemSearchResults(key)) or 0
		local best, cheapest, loading
		for i = 1, min(n, 100) do
			local r = AH.GetItemSearchResultInfo(key, i)
			local buy = type(r) == "table" and plainNum(r.buyoutAmount)
			if buy and buy > 0 and not r.containsOwnerItem and not r.containsAccountItem then
				local link = plainStr(r.itemLink)
				local gain = d.gain
				if link and FLB and FLB.GetGain then
					local ok, g, ld = pcall(FLB.GetGain, link)
					if ok and ld then loading = true end
					gain = ok and plainNum(g) or gain
				end
				if gain and gain >= d.gain - 0.5 then
					if not cheapest or buy < cheapest then cheapest = buy end
					local v = UI.gearVerdict(UI.gearPct(gain, B.total), buy, B.money)
					if GOOD[v] and buy <= money and (not best or buy < best.price or (buy == best.price and gain > best.gain)) then
						best = { auctionID = r.auctionID, price = buy, gain = gain, verdict = v, link = link }
					end
				end
			end
		end
		if best then B.cand, B.state = best, "ready"; redraw(); return end
		if loading and not B.reAt then B.reAt = now() + 0.6; return end      -- item records still arriving: look once more
		if B.ki < #B.keys then B.ki = B.ki + 1; send(); return end
		if cheapest then
			if cheapest > money then return skip(strfmt("cheapest is %s, more than your gold", coin(cheapest))) end
			return skip(strfmt("cheapest is now %s, no longer a deal", coin(cheapest)))
		end
		skip("already sold")
	end
	function UI.gearBuyClick(btn)
		local B = S.gearBuy
		if btn == "RightButton" then return UI.gearBuyStop("Buy all stopped") end
		if B.state == "idle" or B.state == "done" then return UI.gearBuyStart() end
		if B.state ~= "ready" or not B.cand then return end
		local d, c = B.list[B.i], B.cand
		if c.price > (plainNum(call(GetMoney)) or 0) then return skip("not enough gold left") end
		local ok, err = pcall(C_AuctionHouse.PlaceBid, c.auctionID, c.price)
		if not ok then return skip("the game refused the buy (" .. tostring(err):sub(1, 60) .. ")") end
		S.gearBought = S.gearBought or {}
		S.gearBought[d.link or d.id] = true
		B.bought, B.spent = (B.bought or 0) + 1, (B.spent or 0) + c.price
		-- PlaceBid only asks: the server can still refuse (sold a moment ago, outbid, no gold). Keep the claim open until the game
		-- confirms it, so a refused buy is taken back and the item is offered again on the next Buy all.
		S.gearBuyPending = S.gearBuyPending or {}
		S.gearBuyPending[#S.gearBuyPending + 1] = { auctionID = c.auctionID, key = d.link or d.id, price = c.price, what = c.link or shown(d), at = now(), B = B }
		UI.mentorSay(strfmt("bought %s for %s (%s)", c.link or shown(d), coin(c.price), UI.gearPctText(UI.gearPct(c.gain, B.total), c.gain)))
		UI.gearBuyNext()
	end
	-- the button's words and colour for each step
	function UI.gearBuyLabel()
		local B = S.gearBuy
		local deals = S.gearDeals or {}
		if B.state == "ready" and B.cand then
			return strfmt("CLICK: buy %s  %s  (%d of %d)", shown(B.list[B.i]), coin(B.cand.price), B.i, #B.list), 0.36, 0.83, 0.48, true
		elseif B.state == "browse" or B.state == "search" then
			return strfmt("finding %s... (%d of %d)  right-click stops", shown(B.list[B.i]), B.i, #B.list), 0.96, 0.77, 0.09, false
		end
		local total = 0
		for _, d in ipairs(deals) do total = total + (d.price or 0) end
		local head = (B.state == "done") and strfmt("Bought %d, skipped %d.  ", B.bought or 0, B.skipped or 0) or ""
		if #deals == 0 then return head .. "Nothing left to buy", 0.5, 0.5, 0.5, false end
		return strfmt("%sBUY ALL  %d deal%s  ~%s", head, #deals, #deals == 1 and "" or "s", coin(total)), 0.36, 0.83, 0.48, true
	end
	render.ahbuy = function(P, c, x, w, y)
		local size = (c.size or P.t.size) + 1
		local label, r, g, b, on = UI.gearBuyLabel()
		local fs = nextFS(P); setFont(fs, P, size); fs:SetJustifyH("CENTER"); fs:SetTextColor(1, 1, 1, 1)
		fs:SetPoint("TOPLEFT", P.body, "TOPLEFT", x + 4, -(y + 5))
		local th = measure(fs, w - 8, label, size)
		local h = th + 10
		local bg = nextTex(P, "BACKGROUND"); bg:SetColorTexture(r, g, b, on and 0.45 or 0.2)
		bg:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); bg:SetSize(w, h)
		local row = nextRow(P)
		row:SetPoint("TOPLEFT", P.body, "TOPLEFT", x, -y); row:SetSize(w, h); row:EnableMouse(true)
		pcall(row.RegisterForClicks, row, "LeftButtonUp", "RightButtonUp")
		row:SetScript("OnClick", function(_, btn) local ok, err = pcall(UI.gearBuyClick, btn); if not ok then UI.mentorSay("Buy all: " .. tostring(err):sub(1, 80)) end end)
		row:SetScript("OnEnter", function(self)
			if not GameTooltip then return end
			GameTooltip:SetOwner(self, "ANCHOR_TOP")
			GameTooltip:AddLine("Buy all deals")
			GameTooltip:AddLine("Buys the BUY, CHEAP WIN and WORTH IT items, one click per item (the game allows only one purchase per click).", 1, 1, 1, true)
			GameTooltip:AddLine("Each auction is checked again first: still a deal at its live price, and you can pay for it. Right-click stops.", 1, 1, 1, true)
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		return h + 4
	end
	-- the server's answer to a buy: confirmed (forget the claim) or refused (take the newest open claim back, say so)
	function UI.gearBuyResult(ok, auctionID, why)
		local P = S.gearBuyPending
		if not P or #P == 0 then return end
		local idx
		for i = #P, 1, -1 do if auctionID ~= nil and P[i].auctionID == auctionID then idx = i; break end end
		if not idx then
			if ok or now() - P[#P].at > 5 then return end       -- an error long after the last buy is not about it
			idx = #P
		end
		local p = table.remove(P, idx)
		if ok then return end
		local B = p.B or {}
		B.bought, B.spent = max(0, (B.bought or 1) - 1), max(0, (B.spent or p.price) - p.price)
		B.skipped = (B.skipped or 0) + 1
		if S.gearBought then S.gearBought[p.key] = nil end
		UI.mentorSay(strfmt("not bought: %s (%s). It stays on the list.", p.what, why or "the auction house refused it"))
		redraw()
	end
	local bf = CreateFrame("Frame")
	for _, ev in ipairs({ "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_UPDATED", "AUCTION_HOUSE_CLOSED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY",
		"AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR" }) do pcall(bf.RegisterEvent, bf, ev) end
	bf:SetScript("OnEvent", function(_, ev, a1)
		if ev == "AUCTION_HOUSE_PURCHASE_COMPLETED" then pcall(UI.gearBuyResult, true, plainNum(a1)); return end
		if ev == "AUCTION_HOUSE_SHOW_ERROR" then pcall(UI.gearBuyResult, false, nil, "error " .. tostring(plainNum(a1) or "?")); return end
		local B = S.gearBuy
		if B.state == "idle" or B.state == "done" then return end
		local ok, err = pcall(function()
			if ev == "AUCTION_HOUSE_CLOSED" then UI.gearBuyStop("Buy all stopped: the auction house closed")
			elseif ev == "AUCTION_HOUSE_THROTTLED_SYSTEM_READY" then if B.waitSend then send() end
			elseif ev == "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED" and B.state == "browse" and not B.waitSend then onBrowse()
			elseif ev == "ITEM_SEARCH_RESULTS_UPDATED" and B.state == "search" and not B.waitSend then onSearch(a1) end
		end)
		if not ok then UI.gearBuyStop("Buy all stopped: " .. tostring(err):sub(1, 80)) end
	end)
	-- the pump: retries a waiting query, looks again once item records arrive, and gives up on a step with no answer in 8 s
	local acc = 0
	bf:SetScript("OnUpdate", function(_, el)
		acc = acc + (el or 0)
		if acc < 0.25 then return end
		acc = 0
		local B = S.gearBuy
		if B.state ~= "browse" and B.state ~= "search" then return end
		local ok, err = pcall(function()
			if B.waitSend then send()
			elseif B.reAt and now() >= B.reAt then B.reAt = now() + 999; onSearch(nil)
			elseif B.sentAt and now() - B.sentAt > 8 then skip("the auction house did not answer") end
		end)
		if not ok then UI.gearBuyStop("Buy all stopped: " .. tostring(err):sub(1, 80)) end
	end)
end
-- the game says when an item's record has arrived: redraw at once so a name replaces "loading..."
local gearEv = CreateFrame("Frame")
for _, e in ipairs({ "GET_ITEM_INFO_RECEIVED", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_MONEY" }) do pcall(gearEv.RegisterEvent, gearEv, e) end
gearEv:SetScript("OnEvent", function(_, e)
	if e == "PLAYER_EQUIPMENT_CHANGED" then UI.gearInvalidate("gear")         -- what counts as an upgrade changed (Forever Leveling BiS also calls back on its own changes)
	elseif S.winOpen and S.winOpen.auction and (e == "PLAYER_MONEY" or (S.gear and S.gear.needNames)) then pcall(UI.refreshBuiltin) end   -- verdicts depend on his gold
end)

---------------------------------------------------------------- mouse button test: /wfui mouse
-- Tells him what WoW itself receives when he presses a mouse button (Button1 to Button31) and what that button is bound to,
-- so side and top buttons can be checked without the key bindings screen. Listening switches itself off after 2 minutes.
local mouseEv = CreateFrame("Frame")
pcall(mouseEv.RegisterEvent, mouseEv, "GLOBAL_MOUSE_DOWN")
local BIND_NAME = { Button1 = "BUTTON1", Button2 = "BUTTON2", Button3 = "BUTTON3" }
function UI.mouseReport(button)
	local name = tostring(button or "?")
	local key = BIND_NAME[name] or name:upper()
	local act
	pcall(function() act = GetBindingAction and GetBindingAction(key) end)
	if type(act) ~= "string" or act == "" then act = "nothing" end
	UI.mentorSay(strfmt("WoW received %s (binding key %s). It is bound to: %s.", name, key, act))
end
mouseEv:SetScript("OnEvent", function(_, e, button)
	if e == "GLOBAL_MOUSE_DOWN" and S.mouseTest and now() < S.mouseTest then
		pcall(UI.mouseReport, button)
	end
end)
function UI.mouseTest(on)
	S.mouseTest = on and (now() + 120) or nil
	UI.mentorSay(on and "mouse test on for 2 minutes: press the side or top buttons and I will say what WoW receives. /wfui mouse off to stop." or "mouse test off")
end

---------------------------------------------------------------- combo window (built in the game, instant)
-- Shows, as spell icons, what to press for the situation in front of him: the target (mob, elite, player by class), how many
-- enemies are on him or his demon, and what each of them should get (a Fear icon beside the second one, and so on). Out of combat
-- it reminds him of missing buffs, demon, Healthstone and shards. Display and advice only: nothing is cast or targeted for him.
local function knows(name)
	local ok, info = pcall(function() return (C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(name)) or (GetSpellInfo and GetSpellInfo(name)) end)
	return ok and info ~= nil
end
-- the name of the party member (or their pet) this unit is attacking, if any
function UI.partyTargetOf(u)
	for i = 1, 4 do
		for _, pu in ipairs({ "party" .. i, "partypet" .. i }) do
			if truthy(call(UnitExists, pu)) and truthy(call(UnitIsUnit, u .. "target", pu)) then
				local ok, nm = pcall(UnitName, pu)
				return (ok and plainStr(nm)) or "your party"
			end
		end
	end
	return nil
end
-- yes / no / nil when the game hides the answer (it does for many questions about enemies inside dungeons)
local function tri(v)
	if v == nil then return false end
	if issecretvalue and issecretvalue(v) then return nil end
	return v and true or false
end
-- One identity for an enemy whichever unit reaches him (target, nameplate7, party2target): his id when the game shows it, else the
-- nameplate frame he is drawn on (one frame, one enemy), else his name. Casts are remembered under it, so a DoT put on a mob
-- while it was the target is still shown on that mob's row after he targets something else.
function UI.unitKey(u)
	local okG, guid = pcall(UnitGUID, u)
	guid = okG and plainStr(guid) or nil
	if guid then return guid, true end
	local plate
	pcall(function() plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(u) end)
	if plate ~= nil and not (issecretvalue and issecretvalue(plate)) then return plate, false end
	if u:sub(1, 9) ~= "nameplate" then                          -- no frame through this name: look for the nameplate that is this same unit
		for i = 1, 40 do
			local np = "nameplate" .. i
			if truthy(call(UnitExists, np)) and truthy(call(UnitIsUnit, np, u)) then
				local p2
				pcall(function() p2 = C_NamePlate.GetNamePlateForUnit(np) end)
				if p2 ~= nil and not (issecretvalue and issecretvalue(p2)) then return p2, false end
				return np, false
			end
		end
	end
	local okN, nm = pcall(UnitName, u)
	return "n:" .. ((okN and plainStr(nm)) or u), false
end
local function unitInfo(u)
	if not truthy(call(UnitExists, u)) or truthy(call(UnitIsDead, u)) then return nil end
	local can = tri(call(UnitCanAttack, "player", u))
	if can == false then return nil end
	if can == nil then
		-- Hidden (dungeons hide it for everything but his own target). Then a nameplate, or what a party member, his demon or his
		-- target is attacking, counts as an enemy unless the game says outright that it is a friend or one of the party.
		local reach = u:sub(1, 9) == "nameplate" or u:find("target$") ~= nil
		if not reach or tri(call(UnitIsFriend, "player", u)) == true or tri(call(UnitInParty, u)) == true or tri(call(UnitIsUnit, u, "player")) == true or tri(call(UnitIsUnit, u, "pet")) == true then return nil end
	end
	local okN, nm = pcall(UnitName, u)
	local okC, _, classFile = pcall(UnitClass, u)
	local okK, kind = pcall(UnitClassification, u)
	local okT, ctype = pcall(UnitCreatureType, u)
	local okG, guid = pcall(UnitGUID, u)
	local isPlayer = truthy(call(UnitIsPlayer, u))
	local isPet = (not isPlayer) and truthy(call(UnitPlayerControlled, u))
	local npcClass = (not isPlayer) and okC and plainStr(classFile) or nil
	local castNow = plainStr((call(UnitCastingInfo, u))) or plainStr((call(UnitChannelInfo, u)))
	local castingNow = castNow ~= nil
	if not castNow and UI.castLive then local okL, on, _, _, trade = pcall(UI.castLive, u); castingNow = okL and on == true and not trade end      -- in a fight the name is hidden, the cast is not
	if castingNow and not isPlayer and okN and plainStr(nm) then       -- remembered by name: this one casts (a caster or a healer), also next time
		DB.mobKinds = DB.mobKinds or {}
		local k = DB.mobKinds[plainStr(nm)] or { c = 0 }
		if k.c < 50 then k.c = k.c + 1 end
		DB.mobKinds[plainStr(nm)] = k
	end
	-- the name a /targetexact needs: a player from another realm only answers to Name-Realm
	local tname
	if isPlayer and GetUnitName then local okF, fn = pcall(GetUnitName, u, true); tname = okF and plainStr(fn) or nil end
	return { unit = u, name = (okN and plainStr(nm)) or "Enemy", tname = tname, player = isPlayer, class = (isPlayer and okC and plainStr(classFile)) or nil, npcClass = npcClass,
		elite = okK and (kind == "elite" or kind == "rareelite" or kind == "worldboss") or false, humanoid = okT and plainStr(ctype) == "Humanoid" or false,
		demon = okT and plainStr(ctype) == "Demon" or nil, race = isPlayer and plainStr((select(2, pcall(function() return select(2, UnitRace(u)) end)))) or nil,
		realGuid = okG and plainStr(guid) or nil, guid = (UI.unitKey(u)), level = plainNum(call(UnitLevel, u)), playerPet = isPet or nil,
		casting = castNow, castingNow = castingNow or nil, onParty = UI.partyTargetOf(u),
		onMe = truthy(call(UnitIsUnit, u .. "target", "player")), onPet = truthy(call(UnitIsUnit, u .. "target", "pet")) }
end
-- What the game reveals about the enemy nameplates right now, in one line (y yes, n no, h hidden). Kept from the last group fight so
-- the mentor can read it from the feed without him typing anything.
function UI.comboDiag()
	local function w(v) local r = tri(v); return (r == nil) and "h" or (r and "y" or "n") end
	local parts, n = {}, 0
	for i = 1, 40 do
		local u = "nameplate" .. i
		if truthy(call(UnitExists, u)) then
			n = n + 1
			if #parts < 5 then
				local okn, nm = pcall(UnitName, u)
				local key, real = UI.unitKey(u)
				parts[#parts + 1] = ("%d:name=%s atk=%s friend=%s player=%s combat=%s tgt=%s dead=%s key=%s"):format(i, (okn and plainStr(nm)) and "y" or "h", w(call(UnitCanAttack, "player", u)), w(call(UnitIsFriend, "player", u)),
					w(call(UnitIsPlayer, u)), w(call(UnitAffectingCombat, u)), w(call(UnitExists, u .. "target")), w(call(UnitIsDead, u)), real and "id" or (type(key) == "string" and "name" or "plate"))
			end
		end
	end
	local listed = 0
	pcall(function() listed = #UI.comboThreats() end)
	local tk, treal = UI.unitKey("target")
	return ("plates=%d listed=%d party=%s instance=%s targetkey=%s p1target=%s | %s"):format(n, listed, w(call(UnitExists, "party1")), w((call(IsInInstance))), treal and "id" or (type(tk) == "string" and "name" or "plate"),
		w(call(UnitExists, "party1target")), table.concat(parts, " ; "))
end
-- enemies fighting him or his demon, the current target first; then every enemy player in view (nameplate, focus, mouseover) even
-- when nobody is fighting yet (idle = true), so the matchup is on screen before the first spell
-- The target's key can change form while it stays the same target: inside dungeons it is the name ("n:...") while its nameplate is
-- not shown (a pull from range), then the nameplate frame once it comes close. 29 Dec 2026: Bane of Agony cast at range on the
-- pull was filed under the name and the row, keyed by the frame a moment later, showed it as not on. Until the target changes,
-- whatever was filed under its old key moves to the new one.
S.dotStats = S.dotStats or { moved = 0, keptOnPlateLoss = 0, seenGone = 0, missed = 0 }
function UI.trackTargetKey(k)
	if k == nil then S.tgtKey = nil; return end
	local prev = S.tgtKey
	if prev ~= nil and prev ~= k then
		local from = S.myDots[prev]
		if from then
			local to = S.myDots[k] or {}
			for sp, e in pairs(from) do if not to[sp] or (to[sp].at or 0) < (e.at or 0) then to[sp] = e end end
			S.myDots[k], S.myDots[prev] = to, nil
			S.dotStats.moved = S.dotStats.moved + 1
		end
		if S.fightMembers and S.fightMembers[prev] then S.fightMembers[k] = S.fightMembers[prev]; S.fightMembers[prev] = nil end
	end
	S.tgtKey = k
end
function UI.comboThreats()
	local out, seen = {}, {}
	local t = unitInfo("target")
	pcall(UI.trackTargetKey, t and t.guid or nil)
	if t then pcall(UI.keyAlias, t.guid) end                   -- its id and its nameplate name the same enemy (rows away from the target use the plate)
	if t then t.isTarget = true; out[1] = t; if t.realGuid then seen[t.realGuid] = true end end
	local idle = {}
	-- The same enemy is reachable through several units (his nameplate, a party member's target, the target's target). Inside
	-- dungeons the game hides ids and names, so identity comes from the nameplate frame the unit resolves to: one frame, one enemy.
	-- A unit that cannot be identified at all (no id, no nameplate) is not listed, because it would repeat an enemy already shown.
	local byKey = {}
	local grouped = truthy(call(UnitExists, "party1"))
	local resolved = 0                                         -- party members whose target could be identified
	local function keyOf(info)
		if type(info.guid) ~= "string" or info.guid:sub(1, 2) ~= "n:" then return info.guid end       -- id or nameplate frame
		if info.unit:sub(1, 9) == "nameplate" and not info.unit:find("target", 1, true) then return info.unit end   -- every nameplate is one enemy
		return nil
	end
	if t then local k = keyOf(t); t.key = k; if k then byKey[k] = t end end
	local function look(u, by, member)                          -- by: the party member attacking this unit; member: he himself, not his pet
		local info = unitInfo(u)
		if not info then return end
		local k = keyOf(info)
		if not k then
			if t and truthy(call(UnitIsUnit, u, "target")) and by then t.partyOn = t.partyOn or by; if member then t.focus = (t.focus or 0) + 1; resolved = resolved + 1 end end
			return
		end
		if member then resolved = resolved + 1 end
		local known = byKey[k] or (S.keyAlias[k] ~= nil and byKey[S.keyAlias[k]]) or nil
		-- his target reached through its nameplate under another key (id vs plate): the same enemy, not a second row
		if not known and t and truthy(call(UnitIsUnit, u, "target")) then known = t; S.targetDupes = (S.targetDupes or 0) + 1 end
		if known then
			if by and not known.partyOn then known.partyOn = by end
			if member then known.focus = (known.focus or 0) + 1 end          -- how many party members are hitting this one
			return
		end
		if member then info.focus = 1 end
		byKey[k] = info; info.key = k
		-- in a group the game hides who a mob is attacking, so every enemy nameplate that is in combat belongs to the fight
		local inFight = info.onMe or info.onPet or info.onParty or by or (grouped and u:sub(1, 9) == "nameplate" and not info.player)
		-- solo, the same: inside dungeons the game also hides from him who a mob attacks, so while he is fighting, a hostile mob
		-- nameplate whose target is hidden belongs to his fight (28 Dec 2026: two mobs pulled in the Stockade showed as one)
		if not inFight and not grouped and u:sub(1, 9) == "nameplate" and not info.player and truthy(call(UnitAffectingCombat, "player")) then
			local whoHidden = tri(call(UnitIsUnit, u .. "target", "player")) == nil or tri(call(UnitIsUnit, u .. "target", "pet")) == nil
			if whoHidden then inFight = true end
		end
		-- is it fighting? When the game hides that, a mob that has a target is fighting; when that is hidden too, it is counted.
		local fighting = tri(call(UnitAffectingCombat, u))
		if fighting == nil then fighting = tri(call(UnitExists, u .. "target")); if fighting == nil then fighting = true end end
		-- Once in his fight, an enemy stays in it while it is alive and fighting, even when it stops pointing at him: Feared, Banished,
		-- Seduced, fleeing, or turned on his demon or someone else. An enemy carrying his DoT or Fear is in his fight too.
		-- (28 Dec 2026: before, a Feared mob had no target and dropped off the list until it came back.)
		if not inFight and truthy(call(UnitAffectingCombat, "player")) then
			local mine = S.myDots and S.myDots[k]
			if (S.fightMembers and S.fightMembers[k]) or (mine and next(mine) ~= nil) then inFight = true end
		end
		if inFight and fighting then
			info.partyOn = by
			if truthy(call(UnitAffectingCombat, "player")) then S.fightMembers = S.fightMembers or {}; S.fightMembers[k] = true end
			if #out < 16 then out[#out + 1] = info end
		elseif info.player or info.playerPet then
			info.idle = true
			idle[#idle + 1] = info
		end
	end
	for i = 1, 40 do look("nameplate" .. i) end
	-- units that reach past nameplate range: whatever he, his demon, his focus, the mouse or a party member points at
	for _, u in ipairs({ "focus", "mouseover", "targettarget", "pettarget", "focustarget", "mouseovertarget", "softenemy" }) do look(u) end
	for i = 1, 4 do
		local okn, pn = pcall(UnitName, "party" .. i)
		pn = (okn and plainStr(pn)) or "your party"
		look("party" .. i .. "target", pn, true); look("partypet" .. i .. "target", pn)
	end
	-- his target can be told apart from the others and somebody is in the party: nobody counted on it means nobody is on it
	-- (when no party member's target could be identified at all, the count stays unknown and the whole group is assumed)
	if t and t.key and grouped and resolved > 0 then t.focus = t.focus or 0 elseif t and resolved == 0 then t.focus = nil end
	-- a friendly player in view who is fighting someone: his target is an enemy even when that enemy has no nameplate yet
	for i = 1, 40 do
		local u = "nameplate" .. i
		if truthy(call(UnitExists, u)) and truthy(call(UnitIsPlayer, u)) and truthy(call(UnitIsFriend, "player", u)) then look(u .. "target") end
	end
	for _, info in ipairs(idle) do if #out < 20 then out[#out + 1] = info end end
	return out
end
-- what the PvP addon (Warlords Forever) has on record for this player: how often he killed you and you him
function UI.pvpHistory(name)
	local res
	pcall(function()
		local db = WarlordsForeverCharDB
		if type(db) ~= "table" or type(db.players) ~= "table" or not name then return end
		for _, p in pairs(db.players) do
			if type(p) == "table" and p.name == name then res = { deaths = tonumber(p.deaths) or 0, kills = tonumber(p.kills) or 0 }; return end
		end
	end)
	return res
end
local CLASS_NAME = { MAGE = "Mage", PRIEST = "Priest", WARLOCK = "Warlock", SHAMAN = "Shaman", DRUID = "Druid", HUNTER = "Hunter", ROGUE = "Rogue", WARRIOR = "Warrior", PALADIN = "Paladin" }
-- Player matchups for the spells he has now (no Death Coil, Howl of Terror, Exhaustion or Spell Lock yet). Rules behind every row:
-- instants first; never hard-cast Shadow Bolt into a class with an interrupt (a Kick, Counterspell, Pummel or Earth Shock on a
-- Shadow spell locks Fear, curses and DoTs too, Fire stays open, so bait with Searing Pain); a bane and a curse sit together;
-- Curse of Recklessness makes the target immune to Fear, so it is never in a row with Fear; Fear reaches only 20 yards.
local PVP_COMBO = {
	MAGE = { { "Bane of Agony", "Corruption", "Curse of Tongues", "Searing Pain", "Fear" }, "Instants first. Bait Counterspell with Searing Pain, then Fear. No Shadow Bolt." },
	PRIEST = { { "Curse of Tongues", "Bane of Agony", "Corruption", "Fear", "Drain Mana" }, "Dispel strips DoTs, never the curse: reapply. Fear after his Scream." },
	WARLOCK = { { "Fear", "Curse of Tongues", "Bane of Agony", "Corruption", "Drain Life" }, "Whoever Fears first wins. Tongues slows his Fear." },
	SHAMAN = { { "Curse of Tongues", "Bane of Agony", "Corruption", "Searing Pain", "Fear" }, "Bait Earth Shock with Searing Pain. Fear only with no Tremor Totem down." },
	DRUID = { { "Bane of Agony", "Corruption", "Curse of Tongues", "Fear", "Drain Life" }, "DoTs tick through every form. Tongues slows his heals." },
	HUNTER = { { "Bane of Agony", "Corruption", "Curse of Weakness", "Fear", "Drain Life" }, "Run into him: inside 8 yards he cannot shoot and your Fear reaches." },
	ROGUE = { { "Will to Survive", "Fear", "Bane of Agony", "Corruption", "Curse of Weakness", "Drain Life" }, "Break the stun, Fear at once. DoTs stop him vanishing." },
	WARRIOR = { { "Curse of Weakness", "Bane of Agony", "Corruption", "Fear", "Drain Life" }, "Fear after Berserker Rage ends (10 sec). Weakness cuts his hits." },
	PALADIN = { { "Bane of Agony", "Corruption", "Curse of Tongues", "Fear", "Drain Life" }, "Fear freely: his only interrupt is the stun. DoT again after the bubble." },
}
local function onlyKnown(list)
	local out = {}
	for _, n in ipairs(list) do if knows(n) then out[#out + 1] = n end end
	return out
end
-- is my own debuff already on the target? true / false, or nil when the game hides auras (then the icon simply stays)
local LASTING = { ["Bane of Agony"] = true, ["Corruption"] = true, ["Immolate"] = true, ["Fear"] = true, ["Curse of Weakness"] = true, ["Curse of Tongues"] = true,
	["Curse of Recklessness"] = true, ["Curse of the Elements"] = true, ["Siphon Life"] = true, ["Seduction"] = true, ["Curse of Exhaustion"] = true }
function UI.comboUp(name)
	if not LASTING[name] then return false end
	local ok, res = pcall(function()
		if AuraUtil and AuraUtil.FindAuraByName then return AuraUtil.FindAuraByName(name, "target", "HARMFUL|PLAYER") end
		return nil
	end)
	if not ok then return nil end
	if res ~= nil and issecretvalue and issecretvalue(res) then return nil end
	return res ~= nil
end
-- His own casts, remembered per enemy, because the game hides auras and cooldowns from addons in combat. When the game does show
-- them they win; otherwise the time of his last cast and the spell's length are used (so a resisted cast looks applied: marked "~").
local DUR = { ["Bane of Agony"] = 24, ["Corruption"] = 18, ["Immolate"] = 15, ["Fear"] = 10, ["Curse of Weakness"] = 120, ["Curse of Tongues"] = 30, ["Curse of Recklessness"] = 120,
	["Curse of the Elements"] = 300, ["Siphon Life"] = 30, ["Seduction"] = 15, ["Curse of Exhaustion"] = 12 }
local COOLDOWN = { ["Amplify Curse"] = 180, ["Death Coil"] = 120, ["Howl of Terror"] = 40, ["Shadowburn"] = 15, ["Curse of Doom"] = 60 }
local CURSES = { ["Curse of Weakness"] = true, ["Curse of Tongues"] = true, ["Curse of Recklessness"] = true, ["Curse of the Elements"] = true, ["Curse of Doom"] = true, ["Curse of Exhaustion"] = true }
S.myDots, S.myCds = {}, {}
-- Who is he casting on? casting: the spell in progress and the enemy it was aimed at when it started (he may switch target mid-cast and it
-- still lands there). landed: the same for 1.2 seconds after it went off, so an instant spell is seen too.
function UI.castOn(key)
	if key == nil then return nil end
	if S.myCasting and S.myCastKey == key then return S.myCasting, "casting" end
	local lc = S.lastCast
	if lc and lc.key == key and now() - lc.at < 1.2 then return lc.spell, "landed" end
	return nil
end
local CAST_COLOR = { casting = "#f5c518", landed = "#5fd35f" }
-- Misses. UNIT_SPELLCAST_SUCCEEDED fires when the cast FINISHES, also when the spell is then resisted, missed, evaded or the
-- enemy is immune: the strip used to start the DoT timer anyway, and since the game hides enemy auras in combat it showed
-- "on the target, do not recast" for the whole duration. UNIT_COMBAT (the floating combat text on a unit) reports MISS, RESIST,
-- IMMUNE, EVADE... with the spell school: one on the enemy he just cast at, in that spell's school, within the flight time, undoes
-- the cast and lights the cell red until he recasts. (kept on UI, not as file locals: this file is at Lua's 200-locals limit)
-- Only outcomes a spell can have: a dodge, parry or deflect is always a melee swing (his demon's, a party member's), never his DoT.
UI.MISS_KIND = { MISS = true, RESIST = true, IMMUNE = true, EVADE = true, REFLECT = true }
-- outcomes that are his spell's even when the game does not say the school: only spells are resisted or reflected
UI.SPELL_ONLY = { RESIST = true, REFLECT = true }
UI.SPELL_SCHOOL = { ["Corruption"] = 32, ["Bane of Agony"] = 32, ["Siphon Life"] = 32, ["Drain Life"] = 32, ["Drain Soul"] = 32, ["Drain Mana"] = 32,
	["Shadow Bolt"] = 32, ["Death Coil"] = 32, ["Fear"] = 32, ["Howl of Terror"] = 32, ["Shadowburn"] = 32, ["Wrack"] = 32,
	["Curse of Weakness"] = 32, ["Curse of Tongues"] = 32, ["Curse of Recklessness"] = 32, ["Curse of the Elements"] = 32, ["Curse of Doom"] = 32,
	["Curse of Exhaustion"] = 32, ["Curse of Shadow"] = 32, ["Immolate"] = 4, ["Searing Pain"] = 4, ["Conflagrate"] = 4, ["Soul Fire"] = 4 }
UI.MISS_WINDOW = 2.0                                          -- seconds after the cast: covers Shadow Bolt's flight at 40 yards
function UI.comboCombatText(unit, action, school)
	S.missDiag = S.missDiag or { seen = 0, secret = 0, matched = 0 }
	local p = S.pendingHit
	if not p then return false end
	if now() - p.at > UI.MISS_WINDOW then S.pendingHit = nil; return false end
	if action == nil or (issecretvalue and (issecretvalue(action) or issecretvalue(unit))) then
		if action ~= nil then S.missDiag.secret = S.missDiag.secret + 1 end
		return false
	end
	if type(action) ~= "string" or not UI.MISS_KIND[action] or type(unit) ~= "string" then return false end
	S.missDiag.seen = S.missDiag.seen + 1
	local want, sch = UI.SPELL_SCHOOL[p.spell], plainNum(school)
	if want and sch and sch > 0 and sch ~= want then return false end   -- someone else's spell of another school
	-- school not reported: a MISS, IMMUNE or EVADE may be his demon's swing (28 Dec 2026: a Bane of Agony that was on the mob showed
	-- as missed), so only a resist or reflect undoes the DoT then
	if not (sch and sch > 0) and not UI.SPELL_ONLY[action] then 
		S.missDiag.unsure = (S.missDiag.unsure or 0) + 1
		UI.dotLog("miss ignored", ("%s on %s, %.1fs after %s: no school given, may be the demon's swing"):format(action, unit, now() - p.at, p.spell))
		return false
	end
	local ok, k = pcall(UI.unitKey, unit)
	if not ok or k == nil or k ~= p.key then return false end
	if S.myDots[p.key] then S.myDots[p.key][p.spell] = nil end
	S.dotStats.missed = S.dotStats.missed + 1
	UI.dotLog("miss", ("%s: %s on %s (%s), school %s, %.1fs after the cast"):format(p.spell, action, UI.keyTail(p.key), unit, tostring(sch), now() - p.at))
	if S.lastCast and S.lastCast.spell == p.spell and S.lastCast.key == p.key then S.lastCast = nil end
	S.lastMiss = { spell = p.spell, key = p.key, at = now(), kind = action }
	S.pendingHit = nil
	S.missDiag.matched = S.missDiag.matched + 1
	return true
end
-- The same enemy can be keyed by its id before the pull and by its nameplate once the game hides ids: remember both forms of the
-- target's key when a cast lands, so a DoT filed under one is found under the other.
S.keyAlias = S.keyAlias or {}
function UI.targetFrame()
	local p
	pcall(function() p = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit("target") end)
	if p ~= nil and not (issecretvalue and issecretvalue(p)) then return p end
	for i = 1, 40 do                                           -- the nameplate that is the target
		local np = "nameplate" .. i
		if truthy(call(UnitExists, np)) and truthy(call(UnitIsUnit, np, "target")) then
			local p2
			pcall(function() p2 = C_NamePlate.GetNamePlateForUnit(np) end)
			if p2 ~= nil and not (issecretvalue and issecretvalue(p2)) then return p2 end
			return np
		end
	end
	return nil
end
function UI.dropAlias(a)
	if a == nil or (issecretvalue and issecretvalue(a)) then return end
	local o = S.keyAlias[a]
	if o == nil then return end
	S.keyAlias[a] = nil
	if S.keyAlias[o] == a then S.keyAlias[o] = nil end
end
function UI.keyAlias(key)
	if key == nil then return end
	local p = UI.targetFrame()
	if p ~= nil and p ~= key then
		if S.keyAlias[p] ~= key then S.aliasN = (S.aliasN or 0) + 1 end
		S.keyAlias[p] = key; S.keyAlias[key] = p
	end
end
-- A DoT he cast in the last 20 sec on the main target that the row shows as not on: say why, once per cast (feed event dot_trace)
function UI.keyForm(k)
	if k == nil then return "none" end
	if type(k) == "string" then return (k:sub(1, 2) == "n:") and "name" or (k:sub(1, 9) == "nameplate" and k or (k:match("^(%a+)%-") or "id")) end
	return "frame"
end
function UI.dotTrace(name, guid, e, found, hidden, fighting)
	local lc, lm = S.lastCastAny, S.lastMiss
	if not (guid ~= nil and lc and lc.spell == name and now() - lc.at < 20) then return end
	if not (guid == S.comboMainKey or guid == lc.key or S.keyAlias[guid] == lc.key or S.keyAlias[lc.key] == guid) then return end
	if S.dotTraced == lc then return end
	S.dotTraced = lc
	local stored = S.myDots[lc.key] and S.myDots[lc.key][name]
	local why
	if lm and lm.spell == name and now() - lm.at < 20 then why = "miss detector: " .. tostring(lm.kind)
	elseif lc.key ~= guid and stored then why = "filed under another key"
	elseif not stored then why = "record gone (cleared as ended " .. S.dotStats.seenGone .. ", missed " .. S.dotStats.missed .. ")"
	else why = "record there but timed out" end
	local text = ("%s cast %.1fs ago: row shows not on. %s. cast key %s, row key %s, same %s, alias %s, game shows it %s%s, in combat %s"):format(name, now() - lc.at, why,
		UI.keyForm(lc.key), UI.keyForm(guid), tostring(lc.key == guid), tostring(S.keyAlias[guid] ~= nil), tostring(found), hidden and " (hidden)" or "", tostring(fighting))
	S.dotTraceLast = text
	pcall(function() WoWFeedCoach.event("dot_trace", { text = text }) end)
end
-- For each DoT he casts: what the combo row showed for it at +0.5, 3, 10 and 20 sec (one feed event, dot_watch). The live check
-- for 29 Dec 2026's "Bane of Agony is on the mob, the row does not show it": state, record, keys, what the game showed.
UI.WATCH_AT = { 0.5, 3, 10, 20 }
-- The DoT log (1 Jan 2027): the same checks, every miss, and whatever stands ahead of Bane of Agony, kept in the addon's own saved file
-- (WoWFeedDB.ui.dotLog). Two thirds of the events of one session never reached the bridge; the game writes this one itself at /reload or logout.
UI.DOTLOG_MAX = 250
function UI.dotLog(kind, text)
	pcall(function()
		if type(DB.dotLog) ~= "table" then DB.dotLog = {} end
		local L = DB.dotLog
		L[#L + 1] = ("%s | %s | %s"):format(date and date("%m-%d %H:%M:%S") or tostring(floor(now())), kind, text)
		while #L > UI.DOTLOG_MAX do table.remove(L, 1) end
	end)
end
function UI.keyTail(key)                                     -- tells two enemies of one kind apart
	if type(key) ~= "string" or (issecretvalue and issecretvalue(key)) then return UI.keyForm(key) end
	return UI.keyForm(key) .. " " .. key:sub(-6)
end
function UI.dotOrderStep(combo)                              -- one line each time the spells ahead of Agony change, none while it is first
	local ahead = {}
	local found = false
	for i, nm in ipairs((combo and combo.states and combo.seq) or {}) do
		if nm == "Bane of Agony" then found = true; break end
		if i > 6 then break end
		ahead[#ahead + 1] = nm
	end
	local sig = found and table.concat(ahead, " > ") or ""
	if sig == (S.dotAhead or "") then return end
	S.dotAhead = sig
	if sig ~= "" then
		UI.dotLog("ahead of Agony", ("%s | row: %s | row held for the fight %s | title %s"):format(sig, table.concat(combo.seq, " > "),
			(S.castLock and combo.seq == S.castLock) and "yes" or "no", tostring(combo.title)))
	end
end
function UI.dotLogFlush()                                    -- /reload or logout: casts still being followed
	for _, w in ipairs(S.dotWatch or {}) do UI.dotLog("cast, unfinished", w.spell .. " on " .. UI.keyTail(w.key) .. ": " .. table.concat(w.marks, " | ")) end
	S.dotWatch = {}
end
function UI.dotWatchStep(combo)
	if not S.dotWatch or #S.dotWatch == 0 then return end
	local t = now()
	local mainKey = combo and combo.main and combo.main.guid
	for wi = #S.dotWatch, 1, -1 do
		local w = S.dotWatch[wi]
		for mi, m in ipairs(UI.WATCH_AT) do
			if not w.done[mi] and t - w.at >= m then
				w.done[mi] = true
				local idx
				for i, nm in ipairs((combo and combo.seq) or {}) do if nm == w.spell and i <= 6 then idx = i end end
				local st = idx and combo.states and combo.states[idx]
				local rec = (S.myDots[w.key] and S.myDots[w.key][w.spell]) or (S.keyAlias[w.key] and S.myDots[S.keyAlias[w.key]] and S.myDots[S.keyAlias[w.key]][w.spell])
				local game
				pcall(function()
					if not (AuraUtil and AuraUtil.FindAuraByName) then game = "no api"; return end
					local r = AuraUtil.FindAuraByName(w.spell, "target", "HARMFUL|PLAYER")
					if r == nil then game = "no" elseif issecretvalue and issecretvalue(r) then game = "hidden" else game = "yes" end
				end)
				if not w.row and combo and combo.seq then w.row = table.concat(combo.seq, " > ") end
				w.marks[#w.marks + 1] = ("+%gs: %s, state %s%s, record %s, row key %s (%s), game %s, combat %s"):format(m,
					idx and ("slot " .. idx) or "not in row", st and st.state or "-", st and st.left and (" " .. floor(st.left)) or "",
					rec and ((rec.seen and "seen" or "kept") .. (rec.bounced and " bounced" or "")) or "none",
					UI.keyForm(mainKey), mainKey == w.key and "same" or (S.keyAlias[w.key] == mainKey and "linked" or "other"),
					tostring(game), truthy(call(UnitAffectingCombat, "player")) and "yes" or "no")
			end
		end
		if w.done[#UI.WATCH_AT] then
			local text = w.spell .. " cast on " .. UI.keyForm(w.key) .. ": " .. table.concat(w.marks, " | ") .. (" | cleared as ended %d, missed %d"):format(S.dotStats.seenGone, S.dotStats.missed)
			S.dotWatchLast = text
			UI.dotLog("cast", text .. " | enemy " .. UI.keyTail(w.key) .. " | row " .. tostring(w.row))
			pcall(function() WoWFeedCoach.event("dot_watch", { text = text }) end)
			table.remove(S.dotWatch, wi)
		end
	end
end
function UI.comboCast(name, guid, t)                         -- he finished casting `name` (on `guid`, when it is a lasting spell)
	t = t or now()
	if guid ~= nil and DUR[name] then
		S.lastCastAny = { spell = name, key = guid, at = t }
		if name ~= "Fear" and name ~= "Seduction" then
			S.dotWatch = S.dotWatch or {}
			S.dotWatch[#S.dotWatch + 1] = { spell = name, key = guid, at = t, marks = {}, done = {} }
			while #S.dotWatch > 12 do
				local w = table.remove(S.dotWatch, 1)
				UI.dotLog("cast, unfinished", w.spell .. " on " .. UI.keyTail(w.key) .. ": " .. table.concat(w.marks, " | "))
			end
		end
	end
	if guid ~= nil then S.lastCast = { spell = name, key = guid, at = t }; S.pendingHit = { spell = name, key = guid, at = t } end
	if S.lastMiss and S.lastMiss.spell == name then S.lastMiss = nil end      -- recast: the red "missed" cell clears
	if COOLDOWN[name] or (DB.cdLen and DB.cdLen[name] and DB.cdLen[name] >= 8) then S.myCds[name] = t end
	if name == "Rain of Fire" then S.rofCastAt = t end
	if name == "Fear" then
		DUR["Fear"] = UI.fearFull()
		if guid ~= nil then for k, g in pairs(S.myDots) do if k ~= guid then g["Fear"] = nil end end end      -- one Fear at a time: a new one frees the last
	end
	if DUR[name] and guid then
		local g = S.myDots[guid]; if not g then g = {}; S.myDots[guid] = g end
		if CURSES[name] then for k in pairs(g) do if CURSES[k] then g[k] = nil end end end   -- one curse per target: the new one replaces the old
		g[name] = { at = t, seen = false }                      -- seen: the game has shown this aura to the addon at least once
	end
	local n = 0
	for gid, g in pairs(S.myDots) do                           -- forget enemies with nothing left on them
		n = n + 1
		local live = false
		for k, e in pairs(g) do if t - e.at < (DUR[k] or 0) then live = true else g[k] = nil end end
		if not live and gid ~= guid then S.myDots[gid] = nil end
	end
end
-- the record of his own `name` on this enemy, under either form of its key; the newest when both have one
function UI.dotRecord(name, guid)
	if guid == nil then return nil end
	local a, k = S.myDots[guid] and S.myDots[guid][name], S.keyAlias[guid]
	local b = k ~= nil and S.myDots[k] and S.myDots[k][name] or nil
	if a and b then return (b.at > a.at) and b or a end
	return a or b
end
-- Bane of Agony goes before every other DoT (his rule, 1 Jan 2027), with Amplify Curse right before it since it strengthens it.
-- And before the curse: it ramps up, so it gains most from going on early, and Priests and Paladins cannot dispel it (wowcamp 18 Dec,
-- Wowhead 22 Dec 2026). Crowd control that opens a row stays where it is.
UI.DOT_ORDER = { ["Corruption"] = true, ["Siphon Life"] = true, ["Immolate"] = true }
for c in pairs(CURSES) do UI.DOT_ORDER[c] = true end
function UI.agonyFirst(seq)
	local out, first, bane, amp = {}, nil, false, false
	for _, nm in ipairs(seq) do
		if nm == "Bane of Agony" then bane = true; first = first or (#out + 1)
		elseif nm == "Amplify Curse" then amp = true
		else if UI.DOT_ORDER[nm] then first = first or (#out + 1) end; out[#out + 1] = nm end
	end
	if not bane then return seq end
	table.insert(out, first, "Bane of Agony")
	if amp then table.insert(out, first, "Amplify Curse") end
	for i = 1, max(#seq, #out) do seq[i] = out[i] end
	return seq
end
-- Shadow Trance: the free instant Shadow Bolt goes after the instant DoTs and the curse that are missing (the proc lasts 10 sec, they
-- take 6 at most) and before every channel, cast or Fear (Wowhead Forever priority list, 22 Dec 2026).
function UI.tranceRow(seq)
	local kept, at = {}, nil
	for _, nm in ipairs(seq) do if nm ~= "Shadow Bolt" then kept[#kept + 1] = nm end end
	local function instant(nm) return nm == "Bane of Agony" or (UI.DOT_ORDER[nm] and nm ~= "Immolate") or false end
	for i, nm in ipairs(kept) do
		if instant(nm) then at = i elseif at then break end
	end
	table.insert(kept, (at or 0) + 1, "Shadow Bolt")
	table.remove(UI.ROW_DROP, 4); UI.comboTrim(kept); table.insert(UI.ROW_DROP, 4, "Shadow Bolt")   -- keep the proc's Shadow Bolt
	return kept
end
-- In a fight the clickable row is frozen (the game forbids re-aiming its buttons), but the fight changes: a second mob, a player, a
-- proc. The spells keep their places; which one is gold follows the order that is right NOW. lock = the frozen spells, seq/states =
-- the row for this moment. Second value: the spell to press when the frozen row does not have it.
function UI.lockedStates(lock, seq, states, guid)
	local out = UI.comboStates(lock, guid)
	local slot, want, missing = {}, nil, nil
	for i, nm in ipairs(lock) do slot[nm] = slot[nm] or i end
	for _, x in ipairs(out) do if x.state == "next" then x.state = "ready" end end
	for i, nm in ipairs(seq) do
		local st = states[i] and states[i].state
		if st == "casting" then return out, nil end
		if st == "next" or st == "ready" then
			if slot[nm] then want = slot[nm]; break end
			missing = missing or nm
		end
	end
	if want and out[want].state == "ready" and S.myCasting == nil then out[want].state = "next" end
	return out, missing
end
-- Fear (2 Jan 2027). Its length goes by rank (5782 10 sec, 6213 15, 6215 20), and it often breaks early: 50 Fears on players in his logs
-- lasted 3 sec in the middle case. The game hides the debuff in a fight, so the end is read from what a Feared enemy cannot do: cast,
-- or (a mob) have a target. Where the game sends its own crowd control event in plain values, that counts too.
UI.FEAR_LEN = { [5782] = 10, [6213] = 15, [6215] = 20 }
function UI.fearFull()
	local id
	pcall(function() local i = C_Spell.GetSpellInfo("Fear"); id = plainNum(i and i.spellID) end)
	return (id and UI.FEAR_LEN[id]) or 10
end
function UI.fearOver(e, how)
	if not e or e.over then return end
	e.over = now()
	UI.dotLog("fear over", ("after %.1fs, seen by: %s"):format(e.over - e.at, how))
end
function UI.fearCheck(e, guid, u)
	local age = now() - e.at
	if e.over or not u or age < 0.7 then return end
	local k = UI.unitKey(u)
	if guid ~= nil and k ~= guid and S.keyAlias[k] ~= guid then return end      -- not this enemy any more
	if UI.castLive and UI.castLive(u) then return UI.fearOver(e, "he is casting") end
	if age >= 1 and not truthy(call(UnitPlayerControlled, u)) and not truthy(call(UnitIsPlayer, u)) and truthy(call(UnitExists, u .. "target")) then
		e.aimAt = e.aimAt or now()
		if now() - e.aimAt >= 0.5 then UI.fearOver(e, "it has a target again") end
	else e.aimAt = nil end
end
do
	local f = CreateFrame("Frame")
	pcall(f.RegisterEvent, f, "UNIT_SPELL_DIMINISH_CATEGORY_STATE_UPDATED")
	f:SetScript("OnEvent", function(_, _, unit, info)
		pcall(function()                                             -- a hidden value raises here and nothing is concluded
			if info.category ~= Enum.SpellDiminishCategory.Disorient or info.showCountdown ~= true or not (info.duration > 0) then return end
			local e = UI.dotRecord("Fear", UI.unitKey(unit))
			if e and now() - e.at > 0.3 then UI.fearOver(e, "the game's own event") end
		end)
	end)
end
-- Wrack hits every second and doubles the DoT ticks, and breaks a Fear nearly every time (EU forum, 28 Dec 2026): held while it is up.
UI.FEAR_HOLD = { ["Wrack"] = true }
-- seconds left of his own `name` on the target: number, 0 when not up, nil when unknown. Second value true when it is an estimate.
function UI.comboLeft(name, guid, unit)
	if not DUR[name] then return 0 end
	-- What the game says: found (with its real time left), or nothing. "Nothing" is ambiguous here, because in combat the game hides
	-- enemies' auras and the question then answers "not there" for a DoT that is ticking. So a found aura is always believed, and
	-- "not there" only counts once the game HAS shown that very aura (then it really ended, or was dispelled).
	local found, left, hidden = false, nil, false
	-- only ask the game about THIS enemy: a row without its own unit used to read the main target's auras, so its timer jumped
	-- between two enemies and cleared itself. Not sure it is him: keep the timer from the cast.
	local u = unit or "target"
	-- a row with its own unit reads that unit; a row without one reads "target" only when it IS the main target (same key, whatever
	-- form the key has: id, nameplate, or name inside dungeons)
	local same = unit ~= nil or guid == nil or guid == S.comboMainKey
	if same then pcall(function()
		if not (AuraUtil and AuraUtil.FindAuraByName) then return end
		local r = { AuraUtil.FindAuraByName(name, u, "HARMFUL|PLAYER") }
		if r[1] == nil then return end
		if issecretvalue and issecretvalue(r[1]) then hidden = true; return end
		found = true
		if not (issecretvalue and issecretvalue(r[6])) and type(r[6]) == "number" and r[6] > 0 then left = max(0, r[6] - now()) end
	end) end
	local e = UI.dotRecord(name, guid)
	local est = e and max(0, DUR[name] - (now() - e.at)) or 0
	-- In combat "not there" is never proof. 1 Jan 2027, 30 recorded casts: the 3 records the game had shown once in combat were all
	-- wiped within 3 sec while the DoT ticked on; the other 27 were right. So only out of combat, where the game answers truthfully,
	-- and only after a full second of "not there", does a DoT end before its time.
	local fighting = truthy(call(UnitAffectingCombat, "player"))
	if found then
		if left and guid ~= nil and DUR[name] >= left then        -- the game's own time left: kept for when combat hides it (also a DoT from before a /reload)
			if not e then local g = S.myDots[guid]; if not g then g = {}; S.myDots[guid] = g end; e = {}; g[name] = e end
			e.at = now() - (DUR[name] - left)
		end
		if e then e.seen = true; e.goneAt = nil end
		if left then return left, false end
		return (est > 0) and est or DUR[name], true
	end
	if name == "Fear" and e and est > 0 then
		pcall(UI.fearCheck, e, guid, unit or (same and "target") or nil)
		if e.over then return 0, true end
	end
	if est <= 0 then pcall(UI.dotTrace, name, guid, e, found, hidden, fighting) end
	if same and not hidden and not fighting and not truthy(call(UnitAffectingCombat, u)) and e and e.seen and now() - e.at > 1.5 then
		e.goneAt = e.goneAt or now()
		if now() - e.goneAt >= 1 then
			for _, k in ipairs({ guid, S.keyAlias[guid] }) do if S.myDots[k] then S.myDots[k][name] = nil end end
			S.dotStats.seenGone = S.dotStats.seenGone + 1
			return 0, false
		end
	elseif e then e.goneAt = nil end
	return est, true
end
-- Cooldowns survive from one fight to the next: whenever the game shows a cooldown, its end time is kept (S.cdEnd) and its length
-- learned for good (DB.cdLen), so when the game hides cooldowns in the next fight the spell still shows as cooling down instead of
-- ready. Before, only five spells had a fallback and every other one looked ready again as each new fight began.
S.cdEnd = S.cdEnd or {}
function UI.comboCooldown(name)
	local left
	pcall(function()
		local cd = C_Spell and C_Spell.GetSpellCooldown and C_Spell.GetSpellCooldown(name)
		if type(cd) == "table" and not (issecretvalue and (issecretvalue(cd.startTime) or issecretvalue(cd.duration))) and type(cd.duration) == "number" then
			if cd.duration > 1.6 and type(cd.startTime) == "number" then                    -- 1.5 sec is only the global cooldown
				left = max(0, cd.startTime + cd.duration - now())
				S.cdEnd[name] = cd.startTime + cd.duration
				DB.cdLen = DB.cdLen or {}
				if cd.duration >= 8 and (not DB.cdLen[name] or cd.duration > DB.cdLen[name]) then DB.cdLen[name] = floor(cd.duration + 0.5) end   -- under 8 s is an interrupt lockout, not a cooldown
			else left = 0; S.cdEnd[name] = nil end
		end
	end)
	if left ~= nil then return left end
	local fromEnd = S.cdEnd[name] and max(0, S.cdEnd[name] - now()) or 0
	local at = S.myCds[name]
	local len = (DB.cdLen and DB.cdLen[name] and DB.cdLen[name] >= 8 and DB.cdLen[name]) or COOLDOWN[name]
	local fromCast = (at and len) and max(0, len - (now() - at)) or 0
	return max(fromEnd, fromCast)
end
-- what each icon of the row looks like right now: up (seconds left), cd (seconds), hold (would break his Fear, seconds), casting, next (the one to press), or ready
function UI.comboStates(seq, guid, unit)
	local out, nextSet = {}, false
	local casting = S.myCasting
	for i, name in ipairs(seq) do
		local st = { state = "ready" }
		local cd = UI.comboCooldown(name)
		local left, est = UI.comboLeft(name, guid, unit)
		local castTime = (name == "Immolate" or name == "Fear" or name == "Seduction") and 2 or 0.5
		-- "casting" belongs to the enemy the cast is going to. On every other row the spell keeps showing what is on THAT enemy
		-- (before: casting Immolate on a second mob hid the first mob's Immolate timer until the cast ended).
		if casting == name and (S.myCastKey == nil or guid == nil or S.myCastKey == guid) then st = { state = "casting" }
		elseif left and left > 0.3 then st = { state = "up", left = left, est = est }
		elseif cd > 0.5 then st = { state = "cd", left = cd }
		elseif UI.FEAR_HOLD[name] then
			local fl, fe = UI.comboLeft("Fear", guid, unit)
			if fl and fl > 0.3 then st = { state = "hold", left = fl, est = fe } end
		end
		if st.state == "ready" and not nextSet and casting == nil then st.state = "next"; nextSet = true end
		out[i] = st
	end
	return out
end
local function stillToDo(seq, filler)
	local out = {}
	for _, n in ipairs(seq) do if UI.comboUp(n) ~= true then out[#out + 1] = n end end
	if #out == 0 then for _, n in ipairs(onlyKnown(filler)) do out[#out + 1] = n end end
	return out
end
-- What the enemy is doing right now changes the next press. Returns { spell, text } or nil. Order = urgency.
local IMMUNE = { ["Divine Shield"] = "Divine Shield: wait, do not waste casts", ["Ice Block"] = "Ice Block: wait, do not waste casts", ["Blessing of Protection"] = "Protected from melee only: keep casting",
	["Berserker Rage"] = "Berserker Rage: Fear will not work for 10 sec", ["Fear Ward"] = "Fear Ward: your first Fear is eaten", ["Recklessness"] = "Recklessness: he cannot be Feared",
	["Grounding Totem Effect"] = "Grounding Totem: your next spell is eaten, cast Searing Pain into it" }
-- What an enemy's cast means for him. A Fear that lands stops any cast (Fear is 1.5 sec, so it beats every cast of 2 sec or more).
-- "heal": stopping it matters most. "note": Fear cannot beat it or is not the answer, say what is. Cast names the game hides give no row.
local REACT = {}
for _, n in ipairs({ "Heal", "Greater Heal", "Lesser Heal", "Flash Heal", "Holy Light", "Flash of Light", "Healing Touch", "Regrowth", "Healing Wave", "Lesser Healing Wave", "Chain Heal", "Prayer of Healing" }) do REACT[n] = { "heal", "Healing (" .. n .. ")" } end
for _, n in ipairs({ "Fireball", "Frostbolt", "Pyroblast", "Shadow Bolt", "Lightning Bolt", "Chain Lightning", "Starfire", "Wrath", "Mind Blast", "Smite", "Holy Fire", "Aimed Shot", "Mana Burn", "Immolate", "Soul Fire", "Drain Life", "Mind Flay", "Arcane Missiles", "Blizzard", "Scorch", "Searing Pain" }) do REACT[n] = { "nuke", "Casting " .. n } end
REACT["Polymorph"] = { "note", "your DoTs keep ticking. Fear the moment it ends" }
REACT["Fear"] = { "note", "he Fears first. Break it if you can, DoT again after" }
REACT["Entangling Roots"] = { "note", "you can still cast while rooted. DoT and Fear" }
REACT["Hibernate"] = { "note", "does not work on you" }
REACT["Hearthstone"] = { "nuke", "Leaving (Hearthstone)" }
REACT["First Aid"] = { "note", "any DoT tick breaks his bandage" }
REACT["Resurrection"] = { "nuke", "Raising an ally" }; REACT["Redemption"] = REACT["Resurrection"]; REACT["Ancestral Spirit"] = REACT["Resurrection"]
REACT["Summon Imp"] = { "nuke", "Summoning a demon" }; REACT["Summon Voidwalker"] = REACT["Summon Imp"]; REACT["Summon Succubus"] = REACT["Summon Imp"]; REACT["Summon Felhunter"] = REACT["Summon Imp"]
UI.comboReact = REACT
function UI.comboNow(t)
	if not t then return nil end
	if t.player and UI.pvpNow then                            -- enemy player: the matchup coach (PvPCoach.lua) decides first
		local okP, r = pcall(UI.pvpNow, t)
		if okP and type(r) == "table" then return r end
	end
	local lost
	pcall(function()
		if C_LossOfControl and C_LossOfControl.GetActiveLossOfControlData then local d = C_LossOfControl.GetActiveLossOfControlData(1); lost = d and (plainStr(d.locType) or "control") end
	end)
	if lost and lost:sub(1, 4) == "STUN" and knows("Will to Survive") and (UI.comboCooldown("Will to Survive") or 0) < 0.5 then return { spell = "Will to Survive", text = "Stunned: Will to Survive" } end
	for buff, text in pairs(IMMUNE) do
		local ok, res = pcall(function() return AuraUtil and AuraUtil.FindAuraByName and AuraUtil.FindAuraByName(buff, t.unit or "target", "HELPFUL") end)
		if ok and res ~= nil and not (issecretvalue and issecretvalue(res)) then return { texture = "Spell_Holy_DivineIntervention", text = text, immune = buff } end
	end
	if t.casting then
		local r = REACT[t.casting]
		if r and r[1] == "note" then return { texture = "INV_Misc_Note_01", text = t.casting .. ": " .. r[2] } end
		if knows("Fear") and UI.comboUp("Fear") ~= true then
			return { spell = "Fear", text = (r and r[2] or ("Casting " .. t.casting)) .. ": Fear now" }
		end
		if r and r[1] == "heal" and knows("Curse of Tongues") then return { spell = "Curse of Tongues", text = "Healing: Curse of Tongues, then Fear when it is ready" } end
	end
	return nil
end
-- Which curse goes on which enemy. In this client one Bane and one Curse of his own sit on a target together, so the curse is a
-- separate choice from the DoTs (Wowhead and Warcraft Wiki Forever, WoW Forever DB):
--   Tongues      casting 60% slower, 30 s: casters and healers (it also stops a healer from saving the pack)
--   Weakness     -37 physical damage per hit, 2 min: melee that hits him or his demon, when no tank holds it
--   Recklessness -505 armor, 2 min, but the target ignores Fear and does not flee: only where his party hits physically and he is
--                not using Fear (dungeons never use it)
--   Elements     +10% magic damage taken (4/6/8/10% by rank), 5 min: his own DoTs are magic, so it also helps him; the default for
--                a long fight, best with casters in the group
--   Exhaustion   a talent slow, only for players and runners; not chosen here
-- Pure: everything comes in through o (the enemy) and ctx.
local CASTER_CLASSES = { MAGE = true, PRIEST = true, WARLOCK = true, SHAMAN = true, DRUID = true }
local MELEE_CLASSES = { WARRIOR = true, ROGUE = true, PALADIN = true, HUNTER = true }
function UI.pickCurse(o, ctx)
	local knownF = ctx.known or function() return true end
	local function ok(nm) return knownF(nm) end
	if ctx.short then return nil end
	local kind = DB and DB.mobKinds and DB.mobKinds[o.name or ""]
	local caster = (o.casting ~= nil) or (kind and (kind.c or 0) >= 2) or (o.npcClass and CASTER_CLASSES[o.npcClass] and not MELEE_CLASSES[o.npcClass]) or false
	local hitsMe = o.onMe or o.onPet
	local melee = (o.npcClass and MELEE_CLASSES[o.npcClass]) or (not caster and hitsMe)
	if caster and ok("Curse of Tongues") and (ctx.long or (ctx.n or 1) >= 1) and (o.casting or ctx.long or (kind and (kind.c or 0) >= 4)) then
		return "Curse of Tongues", "casts: Tongues slows its spells by 60%"
	end
	if melee and hitsMe and ok("Curse of Weakness") and (not ctx.grouped or o.onMe) then
		return "Curse of Weakness", "hits you: Weakness cuts every blow"
	end
	if ctx.grouped and (ctx.physical or 0) >= 2 and (ctx.physical or 0) > (ctx.casters or 0) and not ctx.fear and ok("Curse of Recklessness") and (o.elite or ctx.long) then
		return "Curse of Recklessness", "your party hits physically: -505 armor"
	end
	if (ctx.long or o.elite or ctx.grouped) and ok("Curse of the Elements") then
		return "Curse of the Elements", "+10% magic damage: your DoTs too" .. (((ctx.casters or 0) >= 1) and " and your casters'" or "")
	end
	if melee and hitsMe and ok("Curse of Weakness") then return "Curse of Weakness", "hits you: Weakness cuts every blow" end
	return nil
end
-- who is in his party: how many hit with weapons and how many with spells
function UI.partyMix()
	local phys, cast = 0, 0
	for i = 1, 4 do
		local u = "party" .. i
		if truthy(call(UnitExists, u)) then
			local okc, _, cf = pcall(UnitClass, u)
			cf = okc and plainStr(cf) or nil
			if cf and MELEE_CLASSES[cf] then phys = phys + 1 elseif cf and (CASTER_CLASSES[cf]) then cast = cast + 1 end
		end
	end
	return phys, cast
end
-- rows the mentor sent (measured from his fights) replace the built-in row of that situation. Against mobs the filler is Drain Life,
-- not a hard-cast Shadow Bolt (Wowhead and Icy Veins Forever, Dec 2026: Drain Life rank 3+ from 30, +20% for ranks 1-4 since the
-- 11 Dec hotfix; Shadow Bolt only on a Shadow Trance proc, which the row adds by itself), so a measured row's Shadow Bolt becomes Drain Life.
function UI.pveFiller(seq, key)        -- not a file-level local: the main chunk is at Lua 5.1's 200-local limit
	if key:sub(1, 4) == "pvp:" or not knows("Drain Life") then return seq end
	local out, has = {}, false
	for _, n in ipairs(seq) do if n == "Drain Life" then has = true end end
	for _, n in ipairs(seq) do
		if n == "Shadow Bolt" then if not has then out[#out + 1] = "Drain Life"; has = true end else out[#out + 1] = n end
	end
	return out
end
-- Wrack (Affliction 31st point, level 40, Forever only; reworked 10 Nov 2026): a 6 sec channel, 200 mana; while it channels, his
-- Corruption, Bane of Agony and Siphon Life on that target tick twice as often (durations unchanged), and Soul Siphon adds up to 36%
-- to it with all three on. So it goes after those three, in place of Drain Life while his health is fine (it does not heal).
-- A Blizzard forum report (22 Dec 2026) found partial channels can miss the extra ticks: channel it in full.
-- Never into an interrupt (Kick, Pummel, Counterspell, Earth Shock, Spell Lock, Silence) or a fight too short for its 6 sec.
function UI.addWrack(seq)
	if not knows("Wrack") then return seq end
	local function at(nm) for i, x in ipairs(seq) do if x == nm then return i end end end
	if knows("Siphon Life") and not at("Siphon Life") then
		local i = math.max(at("Corruption") or 0, at("Bane of Agony") or 0)
		table.insert(seq, i + 1, "Siphon Life")
	end
	if not at("Wrack") then table.insert(seq, at("Drain Life") or (#seq + 1), "Wrack") end
	return seq
end
-- a row longer than the 6 clickable slots loses its least useful spells first, not whatever is last (Drain Life, Wrack)
UI.WRACK_SAFE = { HUNTER = true, PALADIN = true, DRUID = true }
UI.ROW_DROP = { "Immolate", "Amplify Curse", "Searing Pain", "Shadow Bolt", "Hellfire", "Rain of Fire" }
function UI.comboTrim(seq, keep)
	keep = keep or 6
	for _, d in ipairs(UI.ROW_DROP) do
		if #seq <= keep then break end
		for i = #seq, 1, -1 do if seq[i] == d then table.remove(seq, i); break end end
	end
	while #seq > keep do table.remove(seq) end
	return seq
end
-- Amplify Curse right before Bane of Agony whenever it is ready and the fight is long enough: no global cooldown, 50% more bane. In a
-- full row it takes the place of Drain Life when Wrack is there to fill (Drain Life still lights up below the row at low health),
-- else of Siphon Life. Used up (3 min), it leaves the row to the spell it replaced.
function UI.addAmplify(seq)
	local bane
	for i = #seq, 1, -1 do if seq[i] == "Amplify Curse" then table.remove(seq, i) end end
	for i, nm in ipairs(seq) do if nm == "Bane of Agony" then bane = i end end
	if not bane or not knows("Amplify Curse") or UI.comboCooldown("Amplify Curse") > 0.5 then return seq end
	if #seq >= 6 then
		local at = {}
		for i, nm in ipairs(seq) do at[nm] = i end
		local cut = (at["Wrack"] and at["Drain Life"]) or at["Immolate"] or at["Siphon Life"] or at["Drain Life"]
		if not cut then return seq end
		table.remove(seq, cut)
		if cut < bane then bane = bane - 1 end
	end
	table.insert(seq, bane, "Amplify Curse")
	return seq
end
-- Before a fight with a player he can see (out of combat): what to put up first, and whether he is ready at all. Measured on
-- 29 Dec 2026: at 61% health with no armor, demon or shard he died to a level 33 Warlock who was left on 13% (dead 15 sec later to
-- his DoTs). Full health (about +600), the Imp's Blood Pact (rank 4 from level 38: +39 Stamina = +585 health at 15 per point) or
-- Banish on the Warlock's demon (20 sec without its 52-damage hits and Demonic Brand) each would have turned it.
UI.CASTER_CLASS = { MAGE = true, PRIEST = true, WARLOCK = true, SHAMAN = true, DRUID = true, PALADIN = true }
function UI.pvpPrep(me, t, pets)
	local prep, why, ready = {}, {}, true
	if me.armor == false then
		local a = (knows("Demon Armor") and "Demon Armor") or (knows("Demon Skin") and "Demon Skin") or nil
		if a then prep[#prep + 1] = a; why[#why + 1] = a .. " is off"; ready = false end
	end
	if me.pet == false then
		local pick
		if (me.shards or 0) > 0 then
			if UI.CASTER_CLASS[t.class or ""] and knows("Summon Felhunter") then pick = "Summon Felhunter"
			elseif knows("Summon Voidwalker") then pick = "Summon Voidwalker" end
		end
		pick = pick or (knows("Summon Imp") and "Summon Imp") or nil
		if pick then
			prep[#prep + 1] = pick
			why[#why + 1] = (pick == "Summon Imp") and "no demon: the Imp needs no shard and its Blood Pact adds about 585 health" or ("no demon: " .. pick:gsub("^Summon ", ""))
			ready = false
		end
	end
	if me.hp and me.hp < 0.8 then
		why[#why + 1] = "health " .. math.floor(me.hp * 100 + 0.5) .. "%: eat or bandage to full first"
		ready = false
	end
	if knows("Banish") then
		for _, p in ipairs(pets or {}) do
			if p.demon then why[#why + 1] = "Banish his " .. (p.name or "demon") .. " first (20 sec)"; break end
		end
	end
	return prep, (#why > 0) and (table.concat(why, "; "):gsub("^%l", string.upper) .. ".") or "", ready
end
local function rowFor(key, seq, note)
	local o = S.combos and S.combos[key]
	if type(o) == "table" and type(o.seq) == "table" and #o.seq > 0 then
		local nt = (type(o.note) == "string" and o.note ~= "") and o.note or note
		return onlyKnown(UI.pveFiller(o.seq, key)), nt, (nt:sub(1, 5) == "Trial") and "trial" or true
	end
	return onlyKnown(UI.pveFiller(seq, key)), note, false
end
-- How long this fight will last, so the row fits it. From his own kills of this mob when there are some, else his usual kill time
-- adjusted for what is in front of him: elite, level gap, how many enemies, and how many friends are hitting it too.
-- Returns seconds, "short" / "normal" / "long", and where the number came from. me: { level, group = party members, instance = bool }.
function UI.comboPredict(t, n, me)
	me = me or {}
	local ttk = S.combos and S.combos.ttk
	local base, from = 16, "typical"
	if type(ttk) == "table" then
		if type(ttk.names) == "table" and t.name and tonumber(ttk.names[t.name]) then base, from = tonumber(ttk.names[t.name]), "your kills"
		elseif tonumber(ttk.default) then
			base, from = tonumber(ttk.default), "your average"
		end
	end
	if from ~= "your kills" then                               -- no kills of this one on record: scale the usual time
		if t.elite then base = base * 3 end
		if me.level and t.level then
			local d = (t.level < 0) and 10 or (t.level - me.level)
			if d >= 3 then base = base * 1.5 elseif d <= -5 then base = base * 0.6 end
		end
	end
	if t.player then base, from = max(base, 30), "player" end      -- players heal, run and have far more health than a mob
	local secs = base * max(1, n or 1)
	local friends = tonumber(me.group) or 0
	if friends > 0 then
		-- how many of them are actually on this one, when that can be seen; otherwise assume the whole group
		local on = tonumber(t.focus)
		if on then friends = min(friends, on); from = "group, " .. friends .. " with you on it" else from = "group of " .. (friends + 1) end
		secs = secs / (1 + friends * 0.8)
	end
	secs = floor(secs + 0.5)
	return secs, (secs < 6 and friends > 0) and "burst" or ((secs < 10) and "short" or ((secs > 25) and "long" or "normal")), from
end
-- the decision table: situation -> title, icon sequence, and the action for every other enemy
function UI.comboFor(threats, pet, me)
	if not threats[1] then return nil end
	me = me or {}
	-- engaged: the target and whoever is fighting him, his demon or his party. watching: enemy players in view who have not started
	local all, watching = threats, {}
	threats = {}
	local pets = {}
	for _, x in ipairs(all) do
		if x.idle and x.playerPet then pets[#pets + 1] = x
		elseif x.idle then watching[#watching + 1] = x
		else threats[#threats + 1] = x end
	end
	local quiet = #threats == 0
	if quiet then threats[1] = watching[1] end
	local t = threats[1]
	S.comboMainKey = t and t.guid or nil                       -- the DoT timers read "target" only for this key
	if not t then                                              -- only an enemy player's pet or totem in view: its owner is close
		if not pets[1] then return nil end
		return { title = "Enemy pet in view", seq = onlyKnown({ "Fear", "Bane of Agony", "Corruption" }), note = pets[1].name .. " belongs to an enemy player. Its owner is close: look around.",
			others = {}, players = {}, pets = pets }
	end
	-- In a group the pack belongs to the tank: only the target and what is on him or his demon decide the row, and the rest is
	-- listed after those. Enemies with the same name fold into one row with a count, and the list stops at a few rows.
	local grouped = (tonumber(me.group) or 0) > 0
	do
		local mine, theirs = { t }, {}
		for i = 2, #threats do
			local o = threats[i]
			if o.onMe or o.onPet or not grouped then mine[#mine + 1] = o else theirs[#theirs + 1] = o end
		end
		table.sort(theirs, function(a, b) return (a.castingNow and 1 or 0) > (b.castingNow and 1 or 0) end)
		local folded, byName, extra = { t }, {}, 0
		local function fold(list, counts)
			for i = (list == mine) and 2 or 1, #list do
				local o = list[i]
				local first = (not o.player) and byName[o.name]
				if first then first.count = (first.count or 1) + 1; first.casting = first.casting or o.casting; first.castingNow = first.castingNow or o.castingNow
				else
					if not o.player then byName[o.name] = o end
					o.counts = counts
					folded[#folded + 1] = o
				end
			end
		end
		local cap = 7                                            -- the target and six more rows
		if #mine + #theirs <= cap then                           -- they fit: one row each, so each shows what is on it
			for i = 2, #mine do mine[i].counts = true; folded[#folded + 1] = mine[i] end
			for _, o in ipairs(theirs) do o.counts = false; folded[#folded + 1] = o end
		else
			fold(mine, true); byName = {}; fold(theirs, false)     -- too many: same-named ones share a row; one on him never hides in the tank's pack
		end
		threats = {}
		for i, o in ipairs(folded) do if i <= cap or o.player then threats[#threats + 1] = o else extra = extra + (o.count or 1) end end
		me.more = extra
	end
	local n = 1
	for i = 2, #threats do if threats[i].counts then n = n + (threats[i].count or 1) end end
	local res = { others = {}, players = {}, more = me.more, grouped = grouped }
	local cc = (pet == "Succubus" and knows("Seduction")) and "Seduction" or "Fear"
	local players = 0
	for _, x in ipairs(threats) do if x.player then players = players + 1 end end
	local stronger = t.player and me.level and t.level and (t.level < 0 or t.level >= me.level + 5)
	local filler = { "Drain Life", "Shadow Bolt", "Shoot" }
	if stronger then
		res.title = "Stronger player: get away"
		-- No DoTs here: in his own logs (28 Nov 2026 - 1 Jan 2027) 6 to 9% of DoT ticks on a Feared player ended the Fear, so three DoTs
		-- bring him back in a few seconds. Curse of Exhaustion (30% slow, 12 sec) does no damage.
		res.seq = onlyKnown((players >= 2) and { "Howl of Terror", "Death Coil", "Fear", "Curse of Exhaustion" } or { "Death Coil", "Fear", "Curse of Exhaustion" })
		res.note = "Fear" .. (knows("Curse of Exhaustion") and ", slow him" or "") .. " and run out of sight. No DoTs: a tick can break the Fear. Do not trade with him."
	elseif players >= 2 then
		res.title = players .. " players"
		res.seq, res.note = onlyKnown({ "Howl of Terror", "Fear", "Bane of Agony", "Corruption", "Curse of Exhaustion", "Drain Life" }), (knows("Howl of Terror") and "Two or more inside 10 yd: Howl them. " or "") .. "DoT this one, Fear the other (a DoT tick can break a Fear), move toward guards or leave."
	elseif t.player then
		local c = PVP_COMBO[t.class or ""] or { { "Bane of Agony", "Corruption", "Fear", "Drain Life" }, "DoT, Fear, drain." }
		do   -- the researched matchup row (PvPCoach.lua), when that file loaded
			local okR, r = pcall(function() return UI.pvpRow and UI.pvpRow(t.class) end)
			if okR and type(r) == "table" and type(r[1]) == "table" and #r[1] > 0 then
				c = r
				local okL, pl = pcall(function() return UI.pvpPlan and UI.pvpPlan(t.class) end)
				if okL and type(pl) == "table" then res.plan = pl; c = { r[1], "" } end      -- drawn as steps, so the note keeps only what the plan does not say
			end
		end
		res.title = (quiet and "Player nearby" or "Player") .. (t.class and CLASS_NAME[t.class] and (": " .. CLASS_NAME[t.class]) or "") .. (n > 1 and (" + " .. (n - 1) .. " more") or "")
		res.seq, res.note, res.tuned = rowFor("pvp:" .. (t.class or "?"), c[1], c[2])
		while #res.seq > 6 do                                    -- six slots: the cast-time and low-damage DoTs go before control or the drain
			local cut
			for _, d in ipairs({ "Immolate", "Searing Pain", "Siphon Life" }) do
				for i, nm in ipairs(res.seq) do if nm == d then cut = i end end
				if cut then break end
			end
			table.remove(res.seq, cut or #res.seq)
		end
		-- Wrack only against classes without an interrupt or silence (Hunter, Paladin, Druid in this ruleset)
		if UI.WRACK_SAFE[t.class or ""] and knows("Wrack") then
			UI.addWrack(res.seq); UI.comboTrim(res.seq)
			res.wrackNote = " He cannot interrupt: Wrack after your DoTs (full 6 sec)."
			res.note = (res.note or "") .. res.wrackNote
		end
		do   -- his spec, from WarlockSense's out-of-combat inspect (added 28 Dec 2026): shown in the title, and a healer or tank changes the plan
			local okS, sp, role = pcall(function()
				local db = rawget(_G, "WarlockSenseDB")
				local rec = type(t.name) == "string" and db and db.inspect and db.inspect[t.name]
				if not (rec and type(rec.spec) == "number" and rec.spec > 0 and GetSpecializationInfoByID) then return nil end
				local _, nm, _, _, rl = GetSpecializationInfoByID(rec.spec)
				return nm, rl
			end)
			if okS and type(sp) == "string" and not (issecretvalue and issecretvalue(sp)) then
				res.title = res.title .. " (" .. sp .. ")"
				if role == "HEALER" then
					if knows("Curse of Tongues") then                -- a healer stands and casts: slow the heals, not the feet
						local tongues = false
						for _, nm in ipairs(res.seq) do if nm == "Curse of Tongues" then tongues = true end end
						for i, nm in ipairs(res.seq) do if not tongues and (nm == "Curse of Exhaustion" or nm == "Curse of Weakness") then res.seq[i] = "Curse of Tongues"; tongues = true end end
					end
					res.note = "Healer: Curse of Tongues on him, Spell Lock his big heal, keep every DoT up so he heals instead of casting. " .. (res.note or "")
				elseif role == "TANK" then res.note = "Tank spec: low damage, long fight. Full DoTs and drain; do not waste Death Coil early. " .. (res.note or "") end
			end
		end
	elseif n >= 4 then
		res.title = n .. " on you: too many"
		res.seq, res.note = onlyKnown({ "Howl of Terror", "Fear", "Bane of Agony", "Corruption", "Rain of Fire", "Drain Life" }), (knows("Howl of Terror") and "Howl when 3 are on you inside 10 yd (40 sec cooldown). " or "") .. "Fear one, DoT the rest, back away. Leave if it turns."
	elseif n == 3 then
		res.title = "3 enemies"
		res.seq, res.note, res.tuned = rowFor("three", { "Howl of Terror", "Fear", "Bane of Agony", "Corruption", "Rain of Fire" }, (knows("Howl of Terror") and "All three on you inside 10 yd: Howl. " or "") .. "Fear one. Corruption on each. Rain of Fire if they stand together.")
	elseif n == 2 then
		res.title = "2 enemies"
		res.seq, res.note, res.tuned = rowFor("two", { "Corruption", "Bane of Agony", "Drain Life" }, "DoT this one, " .. cc .. " the other, demon on this one. Drain Life fills and heals.")
	elseif t.elite or (me.level and t.level and (t.level < 0 or t.level >= me.level + 3)) then
		res.title = t.elite and "Elite" or "Strong enemy"
		res.seq, res.note, res.tuned = rowFor("elite", { "Amplify Curse", "Bane of Agony", "Curse of Weakness", "Corruption", "Immolate", "Drain Life" }, "Long fight: every DoT, a curse, drain to stay up.")
	else
		res.title = "One enemy"
		res.seq, res.note, res.tuned = rowFor("one", { "Corruption", "Bane of Agony", "Drain Life" }, "Demon in first. Drain Life fills and heals. Wand to finish.")
	end
	-- size the row to the fight: nothing that needs 15 to 24 seconds on something that dies in 8, the long-fight row on something that lasts
	-- in a group the fight lasts until the whole pack is dead, not only what is on him
	local pack = 0
	for _, x in ipairs(all) do if not x.idle and not x.player and not x.playerPet then pack = pack + 1 end end
	local secs, len, from = UI.comboPredict(t, quiet and 1 or (grouped and max(n, pack) or n), me)
	res.predict = { secs = secs, len = len, from = from }
	-- only a number with something behind it changes the row: his own kills of this mob, or friends hitting it too. His overall
	-- average says little about one particular mob, so then the normal row stays.
	local sure = from == "your kills" or from:sub(1, 5) == "group"
	res.predict.sure = sure
	if sure and not t.player and not stronger and n <= 3 then
		if len == "burst" then                                  -- several friends on it: it dies before a DoT pays, so only direct damage
			res.seq, res.tuned = onlyKnown({ "Shadow Bolt", "Searing Pain", "Shoot" }), nil
			res.note = "Everyone is on this one: it dies in seconds. Direct damage only, no DoTs."
		elseif len == "short" then
			res.seq, res.tuned = onlyKnown((n >= 2) and { "Corruption", "Fear", "Shoot" } or { "Corruption", "Shoot" }), nil
			res.note = "Short fight: no Bane of Agony or Immolate, they would not finish. Corruption, then the wand (mana stays for the next pull)."
		elseif len == "long" and n == 1 and not t.elite and res.title == "One enemy" then
			res.seq, res.note, res.tuned = rowFor("elite", { "Amplify Curse", "Bane of Agony", "Curse of Weakness", "Corruption", "Immolate", "Drain Life" }, "Long fight: every DoT, a curse, drain to stay up.")
		end
	end
	if quiet and #watching >= 2 and not stronger then res.title = #watching .. " players nearby"; res.note = "Row is for the first one. Click a face to target. " .. res.note end
	if t.player and t.race == "Scourge" and (function() for _, x in ipairs(res.seq) do if x == "Fear" then return true end end end)() then
		res.note = res.note .. " Undead: Will of the Forsaken breaks your first Fear (2 min cooldown). Fear again once he has used it."
	end
	if quiet and t.player and not stronger then                   -- out of combat: get ready before anyone starts
		local prep, why, ready = UI.pvpPrep(me, t, pets)
		for i = #prep, 1, -1 do table.insert(res.seq, 1, prep[i]) end
		UI.comboTrim(res.seq)
		if why ~= "" then res.note = why .. " " .. res.note end
		if not ready then res.title = "Not ready! " .. res.title; res.notReady = true end
	end
	res.now = (not quiet) and UI.comboNow(t) or nil
	if res.now and res.now.immune then                         -- he cannot be Feared right now: take Fear out of the row
		local kept = {}
		for _, nm in ipairs(res.seq) do if nm ~= "Fear" and nm ~= "Seduction" and nm ~= "Howl of Terror" then kept[#kept + 1] = nm end end
		res.seq = kept
	end
	if me.instance then
		local kept = {}
		for _, nm in ipairs(res.seq) do if nm ~= "Fear" and nm ~= "Howl of Terror" then kept[#kept + 1] = nm end end
		res.seq = kept
		if n >= 2 then res.note = "Something is on you: stop casting on it and run to the tank. No Fear in a dungeon." end
	end
	-- The spells he under-used, each added at the moment it pays (his fights: a curse in 18 of 142 long fights, Amplify Curse in 4,
	-- Siphon Life never, Rain of Fire in 13 of 69 pulls of 3 or more and none in his last dungeon). Never in a fight that ends in seconds.
	if not quiet and not stronger and not t.player and len ~= "burst" then
		res.pack = pack                                          -- every enemy in the fight, his own and the ones the tank holds
		local short = sure and len == "short"
		local long = (sure and len == "long") or t.elite or (me.level and t.level and (t.level < 0 or t.level >= me.level + 3)) and true or false
		local function has(nm) for _, x in ipairs(res.seq) do if x == nm then return true end end return false end
		local function hasCurse() for _, x in ipairs(res.seq) do if x:sub(1, 9) == "Curse of " then return true end end return false end
		local function after(names)                              -- the place right after the last of these in the row
			local at = 0
			for i, x in ipairs(res.seq) do for _, nm in ipairs(names) do if x == nm then at = i end end end
			return at + 1
		end
		-- Amplify Curse: free and off the global cooldown, Bane of Agony hits 50% harder; first, in a fight long enough for the bane
		if long and knows("Amplify Curse") and has("Bane of Agony") and not has("Amplify Curse") then table.insert(res.seq, 1, "Amplify Curse") end
		-- a curse on everything that lasts (a bane and a curse sit together): Elements in a group (more spell damage for every caster),
		-- Weakness on a hard hitter when alone
		-- one curse, chosen for this enemy (UI.pickCurse); a curse that the row came with is replaced by the right one
		if not short then
			local phys, casters = UI.partyMix()
			local curse, why = UI.pickCurse(t, { grouped = grouped, long = long, n = n, short = short, physical = phys, casters = casters, known = knows, fear = has("Fear") })
			if curse then
				for i = #res.seq, 1, -1 do if CURSES[res.seq[i]] and res.seq[i] ~= curse then table.remove(res.seq, i) end end
				if not has(curse) then table.insert(res.seq, math.min(#res.seq + 1, after({ "Bane of Agony", "Corruption" })), curse) end
				res.curse, res.curseWhy = curse, why
				res.note = res.note .. " " .. curse:gsub("^Curse of ", "") .. ": " .. why .. "."
			end
		end
		-- Siphon Life: his talent, a DoT that heals him; only where its 30 seconds can run
		if long and knows("Siphon Life") and not has("Siphon Life") then table.insert(res.seq, math.min(#res.seq + 1, after({ "Corruption" })), "Siphon Life") end
		-- Wrack after the three DoTs, on one or two enemies, in a fight long enough for its 6 sec (not short, not a burst)
		-- Not in a pack of 3 or more (the tank's too): there Rain of Fire did 609 damage a second of casting against Wrack's 285 in his
		-- own fights, and Wrack and Siphon Life pushed its icon off the row.
		if n <= 2 and pack < 3 and not short and knows("Wrack") then
			UI.addWrack(res.seq)
			res.wrackNote = " Wrack after Corruption, Agony and Siphon Life: channel all 6 sec; Drain Life instead when you need health."
			res.note = res.note .. res.wrackNote
		end
		-- Rain of Fire on 3 or more standing together: on him alone, or held by the tank in a group. The icon fades under 25% mana.
		if pack >= 3 and not short and knows("Rain of Fire") then
			if not has("Rain of Fire") then table.insert(res.seq, math.min(#res.seq + 1, after({ "Bane of Agony", "Corruption" })), "Rain of Fire") end
			res.rof = true
			res.note = res.note .. " " .. pack .. " together: Rain of Fire on the pack once the main target has its DoTs."
		end
		-- Hellfire when he is alone with 3 or more around him, or in a dungeon once the tank holds 3 or more (the top Forever Affliction
		-- dungeon logs on Archon do 20-40% of their damage with it); never in an open-world group without a healer: it burns him
		if pack >= 3 and (not grouped or me.instance) and not short and knows("Hellfire") and not has("Hellfire") then
			res.seq[#res.seq + 1] = "Hellfire"
			if me.instance then
				res.note = res.note .. " Hellfire on the tank once the pack is grouped up."
				for i = #res.seq, 1, -1 do if #res.seq > 6 and (res.seq[i] == "Drain Life" or res.seq[i] == "Siphon Life") then table.remove(res.seq, i) end end   -- single-target fillers give way to it
			end
		end
		UI.comboTrim(res.seq)
	end
	if t.player and not stronger then UI.addAmplify(res.seq)
	elseif not t.player and not quiet and not (sure and (len == "short" or len == "burst")) and ((sure and len == "long") or t.elite or (me.level and t.level and (t.level < 0 or t.level >= me.level + 3))) then UI.addAmplify(res.seq) end
	-- One Fear at a time: a second one frees the first. Against mobs or two players the other enemy gets it and this one the DoTs
	-- (their ticks can break a Fear); a lone player, or one to run from, keeps it.
	local function takesCC(o)
		if o.playerPet and o.demon and knows("Banish") then return false end
		if o.player then return knows("Fear") and true or false end
		return players < 2 and (cc ~= "Seduction" or o.humanoid) and true or false
	end
	local mainFear = false
	if t.player and (stronger or players < 2) then
		for _, nm in ipairs(res.seq) do if nm == "Fear" then mainFear = true end end
	elseif not me.instance then
		local other = false
		for i = 2, #threats do if takesCC(threats[i]) then other = true end end
		if other then for i = #res.seq, 1, -1 do if res.seq[i] == "Fear" then table.remove(res.seq, i) end end end
	end
	UI.agonyFirst(res.seq)
	if not quiet and not stronger and len ~= "burst" and knows("Shadow Bolt") and me.trance then
		if (UI.comboLeft("Fear", t.guid) or 0) > 0.5 then res.note = "Shadow Trance: hold the Shadow Bolt, it would break his Fear. " .. res.note
		else
			res.seq = UI.tranceRow(res.seq)
			res.note = "Shadow Trance: instant Shadow Bolt once the DoTs are on. " .. res.note
		end
	end
	if not quiet then                                          -- the row keeps its order; each icon shows whether it is up, cooling down or next
		local st = UI.comboStates(res.seq, t.guid)
		local open = false
		for _, x in ipairs(st) do if x.state == "next" or x.state == "ready" or x.state == "casting" then open = true end end
		if not open and not stronger then                        -- everything is up: add what to press meanwhile
			local f = onlyKnown(filler)[1]
			if f then res.seq[#res.seq + 1] = f; st = UI.comboStates(res.seq, t.guid) end
		end
		res.states = st
		for _, x in ipairs(st) do if x.state == "hold" then      -- the advice to Wrack gives way while he is Feared
			local a, b = (res.note or ""):find(res.wrackNote or "\0", 1, true)
			if a then res.note = res.note:sub(1, a - 1) .. res.note:sub(b + 1) end
			res.note = "Feared: no Wrack, it breaks Fear. Let the DoTs tick, Life Tap if you need mana. " .. (res.note or "")
			break
		end end
	end
	res.wantShard = (not t.player) and me.shards == 0
	if not t.player and me.shards == 0 and knows("Drain Soul") then res.seq[#res.seq + 1] = "Drain Soul"; res.note = res.note .. " Last hit with Drain Soul: you have no shard." end
	-- what each other enemy gets: the first one is crowd controlled, the rest get the Bane of Agony first
	local ccUsed = (me.instance or mainFear) and true or false                -- no Fear in a dungeon: a feared mob runs into the next pack
	for i = 2, #threats do
		local o = threats[i]
		local act
		if o.playerPet and o.demon and knows("Banish") then act = "Banish"; res.banish = o.name        -- his demon out of the fight for 20 sec
		elseif not ccUsed and takesCC(o) then act, ccUsed = o.player and "Fear" or cc, true
		else act = (knows("Bane of Agony") and "Bane of Agony") or (knows("Corruption") and "Corruption") or nil end
		-- his own small row: the control first, then the DoTs (nothing after Seduction: damage breaks it)
		local oseq = { act }
		if act ~= "Seduction" and act ~= "Banish" then for _, x in ipairs(onlyKnown({ "Bane of Agony", "Corruption", "Immolate" })) do if x ~= act and #oseq < 4 then oseq[#oseq + 1] = x end end end
		-- its own curse, when its kind calls for one (a caster: Tongues; something hitting him: Weakness); never over a Fear
		if act ~= "Seduction" and act ~= "Fear" and act ~= "Banish" and not o.player then
			local oc = UI.pickCurse(o, { grouped = grouped, long = (res.predict and res.predict.len == "long") or false, n = n, short = (res.predict and res.predict.sure and (res.predict.len == "short" or res.predict.len == "burst")) or false, known = knows, fear = false })
			if oc and (o.casting or o.onMe or o.onPet or (DB.mobKinds and DB.mobKinds[o.name or ""])) and oc ~= "Curse of the Elements" and oc ~= "Curse of Recklessness" then
				table.insert(oseq, math.min(3, #oseq + 1), oc)
				while #oseq > 4 do table.remove(oseq) end
			end
		end
		local ost = UI.comboStates(oseq, o.guid, o.unit)
		for _, x in ipairs(ost) do if x.state == "next" then x.state = "ready" end end      -- only the main row says what to press next
		o.action, o.seq, o.states = act, oseq, ost
		if not o.player then
			res.others[#res.others + 1] = { name = o.name .. ((o.count or 1) > 1 and (" x" .. o.count) or ""), action = act, seq = oseq, states = ost, unit = o.unit, onMe = o.onMe, onPet = o.onPet and not o.onMe, player = o.player,
				onParty = (not o.onMe and not o.onPet) and o.onParty or nil, partyOn = (not o.onMe and not o.onPet and not o.onParty) and o.partyOn or nil, casting = o.casting, castingNow = o.castingNow }
		end
	end
	res.main = { unit = t.unit, name = t.name, class = t.class, player = t.player, guid = t.guid }
	-- every enemy player in view gets a face he can click to target: engaged ones first, then the ones only watching
	local function face(o)
		res.players[#res.players + 1] = { name = o.name, class = o.class, level = o.level, action = o.action, seq = (o ~= t) and o.seq or nil, states = o.states, unit = o.unit, isTarget = o.isTarget, idle = o.idle, onMe = o.onMe,
			onPet = o.onPet and not o.onMe, onParty = (not o.onMe and not o.onPet) and o.onParty or nil, casting = o.casting, castingNow = o.castingNow, history = UI.pvpHistory(o.name) }
	end
	for _, o in ipairs(threats) do if o.player then face(o) end end
	for _, o in ipairs(watching) do if o ~= t then face(o) end end
	res.pets = pets
	return res
end
function UI.comboReminders()
	local out = {}
	if truthy(call(UnitAffectingCombat, "player")) or truthy(call(UnitIsDeadOrGhost, "player")) or truthy(call(UnitOnTaxi, "player")) then return out end
	local function buff(name)
		local found = false
		pcall(function()
			if AuraUtil and AuraUtil.FindAuraByName then found = AuraUtil.FindAuraByName(name, "player") ~= nil
			elseif UnitBuff then for i = 1, 40 do local b = UnitBuff("player", i); if not b then break end; if b == name then found = true end end end
		end)
		return found
	end
	local armor = knows("Demon Armor") and "Demon Armor" or (knows("Demon Skin") and "Demon Skin" or nil)
	if armor and not buff(armor) and not buff("Demon Skin") and not buff("Demon Armor") then out[#out + 1] = { spell = armor, text = "Buff: " .. armor } end
	if not truthy(call(UnitExists, "pet")) and not truthy(call(IsMounted)) and knows("Summon Imp") then out[#out + 1] = { spell = "Imp", text = "Summon your demon" } end
	local count = (C_Item and C_Item.GetItemCount) or GetItemCount
	local function have(ids) local nHave = 0; for _, id in ipairs(ids) do local ok, c = pcall(count, id); nHave = nHave + ((ok and plainNum(c)) or 0) end; return nHave end
	local shards = have({ 6265 })
	if knows("Create Healthstone") and have({ 5512, 19004, 19005, 5511, 19006, 19007, 5509, 19008, 19009, 5510, 19010, 19011, 9421, 19012, 19013 }) == 0 then
		out[#out + 1] = { spell = "Healthstone", text = shards > 0 and "Make a Healthstone" or "Healthstone: needs a Soul Shard" }
	end
	if shards == 0 and knows("Drain Soul") then out[#out + 1] = { spell = "Drain Soul", text = "No Soul Shard: Drain Soul the next kill" } end
	return out
end
local function petFamily()
	local ok, fam = pcall(UnitCreatureFamily, "pet")
	return ok and plainStr(fam) or nil
end
-- Casting too slowly was the biggest measured loss (fights under 14 casts a minute did 17 DPS, over 22 did 30). In a fight, when he has
-- cast nothing for IDLE_AT seconds (longer while he is moving, when only instants are possible), the window turns red and says so.
-- Returns whole seconds idle, or nil. Pure: everything it needs is passed in.
local IDLE_AT, IDLE_AT_MOVING = 3.0, 5.0
function UI.idleSeconds(t, lastCast, combatAt, casting, moving, inCombat, controlled, dead, atThreshold)
	if not inCombat or casting or controlled or dead then return nil end
	local since = t - max(lastCast or 0, combatAt or 0)
	if since >= (atThreshold or (moving and IDLE_AT_MOVING or IDLE_AT)) then return floor(since) end
	return nil
end
local function buildCombo()
	S.rangeWanted = false          -- the range ruler shows only while the combo window holds it (set on every build, drawn or not)
	if DB.hideCombo then return nil end
	local threats = UI.comboThreats()
	local shards
	pcall(function() shards = plainNum(((C_Item and C_Item.GetItemCount) or GetItemCount)(6265)) end)
	local group = 0
	pcall(function() if IsInGroup and IsInGroup() then group = max(0, (plainNum(GetNumGroupMembers()) or 1) - 1) end end)
	local inst = false
	pcall(function() local a, kind = IsInInstance(); inst = (a == true or a == 1) and (kind == "party" or kind == "raid") end)
	local trance = false                                        -- his own buff: the game shows the player's auras to addons
	pcall(function()
		local r = AuraUtil and AuraUtil.FindAuraByName and AuraUtil.FindAuraByName("Shadow Trance", "player", "HELPFUL")
		trance = r ~= nil and not (issecretvalue and issecretvalue(r))
	end)
	if not trance and UI.tranceUp then trance = UI.tranceUp() end    -- in a fight the game hides his buffs; ComboCast.lua reads the proc signal instead
	-- his readiness before a player fight (29 Dec 2026: he started a fight with a level 33 Warlock at 61% health, no Demon Armor, no
	-- demon and no shard, and died with the Warlock on 13%): health share, his armor buff, his demon. nil where the game hides it.
	local hpPct, armorUp
	pcall(function()
		local h, m = plainNum(UnitHealth("player")), plainNum(UnitHealthMax("player"))
		if h and m and m > 0 then hpPct = h / m end
	end)
	pcall(function()
		if AuraUtil and AuraUtil.FindAuraByName then
			local a = AuraUtil.FindAuraByName("Demon Armor", "player", "HELPFUL") or AuraUtil.FindAuraByName("Demon Skin", "player", "HELPFUL")
			if not (issecretvalue and issecretvalue(a)) then armorUp = a ~= nil end
		end
	end)
	local combo = UI.comboFor(threats, petFamily(), { level = plainNum(call(UnitLevel, "player")), shards = shards, group = group, instance = inst, trance = trance,
		hp = hpPct, armor = armorUp, pet = truthy(call(UnitExists, "pet")) })
	local rem = (not combo) and UI.comboReminders() or {}
	if combo and combo.players and #combo.players > 0 and not inst and now() - (S.pvpWarnAt or 0) > 90 then      -- an enemy player in view, out in the world
		local pl = combo.players[1]
		S.pvpWarnAt = now()
		pcall(UI.mentorSay, strfmt("Enemy player in view: %s%s%s. %s", tostring(pl.name), pl.class and CLASS_NAME[pl.class] and (" the " .. CLASS_NAME[pl.class]) or "", (pl.level and pl.level > 0) and (" lvl " .. pl.level) or " (lvl ??: probably much stronger)",
			(pl.history and pl.history.deaths and pl.history.deaths > 0) and "He has killed you before." or "Keep Fear and a Healthstone ready."))
		if not DB.noIdleSound then pcall(playSound, "ping") end
	end
	-- idle counts from the moment anyone in his party (or his demon) is in the fight, not from his own first hit
	local idle
	if not DB.noIdle then
		local moving = false
		pcall(function() local sp = GetUnitSpeed("player"); moving = type(sp) == "number" and not (issecretvalue and issecretvalue(sp)) and sp > 0 end)
		local lost = false
		pcall(function() lost = (C_LossOfControl and C_LossOfControl.GetActiveLossOfControlDataCount and (C_LossOfControl.GetActiveLossOfControlDataCount() or 0) > 0) and true or false end)
		local mine = truthy(call(UnitAffectingCombat, "player"))
		local fight = mine or S.groupCombatAt ~= nil
		idle = UI.idleSeconds(now(), S.lastCastAt, S.groupCombatAt or S.combatAt, S.myCasting ~= nil or S.myChannel, moving, fight, lost, truthy(call(UnitIsDeadOrGhost, "player")), DB.idleAt)
	end
	local deathNote = S.deathNote and now() - S.deathNote.at < 120 and S.deathNote.text or nil
	local between = (not combo) and ((S.lastRank and now() - (S.lastRank.at or 0) < 900 and truthy(call(UnitExists, "party1"))) or deathNote)
	if not combo then pcall(UI.dotWatchStep, nil) end
	if not combo and #rem == 0 and not idle and not between then return nil end
	local kids = {}
	local function add(c) kids[#kids + 1] = c end
	if not combo then S.castSeq = {} end
	if combo then
		local function cellFor(name, st, size)
			st = st or {}
			local cell = { type = "icon", spell = SPELL_IDS[name], tip = name, iconSize = size }
			if st.state == "up" then cell.dim = true; cell.tick = true; cell.badge = (st.est and "~" or "") .. tostring(floor(st.left + 0.5)); cell.badgeColor = "#5fd35f"; cell.tip = name .. ": on the target, do not recast"
			elseif st.state == "cd" then cell.dim = true; cell.tick = true; cell.badge = (st.left >= 60) and (tostring(floor(st.left / 60 + 0.5)) .. "m") or tostring(floor(st.left + 0.5)); cell.badgeColor = "#ff5a36"; cell.tip = name .. ": on cooldown"
			elseif st.state == "hold" then cell.dim = true; cell.badge = (st.est and "~" or "") .. tostring(floor(st.left + 0.5)); cell.badgeColor = "#ff3b30"; cell.tip = name .. ": hold, it breaks his Fear. Let the DoTs tick"
			elseif st.state == "casting" then cell.glow = "#ffffff"; cell.tip = name .. ": casting now"
			elseif st.state == "next" then cell.glow = "#f5c518"; cell.tip = name .. ": press this next" end
			-- just cast on the target: green for a moment, so an instant spell is seen going off
			local lc = S.lastCast
			if st.state ~= "casting" and lc and lc.spell == name and combo.main and lc.key == combo.main.guid and now() - lc.at < 1.2 then cell.glow = "#5fd35f"; cell.tip = name .. ": just cast on the target" end
			-- it was resisted / missed / immune: red until he casts it again (UI.comboCombatText)
			local lm = S.lastMiss
			if st.state ~= "casting" and st.state ~= "hold" and lm and lm.spell == name and combo.main and lm.key == combo.main.guid and now() - lm.at < 6 then
				if st.state == "cd" then cell.tip = name .. ": " .. string.lower(lm.kind or "missed") .. ", and the game still put it on cooldown"   -- a real cooldown stays
				elseif lm.kind == "IMMUNE" then cell.glow = nil; cell.dim = true; cell.tick = nil; cell.badge = "!"; cell.badgeColor = "#ff3b30"; cell.tip = name .. ": he is immune to it right now, do not recast yet"
				else
					cell.glow = "#ff3b30"; cell.dim = nil; cell.tick = nil; cell.badge = "!"; cell.badgeColor = "#ff3b30"
					cell.tip = name .. ": " .. string.lower(lm.kind or "missed") .. " - recast it"
				end
			end
			return cell, st.state
		end
		local blink = floor(now() * 2) % 2 == 0                     -- half a second on, half off
		local longFight = not (combo.predict and combo.predict.sure and (combo.predict.len == "short" or combo.predict.len == "burst"))
		-- Rain of Fire not cast although a pack has been standing there: pulse it (again 12 seconds after each cast, when it has run out)
		local rofDue = false
		if combo.rof then
			S.rofSince = S.rofSince or now()
			local cast = (S.rofCastAt or 0) > S.rofSince
			rofDue = now() - (cast and S.rofCastAt or S.rofSince) >= (cast and 12 or 5)
		else S.rofSince, S.rofPinged = nil, nil end
		-- the picture of an enemy: class icon for a player, his own face for anything else; a click targets him
		local function faceFor(o, size)
			local cls = o.class and CLASS_NAME[o.class]
			local face = { type = "icon", iconSize = size, targets = (o.tname or o.name) and { o.tname or o.name } or nil, tip = o.name,
				texture = cls and ("ClassIcon_" .. cls) or ((not o.unit) and "Ability_DualWield" or "INV_Misc_QuestionMark"), portrait = (not cls) and o.unit or nil }
			local sp, phase = UI.castOn(o.guid)                    -- which spell is going on this one right now
			if sp then face.over = { spell = sp, color = CAST_COLOR[phase] }; face.glow = CAST_COLOR[phase]; face.tip = (o.name or "") .. ": " .. sp end
			return face
		end
		local cells = {}
		if combo.main then cells[1] = faceFor(combo.main, 30) end
		-- nearly dead: a new DoT cannot pay any more. Under the threshold the DoTs not yet cast fade and the finishers light up.
		local len = combo.predict and combo.predict.len or "normal"
		local thr = (len == "long") and 0.12 or 0.25
		S.comboThr = thr                                           -- the enemy rows put their notch at the same point
		do   -- the game hides Divine Shield and Ice Block in a fight; his own spell bouncing off shows it
			local lm = S.lastMiss
			if not combo.now and lm and lm.kind == "IMMUNE" and combo.main and lm.key == combo.main.guid and now() - lm.at < 6 then
				combo.now = { texture = "Spell_Holy_DivineIntervention", text = combo.main.player and "Immune: stop spending, DoT again when it drops" or ("Immune to " .. tostring(lm.spell) .. ": use something else") }
			end
		end
		-- click-to-cast (ComboCast.lua, 28 Dec 2026): the game forbids re-aiming a cast button in a fight, so from the pull the row keeps
		-- the spells its buttons were aimed at; their states (next, on him, cooldown) still update. What he sees is what a click casts.
		if S.castLock and #S.castLock > 0 and truthy(call(InCombatLockdown)) then
			if combo.states then
				local missing
				combo.states, missing = UI.lockedStates(S.castLock, combo.seq, combo.states, combo.main and combo.main.guid)
				if missing and not combo.now and not (missing == "Shadow Bolt" and S.tranceBtn) then combo.now = { spell = missing, text = missing .. " now: from your own bars, this row was set at the pull" } end
			end
			combo.seq = S.castLock
		end
		-- the same spell never twice in the row (whatever built it: a tuned row from the mentor, a curse added for this enemy, the
		-- row frozen at the pull); its timer state goes with it
		do
			local seen, seq2, st2 = {}, {}, combo.states and {} or nil
			for i, nm in ipairs(combo.seq) do
				if not seen[nm] then seen[nm] = true; seq2[#seq2 + 1] = nm; if st2 then st2[#seq2] = combo.states[i] end end
			end
			if #seq2 < #combo.seq then S.rowDupes = (S.rowDupes or 0) + 1; combo.seq = seq2; if st2 then combo.states = st2 end end
		end
		pcall(UI.dotWatchStep, combo)
		pcall(UI.dotOrderStep, combo)
		S.castSeq = {}
		local live = combo.states ~= nil
		for i, name in ipairs(combo.seq) do
			if i > 6 then break end
			local cell, state = cellFor(name, combo.states and combo.states[i], 30)
			cell.castSlot = i; S.castSeq[i] = name
			if live and LASTING[name] and name ~= "Fear" and name ~= "Seduction" and name ~= "Curse of Exhaustion" and (state == "next" or state == "ready") then cell.hp = { unit = "target", mode = "above", thr = thr, fallback = 1 } end
			if name == "Wrack" and state ~= "hold" then cell.hp = { unit = "player", mode = "above", thr = 0.5, fallback = 1 }; cell.tip = "Wrack: after Corruption, Agony and Siphon Life are on, they tick twice as fast while you channel. Channel the full 6 sec. Fades under 50% health: Drain Life then (Wrack does not heal)." end
			if name == "Howl of Terror" then cell.tip = "Howl of Terror: fears up to 5 enemies within 10 yd, 40 sec cooldown. Shares its diminishing returns with Fear and Seduction." end
			if name == "Rain of Fire" or name == "Hellfire" then cell.hp = { unit = "player", power = true, mode = "above", thr = 0.25, fallback = 1 }; cell.tip = name .. ": on 3 or more together; it fades when your mana is under 25%" end
			-- Siphon Life and Drain Soul give the least damage per mana: they fade under 40% mana, when mana is better spent elsewhere
			if name == "Siphon Life" or name == "Drain Soul" then cell.hp = { unit = "player", power = true, mode = "above", thr = 0.40, fallback = 1 }; cell.tip = name .. ": low damage per mana, only while mana is above 40%"
				if name == "Siphon Life" and live and state ~= "up" then cell.mask = { unit = "target", thr = thr, peak = 1, color = "#14161a", frame = true }; cell.tip = cell.tip .. ". Covered when he is nearly dead" end
			end
			if name == "Rain of Fire" and rofDue and not S.rofPinged then S.rofPinged = true; if not DB.noIdleSound then pcall(playSound, "ping") end end
			if name == "Rain of Fire" and rofDue and state ~= "casting" then cell.glow = blink and "#ff3b30" or "#f5c518"; cell.badge = "!"; cell.badgeColor = "#ff3b30"; cell.tip = "Rain of Fire now: the pack is standing together" end
			-- a DoT in its last 3 seconds in a fight that goes on: flash it so it is recast as it ends, not seconds later
			local stI = combo.states and combo.states[i]
			-- Immolate has a 2 second cast, so it flashes earlier: recast it so the new one lands as the old one ends
			if longFight and stI and stI.state == "up" and stI.left <= (name == "Immolate" and 4.5 or 3) and LASTING[name] and name ~= "Fear" and name ~= "Seduction" and not CURSES[name] then
				cell.dim = nil; cell.glow = blink and "#ffffff" or "#f5c518"; cell.badgeColor = "#ff5a36"; cell.tip = name .. ": about to fall off, recast as it ends"
			end
			cells[#cells + 1] = cell
		end
		while #cells < 7 do cells[#cells + 1] = { type = "spacer", height = 1 } end
		add({ type = "row", gap = 4, children = cells })
		if live then
			add({ type = "hpbar", unit = "target", mark = thr, height = 5 })
			local strip = {}
			-- alone, the wand finishes (free); in a group the mob dies before mana matters, so a direct spell adds to his share
			local fin = combo.grouped and { "Shadow Bolt", "Searing Pain" } or {}
			if combo.wantShard and knows("Drain Soul") then fin = { "Drain Soul" } end
			for _, name in ipairs(onlyKnown(fin)) do
				if #strip < 2 then strip[#strip + 1] = { type = "icon", spell = SPELL_IDS[name], iconSize = 22, glow = "#f5c518", tip = name .. ": he is nearly dead, finish with this, no new DoTs", hp = { unit = "target", mode = "below", thr = thr, fallback = 0 }, castAs = name } end
			end
			if knows("Shoot") then strip[#strip + 1] = { type = "icon", spell = SPELL_IDS["Shoot"], iconSize = 22, glow = (#strip == 0) and "#f5c518" or nil, tip = "Wand: free damage to finish", hp = { unit = "target", mode = "below", thr = thr, fallback = 0 }, castAs = "Shoot" } end
			while #strip < 3 do strip[#strip + 1] = { type = "spacer", height = 1 } end
			-- Shadow Bolt, always the fourth (slot 10), so its button is aimed before the fight: dim until Shadow Trance makes it instant, then it flashes
			if knows("Shadow Bolt") then
				S.tranceBtn = true
				local cell = { type = "icon", spell = SPELL_IDS["Shadow Bolt"], iconSize = 28, castAs = "Shadow Bolt", dim = true, tip = "Shadow Bolt: lights up when Shadow Trance makes it instant (10 sec). Dim: it would be a normal slow cast." }
				if UI.tranceUp and UI.tranceUp() then
					cell.dim = nil
					if combo.main and (UI.comboLeft("Fear", combo.main.guid) or 0) > 0.5 then cell.glow = "#ff3b30"; cell.badge = "!"; cell.badgeColor = "#ff3b30"; cell.tip = "Shadow Trance: hold it, the hit can break his Fear"
					else cell.glow = blink and "#ffffff" or "#b36bff"; cell.badge = tostring(UI.tranceLeft() or ""); cell.tip = "Shadow Trance: instant Shadow Bolt now (missing instant DoTs first)" end
				end
				strip[#strip + 1] = cell
			else S.tranceBtn = nil; strip[#strip + 1] = { type = "spacer", height = 1 } end
			-- Life Tap, only when it is the right moment: mana at or under 30% (the game shows the icon), health over 55% (a red cover
			-- hides it below that: mana is low but he cannot afford it), in a fight that will last, with at most one enemy on him.
			local lastsLong = not (combo.predict and (combo.predict.len == "burst" or combo.predict.len == "short") and combo.predict.sure)
			local onMe = 0
			for _, o in ipairs(combo.others or {}) do if o.onMe then onMe = onMe + 1 end end
			if knows("Life Tap") and lastsLong and onMe <= 1 then
				strip[#strip + 1] = { type = "icon", spell = SPELL_IDS["Life Tap"], iconSize = 28, glow = "#4aa3ff",
					tip = "Life Tap now: your mana is low and your health can afford it. Fights that end with mana left do not need it; a short fight is not worth the global cooldown.",
					hp = { unit = "player", power = true, mode = "below", thr = 0.30, fallback = 0 }, mask = { unit = "player", thr = 0.55, peak = 0.8, color = "#3a0a0a" }, castAs = "Life Tap" }
			else strip[#strip + 1] = { type = "spacer", height = 1 } end
			-- his own health: the lifesavers light up when he is low
			for _, sv in ipairs({ { "Healthstone", 0.5 }, { "Drain Life", 0.6 } }) do
				local ok, stoneId, potion
				if sv[1] == "Healthstone" then                      -- only a stone he carries and can use now (it has its own cooldown)
					ok = false
					pcall(function()
						local cnt = (C_Item and C_Item.GetItemCount) or GetItemCount
						local cdf = (C_Container and C_Container.GetItemCooldown) or GetItemCooldown
						for _, id in ipairs({ 5512, 19004, 19005, 5511, 19006, 19007, 5509, 19008, 19009, 5510, 19010, 19011, 9421, 19012, 19013 }) do
							if (plainNum(cnt(id)) or 0) > 0 then
								local s, d = cdf(id)
								s, d = plainNum(s), plainNum(d)
								ok = not (s and d and d > 1.6 and s + d - now() > 0.5); stoneId = id
								return
							end
						end
					end)
				else ok = knows(sv[1]) end
				if sv[1] == "Healthstone" then
					local fight = truthy(call(InCombatLockdown))
					if not fight then
						if not ok and UI.healPotion then stoneId = UI.healPotion(); ok = stoneId ~= nil; potion = ok end
						S.lifeItem, S.lifePotion = ok and stoneId or nil, potion or nil
					elseif S.lifePotion and UI.healPotion and UI.healPotion() == S.lifeItem then ok, stoneId, potion = true, S.lifeItem, true
					elseif stoneId ~= S.lifeItem then ok = false end
				end
				strip[#strip + 1] = ok and { type = "icon", spell = (not potion) and SPELL_IDS[sv[1]] or nil, item = potion and stoneId or nil, iconSize = 22, glow = "#ff5a36", tip = (potion and "Healing potion" or sv[1]) .. ": your health is low", hp = { unit = "player", mode = "below", thr = sv[2], fallback = 0 }, castAs = stoneId and ("item:" .. stoneId) or sv[1] } or { type = "spacer", height = 1 }
			end
			for k, c in ipairs(strip) do if c.castAs and k <= 7 then c.castSlot = 6 + k; S.castSeq[6 + k] = c.castAs end end   -- click-to-cast, ComboCast.lua
			add({ type = "row", gap = 4, children = strip })
			-- the demon's abilities, pet attack and his ways out of control (ComboCast.lua): always the same seven places
			if UI.toolCells then local okT, tc = pcall(UI.toolCells, combo, blink); if okT and tc then add({ type = "row", gap = 4, children = tc }) end end
			-- the next enemy's first DoT, lit as soon as this one is nearly dead: the gap between mobs was the biggest idle loss.
			-- The row always takes the same height so the rows below do not move in a fight.
			local nx = combo.others and combo.others[1]
			if nx and nx.action and SPELL_IDS[nx.action] then
				add({ type = "icon", spell = SPELL_IDS[nx.action], iconSize = 22, glow = "#5fd35f", text = "[c=#5fd35f]Next: " .. nx.action .. " on " .. tostring(nx.name):gsub(" x%d+$", "") .. "[/c]",
					tip = "This one is nearly dead: start the next enemy now", hp = { unit = "target", mode = "below", thr = min(0.4, thr + 0.12), fallback = 0, withText = true } })
			else add({ type = "spacer", height = 25 }) end
		end
		-- The other enemies, one row each, inside this window. Everything above this point has a fixed height on purpose: the rows
		-- carry click-to-target buttons, and the game does not let those move during a fight.
		if not DB.hideRange then add({ type = "rangebar" }); S.rangeWanted = true end      -- live distance ruler for this matchup (fixed height, Range.lua)
		add({ type = "board", rows = S.boardMax or 0 })
		if combo.now then
			local nowAs = (combo.now.spell and knows(combo.now.spell) and combo.now.spell) or (tonumber(combo.now.item) and ("item:" .. combo.now.item)) or nil
			if nowAs then S.castSeq[14] = nowAs end
			add({ type = "icon", spell = (combo.now.spell and SPELL_IDS[combo.now.spell]) or combo.now.spellId, item = combo.now.item, texture = combo.now.texture, iconSize = 26, text = "[c=#ff5a36]" .. combo.now.text .. "[/c]", castSlot = nowAs and 14 or nil })
			if type(combo.now.also) == "table" then             -- the matchup coach's second and third hints (a potion, a buff to Devour)
				for i, x in ipairs(combo.now.also) do
					if i <= 2 and type(x) == "table" and x.text then
						local xAs = (x.spell and knows(x.spell) and x.spell) or (tonumber(x.item) and ("item:" .. x.item)) or nil
						if xAs then S.castSeq[14 + i] = xAs end
						add({ type = "icon", spell = (x.spell and SPELL_IDS[x.spell]) or x.spellId, item = x.item, texture = x.texture, iconSize = 22, text = "[c=#f5c518]" .. x.text .. "[/c]", castSlot = xAs and (14 + i) or nil })
					end
				end
			end
		end
		if combo.states then add({ type = "text", size = 10, muted = true, text = "[c=#f5c518]gold[/c] press  [c=#5fd35f]green[/c] on him  [c=#ff5a36]red[/c] cooldown" }) end
		if combo.predict then add({ type = "text", size = 10, muted = true, text = combo.predict.sure and ("About " .. combo.predict.secs .. " sec (" .. combo.predict.from .. "): " .. ((combo.predict.len == "burst") and "burst it" or (combo.predict.len .. " fight"))) or ("Length not known yet for this one (" .. combo.predict.from .. " " .. combo.predict.secs .. " sec)") }) end
		if UI.castDead and UI.castDead() then add({ type = "text", size = 11, text = "[c=#ff5a36]Clicks are off this fight: use your own bars.[/c]" }) end
		for _, st in ipairs(combo.plan or {}) do
			add({ type = "text", size = 11, muted = not st.now, text = (st.now and "[c=#f5c518]" or "[c=#9aa4b2]") .. st.name .. ":[/c] " .. st.text })
		end
		if (combo.note or "") ~= "" then add({ type = "text", size = 11, muted = true, text = combo.note }) end
		-- every other enemy: picture, his own icons, then one line saying who he is and what he is doing
		local function enemyRow(o, label)
			local rc = { faceFor(o, 24) }
			for i, name in ipairs(o.seq or {}) do   -- no cooldowns on the enemy rows: only whether each DoT is up or not
				local st = o.states and o.states[i]
				if st and st.state == "cd" then st = nil end
				rc[#rc + 1] = cellFor(name, st, 24)
			end
			while #rc < 7 do rc[#rc + 1] = { type = "spacer", height = 1 } end
			add({ type = "row", gap = 4, children = rc })
			if label and label ~= "" and label ~= "Enemy" then add({ type = "text", size = 10, text = label }) end
		end
		for _, o in ipairs(S.board and {} or combo.others) do      -- with the enemy board up, the other enemies live there (clickable)
			enemyRow(o, o.name .. (o.onMe and ", [c=#ff5a36]on you[/c]" or "") .. (o.onPet and ", on your demon" or "") .. (o.onParty and (", on " .. o.onParty) or "") .. (o.partyOn and (", " .. o.partyOn .. " is on it") or "") .. (o.casting and (", casting " .. o.casting) or o.castingNow and ", casting" or ""))
		end
		for _, o in ipairs(combo.players or {}) do
			local bits = { o.name }
			local cls = o.class and CLASS_NAME[o.class]
			if cls then bits[#bits + 1] = cls .. ((o.level and o.level > 0) and (" " .. o.level) or (o.level and " ??" or "")) end
			if o.isTarget then bits[#bits + 1] = "your target" end
			if o.onMe then bits[#bits + 1] = "on you" elseif o.onPet then bits[#bits + 1] = "on your demon" elseif o.onParty then bits[#bits + 1] = "on " .. o.onParty end
			if o.casting then bits[#bits + 1] = "casting " .. o.casting elseif o.castingNow then bits[#bits + 1] = "[c=#ff5a36]casting[/c]" end
			if o.history and o.history.deaths > 0 then bits[#bits + 1] = "killed you " .. o.history.deaths .. "x" end
			if o.history and o.history.kills > 0 then bits[#bits + 1] = "you killed " .. o.history.kills .. "x" end
			local col = (o.onMe or o.onPet or o.onParty) and "#ff5a36" or (o.idle and "#c8c8c8" or "#f5c518")
			enemyRow(o, "[c=" .. col .. "]" .. table.concat(bits, ", ") .. "[/c]")
		end
		if (combo.more or 0) > 0 then add({ type = "text", size = 10, muted = true, text = "and " .. combo.more .. " more in the fight" }) end
		if combo.pets and #combo.pets > 0 and #(combo.players or {}) == 0 then
			add({ type = "icon", texture = "Ability_Hunter_BeastCall", iconSize = 20, targets = { combo.pets[1].name }, text = "[c=#f5c518]Enemy pet: " .. combo.pets[1].name .. "[/c]" })
		end
		add({ type = "divider" })
		-- his own health and mana, at the bottom of the window, below the enemy rows
		add({ type = "hpbar", unit = "player", height = 8, color = "#3fae49" })
		add({ type = "hpbar", unit = "player", power = true, height = 8, color = "#3a7bd5" })
		do   -- idle meter: fills while he is not casting (green under 1 s, gold under 2, red from 2 s) and one line of the fight so far
			local t0 = S.groupCombatAt or S.combatAt
			local fighting = (truthy(call(UnitAffectingCombat, "player")) or S.groupCombatAt ~= nil) and t0 ~= nil
			local gap = 0
			if fighting and not (S.myCasting ~= nil or S.myChannel) then gap = now() - max(S.lastCastAt or 0, t0) end
			add({ type = "meter", height = 5, value = gap / 3, color = gap >= 2 and "#ff3b30" or (gap >= 1 and "#f5c518" or "#5fd35f") })
			local line = " "
			if fighting then
				local el = max(1, now() - t0)
				local idleT = (S.fightIdle or 0) + (S.idleNow or 0)
				local bits = { strfmt("idle %d%%", floor(100 * min(1, idleT / el) + 0.5)), strfmt("%d casts/min", floor((S.fightCasts or 0) / el * 60 + 0.5)) }
				local mp, mm = plainNum(call(UnitPower, "player", 0)), plainNum(call(UnitPowerMax, "player", 0))
				if mp and mm and mm > 0 then
					local r = mp / mm
					if r < 0.25 then bits[#bits + 1] = "[c=#4aa3ff]low mana: Life Tap, drink after[/c]"
					elseif r > 0.6 and el > 20 then bits[#bits + 1] = "[c=#5fd35f]mana to spare: cast more[/c]" end
				end
				line = table.concat(bits, "  .  ")
			end
			add({ type = "text", size = 10, muted = true, text = line })
		end
	else
		for _, r in ipairs(rem) do add({ type = "icon", spell = SPELL_IDS[r.spell], iconSize = 22, text = r.text }) end
		if not truthy(call(UnitAffectingCombat, "player")) and not truthy(call(UnitIsDeadOrGhost, "player")) then
			-- his fights that started under 85% mana did less damage: drink first. Only drawn by the game while mana is under 85%.
			add({ type = "icon", texture = "INV_Drink_07", iconSize = 22, text = "[c=#4aa3ff]Drink to full before the pull[/c]", hp = { unit = "player", power = true, mode = "below", thr = 0.85, fallback = 0, withText = true } })
			if deathNote then add({ type = "text", size = 11, text = "[c=#ff5a36]" .. deathNote .. "[/c]" }) end
			local lr = S.lastRank
			if lr and now() - (lr.at or 0) < 900 then
				local col = (lr.rank == 1) and "#5bd37a" or ((lr.rank <= 2) and "#f5c518" or "#ff5a36")
				add({ type = "text", size = 11, text = strfmt("[c=%s]Last fight: #%d of %d, %s DPS[/c]%s", col, lr.rank, lr.of, tostring(lr.dps or "?"),
					(lr.rank > 1 and lr.best) and strfmt("  (best: %s %s)", tostring(lr.bestName or "?"), tostring(lr.best)) or "  (you led)") })
				if lr.idle and lr.idle >= 3 then add({ type = "text", size = 10, muted = true, text = strfmt("You stood idle %ds in it. Cast from the first pull.", lr.idle) }) end
				local rh = S.rankHist
				if rh and #rh >= 2 then   -- the live damage meter is hidden in combat, so the gap to the best player is shown per fight, over the last 5
					local n, sum, bsum, led = 0, 0, 0, 0
					for i = max(1, #rh - 4), #rh do local r = rh[i]; if r.dps and r.best then n = n + 1; sum = sum + r.dps; bsum = bsum + r.best; if r.rank == 1 then led = led + 1 end end end
					if n >= 2 then add({ type = "text", size = 10, muted = true, text = strfmt("Last %d fights: you %d DPS, best %d (gap %d). You led %d.", n, floor(sum / n + 0.5), floor(bsum / n + 0.5), floor((bsum - sum) / n + 0.5), led) }) end
				end
			end
		end
	end
	if idle and not S.idleNow and not DB.noIdleSound then pcall(playSound, "ping") end      -- once, as the idle stretch begins
	if idle then S.idleNow = idle elseif S.idleNow then                -- an episode ended: tell the mentor how long it was
		if S.idleNow >= 3 then S.fightIdle = (S.fightIdle or 0) + S.idleNow end
		if S.idleNow >= 3 and S.idleNow > (S.fightGap or 0) then S.fightGap, S.fightGapAt = S.idleNow, max(0, now() - S.idleNow - (S.groupCombatAt or S.combatAt or now())) end
		if S.idleNow >= 3 and (S.idleSent or 0) < 60 then
			S.idleSent = (S.idleSent or 0) + 1
			pcall(function() WoWFeedCoach.event("idle_episode", { secs = S.idleNow }) end)
		end
		S.idleNow = nil
	end
	return { id = "sys-combo", title = (combo and (combo.title .. (combo.tuned == "trial" and " (trial)" or (combo.tuned and " (tuned)" or ""))) or "Before you pull") .. (idle and ("   IDLE " .. idle .. "s") or ""), anchor = "CENTER", x = 0, y = -170, w = 276, fontSize = 12, bgAlpha = idle and 0.75 or 0.55, accent = idle and "#ff3b30" or "#f5c518", pin = true,
		visibility = { combat = "show", mouseover = false }, children = kids }
end
UI.registerBuiltin({ id = "sys-combo", key = "combo", hide = "hideCombo", build = buildCombo })
-- After a fight: one line on how it went (idle, casts, the longest gap); at 50% health with a Healthstone, once; after a death, who and what;

function UI.fightLine(f)
	if not f or f.secs < 15 then return end
	local idle = f.idle or 0
	local msg = strfmt("Fight %ds: %d casts/min, idle %ds (%d%%)", floor(f.secs), floor((f.casts or 0) / f.secs * 60 + 0.5), floor(idle), floor(100 * min(1, idle / f.secs) + 0.5))
	if f.gap and f.gap >= 3 then msg = msg .. strfmt(", longest gap %ds at %d:%02d in", f.gap, floor(f.gapAt / 60), floor(f.gapAt % 60)) end
	pcall(UI.mentorSay, msg .. ((idle / f.secs) > 0.10 and ". Target: under 10%." or ". Good."))
end
do
	local xf = CreateFrame("Frame")
	for _, e in ipairs({ "PLAYER_DEAD", "UNIT_HEALTH", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED" }) do pcall(xf.RegisterEvent, xf, e) end
	xf:SetScript("OnEvent", function(_, e, unit)
		if e == "PLAYER_REGEN_DISABLED" then S.hsPinged = nil end
		if e == "PLAYER_REGEN_ENABLED" then pcall(UI.fightLine, S.lastFight) end
		if e == "UNIT_HEALTH" and unit == "player" and not S.hsPinged and truthy(call(UnitAffectingCombat, "player")) then
			local hp, mx = plainNum(call(UnitHealth, "player")), plainNum(call(UnitHealthMax, "player"))
			if hp and mx and mx > 0 and hp / mx <= 0.5 and hp > 0 then
				local cnt = (C_Item and C_Item.GetItemCount) or GetItemCount
				local have = 0
				for _, id in ipairs({ 5512, 19004, 19005, 5511, 19006, 19007, 5509, 19008, 19009, 5510, 19010, 19011, 9421, 19012, 19013 }) do local okc, c = pcall(cnt, id); have = have + ((okc and plainNum(c)) or 0) end
				S.hsPinged = true
				if have > 0 and not DB.noIdleSound then pcall(playSound, "ping"); pcall(UI.mentorSay, "Health at half: use your Healthstone now.") end
			end
		end
		if e == "PLAYER_DEAD" then
			C_Timer.After(2.2, function()
				local d = WoWFeedCoach and WoWFeedCoach.S and WoWFeedCoach.S.pendingDeath
				if not d then return end
				local who = d.killer and d.killer.name or "something"
				local bits = {}
				for i, h in ipairs(d.last_hits or {}) do if i <= 3 then bits[#bits + 1] = (h.spell or "hit") .. (h.amount and (" " .. h.amount) or "") end end
				local pvp = type(who) == "string" and who:find("-", 1, true) ~= nil
				local text = "Died to " .. tostring(who) .. (#bits > 0 and (" (" .. table.concat(bits, ", ") .. ")") or "") .. (pvp and ". A player: leave the area, or Fear first and Healthstone at half." or ".")
				S.deathNote = { text = text, at = now() }
				pcall(UI.mentorSay, text)
			end)
		end
	end)
end
-- Click-to-target that works in combat. The game forbids an addon to create, move or re-aim a click-to-target button during a
-- fight, so the faces inside the combo window can only be aimed between fights. This strip is different: its buttons are made
-- once and each is aimed for good at a unit that changes by itself ("whatever party member 2 is attacking", "what my demon is
-- attacking", "who my target is attacking"). The game shows and hides each button itself. His click does the targeting.
-- 28 Dec 2026: also your focus and dungeon bosses (boss1-3): unit names the game keeps for the whole fight, so their buttons work in
-- combat; and the strip is made solo too (your demon's target, your focus). Each button shows only while its unit is a live enemy.
local ASSIST = { { "pettarget", "pet" }, { "focus", "focus" }, { "targettarget", "target" }, { "party1target", "party1" }, { "party2target", "party2" },
	{ "party3target", "party3" }, { "party4target", "party4" }, { "boss1", "boss1" }, { "boss2", "boss2" }, { "boss3", "boss3" } }
function UI.assistBuild()
	if S.assist or DB.hideCombo or truthy(call(InCombatLockdown)) then return S.assist end
	if not RegisterStateDriver then return nil end
	local ok, err = pcall(function()
		local f = CreateFrame("Frame", "WoWFeedAssist", UIParent)
		f:SetSize(30, #ASSIST * 40); f:SetFrameStrata("MEDIUM"); f:SetPoint("CENTER", UIParent, "CENTER", -170, -200)
		f.btn = {}
		for i, tk in ipairs(ASSIST) do
			local b = CreateFrame("Button", nil, f, "SecureActionButtonTemplate")
			b:SetSize(28, 28); b:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -(i - 1) * 40)
			b:RegisterForClicks("AnyUp", "AnyDown"); b:SetAttribute("useOnKeyDown", false); b:SetAttribute("type", "target"); b:SetAttribute("unit", tk[1])
			RegisterStateDriver(b, "visibility", "[@" .. tk[1] .. ",harm,nodead] show; hide")
			b.edge = b:CreateTexture(nil, "BACKGROUND"); b.edge:SetColorTexture(hex("#f5c518")); b.edge:SetPoint("TOPLEFT", -1, 1); b.edge:SetPoint("BOTTOMRIGHT", 1, -1)
			b.tex = b:CreateTexture(nil, "ARTWORK"); b.tex:SetAllPoints()
			b.lab = b:CreateFontString(nil, "OVERLAY"); pcall(b.lab.SetFont, b.lab, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 8, "OUTLINE")
			b.lab:SetPoint("TOP", b, "BOTTOM", 0, -1); b.lab:SetWidth(44); b.lab:SetWordWrap(false)
			b.unit, b.owner = tk[1], tk[2]
			f.btn[i] = b
		end
		S.assist = f
	end)
	if not ok then S.assistErr = tostring(err):sub(1, 120) end
	return S.assist
end
-- pictures and names on the strip (allowed any time); its place beside the combo window only between fights
-- The enemy board: one row per enemy in the fight, each a real click-to-target button that works in combat.
-- The game forbids aiming, moving or creating such a button during a fight. So one button per nameplate unit ("nameplate1" ...
-- "nameplate40") is made once and aimed at that unit for good; the game itself shows it only while that unit is an enemy alive.
-- Between fights each button is moved onto the row of its enemy, and the spare ones are spread over the free rows, so an enemy
-- that appears mid-fight usually lands on a row whose button is already waiting. The pictures and spell icons are plain
-- drawings laid over the rows and can change any time.
local BOARD_ROWS, BOARD_H, BOARD_W = 5, 34, 150
-- the place inside the combo window where the enemy rows go: remembers where it is and keeps that much room
render.board = function(P, c, x, w, y)
	P.boardAt = { x = x, y = y, w = w }
	return (c.rows or 0) * BOARD_H
end
function UI.boardBuild()
	if S.board or DB.hideCombo or DB.noBoard or truthy(call(InCombatLockdown)) then return S.board end
	if not RegisterStateDriver then return nil end
	local ok, err = pcall(function()
		local f = CreateFrame("Frame", "WoWFeedEnemies", UIParent)
		-- HIGH: above the combo window it lies on, so the window can never swallow the click
		f:SetSize(BOARD_W, BOARD_ROWS * BOARD_H); f:SetFrameStrata("HIGH"); f:SetPoint("CENTER", UIParent, "CENTER", 230, -200)
		f.btn, f.row, f.slotOf = {}, {}, {}
		-- One button per row, made once and never moved. The game refuses an addon click that targets a nameplate (measured here,
		-- and Blizzard's stated rule since 2017), so a row cannot be aimed at "the mob drawn on it" as such. What a row's click can
		-- do: target its enemy BY NAME when the game shows the name (set between fights), and otherwise step to the next enemy
		-- like Tab (right click: the previous one). The white frame shows where the target landed.
		local draw = CreateFrame("Frame", nil, f); draw:SetAllPoints(); draw:EnableMouse(false)
		for r = 1, BOARD_ROWS do
			local b = CreateFrame("Button", nil, f, "SecureActionButtonTemplate")
			b:SetSize(BOARD_W, BOARD_H - 2); b:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -(r - 1) * BOARD_H); b:RegisterForClicks("AnyUp", "AnyDown"); b:SetAttribute("useOnKeyDown", false)
			b:SetAttribute("type1", "macro"); b:SetAttribute("macrotext1", "/targetenemy")
			b:SetAttribute("type2", "macro"); b:SetAttribute("macrotext2", "/targetenemy 1")
			b:EnableMouse(false)
			if b.SetMouseClickEnabled then b:SetMouseClickEnabled(false) end
			if b.SetMouseMotionEnabled then b:SetMouseMotionEnabled(false) end
			-- always there: with a show/hide rule the button was hidden before the pull, exactly when he tried it (clicks 0 in the log)
			b:Show()
			pcall(b.SetFrameLevel, b, (draw:GetFrameLevel() or 1) + 5)
			b.slot, b.wfAim = r, "next enemy"
			b:HookScript("OnEnter", function(self)
				local row = f.row[self.slot]
				if self.wfClickable then row.hl:SetAlpha(1)
				elseif row and row.hpUnit then
					pcall(function()
						GameTooltip:SetOwner(self, "ANCHOR_LEFT")
						GameTooltip:AddLine("Click: next enemy (like Tab).  Right-click: previous", 1, 1, 1)
						GameTooltip:AddLine("The game hides this enemy's name here, so a click cannot pick it exactly. The white frame shows where the target landed.", 0.7, 0.8, 1, true)
						GameTooltip:Show()
					end)
				end
			end)
			b:HookScript("OnLeave", function(self)
				local row = f.row[self.slot]
				if row then row.hl:SetAlpha(0) end
				pcall(function() GameTooltip:Hide() end)
			end)
			b:HookScript("PreClick", function(self)                  -- is there a mouseover unit while the pointer is on this row?
				local ex = tri(call(UnitExists, "mouseover"))
				self.wfMo = (ex == nil) and "hidden" or (ex and "yes" or "no")
			end)
			b:HookScript("PostClick", function(self, button, down)
				if down then return end
				S.boardClicks = (S.boardClicks or 0) + 1
				S.boardLast = ("%s row %d (%s, unit %s, mouseover %s) -> has a target: %s"):format(tostring(button), self.slot, tostring(self.wfAim), tostring(self.wfUnit), tostring(self.wfMo), truthy(call(UnitExists, "target")) and "yes" or "no")
				S.boardClickRow, S.boardClickAt, S.boardWasRow = self.slot, now(), S.boardTargetRow
				S.boardSendAt = 0
			end)
			f.btn[r] = b
		end
		-- Click a spell icon on a row: target that enemy and cast the spell, one click (28 Dec 2026). One secure button per icon,
		-- made once on top of the row's own button; aimed between fights at the row's enemy (by name) and the icon's spell.
		-- 1 Jan 2027: an enemy that joined after the pull sat on a row with no cast buttons, so a click on its icons fell through to the row
		-- and only changed the target. Free rows are armed too now (see UI.boardSpare). On a free row without a name the first click steps to
		-- the next enemy and casts; further clicks on that same row only cast, or the second DoT would go on to the next enemy. Which row was
		-- clicked last is kept by the game's own secure handler, the one kind of code that may change a button in a fight.
		f.cast = {}
		pcall(function()
			if not (SecureHandlerWrapScript and SecureHandlerSetFrameRef) then return end
			local h = CreateFrame("Frame", nil, f, "SecureHandlerStateTemplate")
			h:SetAttribute("_onstate-wftarget", [[ if newstate == "none" then self:SetAttribute("onrow", 0) end ]])
			RegisterStateDriver(h, "wftarget", "[@target,harm,nodead] enemy; none")
			for r = 1, BOARD_ROWS do
				f.btn[r]:SetAttribute("wfrow", r); SecureHandlerSetFrameRef(f.btn[r], "wfmem", h)
				SecureHandlerWrapScript(f.btn[r], "OnClick", h, [[ if not down then self:GetFrameRef("wfmem"):SetAttribute("onrow", self:GetAttribute("wfrow")) end ]])
			end
			f.secure = h
		end)
		for r = 1, BOARD_ROWS do
			f.cast[r] = {}
			for k = 1, 4 do
				local c = CreateFrame("Button", nil, f, "SecureActionButtonTemplate")
				c:SetSize(22, 22); c:SetPoint("TOPLEFT", f, "TOPLEFT", 32 + (k - 1) * 26, -(r - 1) * BOARD_H - 2)
				c:RegisterForClicks("AnyUp", "AnyDown"); c:SetAttribute("useOnKeyDown", false)
				pcall(c.SetFrameLevel, c, (draw:GetFrameLevel() or 1) + 8)
				c.hl = c:CreateTexture(nil, "HIGHLIGHT"); c.hl:SetAllPoints(); c.hl:SetColorTexture(1, 1, 1, 0.25)
				if f.secure then
					local okW = pcall(function()
						c:SetAttribute("wfrow", r); SecureHandlerSetFrameRef(c, "wfmem", f.secure)
						SecureHandlerWrapScript(c, "OnClick", f.secure, [[
							if down then return end
							local mem, row, step = self:GetFrameRef("wfmem"), self:GetAttribute("wfrow"), self:GetAttribute("wfstep")
							if step then self:SetAttribute("macrotext", mem:GetAttribute("onrow") == row and self:GetAttribute("wfstay") or step) end
							mem:SetAttribute("onrow", row)
						]])
					end)
					c.wfWrapped = okW
				end
				c:HookScript("OnEnter", function(self)
					local there = f.row[r] and f.row[r].hpUnit ~= nil            -- an empty row: nothing drawn, so nothing lights up
					self.hl:SetAlpha(there and 1 or 0)
					if not there then return end
					pcall(function()
						GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
						GameTooltip:AddLine((self.spell or "?") .. " on " .. (self.who or "?"), 1, 1, 1)
						if self.step then GameTooltip:AddLine("He joined after the pull: the first click goes to the next enemy and casts, more clicks on this row stay on that enemy. The white frame shows who it is.", 0.6, 0.9, 0.6, true)
						else GameTooltip:AddLine("Click: target him and cast it.", 0.6, 0.9, 0.6, true) end
						if self.dup then GameTooltip:AddLine("Several enemies share this name: the game picks one of them (the white frame shows which).", 1, 0.8, 0.3, true) end
						GameTooltip:Show()
					end)
				end)
				c:HookScript("OnLeave", function() pcall(GameTooltip.Hide, GameTooltip) end)
				c:HookScript("PreClick", function(self, _, down)                -- the click log (ComboCast.lua)
					if not down and UI.logCastClick then pcall(UI.logCastClick, "enemy row " .. r .. " on " .. tostring(self.who), self.spell, true) end
				end)
				c:Hide()
				f.cast[r][k] = c
			end
		end
		for r = 1, BOARD_ROWS do
			local row = { icons = {} }
			local y = -(r - 1) * BOARD_H
			row.bg = draw:CreateTexture(nil, "BACKGROUND"); row.bg:SetColorTexture(0, 0, 0, 0); row.bg:SetPoint("TOPLEFT", draw, "TOPLEFT", 0, y); row.bg:SetSize(BOARD_W, BOARD_H - 2)
			row.edge = draw:CreateTexture(nil, "BORDER"); row.edge:SetPoint("TOPLEFT", draw, "TOPLEFT", 0, y); row.edge:SetSize(26, 26)
			row.face = draw:CreateTexture(nil, "ARTWORK"); row.face:SetPoint("TOPLEFT", draw, "TOPLEFT", 1, y - 1); row.face:SetSize(24, 24)
			-- the spell going on this enemy: a coloured frame round its picture and the spell's own icon in the corner of it
			row.castEdge = draw:CreateTexture(nil, "BORDER", nil, 3); row.castEdge:SetPoint("TOPLEFT", row.face, "TOPLEFT", -3, 3); row.castEdge:SetSize(30, 30); row.castEdge:SetAlpha(0)
			row.castBack = draw:CreateTexture(nil, "OVERLAY", nil, 1); row.castBack:SetColorTexture(0, 0, 0, 1); row.castBack:SetSize(16, 16); row.castBack:SetPoint("BOTTOMRIGHT", row.face, "BOTTOMRIGHT", 3, -3); row.castBack:Hide()
			row.castIcon = draw:CreateTexture(nil, "OVERLAY", nil, 2); row.castIcon:SetSize(14, 14); row.castIcon:SetPoint("CENTER", row.castBack, "CENTER", 0, 0); row.castIcon:SetTexCoord(0.07, 0.93, 0.07, 0.93); row.castIcon:Hide()
			for k = 1, 4 do
				local ic = {}
				ic.tex = draw:CreateTexture(nil, "ARTWORK"); ic.tex:SetSize(22, 22); ic.tex:SetPoint("TOPLEFT", draw, "TOPLEFT", 32 + (k - 1) * 26, y - 2); ic.tex:SetTexCoord(0.07, 0.93, 0.07, 0.93)
				ic.glow = draw:CreateTexture(nil, "BORDER", nil, 2); ic.glow:SetPoint("TOPLEFT", ic.tex, "TOPLEFT", -2, 2); ic.glow:SetSize(26, 26); ic.glow:SetAlpha(0)
				ic.tick = draw:CreateTexture(nil, "OVERLAY"); ic.tick:SetTexture("Interface\\RaidFrame\\ReadyCheck-Ready"); ic.tick:SetSize(13, 13); ic.tick:SetPoint("BOTTOMRIGHT", ic.tex, "BOTTOMRIGHT", 4, -4)
				ic.fs = draw:CreateFontString(nil, "OVERLAY"); pcall(ic.fs.SetFont, ic.fs, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 10, "OUTLINE"); ic.fs:SetPoint("CENTER", ic.tex, "CENTER", 0, 0)
				row.icons[k] = ic
			end
			row.note = draw:CreateFontString(nil, "OVERLAY"); pcall(row.note.SetFont, row.note, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 8, "OUTLINE")
			row.note:SetPoint("BOTTOMLEFT", row.face, "BOTTOMLEFT", 0, -1); row.note:SetWidth(40); row.note:SetJustifyH("LEFT"); row.note:SetWordWrap(false)
			-- a thin health bar under the picture and icons, exactly their width. The game fills it from the hidden health number.
			row.hp = CreateFrame("StatusBar", nil, draw)
			row.hp:SetPoint("TOPLEFT", draw, "TOPLEFT", 1, y - 27); row.hp:SetSize(131, 4)
			row.hp:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8"); row.hp:SetStatusBarColor(hex("#c0392b")); row.hp:EnableMouse(false)
			row.hp.back = row.hp:CreateTexture(nil, "BACKGROUND"); row.hp.back:SetAllPoints(); row.hp.back:SetColorTexture(0, 0, 0, 0.65)
			row.hp:Hide()
			row.hl = draw:CreateTexture(nil, "BACKGROUND", nil, 1); row.hl:SetColorTexture(1, 1, 1, 0.12); row.hl:SetPoint("TOPLEFT", draw, "TOPLEFT", 0, y); row.hl:SetSize(BOARD_W, BOARD_H - 2); row.hl:SetAlpha(0)
			-- the same gold notch as on the main target's bar: under it, finish him and cast no new DoTs
			row.notch = draw:CreateTexture(nil, "OVERLAY"); row.notch:SetColorTexture(hex("#f5c518")); row.notch:SetSize(2, 8); row.notch:Hide()
			row.notchY = y - 25
			-- who in the party is attacking this enemy: a short name tag per member. In a dungeon the game will not tell the addon,
			-- but it will show or hide each tag itself. The tag tells him which face on the strip outside targets exactly this enemy.
			row.tags = {}
			for m = 1, 5 do
				local t = draw:CreateFontString(nil, "OVERLAY"); pcall(t.SetFont, t, STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", 9, "OUTLINE")
				t:SetPoint("TOPLEFT", draw, "TOPLEFT", 138 + (m - 1) * 24, y - 8); t:SetWidth(24); t:SetJustifyH("LEFT"); t:SetWordWrap(false)
				t:SetTextColor(hex("#f5c518")); t:SetAlpha(0)
				row.tags[m] = t
			end
			f.row[r] = row
		end
		S.board = f
	end)
	if not ok then S.boardErr = tostring(err):sub(1, 140) end
	return S.board
end
-- which row each enemy nameplate sits on. Returns { [row] = info }. Pure bookkeeping, so it can be tested.
-- Names for the free rows, chosen before the pull: enemies close by that are not in the fight yet. Two free rows stay nameless, for
-- enemies nobody saw coming or that share a name. names: in order; used: names already on a row; free: how many rows are free.
function UI.boardSpare(names, used, free)
	local out, seen = {}, {}
	for _, nm in ipairs(names) do
		if #out >= free - 2 then break end
		if nm and nm ~= "" and not used[nm] and not seen[nm] then seen[nm] = true; out[#out + 1] = nm end
	end
	return out
end
-- aims (in a fight): what each row's buttons were aimed at, a name or "tab". A newcomer takes the free row that carries its name, else a
-- nameless one, and only then a row aimed at somebody else.
function UI.boardAssign(slotOf, enemies, canMove, homeOf, aims)
	local used, rows = {}, {}
	for tok in pairs(slotOf) do if not enemies[tok] then slotOf[tok] = nil end end          -- gone: its row is free again
	for tok, r in pairs(slotOf) do used[r] = tok end
	local toks = {}
	for tok in pairs(enemies) do toks[#toks + 1] = tok end
	table.sort(toks)
	for _, tok in ipairs(toks) do
		if not slotOf[tok] then
			local home = (not homeOf) and ((tok - 1) % BOARD_ROWS + 1) or homeOf[tok]   -- the row where its button waits (0: parked away)
			if home == 0 then home = nil end
			local r
			if aims then
				local nm = enemies[tok].name ~= "Enemy" and cleanName(enemies[tok].tname or enemies[tok].name) or nil
				for k = 1, BOARD_ROWS do if not used[k] and nm and aims[k] == nm then r = k; break end end
				if not r then for k = 1, BOARD_ROWS do if not used[k] and aims[k] == "tab" then r = k; break end end end
				if not r then for k = 1, BOARD_ROWS do if not used[k] then r = k; break end end end
			elseif canMove then for k = 1, BOARD_ROWS do if not used[k] then r = k; break end end     -- between fights: the top free row, the button follows
			elseif home and not used[home] then r = home
			else for k = 1, BOARD_ROWS do if not used[k] then r = k; break end end end
			if r then slotOf[tok] = r; used[r] = tok end
		end
	end
	for tok, r in pairs(slotOf) do rows[r] = enemies[tok] end
	return rows
end
-- Native click redirection (Midnight 12.0.5+, in this client's own API list): a nameplate's click area can be re-anchored onto any
-- region, and a click on that region is then a click on the nameplate, handled by the game itself, so it targets exactly that enemy.
-- Rules the game sets (Blizzard API docs and Blizzard_NamePlateUnitFrame.lua): an addon may change a click area out of combat, on the
-- tick a plate is first given its unit, and in the same tick as Blizzard's own reset of it; and Blizzard resets every plate's click area
-- whenever its setup refreshes (any nameplate option or CVar change, a change of "show only name" and so on) without any event.
-- So the binding is made like this and kept true:
--   * every hostile plate is bound ONCE to its own plain region (one per nameplate number); a bound plate is never bound to a row slot;
--   * the region is what moves: it sits exactly on the plate's default click area (the same box Blizzard uses), and over the enemy's row
--     while that enemy has one. Moving a plain region is allowed in combat, so no allowed tick is needed to follow the rows;
--   * a post-hook on each plate's UpdateHitTestArea puts the binding back in the very tick Blizzard resets it, and every update tick
--     checks with GetHitTestPoints that it is still ours;
--   * a plate recycled for another unit goes back to its default box at once (the region follows the token, not the old enemy).
S.hitReg, S.hitAt = {}, {}
S.hitBoundReg = setmetatable({}, { __mode = "k" })
S.hitHooked = setmetatable({}, { __mode = "k" })
S.hitState = setmetatable({}, { __mode = "k" })
S.hitDiag = { bound = 0, rebound = 0, resets = 0, resetRefused = 0, refused = 0, lost = 0, hooks = 0, hoverYes = 0, hoverNo = 0, intactRows = 0, rowsNow = 0 }
function UI.hitRegion(tok)
	local reg = S.hitReg[tok]
	if not reg then
		reg = CreateFrame("Frame", nil, UIParent)
		reg:SetSize(1, 1); reg:EnableMouse(false); reg:Show()
		S.hitReg[tok] = reg
	end
	return reg
end
-- where region `tok` sits: on row r, or on the plate's own default click area (Blizzard's box: the health bar plus 10 each side and half its height above and below)
function UI.hitPlace(f, tok, plate, r)
	local reg = UI.hitRegion(tok)
	local key = r and ("row" .. r) or ("plate:" .. tostring(plate))
	if S.hitAt[tok] == key then return reg, true end
	local ok = pcall(function()
		reg:ClearAllPoints()
		if r then
			local bg = f.row[r].bg
			reg:SetPoint("TOPLEFT", bg, "TOPLEFT", 0, 0); reg:SetPoint("BOTTOMRIGHT", bg, "BOTTOMRIGHT", 0, 0)
		else
			local hb = plate.UnitFrame and plate.UnitFrame.HealthBarsContainer and plate.UnitFrame.HealthBarsContainer.healthBar
			if hb then
				local h = hb:GetHeight()
				h = (type(h) == "number" and not (issecretvalue and issecretvalue(h))) and h or 12
				reg:SetPoint("TOPLEFT", hb, "TOPLEFT", -10, h / 2); reg:SetPoint("BOTTOMRIGHT", hb, "BOTTOMRIGHT", 10, -h / 2)
			else
				reg:SetAllPoints(plate)
			end
		end
	end)
	if ok then S.hitAt[tok] = key end
	return reg, ok
end
function UI.hitBind(plate, reg)
	local okc, can = pcall(plate.CanChangeHitTestPoints, plate)
	if not (okc and can) then return false end
	local ok, err = pcall(plate.SetAllHitTestPoints, plate, reg)
	if not ok then S.hitDiag.err = "set: " .. tostring(err):sub(1, 90); return false end
	S.hitBoundReg[plate] = reg
	return true
end
-- is `reg` still this plate's click area? (Blizzard may have reset it)
function UI.hitIntact(plate, reg)
	local ok, pts = pcall(plate.GetHitTestPoints, plate)
	if not ok or type(pts) ~= "table" then return S.hitBoundReg[plate] == reg end       -- unreadable: trust the record
	local p = pts[1]
	return type(p) == "table" and p.relativeTo == reg
end
-- Blizzard has just reset this plate's click area: put ours back, in the same tick (the one moment the game allows it in combat)
function UI.hitRebind(plate)
	if DB.noHit then return end
	local reg = S.hitBoundReg[plate]
	if not reg then return end
	local D = S.hitDiag
	D.resets = D.resets + 1
	local okc, can = pcall(plate.CanChangeHitTestPoints, plate)
	if okc and can and pcall(plate.SetAllHitTestPoints, plate, reg) then D.rebound = D.rebound + 1
	else D.resetRefused = D.resetRefused + 1 end
end
function UI.hitHook(plate)
	if S.hitHooked[plate] ~= nil then return end
	local uf = plate.UnitFrame
	if uf and type(uf.UpdateHitTestArea) == "function" and hooksecurefunc then
		local ok = pcall(hooksecurefunc, uf, "UpdateHitTestArea", function() UI.hitRebind(plate) end)
		S.hitHooked[plate] = ok and true or false
		if ok then S.hitDiag.hooks = S.hitDiag.hooks + 1 end
	else
		S.hitHooked[plate] = false
	end
end
function UI.hitApply(f)
	local D = S.hitDiag
	if DB.noHit then                                                 -- switched off: nothing new is bound, and a plate already bound goes back to its own default box
		for tok = 1, 40 do
			local plate
			pcall(function() plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit("nameplate" .. tok) end)
			if plate ~= nil and S.hitBoundReg[plate] then UI.hitPlace(f, tok, plate, nil) end
		end
		return
	end
	local intact = {}                                                -- row -> true while that row's plate is bound to our region
	for tok = 1, 40 do
		local unit = "nameplate" .. tok
		local r = f.slotOf[tok]
		local plate
		pcall(function() plate = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit) end)
		if plate ~= nil and not (issecretvalue and issecretvalue(plate)) then
			if D.api == nil then D.api = (plate.SetAllHitTestPoints ~= nil and plate.CanChangeHitTestPoints ~= nil and plate.GetHitTestPoints ~= nil) end
			if D.api then
				UI.hitHook(plate)
				local friend = truthy(call(UnitExists, unit)) and tri(call(UnitIsFriend, "player", unit)) == true
				-- hostile plates, plates with a row, and plates already bound (a recycled one keeps following its token)
				if (not friend) or r or S.hitBoundReg[plate] then
					local reg, placed = UI.hitPlace(f, tok, plate, r)
					if placed then
						if UI.hitIntact(plate, reg) then
							if r then intact[r] = true end
							S.hitState[plate] = "ok"
						else
							local had = S.hitBoundReg[plate] ~= nil
							if UI.hitBind(plate, reg) then
								D.bound = D.bound + 1; if had then D.lost = D.lost + 1 end
								S.hitState[plate] = "ok"
								if r then intact[r] = true end
							elseif S.hitState[plate] ~= "refused" then
								S.hitState[plate] = "refused"; D.refused = D.refused + 1          -- counted once per spell of being refused, not per tick
							end
						end
					end
				end
			end
		end
	end
	D.rowsNow, D.intactRows = 0, 0
	for r = 1, BOARD_ROWS do if f.row[r].hpUnit then D.rowsNow = D.rowsNow + 1; if intact[r] then D.intactRows = D.intactRows + 1 end end end
	S.hitIntactRow = intact
	-- where the pointer is, and whether the game calls that enemy the mouseover (proof that the redirect works)
	local over
	for r = 1, BOARD_ROWS do
		local okm, m = pcall(f.row[r].bg.IsMouseOver, f.row[r].bg)
		if okm and m and f.row[r].bg:IsShown() then over = r; break end
	end
	S.hitHover = over
	if over then
		local ex = tri(call(UnitExists, "mouseover"))
		if intact[over] then                                         -- only a bound row says anything about the redirect
			if ex == true then D.hoverYes = D.hoverYes + 1 elseif ex == false then D.hoverNo = D.hoverNo + 1 end
		end
		f.row[over].hl:SetAlpha(1)
	end
	for r = 1, BOARD_ROWS do if r ~= over then f.row[r].hl:SetAlpha(0) end end
end

-- A left click on a row (redirect mode) is followed for half a second: did the target land on that row's enemy? If it never does
-- (4 tries, none landed, the game never called the enemy the mouseover) the rows go back to the name buttons, between fights.
do
	local rf = CreateFrame("Frame")
	pcall(rf.RegisterEvent, rf, "GLOBAL_MOUSE_DOWN")
	rf:SetScript("OnEvent", function(_, e, button)
		if button ~= "LeftButton" or not S.board then return end
		local r = S.hitHover
		if not r then return end
		local foci = {}
		pcall(function()
			local list = GetMouseFoci and GetMouseFoci() or { GetMouseFocus and GetMouseFocus() }
			for _, fr in ipairs(list or {}) do
				local okn, nm = pcall(fr.GetName, fr)
				foci[#foci + 1] = (okn and plainStr(nm)) or "unnamed"
			end
		end)
		S.rowTry = { row = r, at = now(), foci = table.concat(foci, ","), mode = DB.rowMode or "auto" }
		C_Timer.After(0.5, function()
			local t = S.rowTry
			if not t then return end
			local landed = S.boardTargetRow
			t.landed = landed
			S.rowTries = S.rowTries or { n = 0, hit = 0 }
			if false then
				S.rowTries.n = S.rowTries.n + 1
				if landed == t.row then S.rowTries.hit = S.rowTries.hit + 1 end
				local D = S.hitDiag
				if S.rowTries.n >= 4 and S.rowTries.hit == 0 and (D.hoverYes or 0) == 0 then
					DB.rowMode = "buttons"; S.rowTries = nil
					pcall(UI.mentorSay, "Clicking a row did not reach its enemy (4 tries). The rows use their name buttons again. /wfui rows redirect to try again.")
				end
			end
			S.boardLast = ("%s | click on row %d (mode %s, mouse on: %s) landed on row %s"):format(S.boardLast or "", t.row, t.mode, t.foci ~= "" and t.foci or "?", tostring(landed or "none"))
			S.boardSendAt = 0
		end)
	end)
end
function UI.rowsMode(arg)
	arg = (arg or ""):lower()
	if arg == "buttons" or arg == "redirect" or arg == "auto" then DB.rowMode = arg; S.rowTries = nil end
	pcall(function() if S.board then for r = 1, BOARD_ROWS do S.board.btn[r].wfWant = nil end end end)       -- applied again at the next calm moment
	UI.mentorSay("enemy rows: " .. (DB.rowMode or "auto") .. (((DB.rowMode or "auto") == "redirect") and " (every click goes to the enemy's own nameplate)" or ((DB.rowMode == "buttons") and " (a click targets the enemy by name, duplicates too)" or " (a click targets the enemy by its name when the name is unique; otherwise through its nameplate)")) .. ". Applies between fights.")
end
function UI.boardTick()
	local f = S.board or UI.boardBuild()
	if not f then return end
	-- once (28 Dec 2026): every named row targets by name (duplicates too: one of that name, the white frame shows which), nameless rows
	-- step like Tab, and the nameplate click redirect is off. The Forever 1.60.1 build only lets a nameplate take clicks near its own
	-- unit (warcraft.wiki.gg Patch_1.60.1/API_changes), so the redirect cannot work and it took the plates' own click areas away.
	if DB.rowModeVer ~= 3 then DB.rowMode, DB.rowModeVer, DB.noHit = nil, 3, true end
	local inCombat = truthy(call(InCombatLockdown))
	-- the enemies of this fight that have a nameplate, by nameplate number
	local enemies, n = {}, 0
	local okT, threats = pcall(UI.comboThreats)
	local inst = false
	pcall(function() local a, kind = IsInInstance(); inst = (a == true or a == 1) and (kind == "party" or kind == "raid") end)
	for _, info in ipairs(okT and threats or {}) do
		local unit = info.unit
		if unit == "target" then                                   -- the target has a nameplate too: find its number
			-- by identity (id, or the nameplate frame both resolve to), because in a dungeon the game will not say outright
			-- that "nameplate 3" and "target" are the same unit
			local tkey = UI.unitKey("target")
			for i = 1, 40 do
				local np = "nameplate" .. i
				if truthy(call(UnitExists, np)) and (truthy(call(UnitIsUnit, np, "target")) or (type(tkey) ~= "string" or tkey:sub(1, 2) ~= "n:") and UI.unitKey(np) == tkey) then unit = np; break end
			end
		end
		local tok = tonumber(tostring(unit):match("^nameplate(%d+)$"))
		if tok and not info.playerPet then info.plate = "nameplate" .. tok; enemies[tok] = info; n = n + 1 end
	end
	local rows = UI.boardAssign(f.slotOf, enemies, true, nil, inCombat and S.boardAim or nil)         -- a newcomer takes the top free row; nobody already listed moves
	pcall(UI.hitApply, f)
	if not inCombat then
		-- aim each row's click at its enemy by name, where the game shows the name
		-- how many rows carry each name: a name shared by two rows cannot pick the right one, so those rows are left to the redirect
		local nameCount, hiddenOf = {}, {}
		for r = 1, BOARD_ROWS do
			local info = rows[r]
			local n0 = info and info.name ~= "Enemy" and cleanName(info.tname or info.name) or nil
			if n0 and n0 ~= "" then nameCount[n0] = (nameCount[n0] or 0) + 1 end
		end
		local spare = {}
		if DB.rowMode ~= "redirect" and not inst then
			local free, near = 0, {}
			for r = 1, BOARD_ROWS do if not rows[r] then free = free + 1 end end
			for i = 1, 40 do
				local np = "nameplate" .. i
				if not enemies[i] and truthy(call(UnitExists, np)) and truthy(call(UnitCanAttack, "player", np)) and not truthy(call(UnitIsDead, np)) then near[#near + 1] = cleanName(plainStr(call(UnitName, np))) end
			end
			spare = UI.boardSpare(near, nameCount, free)
		end
		S.boardAim = {}
		for r = 1, BOARD_ROWS do
			local info, b = rows[r], f.btn[r]
			local nm = info and info.name ~= "Enemy" and cleanName(info.tname or info.name) or nil
			if nm == "" then nm = nil end
			-- A row acts only when it can do the job: exact, by name, where the game shows the name (open world). Where it cannot
			-- (dungeons hide enemy names and the game ignores clicks aimed at a nameplate or a mouseover) the row does nothing
			-- instead of stepping to some other enemy. Exact picks there come from the strip beside the window.
			-- Measured in his fights (all in combat): the nameplate redirect lands on the wrong enemy (the pointer on row 4, the target
			-- became row 1's enemy) and the game never reports the enemy as the mouseover. A name button aimed before the pull is exact
			-- and works in combat. So: a row whose name is unique gets its name button; only nameless or duplicate rows use the redirect.
			-- /wfui rows redirect: the redirect only. /wfui rows buttons: a button for every named row, duplicates too.
			local want = nm
			if not info then want = table.remove(spare, 1) end
			if want and DB.rowMode == "redirect" then want = nil end
			if want and DB.rowMode == "unique" and (nameCount[want] or 0) > 1 then want = nil end
			-- the hidden name (dungeons): the game may take it into the button without showing it to us (probe, 28 Dec 2026)
			local hidden
			if not want and info and DB.rowMode ~= "redirect" then
				local okR, raw = pcall(UnitName, info.plate or info.unit)
				if okR and raw ~= nil and issecretvalue and issecretvalue(raw) then hidden = raw end
			end
			-- an empty row steps like Tab: an enemy that arrives mid-fight takes it, and rows cannot be re-aimed in combat
			local wantKey = want or (hidden and ("h:" .. tostring(info.key or info.plate or r))) or "tab"
			hiddenOf[r] = hidden and { n = hidden, k = tostring(info.key or info.plate or r) } or nil
			S.boardAim[r] = want or (hidden and "hidden") or "tab"
			if b.wfWant ~= wantKey then
				b.wfWant = wantKey
				b.wfAimName = want
				nm = want
				if nm then
					pcall(b.SetAttribute, b, "type1", "macro"); pcall(b.SetAttribute, b, "macrotext1", "/targetexact " .. nm)
					pcall(b.SetAttribute, b, "type2", "macro"); pcall(b.SetAttribute, b, "macrotext2", "/targetexact " .. nm)
				else
					local took = false
					if hidden then                                 -- the hidden name, straight into the button
						took = pcall(function()
							local m = "/targetexact " .. hidden .. "\n/targetlasttarget [noexists]"
							b:SetAttribute("macrotext1", m); b:SetAttribute("macrotext2", m)
						end)
						if took then pcall(b.SetAttribute, b, "type1", "macro"); pcall(b.SetAttribute, b, "type2", "macro"); nm = "hidden name" end
						S.hiddenTook = took
					end
					if not took then                               -- step through the enemies like Tab (right click: back)
						pcall(b.SetAttribute, b, "type1", "macro"); pcall(b.SetAttribute, b, "macrotext1", "/targetenemy")
						pcall(b.SetAttribute, b, "type2", "macro"); pcall(b.SetAttribute, b, "macrotext2", "/targetenemy 1")
						nm = "next enemy"
					end
				end
				b.wfAim = nm
				-- A button that has nothing to do must not take the mouse: the click then falls through to the game world, where the
				-- enemy's own nameplate (its click area moved onto this row, see UI.hitApply) takes it.
				pcall(b.EnableMouse, b, true)
				if b.SetMouseClickEnabled then pcall(b.SetMouseClickEnabled, b, true) end
				if b.SetMouseMotionEnabled then pcall(b.SetMouseMotionEnabled, b, true) end
			end
			-- its spell icons: target this enemy by name and cast. A corpse found by the name gives the old target back and casts
			-- nothing. Rows without a usable name (dungeons hide them) keep plain icons.
			local seqA = onlyKnown(inst and { "Bane of Agony", "Corruption", "Immolate" } or { "Fear", "Bane of Agony", "Corruption", "Immolate" })
			for k = 1, 4 do
				local c = f.cast and f.cast[r] and f.cast[r][k]
				if c then
					local sp = seqA[k]
					local key = (want and sp) and (want .. "|" .. sp) or (hiddenOf[r] and sp and ("h:" .. hiddenOf[r].k .. "|" .. sp)) or false
					-- a free row acts only in a fight; a nameless one steps, never in a dungeon (it could pull the next pack)
					local step = not key and not info and sp and not inst and c.wfWrapped and DB.rowMode ~= "redirect"
					if step then key = "step|" .. sp elseif key and not info then key = "spare|" .. key end
					if c.wfKey ~= key then
						c.wfKey = key
						local took = false
						if c.wfWrapped then pcall(c.SetAttribute, c, "wfstep", nil); pcall(c.SetAttribute, c, "wfstay", nil) end
						c.step = step and true or nil
						if step then
							local stay = "/cast [combat,harm,nodead] " .. sp
							took = pcall(function()
								c:SetAttribute("wfstay", stay); c:SetAttribute("wfstep", "/targetenemy [combat]\n" .. stay); c:SetAttribute("macrotext", "/targetenemy [combat]\n" .. stay)
							end)
						elseif key and want and not info then
							took = pcall(c.SetAttribute, c, "macrotext", "/targetexact [combat] " .. want .. "\n/targetlasttarget [combat,dead]\n/cast [combat,harm,nodead] " .. sp)
						elseif key and want then
							took = pcall(c.SetAttribute, c, "macrotext", "/targetexact " .. want .. "\n/targetlasttarget [dead]\n/cast [harm,nodead] " .. sp)
						elseif key then                                -- dungeon: the hidden name, if the game takes it
							took = pcall(function() c:SetAttribute("macrotext", "/targetexact " .. hiddenOf[r].n .. "\n/targetlasttarget [dead]\n/cast [harm,nodead] " .. sp) end)
						end
						if took then
							pcall(c.SetAttribute, c, "type", "macro")
							c.spell, c.who = sp, want or (step and "the next enemy") or "this enemy"
							c:Show()
						else
							pcall(c.SetAttribute, c, "type", nil); c.spell, c.who = nil, nil
							c:Hide()
						end
					end
					c.dup = want ~= nil and (nameCount[want] or 0) > 1
				end
			end
		end
		local P = S.panels["sys-combo"]
		local body, at = P and P.body, P and P.boardAt
		if body and at and P.frame:IsShown() and body:GetLeft() and body:GetTop() then
			-- same scale as the window, so the window's own measurements can be used as they are
			local sc = (body:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
			f:SetScale(sc)
			f:ClearAllPoints(); f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", body:GetLeft() + at.x, body:GetTop() - at.y)
			S.boardPlaced = { y = at.y, x = at.x }
		end
	end
	-- how many rows the window has to keep room for
	-- The window keeps the same room for the rows all the time, so it does not jump as enemies come and go: every row in a group,
	-- two when alone (more only when more are used).
	local top = truthy(call(UnitExists, "party1")) and BOARD_ROWS or 2
	for _, r in pairs(f.slotOf) do if r > top then top = r end end
	if top ~= (S.boardMax or 0) then S.boardMax = top; S.comboDue = 0 end
	local seq = onlyKnown(inst and { "Bane of Agony", "Corruption", "Immolate" } or { "Fear", "Bane of Agony", "Corruption", "Immolate" })
	for r = 1, BOARD_ROWS do
		local row, info = f.row[r], rows[r]
		local show = info ~= nil
		row.bg:SetShown(show); row.edge:SetShown(show); row.face:SetShown(show); row.note:SetShown(show)
		row.hp:SetShown(show); row.hpUnit = show and info.plate or nil
		row.notch:SetShown(show)
		if show then
			local thr = S.comboThr or 0.25
			row.notch:ClearAllPoints(); row.notch:SetPoint("TOPLEFT", f, "TOPLEFT", 1 + floor(131 * thr), row.notchY)
			local owners = { "party1", "party2", "party3", "party4", "pet" }
			for m, own in ipairs(owners) do
				local t, tu = row.tags[m], own .. "target"
				t:SetAlpha(0)
				if truthy(call(UnitExists, own)) and truthy(call(UnitExists, tu)) then
					local label = "pet"
					if own ~= "pet" then local okn, nm = pcall(UnitName, own); label = ((okn and plainStr(nm)) or own):sub(1, 3) end
					t:SetText(label)
					local oku, same = pcall(UnitIsUnit, info.plate, tu)
					local t3 = oku and tri(same)
					if t3 == true then t:SetAlpha(1)
					elseif oku and t3 == nil then
						if not pcall(t.SetAlphaFromBoolean, t, same, 1, 0) then S.boardTagErr = "tags: SetAlphaFromBoolean refused"; t:SetAlpha(0) end
					end
				end
			end
			pcall(function() row.hp:SetMinMaxValues(0, UnitHealthMax(info.plate)); row.hp:SetValue(UnitHealth(info.plate)) end)
			local cls = info.class and CLASS_NAME[info.class]
			if cls then row.face:SetTexture("Interface\\Icons\\ClassIcon_" .. cls) else pcall(SetPortraitTexture, row.face, info.plate) end
			local nmNow = info.name ~= "Enemy" and cleanName(info.tname or info.name) or nil
			local clickable = nmNow ~= nil and nmNow ~= "" and f.btn[r].wfAimName == nmNow
			f.btn[r].wfClickable = clickable
			-- his current target: a clear white frame round the picture and a light band across the whole row
			local y0 = -(r - 1) * BOARD_H
			row.edge:ClearAllPoints()
			if info.isTarget then
				S.boardTargetRowNew = r
				row.edge:SetPoint("TOPLEFT", row.face, "TOPLEFT", -3, 3); row.edge:SetSize(30, 30); row.edge:SetColorTexture(1, 1, 1, 1)
				row.bg:SetColorTexture(1, 1, 1, 0.16)
			else
				row.edge:SetPoint("TOPLEFT", row.face, "TOPLEFT", -1, 1); row.edge:SetSize(26, 26)
				if info.onMe then row.edge:SetColorTexture(hex("#ff5a36")) else row.edge:SetColorTexture(0, 0, 0, 0.8) end
				row.bg:SetColorTexture(0, 0, 0, 0)
			end
			row.face:SetAlpha(1)
			row.note:SetText(info.onMe and "[on you]" or ((info.casting or info.castingNow) and "cast" or ""))
			local st = UI.comboStates(seq, info.guid, info.plate)
			-- what is being cast on this enemy right now (or was, a moment ago)
			local csp, cph = UI.castOn(info.guid)
			if csp then
				local tx = spellTexture(SPELL_IDS[csp]) or spellTexture(csp)
				local pulse = (cph == "landed") or (floor(now() * 3) % 2 == 0)
				row.castEdge:SetColorTexture(hex(CAST_COLOR[cph])); row.castEdge:SetAlpha(pulse and 1 or 0.45)
				if tx then row.castIcon:SetTexture(tx); row.castIcon:Show(); row.castBack:Show() else row.castIcon:Hide(); row.castBack:Hide() end
				row.note:SetText(csp .. (cph == "landed" and " done" or "..."))
			else
				row.castEdge:SetAlpha(0); row.castIcon:Hide(); row.castBack:Hide()
			end
			for k = 1, 4 do
				local ic, name = row.icons[k], seq[k]
				local x = name and st[k]
				ic.glow:SetAlpha(0)
				if name and csp and name == csp then ic.glow:SetColorTexture(hex(CAST_COLOR[cph])); ic.glow:SetAlpha((cph == "landed" or floor(now() * 3) % 2 == 0) and 1 or 0.45) end
				ic.tex:SetShown(name ~= nil)
				if name then
					ic.tex:SetTexture(spellTexture(SPELL_IDS[name]) or "Interface\\Icons\\INV_Misc_QuestionMark")
					local up, cd = x.state == "up", false          -- no cooldowns on the board: only whether each DoT is up or not
					ic.tex:SetAlpha((up or cd) and 0.4 or 1); if ic.tex.SetDesaturated then ic.tex:SetDesaturated(up or cd) end
					ic.tick:SetShown(up or cd)
					ic.fs:SetText((up or cd) and (((up and x.est) and "~" or "") .. tostring(floor(x.left + 0.5))) or "")
					ic.fs:SetTextColor(hex(cd and "#ff5a36" or "#5fd35f"))
				else ic.tick:Hide(); ic.fs:SetText("") end
			end
		else
			for k = 1, 4 do local ic = row.icons[k]; ic.tex:Hide(); ic.tick:Hide(); ic.fs:SetText(""); ic.glow:SetAlpha(0) end
			row.castEdge:SetAlpha(0); row.castIcon:Hide(); row.castBack:Hide()
			for m = 1, 5 do row.tags[m]:SetAlpha(0) end
		end
	end
	S.boardTargetRow, S.boardTargetRowNew = S.boardTargetRowNew, nil
	if S.boardClickRow and now() - (S.boardClickAt or 0) > 0.2 then          -- what the last click led to, once the target has settled
		local landed = S.boardTargetRow
		S.boardHits = (S.boardHits or 0) + ((landed == S.boardClickRow) and 1 or 0)
		S.boardLast = S.boardLast .. (", clicked row %d, white frame was on row %s, landed on row %s"):format(S.boardClickRow, tostring(S.boardWasRow or "none"), tostring(landed or "none (not on a row)"))
		S.boardClickRow = nil
		S.boardSendAt = 0
	end
	local aims = {}
	for r = 1, BOARD_ROWS do if rows[r] then aims[#aims + 1] = ("row%d:%s"):format(r, (f.btn[r].wfAim == "next enemy") and "next" or (f.btn[r].wfAim == "hidden name") and "hidden" or "name") end end
	S.boardDiag = ("build " .. UI.BUILD .. (S.dotTraceLast and (" | last DoT trace: " .. S.dotTraceLast) or "") .. " | rows %d, in combat %s, clicks %d, landed on the clicked row %d times, last click: %s | %s%s"):format(n, inCombat and "yes" or "no", S.boardClicks or 0, S.boardHits or 0, S.boardLast or "none",
		table.concat(aims, " "), S.boardTagErr and (" | " .. S.boardTagErr) or "")
	do
		local D = S.hitDiag
		S.boardDiag = S.boardDiag .. (" | hidden name taken: " .. (S.hiddenTook == nil and "not tried" or tostring(S.hiddenTook))) .. (" | cast row at pull: " .. (S.castPullFallback == nil and "-" or S.castPullFallback == "none" and "no buttons" or S.castPullFallback and "from last drawn" or "drawn") .. ", window moved back " .. (S.castPinMoves or 0) .. ", repeated spells removed " .. (S.rowDupes or 0) .. ", DoTs found on by a refused cast " .. (S.bounceFixes or 0)) .. (" | DoTs: id-plate links %d, target rows merged %d, moved with the target %d, kept when its nameplate hid %d, cleared as ended %d, cleared as missed %d"):format(S.aliasN or 0, S.targetDupes or 0, S.dotStats.moved, S.dotStats.keptOnPlateLoss, S.dotStats.seenGone, S.dotStats.missed) .. (" | click redirect: api %s, bound %d, rows bound %d of %d, lost and re-bound %d, Blizzard resets seen %d (put back %d, refused %d), refused now-and-then %d, hooks %d, pointer on a bound row: mouseover yes %d no %d%s"):format(
			D.api == nil and "untested" or (D.api and "yes" or "NO"), D.bound, D.intactRows, D.rowsNow, D.lost, D.resets, D.rebound, D.resetRefused, D.refused, D.hooks, D.hoverYes, D.hoverNo, D.err and (", " .. D.err) or "")
	end
	-- as an event, because events reach the mentor in seconds while feed sections can lag by minutes in a dungeon
	if n > 0 and now() - (S.boardSendAt or -100) > 20 and (S.boardSent or 0) < 150 then
		S.boardSendAt = now(); S.boardSent = (S.boardSent or 0) + 1
		pcall(function() WoWFeedCoach.event("board_diag", { text = S.boardDiag:sub(1, 600), err = S.boardErr }) end)
	end
end
function UI.assistTick()
	local f = S.assist or UI.assistBuild()
	if not f then return end
	for _, b in ipairs(f.btn) do
		if b:IsShown() then
			pcall(SetPortraitTexture, b.tex, b.unit)
			local who = (b.owner == "pet") and "demon" or ((b.owner == "target") and "its target" or nil)
			if not who then local okn, nm = pcall(UnitName, b.owner); who = (okn and plainStr(nm)) or b.owner end
			b.lab:SetText(tostring(who):sub(1, 8))
		end
	end
	if truthy(call(InCombatLockdown)) then return end
	local P = S.panels["sys-combo"]
	local pf = P and P.frame
	if pf and pf:IsShown() and pf:GetLeft() and pf:GetTop() then
		local sc = (pf:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1)
		f:ClearAllPoints(); f:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", pf:GetLeft() * sc - 8, pf:GetTop() * sc)
	end
end
-- redraw when the target changes at once, and a few times a second while anything is engaged (the driver calls comboTick)
local comboEv = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_TARGET_CHANGED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "UNIT_PET", "PLAYER_LOGOUT", "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_CHANNEL_START",
	"UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_AURA", "UNIT_TARGET", "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "LOSS_OF_CONTROL_ADDED", "GROUP_ROSTER_UPDATE", "UNIT_COMBAT", "UI_ERROR_MESSAGE" }) do pcall(comboEv.RegisterEvent, comboEv, e) end
-- The game refused a DoT because it is already on the target ("A more powerful spell is already active"): it IS on him, so the
-- row shows it as up. The window lost track of it (the game hides enemy auras in combat; a DoT cast before the window saw the
-- target, or through a nameplate that was recycled). 28 Dec 2026: six Bane of Agony clicks failed this way, the icon never greyed.
function UI.comboBounce(e, a1, a2, spellID)
	local t = now()
	if e == "UI_ERROR_MESSAGE" then
		local msg = plainStr(type(a2) == "string" and a2 or a1)
		local want = plainStr(rawget(_G, "SPELL_FAILED_AURA_BOUNCED"))
		if not msg or not ((want and msg == want) or msg:lower():find("more powerful", 1, true)) then return end
		S.bounceAt = t
	elseif e == "UNIT_SPELLCAST_FAILED" and a1 == "player" then
		local nm
		pcall(function() if spellID and not (issecretvalue and issecretvalue(spellID)) then local info = C_Spell.GetSpellInfo(spellID); nm = plainStr(info and info.name) end end)
		if not nm then return end
		S.failCast = { spell = nm, at = t, key = truthy(call(UnitExists, "target")) and (UI.unitKey("target")) or nil }
	else return end
	local f = S.failCast
	if f and S.bounceAt and math.abs(S.bounceAt - f.at) < 0.6 and DUR[f.spell] and f.key then
		local g = S.myDots[f.key]; if not g then g = {}; S.myDots[f.key] = g end
		if CURSES[f.spell] then for k in pairs(g) do if CURSES[k] and k ~= f.spell then g[k] = nil end end end   -- one curse per target
		local cur = g[f.spell]
		if not cur or (DUR[f.spell] - (t - cur.at)) <= 0 then
			g[f.spell] = { at = t - DUR[f.spell] * 0.5, seen = false, bounced = true }       -- time left unknown: half of it
			S.bounceFixes = (S.bounceFixes or 0) + 1; S.comboDue = 0
		end
		S.failCast, S.bounceAt = nil, nil
	end
end
-- Who a cast was sent at, kept under the game's own id for that cast. An instant is confirmed a moment after the key press; with a
-- fast Tab the target has changed by then, and the DoT used to be filed on the new one. Shift-click casts on the focus.
function UI.castSent(target, castID)
	if castID == nil or (issecretvalue and issecretvalue(castID)) then return end
	local to, u = plainStr(target), "target"
	local function named(x) return truthy(call(UnitExists, x)) and plainStr((call(UnitName, x))) or nil end
	if to and named("target") ~= to then
		if named("focus") == to then u = "focus" elseif named("mouseover") == to then u = "mouseover" end
	end
	S.sent = S.sent or {}                                      -- by cast id: one macro can send two spells at once
	for id, r in pairs(S.sent) do if now() - r.at > 12 then S.sent[id] = nil end end
	S.sent[castID] = { key = truthy(call(UnitExists, u)) and (UI.unitKey(u)) or nil, at = now() }
end
comboEv:SetScript("OnEvent", function(_, e, unit, a2, spellID, a4, a5)
	if e == "PLAYER_LOGOUT" then pcall(UI.dotLogFlush) return end
	if e == "UNIT_SPELLCAST_SENT" then if unit == "player" then pcall(UI.castSent, a2, spellID) end return end
	if e == "UI_ERROR_MESSAGE" or e == "UNIT_SPELLCAST_FAILED" then pcall(UI.comboBounce, e, unit, a2, spellID) end
	if e == "UI_ERROR_MESSAGE" then return end
	if e == "UNIT_COMBAT" then                                 -- many a second: only a miss on the enemy he just cast at redraws
		if S.pendingHit then local ok, hit = pcall(UI.comboCombatText, unit, a2, a5); if ok and hit then S.comboDue = 0 end end
		return
	end
	if e == "PLAYER_REGEN_ENABLED" then pcall(UI.radarRange) end
	if (e == "NAME_PLATE_UNIT_ADDED" or e == "NAME_PLATE_UNIT_REMOVED") and S.board then pcall(UI.boardTick) end
	if e == "PLAYER_TARGET_CHANGED" and S.hitHover and not (S.rowTry and now() - S.rowTry.at < 0.6) then
		S.boardClicks = (S.boardClicks or 0) + 1
		S.boardClickRow, S.boardClickAt, S.boardWasRow = S.hitHover, now(), S.boardTargetRow
		S.boardLast = ("native hit-test: pointer on row %d when the target changed, mouseover unit %s"):format(S.hitHover, truthy(call(UnitExists, "mouseover")) and "yes" or "no")
		S.boardSendAt = 0
	end
	if e == "PLAYER_TARGET_CHANGED" then S.tgtKey = nil end            -- a new target: nothing carries over
	-- a frame handed to a new enemy: nothing of the one it showed before (at removal the game may no longer say which frame it was)
	if e == "NAME_PLATE_UNIT_ADDED" and type(unit) == "string" then
		pcall(function()
			local fr = C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit)
			if fr == nil or (issecretvalue and issecretvalue(fr)) or fr == S.tgtKey then return end
			UI.dropAlias(fr); UI.dropAlias(unit)
			S.myDots[fr] = nil
		end)
	end
	if e == "NAME_PLATE_UNIT_REMOVED" and type(unit) == "string" then
		pcall(function()
			UI.dropAlias(C_NamePlate and C_NamePlate.GetNamePlateForUnit and C_NamePlate.GetNamePlateForUnit(unit))
			UI.dropAlias(unit)
		end)
		pcall(function() local k = UI.unitKey(unit); if k ~= nil and k == S.tgtKey then S.dotStats.keptOnPlateLoss = S.dotStats.keptOnPlateLoss + 1; return end    -- his target: its key moves on the next draw
			if type(k) ~= "string" then S.myDots[k] = nil; if S.fightMembers then S.fightMembers[k] = nil end end end)     -- the frame will be reused for another enemy
	end
	if unit == "player" and (e == "UNIT_SPELLCAST_CHANNEL_STOP" or e == "UNIT_SPELLCAST_FAILED" or e == "UNIT_SPELLCAST_INTERRUPTED") then S.myCasting = nil; S.myChannel = nil end
	if e == "PLAYER_REGEN_DISABLED" or e == "PLAYER_REGEN_ENABLED" then S.fightMembers = {} end    -- membership is per fight
	if e == "PLAYER_REGEN_DISABLED" and S.board then pcall(UI.boardTick) end     -- last chance to aim the rows at the mobs just pulled
	if e == "PLAYER_REGEN_DISABLED" then
		S.combatAt = now(); S.fightCasts = 0
		if not S.groupCombatAt then S.lastCastAt = nil; S.fightIdle = 0; S.fightGap, S.fightGapAt = nil, nil end         -- the party started earlier: keep counting from then
	end
	if e == "PLAYER_REGEN_ENABLED" and S.combatAt then                      -- the fight's own numbers, for the line after it
		S.lastFight = { casts = S.fightCasts or 0, secs = max(1, now() - S.combatAt), idle = (S.fightIdle or 0) + (S.idleNow or 0), at = now(), gap = S.fightGap, gapAt = S.fightGapAt }
	end
	if unit == "player" and e == "UNIT_SPELLCAST_SUCCEEDED" and truthy(call(UnitAffectingCombat, "player")) then S.fightCasts = (S.fightCasts or 0) + 1 end
	if unit == "player" and (e == "UNIT_SPELLCAST_START" or e == "UNIT_SPELLCAST_CHANNEL_START" or e == "UNIT_SPELLCAST_SUCCEEDED" or e == "UNIT_SPELLCAST_CHANNEL_UPDATE") then
		S.lastCastAt = now()
	end
	if unit == "player" and (e == "UNIT_SPELLCAST_START" or e == "UNIT_SPELLCAST_CHANNEL_START" or e == "UNIT_SPELLCAST_STOP" or e == "UNIT_SPELLCAST_SUCCEEDED") then
		pcall(function()
			local nm
			if spellID and not (issecretvalue and issecretvalue(spellID)) then
				local info = (C_Spell and C_Spell.GetSpellInfo and C_Spell.GetSpellInfo(spellID)) or (GetSpellInfo and GetSpellInfo(spellID))
				nm = type(info) == "table" and info.name or info
			end
			nm = plainStr(nm)
			if e == "UNIT_SPELLCAST_CHANNEL_START" then S.myChannel = true end
			if e == "UNIT_SPELLCAST_START" or e == "UNIT_SPELLCAST_CHANNEL_START" then
				-- remember who the cast is going to: he may switch target before it lands, and it still lands on this one
				S.myCasting = nm
				S.myCastName, S.myCastAt = nm, now()
				S.myCastKey = truthy(call(UnitExists, "target")) and (UI.unitKey("target")) or nil
			elseif e == "UNIT_SPELLCAST_STOP" then S.myCasting = nil
			elseif nm then
				if not S.myChannel then S.myCasting = nil end        -- a channel keeps "casting" until it stops
				local key
				local sent = S.sent and a2 ~= nil and not (issecretvalue and issecretvalue(a2)) and S.sent[a2]
				if sent and sent.key ~= nil and now() - sent.at < 12 then
					key = sent.key; S.sent[a2] = nil
				elseif S.myCastName == nm and S.myCastKey and now() - (S.myCastAt or 0) < 12 then key = S.myCastKey      -- a cast with a cast time: where it was aimed when it started
				elseif truthy(call(UnitExists, "target")) then key = (UI.unitKey("target")) end                       -- an instant: the target right now
				S.myCastName, S.myCastKey = nil, nil
				if key ~= nil and truthy(call(UnitExists, "target")) and (UI.unitKey("target")) == key then UI.keyAlias(key) end   -- links the TARGET's plate: only when it is this enemy
				UI.comboCast(nm, key)
			end
		end)
	end
	S.comboDue = min(S.comboDue or 0, now() + 0.1) end)       -- anything changed: redraw within a tenth of a second (many events collapse into one redraw)
-- Is anyone in his party (or his demon) fighting, near enough to matter? Party members out of range (UnitInRange) do not count.
function UI.groupInCombat()
	for _, u in ipairs({ "pet", "party1", "party2", "party3", "party4", "partypet1", "partypet2", "partypet3", "partypet4" }) do
		if truthy(call(UnitExists, u)) and truthy(call(UnitAffectingCombat, u)) then
			local near = true
			if u:sub(1, 5) == "party" then
				local ok, r = pcall(UnitInRange, u)
				if ok and r ~= nil and not (issecretvalue and issecretvalue(r)) then near = r and true or false end
			end
			if near then return true end
		end
	end
	return false
end
function UI.comboTick()
	if DB.hideCombo then return end
	local t = now()
	do                                                         -- in or out of a dungeon: told to the mentor, who writes the run's report
		local inst, zone = false, nil
		pcall(function() local a, kind = IsInInstance(); inst = (a == true or a == 1) and (kind == "party" or kind == "raid"); zone = GetRealZoneText and plainStr(GetRealZoneText()) end)
		if S.inInst == nil then S.inInst = inst
		elseif inst ~= S.inInst then
			S.inInst = inst
			pcall(function() WoWFeedCoach.event(inst and "instance_entered" or "instance_left", { zone = inst and zone or S.instZone }) end)
		end
		if inst then S.instZone = zone end
	end
	do                                                         -- when the party's fight started (the first pull, by anyone)
		local any = truthy(call(UnitAffectingCombat, "player")) or UI.groupInCombat()
		if any and not S.groupCombatAt then
			S.groupCombatAt = t
			if not truthy(call(UnitAffectingCombat, "player")) then S.lastCastAt = nil; S.fightIdle = 0 end
			S.comboDue = 0
		elseif not any then S.groupCombatAt = nil end
	end
	if S.comboDue and t < S.comboDue then return end
	S.comboDue = t + ((truthy(call(UnitAffectingCombat, "player")) or S.groupCombatAt or truthy(call(UnitExists, "target"))) and 0.25 or 2.0)
	pcall(UI.refreshBuiltin)
	pcall(UI.assistTick)
	do local okb, eb = pcall(UI.boardTick); if not okb then S.boardErr = tostring(eb):sub(1, 140) end end
	if truthy(call(UnitAffectingCombat, "player")) and truthy(call(UnitExists, "party1")) and t - (S.comboDiagAt or 0) > 4 then
		S.comboDiagAt = t
		local okd, line = pcall(UI.comboDiag)
		if okd and line and (not S.comboDiagLine or line:match("plates=(%d+)") ~= "0") then
			S.comboDiagLine = line
			pcall(function() WoWFeed_API.push("combo_diag", { line, "enemy board: " .. tostring(S.boardErr or S.boardDiag or "not built") .. (S.assistErr and (" | assist: " .. S.assistErr) or ""), ("health reactions: curves %d, applied %d, failed %d%s"):format(S.hpDiag.made, S.hpDiag.applied, S.hpDiag.failed, S.hpDiag.err and (" (" .. S.hpDiag.err .. ")") or "") }, 30) end)
		end
	end
end

---------------------------------------------------------------- applying a document
local function applyDoc(doc)
	local first = S.boot
	S.rev = doc.rev; S.theme = doc.theme or {}; S.docTime = now(); S.lastApply = now(); S.docs = S.docs + 1
	local nowEpoch = doc.now or (time and time() or 0)
	local seen, order = {}, {}
	for _, pd in ipairs(doc.panels or {}) do
		if type(pd) == "table" and pd.id then
			seen[pd.id] = true; order[#order + 1] = pd.id
			local P = S.panels[pd.id]
			if not P then
				-- frames are never freed in WoW, so a document that keeps inventing panel ids must not grow them without bound
				local count = 0
				for _ in pairs(S.panels) do count = count + 1 end
				if count >= PANEL_CAP then lerr("too many panels (" .. count .. "): ignoring " .. tostring(pd.id)) else P = newPanel(pd.id); S.panels[pd.id] = P end
			end
			if P then
			local sig = sigOf(pd) .. sigOf(S.theme)
			P.removed = false
			if P.sig ~= sig then
				for k in pairs(S.override) do if k:sub(1, #pd.id + 1) == pd.id .. "/" then S.override[k] = nil end end
				P.sig = sig; P.data = pd; P.t = resolveTheme(pd); P.dirty = true; P.lastActivity = now()
				P.expires = pd.ttl and (now() + pd.ttl) or nil
				syncVersions(pd); placePanel(P)
			end
			end
		end
	end
	for id, P in pairs(S.panels) do
		if not seen[id] and not P.builtin then P.removed = true; P.dirty = false end
	end
	S.builtin = doc.builtin or {}
	pcall(refreshBuiltin)
	S.order = order
	-- waypoints
	local wseen = {}
	S.wpOrder = {}
	for _, w in ipairs(doc.waypoints or {}) do wseen[w.id] = true; S.wpOrder[#S.wpOrder + 1] = w.id; setWaypoint(w) end
	for id, rec in pairs(S.wps) do if not wseen[id] and rec.owner ~= "rule" then clearWaypoint(id) end end
	for id in pairs(S.wpDismissed) do if not wseen[id] then S.wpDismissed[id] = nil; S.wpNote[id] = nil end end
	-- toasts and actions: only new ones, and on first load only fresh ones
	for _, t in ipairs(doc.toasts or {}) do
		if t.id > S.toastId then
			S.toastId = t.id
			if not first or (nowEpoch - (t.t or 0)) < 30 then
				local okt, shown = pcall(showToast, t)
				if okt and shown and WoWFeedCoach and WoWFeedCoach.onToastShown then pcall(WoWFeedCoach.onToastShown, t) end
			end
		end
	end
	for _, a in ipairs(doc.actions or {}) do
		if a.id > S.actionId then
			S.actionId = a.id
			if not first or (nowEpoch - (a.t or 0)) < 30 then pcall(runAction, a) end
		end
	end
	S.rules = type(doc.rules) == "table" and doc.rules or {}
	S.watch = type(doc.watch) == "table" and doc.watch or {}
	S.combos = type(doc.combos) == "table" and doc.combos or {}
	S.watchSpells = type(doc.watch_spells) == "table" and doc.watch_spells or {}
	S.verdicts = type(doc.verdicts) == "table" and doc.verdicts or {}
	do      -- unit marks: only touch the nameplates when the list actually changed
		local msig = (WoWFeedJSON and WoWFeedJSON.encode and WoWFeedJSON.encode(doc.marks or {})) or tostring(#(doc.marks or {}))
		if msig ~= S.marksSig then S.marksSig = msig; pcall(UI.applyMarks, doc.marks) end
	end
	S.voice = type(doc.builtin) == "table" and doc.builtin.voice == true
	if next(S.verdicts) ~= nil then pcall(hookTooltips) end
	do local okw = pcall(UI.buildUnitWhy, doc); if okw and next(S.unitWhy or {}) ~= nil then pcall(hookUnitTooltips) end end
	if type(doc.guide_live) == "table" and #doc.guide_live > 0 then local okg, eg = pcall(UI.applyGuideLive, doc.guide_live); if not okg then lerr("guide live: " .. tostring(eg)) end end
	S.inbox = type(doc.inbox) == "table" and doc.inbox or {}
	S.docNow = nowEpoch
	local coach = WoWFeedCoach
	if coach and coach.onDoc then
		local okc, ec = pcall(coach.onDoc, doc, first, nowEpoch)
		if not okc then lerr("coach: " .. tostring(ec)) end
	end
	S.boot = false; S.dirtyState = true
end

function UI.apply(json)
	local doc, err = JSON.decode(json, 14, 2000000)
	if type(doc) ~= "table" then lerr("decode: " .. tostring(err)); return false, err end
	if doc.v ~= 1 or type(doc.rev) ~= "number" then lerr("bad document header"); return false, "bad header" end
	if doc.rev <= S.rev and not S.boot then return false, "stale" end
	local ok, e = pcall(applyDoc, doc)
	if not ok then lerr("apply: " .. tostring(e)); return false, e end
	return true
end

---------------------------------------------------------------- inbound: slots and doorbell
local function sigPlayable(name)
	if not PlaySoundFile then return false end
	local ok, will = pcall(PlaySoundFile, strfmt(SIG_PATH, name), "Master")
	return ok and will and true or false
end

local function loadSlot(n)
	local name = strfmt(SLOT_FMT, n)
	_G.WoWFeedInbox = nil
	local loader = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
	local ok, loaded, reason = pcall(loader, name)
	if not ok then S.lastLoad = name .. ": " .. tostring(loaded):sub(1, 60); return false end
	if not loaded and (reason == "MISSING" or reason == "DISABLED" or reason == "INTERFACE_VERSION") then
		S.poolMax = min(S.poolMax, n - 1)       -- this slot (and later ones) are unknown to the client: restart WoW to discover more
		S.refreshWanted = true                  -- the known slots are used up: a reload refills them
		S.lastLoad = name .. ": " .. tostring(reason)
		return false
	end
	local inbox = _G.WoWFeedInbox
	_G.WoWFeedInbox = nil
	if type(inbox) ~= "table" or type(inbox.json) ~= "string" then
		S.lastLoad = name .. ": nothing (" .. tostring(reason) .. ")"
		return false
	end
	S.lastLoad = name .. ": rev " .. tostring(inbox.rev)
	return UI.apply(inbox.json)
end

local function loadNext()
	if S.slot >= S.poolMax then S.refreshWanted = true; lerr("slot pool used up (" .. S.slot .. "): waiting for the player to /reload; a restart discovers more folders"); return end
	S.slot = S.slot + 1
	if S.slot >= floor(S.poolMax * 0.85) then S.refreshWanted = true end      -- see maybeRefresh: asks the player to reload at a quiet moment
	loadSlot(S.slot)
end

-- Slots only come back with a reload, so the addon asks for one once the pool is 85% used, never in a hurry: out of combat for
-- 15 s, alive, not casting or on a flight, not typing in chat, not twice within 10 minutes. A toast and a clickable popup say so
-- (ReloadUI() from a timer is blocked: it needs a hardware event).
local REFRESH_COOLDOWN = 600
local function quietEnough()
	if truthy(call(UnitAffectingCombat, "player")) or truthy(call(InCombatLockdown)) then S.lastCombat = now(); return false end
	if now() - S.lastCombat < 15 then return false end
	if truthy(call(UnitIsDeadOrGhost, "player")) or truthy(call(UnitOnTaxi, "player")) then return false end
	if plainStr(call(UnitCastingInfo, "player")) or plainStr(call(UnitChannelInfo, "player")) then return false end
	if call(ChatEdit_GetActiveWindow) ~= nil then return false end
	return true
end
local function maybeRefresh()
	if not S.refreshWanted or S.refreshing then return end
	local t = time and time() or 0
	if DB.lastAutoReload and t - DB.lastAutoReload < REFRESH_COOLDOWN then return end
	if DB.lastReloadAsk and t - DB.lastReloadAsk < REFRESH_COOLDOWN then return end   -- asked recently: do not nag
	if not quietEnough() then return end
	S.refreshing = true
	DB.lastReloadAsk = t
	pcall(showToast, { text = "Overlay update slots are 85% used. Type /reload (or click Reload) to refresh them.", level = "info", ttl = 10 })
	-- ReloadUI() needs a hardware event: calling it from a timer is blocked (ADDON_ACTION_BLOCKED: WoWFeed -> Reload()).
	-- Ask the player instead: the popup's button is a real click, so the OnAccept below is allowed to reload.
	local function done() S.refreshing = false; DB.lastAutoReload = time and time() or 0 end
	if type(StaticPopupDialogs) == "table" and type(StaticPopup_Show) == "function" then
		if not StaticPopupDialogs["WOWFEED_RELOAD_SLOTS"] then
			StaticPopupDialogs["WOWFEED_RELOAD_SLOTS"] = {
				text = "WoW Feed: the overlay update slots are 85% used.\nReload the interface now to refresh them?",
				button1 = YES or OKAY, button2 = NO or CANCEL, timeout = 0, whileDead = true, hideOnEscape = true,
				OnAccept = function() done(); if ReloadUI then pcall(ReloadUI) end end,
				OnCancel = function() S.refreshing = false end,
			}
		end
		local ok = pcall(StaticPopup_Show, "WOWFEED_RELOAD_SLOTS")
		if not ok then S.refreshing = false; return end
		-- if the popup is closed some other way (hideOnEscape does not always call OnCancel), allow another try later
		C_Timer.After(60, function() S.refreshing = false end)
	else
		S.refreshing = false
	end
end

-- The bridge advertises the newest revision in WFSlot000.toc as "## X-Door: <rev>". If the client re-reads TOC metadata
-- at runtime that is a free doorbell (no slot is burned unless there is news). Until a change is observed we poll slowly.
local function metaDoor()
	local ok, v = pcall(function() return ((C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata)("WFSlot000", "X-Door") end)
	return ok and tonumber(v) or nil
end

local function pollTick()
	local t = now()
	if truthy(call(UnitAffectingCombat, "player")) then S.lastCombat = t end       -- the quiet period counts from the last fight, wanted or not
	maybeRefresh()
	local m = metaDoor()
	if m ~= nil then
		if S.meta == nil then S.meta = m
		elseif m ~= S.meta then S.meta = m; S.metaChanges = S.metaChanges + 1; S.metaMode = "live" end
	end
	if S.metaMode == "live" then
		if m and m > S.rev and t - S.lastMetaLoad >= 2 then S.lastMetaLoad = t; loadNext() end
		return
	end
	if S.hidden or truthy(call(UnitAffectingCombat, "player")) then return end
	-- fallback: poll slots, quickly right after activity, slowly otherwise (each poll burns one slot)
	if t >= S.nextPoll then
		-- every poll burns one slot (refilled by a reload, which maybeRefresh does by itself): poll fast for 40 s after an update, slowly when idle
		local hot = (t - S.lastApply) < 40
		S.nextPoll = t + (hot and 3 or 30)
		loadNext()
	end
end

-- How many slot folders the client knows (it only notices folders present at launch): the highest contiguous one, found by bisection.
-- Without the addon-info API the full pool is assumed and the MISSING handling in loadSlot shrinks it.
local function slotKnown(n)
	local info = (C_AddOns and C_AddOns.GetAddOnInfo) or GetAddOnInfo
	if type(info) ~= "function" then return true end
	local ok, a = pcall(info, strfmt(SLOT_FMT, n))
	if not ok then return true end
	if type(a) == "table" then return a.name ~= nil end
	return a ~= nil
end
local function knownPool()
	if not slotKnown(1) then return nil end
	local lo, hi = 1, POOL
	if slotKnown(hi) then return hi end
	while hi - lo > 1 do
		local mid = floor((lo + hi) / 2)
		if slotKnown(mid) then lo = mid else hi = mid end
	end
	return lo
end

local function bootInbound()
	local kp = knownPool()
	if kp then S.poolMax = min(POOL, kp) end
	-- silent-sound doorbell self-test (kept for diagnostics: on this client empty files report as playable, so it is off)
	local okOk, missing, zero = sigPlayable("ok"), sigPlayable("missing"), sigPlayable("zero")
	S.selftest = strfmt("valid=%s missing=%s zero=%s", tostring(okOk), tostring(missing), tostring(zero))
	S.doorMode = "meta"
	S.meta = metaDoor()
	-- boot slot: always the latest document, re-read on every UI load
	local loader = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
	_G.WoWFeedInbox = nil
	local ok = pcall(loader, "WFSlot000")
	local inbox = _G.WoWFeedInbox; _G.WoWFeedInbox = nil
	if ok and type(inbox) == "table" and type(inbox.json) == "string" then UI.apply(inbox.json); S.lastLoad = "boot: rev " .. tostring(inbox.rev) else S.lastLoad = "boot: nothing" end
end

---------------------------------------------------------------- feedback: kv + ui_state
-- Tokens for the SUMMARY "KV " line, in two groups: `crit` is what the bridge must always see (kept short, so it fits the
-- narrowest strip), `extra` is nice to have. WoWFeed.lua packs them; UI.kv() is the single-string form.
function UI.kvTokens()
	local chat = 0
	pcall(function() if ChatEdit_GetActiveWindow and ChatEdit_GetActiveWindow() then chat = 1 end end)
	local combat = truthy(call(UnitAffectingCombat, "player")) and 1 or 0
	local crit = { strfmt("uirev=%d", S.rev), strfmt("uiboot=%d", S.bootId), strfmt("chat=%d", chat), strfmt("combat=%d", combat), strfmt("glive=%d", S.glive or DB.glive or 0) }
	local extra = { strfmt("uislot=%d", S.slot), strfmt("uidoor=%d", S.door), "uidb=" .. tostring(S.doorMode), "uimeta=" .. tostring(S.metaMode) }
	return crit, extra
end
function UI.kv()
	local crit, extra = UI.kvTokens()
	return " " .. tconcat(crit, " ") .. " " .. tconcat(extra, " ")
end

local function stateLines()
	local L = {}
	L[#L + 1] = strfmt("rev=%d docs_applied=%d slot=%d/%d mode=%s meta=%s (%d changes) last_load=%s", S.rev, S.docs, S.slot, S.poolMax, S.metaMode, tostring(S.meta), S.metaChanges, S.lastLoad)
	L[#L + 1] = "doorbell selftest: " .. S.selftest
	L[#L + 1] = strfmt("guide live updates (no /reload): last applied edit %s%s", tostring(S.glive or DB.glive or 0), S.gliveErr and (" | PROBLEM: " .. S.gliveErr) or "")
	L[#L + 1] = strfmt("overlay: hidden=%s locked=%s edit=%s alpha=%.2f scale=%.2f", tostring(S.hidden), tostring(DB.locked), tostring(editMode or manualEdit), DB.alpha, DB.scale)
	do
		local okc, v = pcall(GetCVar, "nameplateShowEnemies"); local oka, a = pcall(GetCVar, "nameplateShowAll")
		local np = C_NamePlate and C_NamePlate.GetNamePlates and select(2, pcall(C_NamePlate.GetNamePlates))
		L[#L + 1] = strfmt("enemy nameplates (Target any needs them): %s, always show %s, %d drawn now", (okc and tostring(v) == "1") and "on" or "off",
			(oka and tostring(a) == "1") and "on" or "off", type(np) == "table" and #np or -1)
	end
	if S.targetDiag then L[#L + 1] = "target any, last click: " .. S.targetDiag end
	if S.comboDiagLine then L[#L + 1] = "combo, last group fight: " .. S.comboDiagLine end
	if S.missDiag then L[#L + 1] = strfmt("combo misses: %d miss/resist/immune texts seen, %d hidden by the game, %d matched to his cast%s", S.missDiag.seen, S.missDiag.secret, S.missDiag.matched,
		S.lastMiss and strfmt(" (last: %s %s)", S.lastMiss.spell, S.lastMiss.kind or "") or "") end
	L[#L + 1] = ("health reactions: curves %d, applied %d, failed %d%s"):format(S.hpDiag.made, S.hpDiag.applied, S.hpDiag.failed, S.hpDiag.err and (" (" .. S.hpDiag.err .. ")") or "")
	if S.assistErr then L[#L + 1] = "assist strip: " .. S.assistErr end
	if S.boardErr or S.boardDiag then L[#L + 1] = "enemy board: " .. tostring(S.boardErr or S.boardDiag) end
	for _, spec in ipairs(BUILTINS) do
		local bp = S.panels[spec.id]
		L[#L + 1] = strfmt("builtin %s panel: %s", spec.key == "me" and "character" or spec.key, (bp and bp.data and not bp.removed) and ("on, shown=" .. tostring(bp.shown and true or false)) or "off")
	end
	for _, id in ipairs(S.order) do
		local P = S.panels[id]
		if P and P.data then
			local u = DB.user[id]
			local pos = (u and u.pos) and strfmt("moved to %s %.0f,%.0f", u.pos[1], u.pos[3], u.pos[4]) or "agent position"
			local collapsed = (u and u.collapsed ~= nil) and u.collapsed or (P.data.collapsed == true)
			L[#L + 1] = strfmt("panel %s: shown=%s alpha=%.2f collapsed=%s %s", id, tostring(P.shown and true or false), P.alpha, tostring(collapsed), pos)
			for _, c in ipairs(P.data.children or {}) do
				if c.type == "checklist" then
					local parts = {}
					for _, it in ipairs(c.items or {}) do parts[#parts + 1] = it.id .. "=" .. (itemDone(id, it) and "done" or "open") end
					L[#L + 1] = "  checklist " .. id .. ": " .. tconcat(parts, " ")
				end
			end
		end
	end
	for key, tk in pairs(S.ticks) do L[#L + 1] = strfmt("tick seq=%d %s=%s", tk.seq, key, tk.val and "1" or "0") end
	for id, w in pairs(S.wps) do L[#L + 1] = strfmt("waypoint %s: set via %s", id, w.via) end
	for id, why in pairs(S.wpNote) do L[#L + 1] = strfmt("waypoint %s: cleared (%s)", id, why) end
	for _, e in ipairs(S.errors) do L[#L + 1] = "error: " .. e end
	return L
end

---------------------------------------------------------------- slash commands
local DEMO = {
	v = 1, rev = 0, now = 0, theme = {}, waypoints = {}, toasts = {}, actions = {},
	panels = { {
		id = "demo", title = "Mentor overlay", anchor = "TOPRIGHT", x = -24, y = -280, w = 300,
		children = {
			{ type = "text", text = "{class} in {zone}. This is a local demo.", muted = true },
			{ type = "progress", bind = "bags", label = "Bags" },
			{ type = "checklist", items = { { id = "a", text = "Click a box to tick it", priority = "high" }, { id = "b", text = "Drag the title after /wfui unlock", note = "positions are remembered" } } },
			{ type = "callout", level = "tip", text = "The overlay dims in combat and fades when idle." },
		},
	} },
}

SLASH_WFUI1 = "/wfui"
SlashCmdList.WFUI = function(msg)
	local cmd, arg = (msg or ""):match("^(%S*)%s*(.-)$")
	cmd = cmd:lower()
	local function say(t) print("|cff00ff00WFUI|r " .. t) end
	if cmd == "hide" then S.hidden = true; say("hidden")
	elseif cmd == "show" then S.hidden = false; say("shown")
	elseif cmd == "toggle" then S.hidden = not S.hidden; say(S.hidden and "hidden" or "shown")
	elseif cmd == "lock" then DB.locked = true; say("locked")
	elseif cmd == "unlock" then DB.locked = false; say("unlocked: drag a panel by its title, or hold Shift and drag anywhere on it")
	elseif cmd == "me" then DB.hideMe = not DB.hideMe; pcall(refreshBuiltin); say(DB.hideMe and "character panel hidden" or "character panel shown")
	elseif cmd == "inbox" then DB.hideInbox = not DB.hideInbox; pcall(refreshBuiltin); say(DB.hideInbox and "coach inbox hidden" or "coach inbox shown")
	elseif cmd == "icons" then local m = arg:lower(); DB.noIcons = (m == "off") and true or nil; iconCache, iconCacheN = {}, 0; for _, P in pairs(S.panels) do if P.data then P.dirty = true end end; say("spell icons in text " .. (DB.noIcons and "off" or "on"))
	elseif cmd == "combo" and arg:lower() == "diag" then
		-- what the game lets the addon see about each enemy nameplate right now (yes / no / hidden)
		local function w(v) local r = tri(v); return (r == nil) and "hidden" or (r and "yes" or "no") end
		local n, shown = 0, 0
		for i = 1, 40 do
			local u = "nameplate" .. i
			if truthy(call(UnitExists, u)) then
				n = n + 1
				if shown < 6 then
					shown = shown + 1
					local okn, nm = pcall(UnitName, u)
					say(("%s name=%s attackable=%s friend=%s combat=%s hasTarget=%s onMe=%s id=%s"):format(u, (okn and plainStr(nm)) or "hidden", w(call(UnitCanAttack, "player", u)), w(call(UnitIsFriend, "player", u)),
						w(call(UnitAffectingCombat, u)), w(call(UnitExists, u .. "target")), w(call(UnitIsUnit, u .. "target", "player")), plainStr((call(UnitGUID, u))) and "readable" or "hidden"))
				end
			end
		end
		say(("nameplates: %d, listed by the combo window: %d, party: %s"):format(n, #UI.comboThreats(), w(call(UnitExists, "party1"))))
	elseif cmd == "combo" then local m = arg:lower(); DB.hideCombo = (m == "off") and true or nil; pcall(UI.refreshBuiltin); say("combo window " .. (DB.hideCombo and "off" or "on"))
	elseif cmd == "mouse" then UI.mouseTest(arg:lower() ~= "off")
	elseif cmd == "pinned" then DB.glPinned = (arg:lower() == "on") and true or nil; pcall(UI.guidelimeInline); say("Guidelime pinned block " .. (DB.glPinned and "left as you set it in Guidelime" or "off: every step is in the one list, in order") .. ". Type /reload")
	elseif cmd == "range" then
		DB.noRadarRange = (arg:lower() == "off") and true or nil
		local fx = UI.radarRange()
		local d = S.radarDiag or {}
		say(DB.noRadarRange and "nameplate settings left alone" or ("enemy nameplates: always shown, " .. tostring(d.dist or "?") .. " yards (the game's cap is 60)" .. ((fx and #fx > 0) and (", just fixed: " .. table.concat(fx, ", ")) or ", nothing needed fixing")))
	elseif cmd == "hp" then
		local d = S.hpDiag
		say(("health reactions: curves made %d, applied %d times, failed %d%s"):format(d.made, d.applied, d.failed, d.err and (", last problem: " .. d.err) or ", no problems"))
	elseif cmd == "rows" then UI.rowsMode(arg)
	elseif cmd == "gear" then UI.gearView(arg)
	elseif cmd == "dungeonaddons" then
		local ok = UI.dungeonAddons(true)
		say(ok and "Forever Dungeon Routes: position in dungeons and the fading route line are on." or "Forever Dungeon Routes is not loaded (restart the game once after installing it).")
	elseif cmd == "idle" then
		local a = arg:lower()
		if a == "sound off" then DB.noIdleSound = true elseif a == "sound on" then DB.noIdleSound = nil
		elseif a == "off" then DB.noIdle = true elseif a == "on" then DB.noIdle = nil
		elseif tonumber(a) then DB.idleAt = max(1.5, min(10, tonumber(a))) end
		say(("idle warning %s, after %s seconds without a cast (%s while moving), sound %s"):format(DB.noIdle and "off" or "on", tostring(DB.idleAt or IDLE_AT), tostring(IDLE_AT_MOVING), DB.noIdleSound and "off" or "on"))
	elseif cmd == "rescue" then
		say(("rescued %d stack(s): their windows are expanded and brought back (/wfui reset puts positions back to the defaults)"):format(UI.rescueStacks()))
	elseif cmd == "restore" then
		local ok, why = UI.restorePanel(arg:lower())
		say(ok and ("the " .. arg:lower() .. " window is back in the middle of the screen, expanded") or ("could not restore: " .. tostring(why) .. " (windows: " .. (function() local t = {} for id in pairs(S.panels) do t[#t + 1] = id end table.sort(t) return table.concat(t, ", ") end)() .. ")"))
	elseif cmd == "hit" then
		DB.noHit = (arg:lower() == "off") and true or nil
		local D = S.hitDiag
		say(("nameplate click redirect %s: api %s, bound %d, rows bound %d of %d, lost and re-bound %d, Blizzard resets %d (put back %d), refused %d, hooks %d, pointer on a bound row: mouseover yes %d no %d%s"):format(DB.noHit and "off" or "on", D.api == nil and "untested" or (D.api and "yes" or "NO"),
			D.bound, D.intactRows, D.rowsNow, D.lost, D.resets, D.rebound, D.refused, D.hooks, D.hoverYes, D.hoverNo, D.err and (" (" .. D.err .. ")") or ""))
	elseif cmd == "unstack" then say(UI.unstackAll() .. " stacked window group(s) separated")
	elseif cmd == "mentortab" then local m = arg:lower(); if m == "off" then DB.mentorTab = false elseif m == "on" then DB.mentorTab = nil end; local f = UI.mentorFrame(); say("Mentor chat tab " .. (DB.mentorTab == false and "off (messages go to the main chat window)" or (f ~= DEFAULT_CHAT_FRAME and "on (messages go to the Mentor tab)" or "on, but the tab could not be made: " .. tostring(S.mentorWhy or "try again in a moment"))))
	elseif cmd == "voice" then local m = arg:lower(); if m == "on" or m == "off" then DB.voiceMode = m elseif m == "auto" then DB.voiceMode = nil end; say("spoken advice: " .. (DB.voiceMode or (S.voice and "on (the mentor turned it on)" or "off")) .. " (/wfui voice on|off|auto)")
	elseif cmd == "edit" then manualEdit = not manualEdit; say(manualEdit and "edit mode on: drag any panel, /wfui edit again to finish" or "edit mode off")
	elseif cmd == "alpha" then DB.alpha = max(0.1, min(1, tonumber(arg) or 1)); say("alpha " .. DB.alpha)
	elseif cmd == "scale" then DB.scale = max(0.5, min(2, tonumber(arg) or 1)); for _, P in pairs(S.panels) do if P.data then placePanel(P) end end; say("scale " .. DB.scale)
	elseif cmd == "reset" then DB.user = {}; for _, P in pairs(S.panels) do if P.data then P.dirty = true; placePanel(P) end end; say("positions, collapsed panels and ticks reset")
	elseif cmd == "demo" then S.boot = true; pcall(applyDoc, DEMO); say("demo shown; the mentor replaces it on the next update")
	elseif cmd == "dump" then for _, l in ipairs(stateLines()) do print(l) end
	else say("/wfui show|hide|toggle|lock|unlock|edit|unstack|combo on|off|mouse|icons on|off|me|inbox|mentortab on|off|voice on|off|auto|alpha <0.1-1>|scale <0.5-2>|reset|demo|dump. Drag by the title, or hold Shift and drag anywhere on a panel; Blizzard Edit Mode also unlocks them.") end
	S.dirtyState = true
end

---------------------------------------------------------------- boot
local clock = 0
local ticker = CreateFrame("Frame")
ticker:RegisterEvent("PLAYER_LOGIN")
-- Guidelime shows optional steps in a separate pinned block unless told otherwise. He wants one list in order, so the option
-- "show ongoing steps: like any other step" is set for him (his own choice comes back with /wfui pinned on).
function UI.guidelimeInline()
	if DB.glPinned then return false end
	local ok = pcall(function()
		if type(GuidelimeDataChar) == "table" and GuidelimeDataChar.pinOngoingSteps ~= "DISABLED" then GuidelimeDataChar.pinOngoingSteps = "DISABLED" end
	end)
	return ok
end
-- Forever Dungeon Routes: his position in dungeons is switched on (gear menu, "My position in dungeons"), and the route line fades up to the
-- last boss ticked so the way still to go stands out. Once; his own choice afterwards is left alone (/wfui dungeonaddons to apply again).
function UI.dungeonAddons(force)
	if DB.dungeonCfgVer == 1 and not force then return false end
	local db = rawget(_G, "ForeverDungeonRoutesDB")
	if type(db) ~= "table" then return false end
	db.locate, db.locateOptIn, db.fadeWalked = true, true, true
	DB.dungeonCfgVer = 1
	return true
end
ticker:SetScript("OnEvent", function()
	bindDB()
	pcall(UI.guidelimeInline)
	C_Timer.After(5, function() pcall(UI.dungeonAddons) end)
	C_Timer.After(4, function() pcall(UI.radarRange) end)
	C_Timer.After(2.5, function()
		local ok, err = pcall(bootInbound)
		if not ok then lerr("boot: " .. tostring(err)) end
		C_Timer.NewTicker(1, function()
			local ok2, e2 = pcall(pollTick)
			if not ok2 then lerr("poll: " .. tostring(e2)) end
			for id, P in pairs(S.panels) do
				if P.data and P.shown and not P.removed then
					for _, d in ipairs(P.dyn or {}) do
						pcall(function()
							if d.kind == "progress" then d.update()
							elseif d.kind == "text" then
								local txt = UI.addIcons(expand(d.src))
								if txt ~= d.last then d.last = txt; d.fs:SetText(txt); local h = d.fs:GetStringHeight(); if h and abs(h - d.h) > 1 then P.dirty = true end end
							elseif d.kind == "timer" then d.fs:SetText(d.text()) end
						end)
					end
					if P.expires and now() > P.expires then P.removed = true; S.dirtyState = true end
				end
			end
			clock = clock + 1
			if clock % 3 == 0 then pcall(refreshBuiltin) end
			if clock % 2 == 0 then pcall(UI.stackWatch) end
			if (S.dirtyState or clock % 10 == 0) and API.push then
				S.dirtyState = false
				pcall(API.push, "ui_state", stateLines(), 30)
			end
		end)
	end)
end)

-- which version is loaded, shown once in chat after every login or /reload (29 Dec 2026: a fix was tested on the version before it)
UI.BUILD = "2 Jan e: no Wrack into a Fear"
pcall(function()
	if C_Timer and C_Timer.After then
		C_Timer.After(4, function() if DEFAULT_CHAT_FRAME then DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffWoWFeed|r loaded: " .. UI.BUILD) end end)
	end
end)
