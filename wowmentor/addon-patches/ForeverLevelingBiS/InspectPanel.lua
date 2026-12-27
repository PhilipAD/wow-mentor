local _, ns = ...
local L = ns.L
local UI, T, W = ns.UI, ns.Theme, ns.Widgets

-- The Inspect panel (1.19.0, canvas W1rQdPcfyPbFtab9FxjiVr, layout A): the gear
-- of the player you inspect, scored as My gear's is, beside the game's Inspect
-- window and as tall. Under the title (the points in each tree at its right):
-- their spec and weapon setup, matched by their talents and weapons
-- (Inspect.lua; another can be picked), and what they are measured against, one
-- of the four Sources presets (Pre-raid until you pick another; kept for all
-- characters: ns.db.inspectPreset); then how far along they are (over 100% with
-- better gear than the preset has), the slots enchanted of those that could be,
-- their score and item level; and a row per slot, as My gear's, but with the
-- item's % of the slot's best where My gear has its score.
--
-- It never inspects by itself: it reads what the game's window asked for, as
-- that is ready (INSPECT_READY). A spec guessed, as the talents can't be read,
-- is in orange. Nothing is ranked in a fight (slow, and the game stops a long
-- script there): "After combat", then scored as it ends. While their items
-- still load, an empty bar, so no low number flashes by.
-- Settings' Shown on: Inspect switch turns it off (ns.db.inspectPanel = false).
-- The key for inspecting (the player under the mouse, else your target) is at
-- the end.

local IP = {}
ns.InspectPanel = IP

local WIDTH, PAD = 312, 12 -- (and W.Inset() more on each side)
local BAR, MIN_BAR = 72, 40 -- (shorter where the texts beside it need the room)
local MIN_ROW, MAX_ROW = 18, 30
-- Read again this long after INSPECT_READY (links load up to 0.5 s late); after
-- the last one, scored with what there is.
local READS = { 0.3, 0.7, 1.5, 3 }
local SPARKLE = "Interface\\AddOns\\ForeverLevelingBiS\\Media\\Sparkle"
local GREY = "|cff989aa0"
-- (the tiers' colors lighter, for text)
local LIGHT = { bis = { 1, 0.63, 0.24 }, epic = { 0.8, 0.51, 1 }, rare = { 0.43, 0.73, 1 } }
-- A share of the best: its text color, the tiers' cut-offs (UI.lua Tiers.ForWorn).
local function Light(ratio)
    return (ratio >= 0.97 and LIGHT.bis) or (ratio > 0.85 and LIGHT.epic) or (ratio > 0.5 and LIGHT.rare)
        or { 0.8, 0.8, 0.82 }
end
local function Pct(ratio)
    return ns.UI.Tiers.Pct(ratio) .. "%"
end

local panel
-- The player shown: Inspect.lua's subject, with `choices` (the spec box's),
-- `choice` (the one scored), `picked` (chosen by hand), `waiting` (items still
-- load), `result` (I.Score's), `stale` (to be scored again).
local cur
-- The last one shown, kept as the window closes: inspecting them again closes it first.
-- Only whose they are and the spec picked for them: the ranking is 1 to 3 MB.
local last
local function Close()
    if cur then last, cur = { guid = cur.guid, picked = cur.picked, choice = cur.choice }, nil end
    if panel then panel:Hide() end
end

local function On()
    return ns.db.inspectPanel ~= false
end

-- (T.Classic(): every theme but Modern. Its dialog border is see-through for
-- its outer 4: CharacterPanel.lua's Edge)
local function Edge()
    return T.Classic() and 4 or 0
end

local function InFight()
    return InCombatLockdown ~= nil and InCombatLockdown() and true or false
end

local function Guid(unit)
    local guid = unit and UnitGUID(unit)
    if guid and issecretvalue and issecretvalue(guid) then return nil end
    return guid
end

---------------------------------------------------------------- docking

-- The window their gear shows in: the game's Inspect window, or one a UI addon
-- draws in its place. Those keep the game's running, parked out of sight
-- (see-through, shrunk, off the screen): DaylightUI's is DaylightUIInspect;
-- any other is looked for by its name as a window in sight with "inspect" in
-- it. None found: the panel stands by itself at the screen's left (stage).
local standin, stage, lost

-- Whether the game's window `f` can be seen.
local function Seen(f)
    if not ns.InSight(f) then return false end
    local l, r = f:GetLeft(), f:GetRight()
    if not (l and r) or issecretvalue and (issecretvalue(l) or issecretvalue(r)) then return true end
    local k = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
    return r * k > 0 and l * k < UIParent:GetWidth()
end

-- Looks for that window anew: DaylightUI's by its name, any other among all of
-- UIParent's frames (a thousand and more), so at most once a frame. Docking
-- asks for the window a dozen times over.
local searched -- (GetTime() of the last search: the same all frame long)
local function FindStandIn()
    standin = nil
    local daylight = rawget(_G, "DaylightUIInspect")
    if type(daylight) == "table" and daylight.IsShown and daylight:IsShown() then
        standin = daylight
        return
    end
    local now = GetTime()
    if searched == now then return end
    searched = now
    for _, f in ipairs({ UIParent:GetChildren() }) do
        pcall(function()
            local name = f:GetName()
            if standin or f == InspectFrame or not name or not name:lower():find("inspect") then return end
            if name:find("^ForeverLevelingBiS") or not ns.InSight(f) or not f:IsMouseEnabled() then return end
            local w, h = f:GetWidth(), f:GetHeight()
            if w >= 200 and w <= 1400 and h >= 250 then standin = f end
        end)
        if standin then return end
    end
end

local function Host()
    if InspectFrame and Seen(InspectFrame) then return InspectFrame end
    if not (standin and standin:IsShown()) then FindStandIn() end
    if standin then return standin end
    if not lost then return nil end
    if not stage then
        stage = CreateFrame("Frame", nil, UIParent)
        stage:SetSize(1, 424)
        stage:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 16, -116)
    end
    return stage
end

-- As tall as the window it's on, its rows filling that.
local function Refit()
    local host = Host()
    if not (panel and host) then return end
    local height = host:GetHeight()
    if issecretvalue and issecretvalue(height) or not height or height < 200 then height = 424 end
    if panel.fit == height then return end
    panel.fit = height
    panel:SetHeight(height)
    IP.Draw()
end

local followed = {}
local dock
dock = ns.SideDock({
    host = Host, edge = Edge,
    open = function() return InspectFrame ~= nil and InspectFrame:IsShown() and cur ~= nil and On() end,
    own = function() return InspectFrame end,
    -- (the tabs' holder is wider than they are)
    skip = function(f) return InspectFrame ~= nil and f == InspectFrame.ModeTabs end,
    moved = function(host)
        if not followed[host] then
            followed[host] = true
            host:HookScript("OnSizeChanged", function()
                Refit()
                dock.Later()
            end)
            if host ~= InspectFrame then
                host:HookScript("OnHide", dock.Later) -- (back on the game's, should it show instead)
            end
        end
        Refit()
    end,
    shown = function() IP.ScoreSoon() end,
    -- (parked under a hidden frame, it closes with no OnHide)
    closed = function()
        if not InspectFrame:IsShown() then Close() end
    end,
})
IP.dock = dock -- (the smoketest's)

---------------------------------------------------------------- drawing

-- A choice's text: the spec's icon and name in the class color (orange while
-- it is a guess), its weapon setup after it in grey.
local function SpecText(c, setup)
    local p = { classFile = cur.class.file, level = cur.level }
    local text = ns.Tooltip.SpecLabel(p, c.spec, not cur.match and not cur.picked and c == cur.choice)
    return setup and c.label and text .. "  " .. GREY .. c.label .. "|r" or text
end

local function SpecOptions()
    local out = {}
    -- (while the items load, their weapons may not be known yet; in a fight, the mock's)
    local short = cur and (cur.waiting or cur.stale and InFight()) and not cur.picked
    for _, c in ipairs(cur and cur.choices or {}) do
        local mine = c == cur.choice
        out[#out + 1] = { text = SpecText(c, true), value = c.key, selected = mine,
                          short = SpecText(c, not short),
                          tag = cur.match and c == cur.matched and "|cffffd100" .. L["Match"] .. "|r" or nil }
    end
    return out
end

local function PresetOptions()
    local now, out = ns.Preset(ns.db.inspectPreset), {}
    for _, p in ipairs(ns.PRESETS) do out[#out + 1] = { text = p.text, value = p.key, selected = p == now } end
    return out
end

-- The line under the boxes: how far along they are, or why there's no number yet.
local function DrawLine()
    local r = cur.result
    local scored = r and r.ranked and r.total > 0
    local fight = not scored and cur.stale and InFight()
    local loading = not scored and not fight and cur.stale
    local ratio = scored and r.have / r.total or 0
    panel.note:SetShown(not scored and not loading)
    panel.note:SetText(fight and L["After combat"] or L["No stat weights for this spec."])
    panel.bar:SetShown(scored or loading)
    panel.pct:SetShown(scored or loading)
    if scored or loading then
        local light = Light(ratio)
        panel.pct:SetText(loading and "..." or Pct(ratio))
        panel.pct:SetTextColor(light[1], light[2], light[3])
    end
    local some = scored and r.enchantable > 0
    panel.sparkle:SetShown(some)
    panel.enchants:SetText(some and r.enchanted .. "/" .. r.enchantable or "")
    panel.ilvl:SetText(scored and cur.itemLevel
        and string.format(L["iLvl %s"], "|cffffffff" .. math.floor(cur.itemLevel) .. "|r") or "")
    local score = scored and string.format("|cffffffff%.0f|r", r.have) or ""
    panel.score:SetText(scored and L["Score"] .. " " .. score or "")
    -- (where they don't all fit the bar gives way, then the score's name: longer languages)
    local taken = 7 + (panel.pct:GetStringWidth() or 0) + (some and 26 + (panel.enchants:GetStringWidth() or 0) or 0)
    local right = (panel.ilvl:GetStringWidth() or 0) + 11 + (panel.score:GetStringWidth() or 0)
    local bar = scored and math.min(BAR, math.floor(WIDTH - 2 * PAD - taken - 8 - right)) or BAR
    if bar < MIN_BAR then
        panel.score:SetText(score)
        bar = BAR
    end
    panel.bar:SetWidth(bar + panel.bar.out)
    if scored or loading then
        local c = UI.Tiers.Color(ratio)
        panel.bar.Set(math.min(1, ratio), c[1], c[2], c[3])
    end
end

-- How tall each of `n` rows is: they fill the panel down to its bottom margin.
local function RowFor(n)
    return math.max(MIN_ROW, math.min(MAX_ROW, (panel.fit - panel.top - panel.bottom) / math.max(n, 1)))
end

local function DrawRows()
    local r = cur.result
    local tiers = r and r.ranked and UI.Tiers.ForWorn(r.gear, r.ranked) or {}
    local show = {}
    for _, row in ipairs(panel.rows) do
        local slot = row.invSlot
        -- (not scored yet: what they wear, and the empty slots but the hands')
        if r and r.rows[slot] or not r and (cur.links[slot] or not row.group.weapon) then show[#show + 1] = row end
        row:Hide()
    end
    local height = RowFor(#show)
    for i, row in ipairs(show) do
        local y = math.floor((i - 1) * height + 0.5)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", panel.list, "TOPLEFT", 0, -y)
        row:SetHeight(math.floor(i * height + 0.5) - y)
        row:Show()
        local slot = row.invSlot
        local link = cur.links[slot]
        local own = r and r.rows[slot]
        local w = own and own.w
        if not r and link then
            local id = tonumber(link:match("item:(%d+)"))
            w = { id = id, link = link, item = ns.Items[id] or ns.LinkName(link) and {} or nil }
        end
        row.label:SetText(UI.GearSlotLabel(row, cur.class.id))
        row.label:SetTextColor(T.LabelColor(false))
        -- (not `worn`: the tooltip is this item against yours, not your own in that slot)
        row.entry = w and { id = w.id, link = ns.LinkName(w.link) and w.link or nil, item = w.item, score = w.score,
                            suffix = w.suffix, sources = w.sources or (ns.Items[w.id] or {}).sources or {} } or nil
        row.icon:SetShown(w ~= nil)
        if w then
            UI.Parts.ItemIcon(w.id, row.icon)
            row.name:SetText(UI.Parts.WornName(w))
            -- (in the score's place: how good it is next to the best for the
            -- slot, the one to swap it for, in its tier's color; user, 12-18)
            local ratio = tiers[slot] and tiers[slot].ratio
            row.score:SetText(ratio and Pct(ratio) or "")
            if ratio then
                local light = Light(ratio)
                row.score:SetTextColor(light[1], light[2], light[3])
            end
        else
            row.name:SetText("|cff666666" .. L["empty"] .. "|r")
            row.score:SetText("")
        end
        UI.Tiers.Show(row, tiers[slot] and tiers[slot].tier, w and w.id)
        ns.EnchantsView.GearBadge(row, w, r and r.p, own and own.enchant or {})
    end
    if panel.list.shade then panel.list.shade.Fit(math.floor(#show * height + 0.5)) end
end

local function Draw()
    if not (panel and cur and panel:IsShown()) then return end
    local s = cur.split
    panel.split:SetText(s and string.format("%d / %d / %d", s[1], s[2], s[3]) or "")
    panel.spec.Update()
    panel.preset.Update()
    DrawLine()
    DrawRows()
end
IP.Draw = Draw

---------------------------------------------------------------- scoring

-- Scores the player shown, where that can be done now, and draws them.
local function Score()
    if not (cur and panel and panel:IsVisible()) then return end
    if cur.stale and not cur.waiting and cur.choice and not InFight() then
        cur.result = ns.Inspect.Score(cur, cur.choice, ns.db.inspectPreset)
        cur.enchants = ns.db.inspectEnchants
        cur.stale = nil
    end
    Draw()
end

-- The same a frame later, once per burst of calls, so the window is up first.
local soon
local function ScoreSoon()
    Draw()
    if soon then return end
    soon = true
    C_Timer.After(0, function()
        soon = nil
        Score()
    end)
end

IP.ScoreSoon = ScoreSoon

-- Reads their gear again; `last`: no more waiting for items that haven't loaded.
local function ReadGear(last)
    local waiting, changed = ns.Inspect.ReadGear(cur)
    waiting = waiting and not last and not cur.late
    cur.late = cur.late or last
    if not changed and waiting == cur.waiting then return end
    cur.waiting = waiting
    cur.matched = ns.Inspect.Choose(cur, cur.choices)
    if not cur.picked then cur.choice = cur.matched end
    -- (a swap while you look: the old numbers stay until the new ones are there)
    cur.stale = true
    if panel and panel:IsShown() then ScoreSoon() end
end

---------------------------------------------------------------- the panel

-- The bar: Classic's and Forever's (W.SkillBar), else a flat one.
local function Bar(parent)
    local bar = W.SkillBar(parent)
    if bar then
        bar:SetWidth(BAR + 2)
        bar.out = 2 -- (its frame's line 2 in: level with the text)
        return bar
    end
    bar = CreateFrame("Frame", nil, parent, "BackdropTemplate")
    bar:SetSize(BAR, 8)
    local rim = 0
    if T.Classic() then -- (a skin's: on its floor)
        local track = bar:CreateTexture(nil, "BACKGROUND")
        track:SetAllPoints()
        track:SetColorTexture(1, 1, 1, 0.1)
    else
        W.Backdrop(bar, T.TRACK[1], T.TRACK[2], T.TRACK[3], 1)
        rim = 1
    end
    local fill = bar:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("TOPLEFT", bar, "TOPLEFT", rim, -rim)
    fill:SetPoint("BOTTOMLEFT", bar, "BOTTOMLEFT", rim, rim)
    function bar.Set(share, r, g, b)
        fill:SetShown(share > 0)
        fill:SetWidth(math.max(1, ((bar:GetWidth() or 0) - 2 * rim) * share))
        fill:SetColorTexture(r, g, b, 1)
    end
    bar.out = 0
    return bar
end

local function OpenTip(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:AddLine("Forever Leveling BiS")
    GameTooltip:AddLine(L["Click to open or close"], 1, 1, 1)
    GameTooltip:Show()
end

local function Create()
    if not UI.Frame() then T.Apply() end -- (the fonts, before any text is measured: UI.NewGearPanel)
    local inset, classic = W.Inset(), T.Classic()
    local pad = PAD + inset
    panel = CreateFrame("Frame", nil, dock.NewHolder(UIParent), "BackdropTemplate")
    IP.panel = panel
    panel:SetWidth(WIDTH + 2 * inset)
    W.Window(panel)
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)

    -- The band: the addon's icon (a click opens the window), the title, the
    -- points in each tree, the close button (until the next inspect).
    local title, band = W.TitleBand(panel, L["Inspect"], "ForeverLevelingBiSFontNormal", true)
    local close = W.CloseButton(panel, function()
        panel.closed = true
        panel:Hide()
    end)
    panel.title, panel.close = title, close
    local open
    if classic then
        open = W.IconButton(panel, (T.Emblem()), 20)
        title:SetPoint("LEFT", open, "RIGHT", 6, 0)
    else
        close:SetPoint("RIGHT", band, "RIGHT", -(W.TITLE_HEIGHT - 20) / 2, 0)
        open = CreateFrame("Button", nil, panel)
        open:SetAllPoints(W.TitleIcon(title, band, (T.Emblem()), 18))
    end
    open:SetScript("OnClick", function() UI.Toggle() end)
    open:SetScript("OnEnter", OpenTip)
    open:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- (over Forever's metal frame, as its title is: W.TitleBand)
    local top = CreateFrame("Frame", nil, panel)
    top:SetAllPoints()
    top:SetFrameLevel(panel:GetFrameLevel() + 11)
    panel.split = top:CreateFontString(nil, "OVERLAY", "ForeverLevelingBiSFontHighlightSmall")
    panel.split:SetTextColor(0.69, 0.71, 0.74)
    -- Left of the close button, while no key inspects: a button to our Options
    -- page, where it's set (user, 12-17). The points in each tree make room.
    local keys = CreateFrame("Button", nil, top)
    keys:SetSize(18, 18)
    panel.keyButton = keys
    local sign = keys:CreateTexture(nil, "ARTWORK")
    sign:SetSize(16, 16)
    sign:SetPoint("CENTER", keys, "CENTER", 0, 0)
    sign:SetTexture("Interface\\AddOns\\ForeverLevelingBiS\\Media\\Keyboard")
    local function Tint(on)
        if on then sign:SetVertexColor(1, 1, 1) elseif classic then sign:SetVertexColor(1, 0.82, 0)
        else sign:SetVertexColor(0.79, 0.8, 0.83) end
    end
    Tint(false)
    keys:SetScript("OnClick", function()
        if InFight() then return print(ERR_NOT_IN_COMBAT or "You can't do that while in combat.") end
        ns.Options.Open()
    end)
    keys:SetScript("OnEnter", function(self)
        Tint(true)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(KEY_BINDINGS or L["Key binding"])
        GameTooltip:AddDoubleLine(L["Inspect target"], NOT_BOUND or "Not bound", 1, 1, 1, 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
    keys:SetScript("OnLeave", function()
        Tint(false)
        GameTooltip:Hide()
    end)
    function panel.PlaceSplit(past)
        panel.split:ClearAllPoints()
        if past then
            panel.split:SetPoint("RIGHT", keys, "LEFT", -6, 0)
        elseif classic then
            local x, y = W.CornerButton() -- (the close button's middle)
            panel.split:SetPoint("RIGHT", panel, "TOPRIGHT", x - 21, y)
        else
            panel.split:SetPoint("RIGHT", close, "LEFT", -7, 0)
        end
    end
    if classic then
        local x, y = W.CornerButton()
        keys:SetPoint("RIGHT", panel, "TOPRIGHT", x - 16, y)
    else
        keys:SetPoint("RIGHT", close, "LEFT", -4, 0)
    end

    -- Their spec and setup, and the preset, as wide as its widest choice asks
    -- up to a point; the spec's takes the rest.
    local boxes, middle = classic and 55 or 60, classic and 71 or 74 -- (the boxes' bottom, the bar's middle)
    panel.spec = W.Selector(panel, { width = 170, options = SpecOptions, set = function(v)
        for _, c in ipairs(cur and cur.choices or {}) do
            if c.key == v then
                if c ~= cur.choice then cur.choice, cur.result, cur.stale = c, nil, true end
                cur.picked = true
            end
        end
        if cur then ScoreSoon() end
    end })
    panel.preset = W.Selector(panel, { width = 112, options = PresetOptions, set = function(v)
        ns.db.inspectPreset = v ~= ns.PRESETS[1].key and v or nil
        if cur then
            cur.result, cur.stale = nil, true
            ScoreSoon()
        end
    end })
    panel.spec:SetPoint("BOTTOMLEFT", panel, "TOPLEFT", pad, -boxes)
    panel.preset:SetPoint("BOTTOMRIGHT", panel, "TOPRIGHT", -pad, -boxes)
    T.Track(function()
        local texts = {}
        for _, p in ipairs(ns.PRESETS) do texts[#texts + 1] = p.text end
        local width = math.max(112, math.min(132, panel.preset.WidthFor(texts)))
        panel.preset:SetWidth(width)
        panel.spec:SetWidth(WIDTH - 2 * PAD - 6 - width)
    end)

    local bar = Bar(panel)
    panel.bar = bar
    bar:SetPoint("LEFT", panel, "TOPLEFT", pad - bar.out, -middle)
    local function Text(font)
        local t = panel:CreateFontString(nil, "OVERLAY", font)
        t:SetWordWrap(false)
        return t
    end
    local SMALL, DIM = "ForeverLevelingBiSFontHighlightSmall", "ForeverLevelingBiSFontDisableSmall"
    panel.pct = Text("ForeverLevelingBiSFontNormal")
    panel.pct:SetPoint("LEFT", bar, "RIGHT", 7, 0)
    panel.sparkle = panel:CreateTexture(nil, "OVERLAY")
    panel.sparkle:SetTexture(SPARKLE)
    panel.sparkle:SetSize(13, 13)
    local mine = ns.EnchantsView.MINE
    panel.sparkle:SetVertexColor(mine[1], mine[2], mine[3])
    panel.sparkle:SetPoint("LEFT", panel.pct, "RIGHT", 10, 0)
    panel.enchants = Text(SMALL)
    panel.enchants:SetPoint("LEFT", panel.sparkle, "RIGHT", 3, 0)
    panel.ilvl = Text(DIM)
    panel.ilvl:SetPoint("RIGHT", panel, "TOPRIGHT", -pad, -middle)
    panel.score = Text(DIM)
    panel.score:SetPoint("RIGHT", panel.ilvl, "LEFT", -11, 0)
    panel.note = Text(DIM)
    panel.note:SetPoint("LEFT", panel, "TOPLEFT", pad, -middle)

    -- The rows, as tall as fill the Inspect window's height.
    panel.top, panel.bottom = classic and 88 or 90, not classic and 8 or W.Plated() and not T.Forever() and 16 or 13
    panel.fit = 424
    panel.list = CreateFrame("Frame", nil, panel)
    panel.list.sheet = true -- (the rows' tooltips are for your own character: UI.lua ShowItemTooltip)
    panel.list.addsBlock = true -- (and Tooltip.lua leaves them to the rows)
    panel.list:SetPoint("TOPLEFT", panel, "TOPLEFT", 8 + inset, -panel.top)
    panel.list:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -8 - inset, panel.bottom)
    panel.list.shade = W.Shade(panel.list, 3, 3)
    panel.rows = {}
    local count = 0
    for _, g in ipairs(ns.SlotGroups) do count = count + #g.equip end
    local height = math.floor(RowFor(count))
    for _, g in ipairs(ns.SlotGroups) do
        for place, slot in ipairs(g.equip) do
            panel.rows[#panel.rows + 1] = UI.GearRow(panel.list, g, place, slot, WIDTH - 16, height, math.min(20, height - 4))
        end
    end
    W.FitColumn(panel.rows, "label", DIM, UI.SlotTexts(), 90, nil, 24)
    panel:SetHeight(panel.fit)
    panel:SetScript("OnShow", ScoreSoon)
    dock.Attach(panel)
    IP.RefreshKey()
end

---------------------------------------------------------------- the Inspect window

-- The panel beside the Inspect window, for the player it shows; nothing until
-- the game has sent that player's data.
local function Show()
    local host = InspectFrame
    if not (host and host:IsShown() and cur and Guid(host.unit) == cur.guid) or not On() then
        if panel then panel:Hide() end
        return
    end
    if not panel then Create() end
    if panel.closed then return end
    panel:Show()
    Refit()
    dock.Shown()
    ScoreSoon()
    -- (its window parked by an addon whose own isn't found)
    lost = false
    C_Timer.After(0.6, function()
        if dock.open() and not Host() then
            lost = true
            Refit()
            dock.Dock()
        end
    end)
end

-- Settings' switch, the theme's look: what it shows now.
function IP.Refresh()
    if cur and cur.result and cur.enchants ~= ns.db.inspectEnchants then cur.stale = true end
    Show()
end

-- INSPECT_READY for the player the game's window asked about (another addon's
-- inspects, for a tooltip's item level, aren't ours).
local function Ready(guid)
    local host = InspectFrame
    if not host then return end
    if issecretvalue and issecretvalue(guid) then return end
    local unit = host.unit
    if not (unit and guid and Guid(unit) == guid) then return end
    local s = ns.Inspect.Read(unit, guid)
    -- (asked for again while they're shown, by another addon: as they are, but for
    -- what changed; a panel closed by hand stays closed)
    if cur and s and cur.guid == guid then
        if s.ranks and ns.Inspect.Differ(cur, s) then
            cur.ranks, cur.match, cur.split, cur.links = s.ranks, s.match, s.split, nil
        end
        cur.itemLevel = s.itemLevel or cur.itemLevel
        ReadGear()
        return
    end
    local was = cur or last
    cur = s
    if not s then return Show() end
    if panel then panel.closed = nil end
    s.choices = ns.Inspect.Choices(s)
    -- (the same player again: the spec you picked for them stays)
    if was and was.guid == guid and was.picked and was.choice then
        for _, c in ipairs(s.choices) do
            if c.key == was.choice.key then s.choice, s.picked = c, true end
        end
    end
    ReadGear()
    for i, delay in ipairs(READS) do
        C_Timer.After(delay, function()
            if cur ~= s then return end
            if Guid(s.unit) == s.guid then ReadGear(i == #READS) end
            -- (the game's window parked under a hidden frame: opened with no OnShow)
            if i == 1 and not (panel and panel:IsShown()) then Show() end
        end)
    end
    Show() -- (or, the window not up yet, as it opens: Hook)
end

local hooked
local function Hook()
    if hooked or not InspectFrame then return end
    hooked = true
    InspectFrame:HookScript("OnShow", Show)
    InspectFrame:HookScript("OnHide", Close)
    if ShowUIPanel then hooksecurefunc("ShowUIPanel", dock.Later) end
    if HideUIPanel then hooksecurefunc("HideUIPanel", dock.Later) end
end

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event, arg)
    if event == "ADDON_LOADED" or event == "PLAYER_LOGIN" then
        return Hook() -- (Blizzard_InspectUI loads with the first inspect)
    elseif event == "INSPECT_READY" then
        Hook()
        return Ready(arg)
    end
    if not (cur and panel and panel:IsVisible()) then return end
    if event == "PLAYER_REGEN_ENABLED" then
        if cur.stale then ScoreSoon() end
    elseif event == "UNIT_INVENTORY_CHANGED" then
        if Guid(arg) == cur.guid and Guid(cur.unit) == cur.guid then ReadGear() end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        -- (theirs, its link named now; any other changes nothing here)
        for _, link in pairs(cur.links or {}) do
            if tonumber(link:match("item:(%d+)")) == arg and not ns.LinkName(link) then
                if Guid(cur.unit) == cur.guid then ReadGear() end
                return
            end
        end
    end
end)
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "INSPECT_READY", "PLAYER_REGEN_ENABLED",
                     "UNIT_INVENTORY_CHANGED", "GET_ITEM_INFO_RECEIVED" }) do
    pcall(events.RegisterEvent, events, e)
end

---------------------------------------------------------------- the key

-- Inspects the player under the mouse, else your target: a key of its own
-- (Bindings.xml; the game has none), on our Options page too. Opening the
-- game's window from an addon is blocked in a fight, so the key clicks a
-- hidden secure button whose macro does it. The window follows a unit, and
-- "mouseover" is gone as the mouse moves: the player under it becomes your
-- target first.
IP.ACTION = "CLICK ForeverLevelingBiSInspect:LeftButton"
local key = CreateFrame("Button", "ForeverLevelingBiSInspect", UIParent, "SecureActionButtonTemplate")
key:RegisterForClicks("AnyDown", "AnyUp") -- (it acts on the one ActionButtonUseKeyDown picks)
key:SetAttribute("type", "macro")
key:Hide()
IP.key = key

-- The mouse part is a switch on the Options page, on by default
-- (ns.db.inspectMouseover = false when off: your target only). A secure
-- button can't change in a fight: after it, then.
local function KeyMacro()
    if InFight() then return end
    local mouse = not ns.db or ns.db.inspectMouseover ~= false
    key:SetAttribute("macrotext", (mouse and (SLASH_TARGET1 or "/target") .. " [@mouseover,exists]\n" or "")
        .. (SLASH_INSPECT1 or "/inspect"))
end
KeyMacro()

-- The key's button on the panel only while no key is set.
local function KeyButton()
    if not panel then return end
    local unset = GetBindingKey == nil or GetBindingKey(IP.ACTION) == nil
    panel.keyButton:SetShown(unset and ns.Options ~= nil)
    panel.PlaceSplit(panel.keyButton:IsShown())
end

-- (the Options page's switch, Settings' reset)
function IP.RefreshKey()
    KeyMacro()
    KeyButton()
end

local watch = CreateFrame("Frame")
watch:SetScript("OnEvent", IP.RefreshKey)
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "UPDATE_BINDINGS" }) do pcall(watch.RegisterEvent, watch, e) end

-- WoW Mentor (12-27): the player shown and the panel, for the PvP panel beside it (PvPPanels.lua).
function IP.Current() return cur end
function IP.Panel() return panel end
