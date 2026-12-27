local _, ns = ...

-- The addon's verdict on item tooltips anywhere in the game (bags, the
-- character pane, chat links, loot, vendors, quest rewards...), below the
-- game's own lines, all of it on a faint orange band:
--
--     [logo] Forever Leveling BiS
--   +----------------------------------------------------------+
--   | [bar]  [icon] Fury                                   84.2 |
--   |        [up]   +6.1  (+8%)   vs Bloodspattered Wristbands |
--   |               86% of best                       #3 Wrist |
--   +----------------------------------------------------------+
--   +----------------------------------------------------------+
--   | [bar]  [icon] Arms                         [up] +2.1  61.0 |
--   | [bar]  [icon] Protection              Not for 1H + shield |
--   +----------------------------------------------------------+
--
-- Your main spec is the window's (Settings can change it too): the item's
-- score, its gain or loss over the item it would replace (the weaker ring or
-- trinket; for weapons, the hands you'd end up with) in the gear the spec is
-- compared with (Tip.Compare: by default what you wear), and how close it
-- comes to the best item you can get for the slot at your level (bar colors as
-- My gear's legend). The off specs picked in Settings (Tip.OffList: each a
-- spec, weapon setup and weight profile, per character) get a row each in a
-- box of their own: where the item stands for them, its gain over the gear
-- each is compared with (by default the best of what you wear and carry),
-- and their score. Each line shows its weight profile's icon and its spec,
-- and its setup or profile's name where another line has the same spec
-- (Tip.LineLabels). Armor is scored with the line's weapon setup; a weapon in
-- the spec's setup that uses it (HandVerdict). Gear you can't equip, or
-- that none of the spec's setups uses, says so; gear you can wear only later
-- (its required level, mail and plate from ns.ARMOR_UPGRADE_LEVEL) gets its
-- score and that level, no gain over yours. Always for your own
-- character, whatever the window is planning. The window's own item tooltips
-- show the same block for the profile it shows (Tip.AddBlock), with where to
-- get the item in a last box, followed by what only the window knows (whose
-- gains are over what you wear).
-- An upgrade for your main spec stands out: its box turns green, and the
-- gain's arrow bobs with a green glow behind it.
-- In the game's quest windows, the reward choice QuestWindow.lua marks as
-- the one that sells for the most says so, under the block.
-- ForeverLevelingBiSDB.tooltip = false turns it all off (Settings panel).
-- With Settings' Compact (ForeverLevelingBiSDB.tooltipCompact = true), the
-- block is a row per spec with its gain alone, no title:
--
--   +----------------------------------------------------------+
--   | [bar]  [icon] Fury                       [up] +6.1  (+8%) |
--   +----------------------------------------------------------+
--   +----------------------------------------------------------+
--   | [bar]  [icon] Arms                             [up] +2.1 |
--   | [bar]  [icon] Protection              Not for 1H + shield |
--   +----------------------------------------------------------+
--
-- and the full block while Shift is held (Compact, Refill), on the game's
-- tooltips and the window's own alike (the window's lines under the block
-- stay as they are).
-- On the gear of a player you inspect, a last box says where the item comes
-- from (SourceBox; ForeverLevelingBiSDB.tooltipSource = false turns it off;
-- tooltipSourceAll = true puts it on every item's).
-- The window's enchants have the block too, in the same shape (Tip.AddEnchant).
-- A better enchant for what you wear is shown on Best in slot only, not on
-- your gear's tooltips (user, 12-04).

local L = ns.L
local Tip = {}
ns.Tooltip = Tip

local MEDIA = "Interface\\AddOns\\ForeverLevelingBiS\\Media\\"
local CHECK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:0|t"
local CROSS = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:0|t"
-- Colors as 0-255 triples, for |c codes and the |T tint alike.
local GOLD, GREEN, RED = { 255, 209, 0 }, { 51, 255, 153 }, { 255, 112, 112 }
local GREY, BLUE, ORANGE = { 136, 136, 136 }, { 102, 179, 255 }, { 255, 153, 0 }
local TRACK = { 56, 56, 64 } -- the bar's empty part
local LIGHT = { 200, 200, 200 } -- other specs' scores, under the main one's white; hand names
-- My gear's legend (UI.lua Tiers): BiS, 85%+, 50%+, then the rest.
local BIS = { 255, 128, 0 }
local function TierColor(ratio)
    return (ratio >= 0.97 and BIS) or (ratio > 0.85 and { 163, 53, 238 }) or (ratio > 0.5 and { 0, 112, 221 })
        or { 157, 157, 157 }
end
local BAR_WIDTH, BAR_HEIGHT = 48, 6
local HAND_INV = { [13] = true, [14] = true, [17] = true, [21] = true, [22] = true, [23] = true }
local UPGRADE = 0.05 -- the least gain shown as one (green, with an up arrow)
Tip.UPGRADE = UPGRADE -- (the API hands it out: API.lua's UPGRADE_GAIN)

local function Color(c, text)
    return string.format("|cff%02x%02x%02x%s|r", c[1], c[2], c[3], text)
end

-- A color as 0-1 values, for SetVertexColor and SetColorTexture.
local function Rgb(c)
    return c[1] / 255, c[2] / 255, c[3] / 255
end

-- One of the Media icons (white, 32x32) tinted `c`, at the text's height.
local function Icon(name, c)
    return string.format("|T%s%s:0:0:0:0:32:32:0:32:0:32:%d:%d:%d|t", MEDIA, name, c[1], c[2], c[3])
end

local function Block(width, c)
    if width < 1 then return "" end -- (a width of 0 would mean "as tall as the text")
    return string.format("|TInterface\\Buttons\\WHITE8X8:%d:%d:0:0:8:8:0:8:0:8:%d:%d:%d|t",
        BAR_HEIGHT, width, c[1], c[2], c[3])
end

-- The block's themes (Tip.Look: the Tooltip editor's Theme, whatever the
-- window's theme is; user, 12-18: "there should be an option to select
-- tooltip theme nomatter what theme I'm on for main window"). Forever's, as
-- the Tooltip looks mock's Forever board (user, 12-18: "build the forever
-- one first"): the title in a box of its own, the boxes dark with a
-- bronze edge and cut corners, the whole on a dark brown ground, the bars
-- lit along their top on a gunmetal track, and an upgrade's box green-edged
-- with a faint green light rising from its bottom, in place of the glow
-- behind the arrow. The same
-- lines as the default look's. (One table: this chunk is near Lua's 200 locals.)
Tip.Skin = {
    TRACK = { 35, 38, 43 },
    -- (the bars' fills in Media\Forever\TipBars, lit along their top: a
    -- 16-wide cell per color, by r * 65536 + g * 256 + b; tools/foreverart.py)
    CELLS = { [255 * 65536 + 128 * 256] = 0, [163 * 65536 + 53 * 256 + 238] = 1, [112 * 256 + 221] = 2,
        [157 * 65536 + 157 * 256 + 157] = 3, [255 * 65536 + 112 * 256 + 112] = 4, [255 * 65536 + 209 * 256] = 5 },
}

-- (Modern's and Infinity's looks were taken out: user, 12-18, "i want to
-- remove the modern and infinite look for tooltip theme")

-- Elwynn Forest's, as the mock's Elwynn board (user, 12-18: "build the
-- elwynn and classic"): the whole on a faint moss wash, the title antique
-- gold, the boxes dark without edges of their own inside one thin vine: an
-- olive line round them all, its corners round, a line between each two, a
-- few leaves at its top left corner and two at its bottom right; the bars
-- plain on a dark bark track. An upgrade: the main spec's part washed moss
-- green, the whole vine leaf green; nothing moves but the arrow (user,
-- 12-18: "a silent wash is enough, no falling leaves"; and when the vine
-- was green only round the main spec's part: "the fact it's only top half
-- green border highlighted makes it look very strange"). Before the
-- vine line: an oak frame ("I don't think the wood frame fit the tooltip
-- very much"), leaves along the whole vine ("so busy"), a wavy stem.
Tip.Elwynn = { TRACK = { 29, 21, 11 }, TITLE = { 236, 208, 138 } }

-- Classic's, as the mock's Classic board, from the game's own art (user,
-- 12-18, on the first one: "doesn't feel too classic"): the game's tooltip
-- divider over the title, each box in the game's tooltip border, grey (the
-- main spec's as the others': "why would we use different colors for main
-- and off spec?"), the bars the game's status bar in their color on black,
-- each in the skill bars' border; an upgrade's box green-bordered over the
-- quest log's highlight in green, brightening and fading.
Tip.Classic = { BAR_H = 8 }

-- The looks' tables by their key (the default look, "plain", has none).
Tip.SKINS = { forever = Tip.Skin, elwynn = Tip.Elwynn, classic = Tip.Classic }

-- Makes texture `t` a color fading from `from` to `to` ({ r, g, b, a };
-- `way`: "HORIZONTAL", left to right, or "VERTICAL", bottom to top).
function Tip.Fade(t, way, from, to)
    t:SetColorTexture(1, 1, 1, 1)
    local ok = CreateColor and pcall(t.SetGradient, t, way, CreateColor(from[1], from[2], from[3], from[4]),
        CreateColor(to[1], to[2], to[3], to[4]))
    if not ok then -- (no gradients: evenly, half way between)
        t:SetColorTexture((from[1] + to[1]) / 2, (from[2] + to[2]) / 2, (from[3] + to[3]) / 2, (from[4] + to[4]) / 2)
    end
end

-- A small meter: `ratio` (0-1) of it filled in color `c`.
local function Bar(ratio, c)
    local fill = math.floor(math.max(0, math.min(ratio, 1)) * BAR_WIDTH + 0.5)
    -- (the block's look, set once a draw, DrawBlock: false for the default
    -- one; nil, a bar outside a draw: looked up)
    local look = Tip.drawLook
    if look == nil then look = Tip.Look() elseif look == false then look = nil end
    if look == "forever" then
        local cell = Tip.Skin.CELLS[c[1] * 65536 + c[2] * 256 + c[3]]
        local lit = cell and fill >= 1 and string.format("|T%sForever\\TipBars:%d:%d:0:0:128:8:%d:%d:0:8|t",
            MEDIA, BAR_HEIGHT, fill, cell * 16 + 4, cell * 16 + 12)
        return (lit or Block(fill, c)) .. Block(BAR_WIDTH - fill, Tip.Skin.TRACK)
    elseif look == "elwynn" then -- (plain, on the look's track)
        return Block(fill, c) .. Block(BAR_WIDTH - fill, Tip.Elwynn.TRACK)
    elseif look == "classic" then
        -- (the game's status bar, 64 x 8, in the bar's color, on black; the
        -- border round it is a texture over the line: Tip.Classic.Rims)
        local h = Tip.Classic.BAR_H
        return (fill >= 1 and string.format("|TInterface\\TargetingFrame\\UI-StatusBar:%d:%d:0:0:64:8:0:64:0:8:%d:%d:%d|t",
                h, fill, c[1], c[2], c[3]) or "")
            .. (fill < BAR_WIDTH and string.format("|TInterface\\Buttons\\WHITE8X8:%d:%d:0:0:8:8:0:8:0:8:0:0:0|t",
                h, BAR_WIDTH - fill) or "")
    end
    return Block(fill, c) .. Block(BAR_WIDTH - fill, TRACK)
end

local function ClassColored(classFile, text)
    local c = RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    return (c and c.colorStr) and ("|c" .. c.colorStr .. text .. "|r") or text
end

-- An alt's level on a small grey chip, before its name in the Alts box (user
-- 12-13: "can level be a chip showing before the name"; the mock's look A):
-- a text can't hold a frame, so each level is a cell of Media\LevelChips
-- (1 to 60, ten to a row of 48 x 32 cells on a 512 x 256 texture:
-- tools/levelchips.py), shown CHIP_W x CHIP_H, every one as wide.
local function LevelChip(level)
    local CHIP_W, CHIP_H, CHIP_CELL_W, CHIP_CELL_H = 18, 12, 48, 32
    local n = math.max(1, math.min(math.floor(level or 1), 60)) - 1
    local x, y = (n % 10) * CHIP_CELL_W, math.floor(n / 10) * CHIP_CELL_H
    return string.format("|T%sLevelChips:%d:%d:0:0:512:256:%d:%d:%d:%d|t", MEDIA, CHIP_H, CHIP_W,
        x, x + CHIP_CELL_W, y, y + CHIP_CELL_H)
end

---------------------------------------------------------------- profiles

-- Your character as profile `spec` with weapon setup `setup` (nil: the
-- window's choice for that spec).
function Tip.Profile(p, spec, setup)
    local out = {}
    for k, v in pairs(p) do out[k] = v end
    out.spec, out.setup = spec, setup
    out.handSetup = nil -- (only for the weapon HandVerdict judges: State)
    return out
end

-- "[icon] Fury": the spec's icon and name in its class color (orange when
-- `guess`: the window's spec not picked yet), " · 60" after a build from 60
-- below 60 (ns.SixtyOnly).
function Tip.SpecLabel(p, spec, guess)
    local name = ns.SpecLabel(spec, p.classFile)
    return ns.SpecIcon(p.classFile, spec) .. " " .. (guess and Color(ORANGE, name) or ClassColored(p.classFile, name))
        .. (ns.SixtyOnly(p.classFile, spec, p.level) and ns.SIXTY_MARK or "")
end

---------------------------------------------------------------- off specs

-- Your off specs, per character: charDB.offSpecs = { { spec, setup, weights,
-- compare }... } (picked in Settings, up to Tip.MAX_OFF), each scored as its
-- spec with weapon setup `setup` (nil: the window's for it), weight profile
-- `weights` (WeightProfiles.lua: a profile's id; nil, or one deleted since,
-- for the default weights) and compared with `compare` (as Tip.Compare's;
-- nil: "bags"). Any spec of your class, your main spec too with other weights
-- or another setup. The old shape, { [spec] = true } (1.1.2's switches),
-- becomes these, each with the window's setup for it and the profile picked
-- for that. Settings lists them under the main spec: Add off spec adds
-- Tip.NextEntry, x removes one. An entry the same as the main spec's line
-- or an earlier one is kept but doesn't score (Tip.Skipped), so changing
-- the main spec never changes the list.
Tip.MAX_OFF = 3

-- A new entry for spec `spec` of yours (profile `p`): the window's weapon
-- setup for it, the profile picked for that, and what it was compared with.
-- (The setup chosen or the spec's first, not what your level allows yet:
-- Fury's Dual wield is kept at level 15, scored as Two-hander till it can
-- be, as the window does: ns.GetWeaponSetupPref. At 60 the one that comes
-- first there: Survival (Melee) dual wields.)
function Tip.NewEntry(p, spec)
    local setups = ns.SpecSetups(p.classFile, spec)
    local chosen = ns.charDB.weapons and ns.charDB.weapons[p.classFile .. ":" .. spec]
    local setup = chosen == "onehand" and chosen
        or p.level >= ns.MAX_LEVEL and ns.WeaponSetupOptions(Tip.Profile(p, spec))[1] or setups[1]
    for _, s in ipairs(setups) do
        if s == chosen then setup = chosen end
    end
    return { spec = spec, setup = setup, compare = ns.charDB.compare and ns.charDB.compare[spec],
             weights = ns.WeightProfiles.PickedId(p.classFile, spec, setup) }
end

function Tip.OffList()
    local list = ns.charDB.offSpecs
    if list and list[1] == nil and next(list) then
        local p, new = ns.GetPlayer(), {}
        for _, spec in ipairs(ns.Specs[p.classFile] or {}) do
            if list[spec] == true and spec ~= p.spec then new[#new + 1] = Tip.NewEntry(p, spec) end
        end
        ns.charDB.offSpecs = #new > 0 and new or nil
        list = ns.charDB.offSpecs
    end
    return list or {}
end

-- What off spec entry `e` is compared with: its choice, a deleted set the default "bags".
function Tip.EntryCompare(e)
    local choice = e.compare
    if type(choice) == "number" and not ns.EquipmentSetInfo(choice) then choice = nil end
    return choice or "bags"
end

-- Your character (profile `p`) as off spec entry `e`: its spec, setup and
-- weights, and what it is compared with (p.compare).
function Tip.EntryProfile(p, e)
    local out = Tip.Profile(p, e.spec, e.setup)
    out.lineSetup = e.setup -- (kept as p.setup is set to judge a weapon in another: State)
    out.weights = e.weights or "default"
    out.compare = Tip.EntryCompare(e)
    return out
end

-- The weight profile profile `p` scores with (nil: the defaults), and its
-- weapon setup.
local function LineProfile(p)
    local setup = ns.GetWeaponSetupPref(p)
    return ns.WeightProfiles.Resolve(p.classFile, p.spec, setup, p.weights), setup
end

-- What tells profile `p`'s line apart: its spec, its setup (One-hander apart
-- from the setup whose profiles it shares: weapons rank otherwise) and its
-- weights.
local function LineKey(p)
    local prof, setup = LineProfile(p)
    return table.concat({ p.spec, setup, prof and prof.id or "-" }, ":")
end

-- The off spec entries that don't score for profile `p` (your class), by
-- index: an unknown spec, or the same line as the main spec's (p's) or an
-- earlier entry's. Settings greys them out.
function Tip.Skipped(p)
    local out, seen = {}, { [LineKey(p)] = true }
    for i, e in ipairs(Tip.OffList()) do
        local key = ns.IsSpec(p.classFile, e.spec) and LineKey(Tip.EntryProfile(p, e))
        if not key or seen[key] then out[i] = true else seen[key] = true end
    end
    return out
end

-- The off spec entries that score for profile `p` (your class).
function Tip.OffEntries(p)
    local out, skipped = {}, Tip.Skipped(p)
    for i, e in ipairs(Tip.OffList()) do
        if not skipped[i] then out[#out + 1] = e end
    end
    return out
end

-- Your spec lines for profile `p` (your class), as the tooltip block scores
-- them: p's own first, then the off spec entries that score (Tip.OffEntries),
-- each as its profile (Tip.EntryProfile). Second result: each line's entry
-- index in Tip.OffList() (nil for the first, the main spec's: Tip.LinkedTalents
-- takes either). The tooltip block, the quest marks and the API's line numbers
-- (API.lua) all go by it.
function Tip.SpecLines(p)
    local lines, entries, skipped = { p }, {}, Tip.Skipped(p)
    for i, e in ipairs(Tip.OffList()) do
        if not skipped[i] then
            lines[#lines + 1] = Tip.EntryProfile(p, e)
            entries[#lines] = i
        end
    end
    return lines, entries
end

-- The spec lines the Tooltip editor's preview shows for profile `p` (your
-- class): Tip.SpecLines', and with no off spec set up, the one Add off spec
-- would add standing in (as Lines does with fakeOff); then their labels and
-- the labels' pieces (Tip.LineLabels).
function Tip.PreviewLines(p)
    local all = Tip.SpecLines(p)
    if #all < 2 then
        local e = Tip.NextEntry(p)
        if e then all[2] = Tip.EntryProfile(p, e) end
    end
    return all, Tip.LineLabels(all)
end

-- The entry Add off spec adds for profile `p` (your class): your first spec
-- with no line yet (Tip.NewEntry), else a line not there yet of your main
-- spec, then of the others: on the window's setup for the spec first, then
-- its other setups, each with your profiles for it, then Default. nil when
-- the list is full (Tip.MAX_OFF) or every line is there.
function Tip.NextEntry(p)
    local list = Tip.OffList()
    if #list >= Tip.MAX_OFF then return nil end
    local listed, taken = { [p.spec] = true }, { [LineKey(p)] = true }
    for _, e in ipairs(list) do
        listed[e.spec] = true
        if ns.IsSpec(p.classFile, e.spec) then taken[LineKey(Tip.EntryProfile(p, e))] = true end
    end
    local specs = {} -- (a build from its first level: Player.lua ns.Builds)
    for _, spec in ipairs(ns.Specs[p.classFile] or {}) do
        if ns.SpecShown(p.classFile, spec, p.level) then specs[#specs + 1] = spec end
    end
    for _, spec in ipairs(specs) do
        if not listed[spec] then return Tip.NewEntry(p, spec) end
    end
    local order = { p.spec }
    for _, spec in ipairs(specs) do
        if spec ~= p.spec then order[#order + 1] = spec end
    end
    for _, spec in ipairs(order) do
        local first = ns.GetWeaponSetupPref(Tip.Profile(p, spec))
        local setups = { first }
        for _, s in ipairs(ns.SpecSetups(p.classFile, spec)) do
            if s ~= first then setups[#setups + 1] = s end
        end
        for _, setup in ipairs(setups) do
            local ids = {}
            for _, prof in ipairs(ns.WeightProfiles.List(p.classFile, spec, setup)) do ids[#ids + 1] = prof.id end
            ids[#ids + 1] = false -- (Default)
            for _, id in ipairs(ids) do
                local e = { spec = spec, setup = setup, weights = id or nil,
                            compare = ns.charDB.compare and ns.charDB.compare[spec] }
                if not taken[LineKey(Tip.EntryProfile(p, e))] then return e end
            end
        end
    end
    return nil
end

---------------------------------------------------------------- dual talent

-- Dual talent (learned at level 40): two talent sets, swapped at any time.
-- Each one can be linked to one of your spec lines in Settings, the main
-- spec's (charDB.mainTalents) or an off spec entry's (e.talents): 1 is the
-- primary set, 2 the secondary, each on one line at most. The line linked to
-- the active set is your main spec: on a swap (ACTIVE_TALENT_GROUP_CHANGED)
-- or a link changed, Tip.SyncTalents makes that off spec entry the main spec
-- and puts the main spec's line in its place, each keeping its setup, weights,
-- its link and an equipment set it is compared with; else it is compared as
-- its new place's lines are at first (the main spec with what you wear, an
-- off spec with Worn + bags: Tip.Compare). Forever has Retail's calls:
-- C_SpecializationInfo.GetActiveSpecGroup() and GetNumSpecGroups().

-- The dev addon's fake dual talent (its /bis talents: ForeverLevelingBiSDevDB.talents
-- = { sets = 2, active = 1 or 2 }), for a character below 40; nil: the game's.
local function FakeTalents()
    local db = ForeverLevelingBiSDevDB
    return type(db) == "table" and type(db.talents) == "table" and db.talents or nil
end

-- How many talent sets you have: 2 once dual talent is learned, else 1.
function Tip.TalentSets()
    local fake = FakeTalents()
    local n = fake and fake.sets or (GetNumSpecGroups and GetNumSpecGroups())
    return type(n) == "number" and n or 1
end

-- The active talent set, 1 or 2.
function Tip.ActiveTalentSet()
    local info, fake = C_SpecializationInfo, FakeTalents()
    local n = fake and fake.active or (info and info.GetActiveSpecGroup and info.GetActiveSpecGroup())
    return type(n) == "number" and n or 1
end

-- The talent set linked to off spec entry `index` (nil: the main spec's line).
function Tip.LinkedTalents(index)
    if not index then return ns.charDB.mainTalents end
    local e = Tip.OffList()[index]
    return e and e.talents
end

-- The main spec's line as an off spec entry: its spec, its weapon setup (the
-- chosen one, as Tip.NewEntry), weights, its equipment set or Worn + bags +
-- bank (kept for it while it's the main spec: Tip.Compare; else Worn + bags,
-- an off spec's at first) and its link.
local function SetOnly(compare)
    return (type(compare) == "number" or compare == "bank") and compare or nil
end

local function MainEntry(p)
    local e = Tip.NewEntry(p, p.spec)
    local kept = ns.charDB.compare and ns.charDB.compare[p.spec]
    e.compare = kept == "bank" and kept or SetOnly(Tip.Compare(p.spec))
    e.talents = ns.charDB.mainTalents
    return e
end

-- Makes off spec entry `i` of `list` (Tip.OffList()) your main spec, the main
-- spec's line taking its place, each keeping its setup, weights and what it is
-- compared with. With `keepLinks` the talent links stay where they are (the
-- main spec's on the main spec's line), else they go with the lines.
local function Promote(p, list, i, keepLinks)
    local e, main = list[i], MainEntry(p)
    if keepLinks then main.talents = e.talents end
    list[i] = main
    ns.charDB.offSpecs = list
    ns.FollowPvPBuild(p.classFile, p.spec, p.classFile, e.spec)
    ns.charDB.spec = e.spec
    if not keepLinks then ns.charDB.mainTalents = e.talents end
    if ns.charDB.sim then ns.charDB.sim.spec = nil end
    local profile = Tip.Profile(p, e.spec)
    if e.setup then ns.SetWeaponSetupPref(profile, e.setup) end
    ns.WeightProfiles.Pick(p.classFile, e.spec, e.setup or ns.GetWeaponSetupPref(profile), e.weights)
    ns.charDB.compare = ns.charDB.compare or {}
    ns.charDB.compare[e.spec] = SetOnly(Tip.EntryCompare(e)) -- (else Worn; "bank" reads as Worn)
end

-- Makes the off spec entry linked to the active talent set your main spec,
-- the main spec's line taking its place in the list. True when it did.
function Tip.SyncTalents()
    if not ns.charDB or Tip.TalentSets() < 2 then return false end
    local set = Tip.ActiveTalentSet()
    if ns.charDB.mainTalents == set then return false end
    local p, list = ns.GetPlayer(), Tip.OffList()
    for i, e in ipairs(list) do
        if e.talents == set and ns.IsSpec(p.classFile, e.spec) then
            Promote(p, list, i)
            return true
        end
    end
    return false
end

-- Makes `spec` your main spec (the window's Talent spec box, the one by the
-- Character frame, Settings). When an off spec line has that spec, the two
-- lines trade places, so your old main spec keeps its tooltip line; talent
-- links stay put (the main spec's line keeps the active set's).
function Tip.SetMainSpec(spec)
    local p = ns.GetPlayer()
    if spec == p.spec then
        ns.charDB.spec = spec -- (the default picked by hand is a pick too: kept, no longer orange)
        return
    end
    local list, skipped = Tip.OffList(), Tip.Skipped(p)
    for i, e in ipairs(list) do
        if not skipped[i] and e.spec == spec then return Promote(p, list, i, true) end
    end
    ns.FollowPvPBuild(p.classFile, p.spec, p.classFile, spec)
    ns.charDB.spec = spec
    if ns.charDB.sim then ns.charDB.sim.spec = nil end
end

-- Links talent set `set` (nil: none) to off spec entry `index` (nil: the main
-- spec's line), and off any other line, then syncs (Tip.SyncTalents).
function Tip.LinkTalents(index, set)
    local list = Tip.OffList()
    if set then
        if ns.charDB.mainTalents == set then ns.charDB.mainTalents = nil end
        for _, e in ipairs(list) do
            if e.talents == set then e.talents = nil end
        end
    end
    if not index then
        ns.charDB.mainTalents = set
    elseif list[index] then
        list[index].talents = set
    end
    Tip.SyncTalents()
end

-- The icon of profile `p`'s line: its weight profile's, else its spec's.
function Tip.LineIcon(p)
    return ns.WeightProfiles.IconTexture(p.classFile, p.spec, (LineProfile(p) or {}).icon)
end

-- The labels of the lines for profiles `lines` (the main spec's first, then
-- the off specs'): each its icon and spec name in the class color, then, only
-- to tell lines of the same spec apart, in grey, its weapon setup (another
-- line of the spec has another) and its weights' name (another has others).
-- Then the same in pieces, for the block's rows (Tip.RowLabel: the Spec icon
-- and Spec name parts): { icon, name, more = the grey text, nil for none }.
function Tip.LineLabels(lines)
    local info = {}
    for i, p in ipairs(lines) do
        local prof, setup = LineProfile(p)
        info[i] = { spec = p.spec, setup = setup, prof = prof }
    end
    local out, pieces = {}, {}
    for i, a in ipairs(info) do
        local p, setupDiffers, profDiffers = lines[i], false, false
        for j, b in ipairs(info) do
            if j ~= i and b.spec == a.spec then
                setupDiffers = setupDiffers or b.setup ~= a.setup
                profDiffers = profDiffers or b.prof ~= a.prof
            end
        end
        local extra = {}
        if ns.SixtyOnly(p.classFile, p.spec, p.level) then extra[#extra + 1] = "60" end -- (Melee Weave · 60)
        if setupDiffers then extra[#extra + 1] = ns.SetupName(p.classFile, a.spec, a.setup) end
        if profDiffers then
            extra[#extra + 1] = a.prof and ns.WeightProfiles.ShortName(a.prof.name, 16) or L["Default"]
        end
        local icon = ns.WeightProfiles.IconMarkup(Tip.LineIcon(p))
        local name = ClassColored(p.classFile, ns.SpecLabel(p.spec, p.classFile))
        local more = #extra > 0 and table.concat(extra, " · ") or nil
        out[i] = icon .. " " .. name .. (more and ("|cff999999 · " .. more .. "|r") or "")
        pieces[i] = { icon = icon, name = name, more = more }
    end
    return out, pieces
end


---------------------------------------------------------------- your gear and rankings

-- Per profile and level: { p, gear = ns.GetEquipped, ranked = ns.Rank, score = ns.SlotScorer }.
-- Built on the first tooltip that needs it, dropped when your gear, level,
-- skills or (through UI.Refresh) the window's settings change.
local states = {}
local loading -- a worn item hadn't loaded when a state was built
-- Your other characters' (Alts.lua: the profile's `alt`), apart: their gear
-- is what they last saved, so your gear, level, skills, talents or quests
-- changing leaves them (each a ranking made again: tens of milliseconds at
-- 60); only the window's settings (UI.Refresh) or an item of theirs loading
-- drop them.
local altStates, altLoading = {}, nil

-- `own`: only your character changed (UI.Refresh's), the alts' states stay.
function Tip.Invalidate(own)
    states, loading = {}, nil
    if not own then altStates, altLoading = {}, nil end
end

-- Whether profile `p` is your own class, so your worn gear is its gear.
local function OwnClass(p)
    return select(2, UnitClass("player")) == p.classFile
end

-- The rankings for a state, made the first time a verdict asks for a
-- standing (a tooltip shows it): a gain (bag arrows, the wish list, quest
-- marks, the API) needs only your gear and the scorer, and ranking every
-- item takes tens of milliseconds at 60. Done on every gear change, it was a
-- hitch on each weapon swap (a warrior's macro), twice over for a one-hander
-- in your bags (judged in a second setup). Its weapon setup is there at once.
-- Not in combat: the game stops a script that runs too long there, and a
-- hover that ranks the main spec, the off specs, level 60 and the alts at
-- once was stopped ("script ran too long", an action bar trinket in a
-- dungeon, 1.16.2; loot and gear changes drop the rankings mid-dungeon).
-- The tooltip shows its gains without a standing and is filled again when
-- combat ends (rankLater, the events below).
local rankLater
local function LazyRanked(p, opts, setup)
    local done
    return setmetatable({ weapons = { setup = setup } }, { __index = function(t, k)
        if done then return nil end
        if InCombatLockdown and InCombatLockdown() then
            rankLater = true
            return nil
        end
        done = true
        for key, v in pairs(ns.Rank(p, opts) or {}) do rawset(t, key, v) end
        return rawget(t, k)
    end })
end

-- (Another class, planned in the window, has no worn gear: s.noGear.)
-- (An alt, p.alt: the gear it last saved, p.altGear, Alts.lua.)
local function Build(p)
    local own = p.alt ~= nil or OwnClass(p)
    local owned = (p.alt and ns.LinkGear(p, p.altGear)) or (own and ns.GetEquipped(p)) or {}
    local opts = { classArmorOnly = ns.ArmorRule(ns.AltEntry(p)), owned = owned } -- (an alt's: its own pick)
    local setup = ns.GetWeaponSetupPref(p) -- (as ns.Rank's: no weights, no rankings)
    if not ns.GetWeights(p.classFile, p.spec, p.level, setup, p.weights, ns.AltEntry(p)) then return { none = true } end
    local ranked = LazyRanked(p, opts, setup)
    local waits = false -- (an alt's: dropped when one of its items loads, the item event below)
    for _, list in pairs(opts.owned) do
        for _, w in ipairs(list) do
            if not w.item then
                if p.alt then altLoading, waits = true, true else loading = true end
            end
        end
    end
    -- (parts: what a score is made of, for the Alt view, ns.SlotScorer's third)
    local score, _, parts = ns.SlotScorer(p, opts.owned)
    return { p = p, gear = opts.owned, noGear = not own, ranked = ranked, score = score, parts = parts,
             waits = waits or nil }
end

-- What spec `spec` of yours is compared with (Settings: charDB.compare =
-- { [spec] = choice }, per character): "worn", "bags" (the best of what you
-- wear and carry in your bags for it), "bank" (the same with your bank's
-- gear, as last seen: ns.GetBestOwned) or the ID of one of your equipment
-- manager's sets. By default, what you wear for your main spec, "bags" for
-- the others; a set since deleted counts as the default. The main spec is
-- never "bags" or "bank" (Settings doesn't offer them there): your bag items
-- would count as gear you have, so none could be an upgrade and the bag
-- arrows never showed (player report, 1.4.5); one saved before reads as
-- "worn" ("bank" is kept for when the spec is an off spec again).
local OWNED = { bags = true, bank = true }
function Tip.Compare(spec)
    local choice = ns.charDB.compare and ns.charDB.compare[spec]
    if type(choice) == "number" and not ns.EquipmentSetInfo(choice) then choice = nil end
    local main = spec == ns.GetPlayer().spec
    if main and OWNED[choice] then choice = nil end
    return choice or (main and "worn" or "bags")
end

-- With `source` (Tip.Compare; your own class only) other than "worn", the
-- gear compared with is the best of what you wear and carry in your bags for
-- p's spec ("bags": ns.GetBestOwned; "bank": your bank's too) or an equipment
-- set (ns.GetSetGear), not what you wear: the same rankings, other gear.
-- Dropped on bag and set changes too.
local function State(p, source)
    local setup = ns.GetWeaponSetupPref(p)
    local prof = ns.WeightProfiles.Resolve(p.classFile, p.spec, setup, p.weights)
    local key = table.concat({ p.classFile, tostring(p.raceId), p.spec, setup, p.level, prof and prof.id or "-",
        p.alt or "" }, ":")
    local states = p.alt and altStates or states
    states[key] = states[key] or Build(p)
    local s = not states[key].none and states[key] or nil
    if not (s and source and source ~= "worn") or s.noGear then return s end
    -- "bags" (or "bank"): the hands it plays now, in the line's own setup (an off spec
    -- entry's, else the window's for the spec; a weapon may be judged in
    -- another of its setups, p.setup), so that setup is in the key too. With
    -- p.handSetup (HandVerdict: a one-hander for a spec that holds none, a
    -- lone "onehand"), the best of those hands or that one: an Arms line
    -- with no two-hander has the one-hander you carry, not an empty hand.
    local handSetup = OWNED[source] and ns.GetWeaponSetupPref(Tip.Profile(p, p.spec, p.lineSetup))
    local setups = { handSetup }
    if handSetup and p.handSetup and p.handSetup ~= handSetup then setups[2] = p.handSetup end
    local sourceKey = key .. "|" .. source .. (handSetup and ("|" .. table.concat(setups, "+")) or "")
    if not states[sourceKey] then
        local gear, missing
        if OWNED[source] then
            gear, missing = ns.GetBestOwned(p, setups, ns.ArmorRule(), nil, source == "bank" and "kept" or nil)
        else
            gear = ns.GetSetGear(p, source)
        end
        if missing then loading = true end
        for _, list in pairs(gear or {}) do
            for _, w in ipairs(list) do
                if not w.item then loading = true end
            end
        end
        -- (its own scorer: where hit is capped, an item's hit counts on top of this gear's)
        local score, parts = s.score, s.parts
        if gear then
            local _
            score, _, parts = ns.SlotScorer(p, gear)
        end
        states[sourceKey] = setmetatable({ gear = gear or s.gear, source = source, score = score, parts = parts },
            { __index = s })
    end
    return states[sourceKey]
end

---------------------------------------------------------------- the verdict

-- Where a score of `score` would rank in a slot's ranked list (`all`, best
-- first, item `id` itself left out): rank, and the score as a share of the best.
local function Standing(all, id, score)
    if not (all and all[1]) then return nil end
    local rank, best = 1, score
    for _, e in ipairs(all) do
        if e.id ~= id then
            if e.score > score + 0.001 then rank = rank + 1 end
            if e.score > best then best = e.score end
        end
    end
    return rank, best > 0 and score / best or 1
end

-- Where ranking `ranked`'s Best in slot picks were made as one set (WholeSet.lua:
-- ranked.planned), whether item `id` is one of slot group `key`'s `slots` picks;
-- nil when they weren't (then the item's rank says).
local function PlanPick(ranked, key, id, slots)
    local bucket = ranked and ranked.planned and ranked[key]
    if not bucket then return nil end
    for place = 1, slots or 1 do
        local e = ns.SlotPick(bucket, place)
        if e and e.id == id then return true end
    end
    return false
end

-- Whether worn item `w` is item `id` (`item`: its data, as ns.LinkItem gives
-- it): the same item with another random suffix is another item.
local function Same(w, id, item)
    return w.id == id and not (item.suffix and w.suffix and item.suffix ~= w.suffix)
end

-- The slot group of a non-hand item.
local function GroupOf(item)
    for _, g in ipairs(ns.SlotGroups) do
        if g.inv and g.inv[item.slot] then return g end
    end
end

-- Why your class can never wear the item: "Wand", "Chest, Plate", "Other
-- classes only"...; nil when it can at some level.
local function CantEquip(item, p)
    if ns.CanEquip(item, p) then return nil end
    local problem = ns.EquipProblem(item, setmetatable({ level = ns.MAX_LEVEL }, { __index = p }))
    if problem == "class" then return L["Other classes only"] end
    if problem == "race" then return L["Other races only"] end
    if problem == "skill" then return L["Needs a profession skill"] end
    if problem == "type" then return ns.ItemTypeLabel(item) end
end

-- The level you can wear the item from: its required level, or the level
-- that lifts what stops you (ns.WearLevel: weapon training, mail and plate).
local function UnlockLevel(item, p)
    return math.max(item.reqLevel or 0, ns.WearLevel(item, p) or ns.MAX_LEVEL)
end

-- Whether item tooltips' Higher-level gear is on (ns.db.tooltipLater = true,
-- off by default; its switch is under Item tooltips, so it counts only while
-- those are on): gear you can wear only later (r.unlock) keeps its gain over
-- what you wear now, in blue with a still arrow (not the upgrade's green box:
-- you can't wear it yet). The bags' blue arrows have a switch of their own,
-- under Bag upgrades (BagMarks.lua, Tip.LaterGain; user, 11-27). A player
-- report (11-27): at 39, buying level 40 gear at the Auction House.
-- (`forced`: the part the Tooltip editor's preview shows though it is off,
-- while one of its parts is hovered: Tip.Preview.)
local forced
-- (the part the preview's sample case is about, shown too: Tip.Preview's `sample`)
local caseForced
-- (the preview's stand-in off spec, for a character with none: Lines)
local fakeOff = false
local function LaterOn()
    if forced == "later" or caseForced == "later" then return true end
    return ns.db ~= nil and ns.db.tooltipLater == true and ns.db.tooltip ~= false
end

-- Whether item tooltips' Level 60 is on (ns.db.tooltip60 = true, off by
-- default; under Item tooltips, so only while those are on): below level 60,
-- a box under the off specs' with the main spec at level 60 (Sixty).
local function SixtyOn()
    if forced == "sixty" or caseForced == "sixty" then return true end
    return ns.db ~= nil and ns.db.tooltip60 == true and ns.db.tooltip ~= false
end

-- Profile `p` at level 60, the spec, setup and weights its own; nil when p is
-- 60 already. A plain copy (Tip.Profile): the rankings key their pools by
-- its fields, and a profile that borrows them through a metatable gets none.
function Tip.AtMax(p)
    if (p.level or 0) >= ns.MAX_LEVEL then return nil end
    local out = Tip.Profile(p, p.spec, p.setup)
    out.level = ns.MAX_LEVEL
    return out
end

-- Whether a second copy of `item` (id `id`) can be worn beside one you wear:
-- neither the data nor the game calls it unique.
local function TwoCopies(item, id)
    return not item.unique and ns.TwoAllowed(id)
end

-- A value Lua may read (Midnight: a secret one is never compared).
local function Plain(v)
    if issecretvalue and issecretvalue(v) then return nil end
    return v
end

-- Whether item link `link` (of item `id`) is a copy of `item`: the same
-- random suffix, or none to tell them apart.
local function SameSuffix(link, id, item)
    if not item.suffix then return true end
    local suffix = ns.LinkSuffix(link, ns.Items[id])
    return not suffix or suffix == item.suffix
end

-- How many copies of `item` (id `id`) you carry, the ones you wear aside:
-- those in your bags, and those in the bank: what it holds while it's open,
-- else (out of sight) those that gear entries `list` use there.
local function CarriedCopies(id, item, list)
    local n = 0
    local C = C_Container
    local function Count(bag)
        local found = 0
        for slot = 1, C.GetContainerNumSlots(bag) or 0 do
            if C.GetContainerItemID(bag, slot) == id and SameSuffix(C.GetContainerItemLink(bag, slot), id, item) then
                found = found + 1
            end
        end
        return found
    end
    local seen, kept = 0, 0
    if C and C.GetContainerNumSlots and C.GetContainerItemID then
        for bag = 0, NUM_BAG_SLOTS or 4 do n = n + Count(bag) end
        for _, bag in ipairs(ns.BankBags()) do seen = seen + Count(bag) end
    end
    for _, w in ipairs(list) do
        if w.bank and Same(w, id, item) then kept = kept + 1 end
    end
    return n + math.max(seen, kept)
end

-- Whether gear entry `w` is the copy at `at` (TipSpot): where it is, the
-- slot you wear it in (wornSlot: a set's; else a worn entry's own slot) or
-- its bag and slot, is where the tooltip's item is, or has its GUID.
local spotLoc -- (one reused location: this runs on tooltip fills)
local function AtSpot(w, at)
    local wornSlot = w.wornSlot or (w.worn and w.invSlot)
    if wornSlot then
        if at.equip == wornSlot then return true end
    elseif w.bag and w.slot then
        if at.bag == w.bag and at.slot == w.slot then return true end
    else
        return false
    end
    if not (at.guid and ItemLocation and ItemLocation.CreateEmpty and C_Item and C_Item.GetItemGUID and C_Item.DoesItemExist) then
        return false
    end
    spotLoc = spotLoc or ItemLocation:CreateEmpty()
    if wornSlot then spotLoc:SetEquipmentSlot(wornSlot) else spotLoc:SetBagAndSlot(w.bag, w.slot) end
    return C_Item.DoesItemExist(spotLoc) and Plain(C_Item.GetItemGUID(spotLoc)) == at.guid
end

-- Whether the item judged is the very copy of `item` (id `id`) that gear
-- entries `list` (the gear compared with) use, not another copy of it. `at`:
-- true, it is (a worn row in the window); a spot (TipSpot: a tooltip of an
-- item you have), when it is where one of them is; "carried" (bag marks: a
-- copy in your bags or bank, never the one you wear), when the gear uses
-- copies from there and you carry no more than it uses; nil, it isn't (a
-- link, a quest's reward). Each spec's line asks of its own gear. Compared
-- with what you wear, no "carried" copy is the gear's: a bag item's answer
-- then doesn't change with your bags (BagMarks.lua keeps it through bag
-- updates), and a copy that isn't yours at all (a guild bank's, a plugin's
-- link) is a second one.
local function Held(at, id, item, list)
    if at == true then return true end
    if not at then return false end
    local loose = 0 -- (the copies the gear uses that you don't wear)
    for _, w in ipairs(list) do
        if Same(w, id, item) then
            if type(at) == "table" and AtSpot(w, at) then return true end
            if not (w.wornSlot or w.worn) then loose = loose + 1 end
        end
    end
    if at == "carried" then return loose > 0 and CarriedCopies(id, item, list) <= loose end
    return false
end

-- Armor, ranged: against the worn item it would replace. Ring, trinket: a
-- gain against each worn one it could replace (r.options, the stronger
-- first; the best is the verdict), or the empty slot it would fill (then
-- only that: it beats replacing either). Another copy of a ring or trinket
-- you wear (or the gear compared with uses: not the very one, Held) that
-- isn't unique is judged as a second one (r.copy), against the item in your
-- other slot; the very one, or a unique one, is Equipped.
local function SlotVerdict(s, r, item, id, gainOnly, at)
    local g = GroupOf(item)
    if not g then return nil end
    local list, slots = s.gear[g.key] or {}, g.slots or 1
    r.score = s.score(item, g.key)
    r.scorer, r.scoreKey = s, g.key -- (what the score is made of: the Alt view, PARTS.Breakdown)
    local copies = 0
    for _, w in ipairs(list) do
        if Same(w, id, item) then copies = copies + 1 end
    end
    r.worn = copies > 0 or nil
    if r.worn and copies < slots and TwoCopies(item, id) and not Held(at, id, item, list) then
        r.worn, r.copy = nil, true
    end
    if not r.worn and slots > 1 then
        local options, best = {}, nil
        -- One of its limit category worn (ns.SameLimit: an Undermine trinket
        -- beside another): it can only take that one's place.
        local mate
        for _, w in ipairs(list) do
            if w.id ~= id and ns.SameLimit(item, w.item or ns.Items[w.id]) then mate = w end
        end
        -- (each against the one it replaces: where hit is capped, its hit counts on
        -- top of the hit you'd have without that one, ns.SlotScorer)
        if #list < slots and not mate then
            options[1] = { delta = s.score(item, g.key, false), vs = {}, empty = true }
        else
            for _, w in ipairs(list) do
                if not Same(w, id, item) and (not mate or w == mate) then -- (a second copy replaces the other one)
                    if w.score then
                        options[#options + 1] = { delta = s.score(item, g.key, w) - w.score, base = w.score, vs = { w } }
                    else
                        r.loading = true
                    end
                end
            end
        end
        for _, o in ipairs(options) do
            local change, move = ns.SetChange(s.p, s.gear, id, o.vs)
            if change ~= 0 then o.delta, o.setMove, o.setGain = o.delta + change, move, change end
            if r.copy then o.label = L["Second copy"] end
            if not best or o.delta > best.delta + 0.001 then best = o end
        end
        if best then
            r.options, r.best, r.delta, r.vs, r.setMove, r.setGain, r.empty = options, best, best.delta, best.vs, best.setMove, best.setGain, best.empty
        end
    elseif not r.worn then
        if #list < slots then
            r.empty = true
        elseif list[#list].score then
            r.base, r.vs = list[#list].score, { list[#list] }
        else
            r.loading = true
        end
        -- One of its limit category worn in another slot (crafted Tier 1
        -- gloves, judging crafted shoulders): it goes on only with that one
        -- off, so that one's score is lost as well (r.limitMate, last in r.vs).
        -- Where two can be worn (a Rousing Seed Pod: ns.LimitCount), only with
        -- two others on, the weaker of them.
        if item.limit and not r.loading then
            local mate, n = nil, 0
            for key, other in pairs(s.gear) do
                for _, w in ipairs(key ~= g.key and other or {}) do
                    if w.id ~= id and w.score and ns.SameLimit(item, w.item or ns.Items[w.id]) then
                        n = n + 1
                        if not mate or w.score < mate.score then mate = w end
                    end
                end
            end
            if n >= ns.LimitCount(item.limit, s.p) then
                r.limitMate, r.empty = mate, nil
                r.base, r.vs = (r.base or 0) + mate.score, r.vs or {}
                r.vs[#r.vs + 1] = mate
            end
        end
    end
    r.slots, r.label = slots, ns.GroupLabel(g, s.p)
    if not gainOnly then r.list, r.listKey = s.ranked[g.key] and s.ranked[g.key].all, g.key end
    return r
end

-- Weapons, shields and held off-hands, judged in the spec's weapon setup that
-- uses them: the one the profile plays (the window's choice) when it does,
-- else the first of the spec's setups that does
-- (a two-hander for a dual-wielding Fury: its two-hander setup). That setup's
-- weights (Enhancement's differ per setup) score the item and your worn hands.
-- The hands you'd wear with it are compared with the hands you wear now: a
-- two-hander replaces both; in one hand, it keeps what you wear in the other
-- (but not beside a worn two-hander), or in the main hand it moves your main
-- hand to the off hand when that's worth more. A one-hander you can dual
-- wield gets a gain for each hand (r.options); the best is the verdict
-- (r.best, r.delta), and its standing is in that setup's ranked list for the
-- hand it wins in. A hand takes the weapon types the Weapons box ticks there
-- (ns.SetupFits: a Subtlety rogue's main-hand dagger by default). When none of the
-- spec's setups uses the item: a one-hander is judged as a main hand alone
-- (below); anything else is r.reason ("Not for Two-hander": a shield for
-- Arms), no gain. It used to be judged in any setup the class can hold, and
-- a one-hander for an Arms line showed gains it would never wear it for:
-- over an empty main hand (no two-hander carried), or as a dual-wield pair
-- with your worn one-hander (player report, 11-28: Fish Gutter). For gear you can wear only later
-- (r.unlock): the setups you'll have then, as a level 5 hunter's staff in the
-- two-hander setup of level 10.
local function HandVerdict(s, r, item, id, gainOnly, where) -- (where: Verdict's `at`)
    local at = r.unlock and setmetatable({ level = r.unlock }, { __index = s.p }) or s.p
    local function Fits(key)
        return ns.SetupFits(at, key, "main", item) or ns.SetupFits(at, key, "off", item)
    end
    local setup, own = s.ranked.weapons.setup, true
    if not Fits(setup) then
        setup = nil
        for _, key in ipairs(ns.WeaponSetupOptions(at)) do
            if Fits(key) then
                setup = key
                break
            end
        end
        -- A one-hander none of them hold (Arms, a two-hander spec): a main
        -- hand alone, against the hands you have (State, p.handSetup), with no
        -- standing. An Arms warrior who holds only a one-hander still sees a
        -- better one as an upgrade (5fe966f), a worse one as a loss.
        if not setup and ns.SetupFits(at, "onehand", "main", item) then setup, own = "onehand", false end
    end
    if not setup then
        -- A setup holds it, but not as a weapon type its hands take (the
        -- Weapons box's ticks, or the spec's default: a Subtlety rogue's
        -- main-hand dagger).
        local set = ns.WeaponSetups[s.ranked.weapons.setup]
        if set.main[item.slot] or (set.off and set.off[item.slot]) then
            r.reason = L["Not in your weapons"]
            return r
        end
        local labels = {}
        for _, key in ipairs(ns.WeaponSetupOptions(at)) do labels[#labels + 1] = ns.SetupName(at.classFile, at.spec, key) end
        r.reason = string.format(L["Not for %s"], table.concat(labels, " / "))
        return r
    end
    if setup ~= s.ranked.weapons.setup then
        local judged = Tip.Profile(s.p, s.p.spec, setup)
        if not own then judged.handSetup = setup end
        s = State(judged, s.source)
        if not s then return nil end
    end
    local fitsMain, fitsOff = ns.SetupFits(at, setup, "main", item), ns.SetupFits(at, setup, "off", item)

    local main, off = s.gear.mainhand and s.gear.mainhand[1], s.gear.offhand and s.gear.offhand[1]
    if (main and not main.score) or (off and not off.score) then r.loading = true end
    local current = (main and main.score or 0) + (off and off.score or 0)
    local asMain, asOff = s.score(item, "mainhand"), s.score(item, "offhand")
    local worn = (main and Same(main, id, item) and "mainhand") or (off and Same(off, id, item) and "offhand") or nil
    -- Each hand it can go in gets an option, r.options (main hand first): the
    -- hands' total with it there, what it gains over `current` (with any set
    -- bonus it completes or breaks) and the worn items that come off (`vs`).
    -- The tooltip shows a line per option and the best one is the verdict.
    local hands = {}
    local function Option(hand, total, a, b, moved) -- a, b: the worn items that come off, either may be nil
        local vs = {}
        if a then vs[#vs + 1] = a end
        if b then vs[#vs + 1] = b end
        -- (`base`: the share is of the hands' total, so the lines compare.
        -- Keys only when set: a few tables per weapon on every tooltip fill.)
        local o = { hand = hand, total = total, delta = total - current, vs = vs, base = current }
        if not a and not b then o.empty = true end
        if moved then o.moved = moved end
        local change, move = ns.SetChange(s.p, s.gear, id, vs)
        if change ~= 0 then o.delta, o.setMove, o.setGain = o.delta + change, move, change end
        return o
    end
    local mainTwoHand = main and main.item and main.item.slot == 17
    if fitsMain and item.slot == 17 then
        hands[1] = Option("mainhand", asMain, main, off)
    elseif fitsMain then
        local o = Option("mainhand", asMain + (off and off.score or 0), main)
        -- Or your main hand moves to the off hand (a better dagger for an
        -- Assassination rogue): what comes off is your off hand.
        if not worn and main and main.item and ns.SetupFits(at, setup, "off", main.item) then
            local moved = Option("mainhand", asMain + s.score(main.item, "offhand"), off, nil, main)
            moved.empty = nil -- (the main hand still leaves its hand: not an empty-hand fill)
            if moved.delta > o.delta + 0.001 then o = moved end
        end
        hands[1] = o
    end
    -- Beside a worn two-hander, a weapon that can be the main hand isn't
    -- judged alone in the off hand (it would leave the main hand empty).
    if fitsOff and not (mainTwoHand and fitsMain) then
        if mainTwoHand then
            hands[#hands + 1] = Option("offhand", asOff, main)
        else
            hands[#hands + 1] = Option("offhand", (main and main.score or 0) + asOff, off)
        end
    end
    local best
    for _, o in ipairs(hands) do
        if not best or o.delta > best.delta + 0.001 then best = o end
    end
    -- A hand line names its hand when the setup holds a weapon in each (dual
    -- wield): a one-hander can go in either, and what it is worth differs.
    if setup == "dualwield" and item.slot ~= 17 then
        for _, o in ipairs(hands) do o.label = o.hand == "mainhand" and L["Main Hand"] or L["Off Hand"] end
    end
    -- Another copy of a one-hander you wear in one hand (or the gear compared
    -- with holds: not the very one, Held) that isn't unique: judged as a
    -- second one, in the other hand (its one line, r.copy), when that hand takes it.
    local copy
    if worn and not (main and off and Same(main, id, item) and Same(off, id, item)) and TwoCopies(item, id)
        and not Held(where, id, item, main and { main, off } or { off }) then
        local other = worn == "mainhand" and "offhand" or "mainhand"
        for _, o in ipairs(hands) do
            if o.hand == other then copy = o end
        end
    end
    if copy then
        copy.label, r.copy = L["Second copy"], true
        hands, best = { copy }, copy
    end
    if worn and not copy then
        -- Scored and ranked in the hand you wear it in, not the one it would
        -- gain most in (your main hand isn't judged as a copy in the off hand).
        r.worn, r.wornLabel = true, best.label and (worn == "mainhand" and L["Main Hand"] or L["Off Hand"])
        best = { hand = worn, total = current }
    else
        r.options, r.best, r.delta, r.vs, r.setMove, r.setGain = hands, best, best.delta, best.vs, best.setMove, best.setGain
        r.empty = best.empty or nil
    end
    r.score, r.total = best.hand == "mainhand" and asMain or asOff, best.total
    local hand = best.hand
    r.scorer, r.scoreKey = s, hand
    if own and not gainOnly and s.ranked[hand] then
        r.list, r.listKey, r.handScore = s.ranked[hand].all, hand, hand == "mainhand" and asMain or asOff
        r.label = (hand == "mainhand" and setup == "twohand") and L["Two-Hand"]
            or (hand == "mainhand" and L["Main Hand"] or L["Off Hand"])
    end
    -- With a line per hand, a standing per hand too (Verdict ranks them):
    -- its DPS counts for less in the off hand, so the ranks differ.
    if r.options and #r.options > 1 and own and not gainOnly then
        for _, o in ipairs(r.options) do
            if s.ranked[o.hand] then
                o.list, o.handScore, o.slots = s.ranked[o.hand].all, o.hand == "mainhand" and asMain or asOff, 1
                o.rankLabel = o.hand == "mainhand" and L["Main Hand"] or L["Off Hand"]
            end
        end
    end
    r.slots = 1
    return r
end

-- What to say about item `id` (Data/Items.lua shape `item`) for profile state
-- `s`; nil for an item that isn't gear (a fishing pole: a tool every class
-- equips, never ranked: ns.IsFishingPole). r.cant (your class can't equip it at
-- all) or r.reason (the profile's weapon setup doesn't use it) when it can't.
-- r.lighter: armor lighter than the class's own with Settings' Armor type:
-- Class type: its gain still shows, in grey, but it is no upgrade (Tip.Gain).
-- With `gainOnly`, no standing (r.list, r.rank): the rankings aren't made.
-- `at`: which copy of it this is (Held). `later`: gear you can wear only
-- later keeps its gain whatever the tooltips' switch (Tip.LaterGain).
local function Verdict(s, item, id, gainOnly, at, later)
    if not (item and item.slot) or ns.IsFishingPole(item) then return nil end
    local cant = CantEquip(item, s.p)
    if cant then return { cant = cant } end
    -- (a ranged type the Weapons box leaves out: a hunter's Thrown by default)
    if ns.RangedTypeOff(item, s.p) then return { reason = L["Not in your weapons"] } end
    -- (an effect that drops a tank's threat, for a tank: ns.SpecOff)
    if ns.SpecOff(item, s.p) then return { reason = L["Drops threat"] } end
    -- (on the blacklist, or a piece of a set on it: no gain, no arrow, no mark; Blacklist.lua)
    if ns.Blacklist.ItemOut(id, ns.AltEntry(s.p)) then return { reason = L["Blacklisted"] } end
    local unlock = UnlockLevel(item, s.p)
    local r = { unlock = unlock > s.p.level and unlock or nil }
    if HAND_INV[item.slot] then
        r = HandVerdict(s, r, item, id, gainOnly, at)
    else
        r = SlotVerdict(s, r, item, id, gainOnly, at)
    end
    if not r or r.reason then return r end
    if ns.ArmorOff(item, s.p) then r.lighter = true end
    -- Nothing to compare with for another class, and gear you can't wear yet
    -- (a level 5 hunter's mail) isn't an upgrade over what you wear now,
    -- unless Higher-level gear is on (LaterOn): then its gain shows, in blue.
    if s.noGear then r.worn, r.wornLabel = nil, nil end
    if s.noGear or (r.unlock and not (later or LaterOn())) then
        r.empty, r.base, r.vs, r.options, r.best, r.delta, r.setMove, r.setGain, r.copy = nil, nil, nil, nil, nil, nil, nil, nil, nil
    end
    if r.options then
        -- (HandVerdict: each hand's gain, set bonuses in it)
    elseif r.base then
        r.delta = r.score - r.base
    elseif r.empty then
        r.delta = r.score
    end
    -- A set bonus it completes or breaks in the gear compared with (ns.SetChange; below level
    -- 60 the bonuses' plain stats only).
    if r.delta and not r.worn and not r.options then
        local change, move = ns.SetChange(s.p, s.gear, id, r.vs)
        if change ~= 0 then r.delta, r.setMove, r.setGain = r.delta + change, move, change end
    end
    -- (a standing in the lists' terms: where hit is capped, against what you
    -- wear, ns.PlanScorer, whatever gear the gains are against)
    -- Only with a list to stand in: a bare gain (gainOnly: a ring's, a
    -- trinket's or a weapon's options have no lists) would make the rankings
    -- here just to ask for their hit (LazyRanked), on every gear change.
    local listed = r.list
    for _, o in ipairs(r.options or {}) do listed = listed or o.list end
    local plan = listed and not r.unlock and ns.PlanScorer(s.ranked, s.p)
    if r.list and not r.unlock then
        r.rank, r.ratio = Standing(r.list, id, plan and plan(item, r.listKey) or r.handScore or r.score)
        r.pick = PlanPick(s.ranked, r.listKey, id, r.slots)
    end
    for _, o in ipairs(r.options or {}) do -- (none for gear you can wear only later)
        if o.list then
            o.rank, o.ratio = Standing(o.list, id, plan and plan(item, o.hand) or o.handScore)
            o.pick = PlanPick(s.ranked, o.hand, id, 1)
        end
    end
    return r
end

-- The verdict on item `id` (its `link` when known) for profile `p` (your
-- character by default), as the block shows it for p's spec; nil for an item
-- that isn't gear, or without stat weights. (QuestWindow.lua picks with it.)
-- `gainOnly`, `at`, `later`: as Verdict's.
function Tip.Verdict(id, link, p, gainOnly, at, later)
    p = p or ns.GetPlayer()
    local s = State(p, p.compare or Tip.Compare(p.spec))
    return s and Verdict(s, ns.LinkItem(id, link), id, gainOnly, at, later)
end

-- What item `id` (its `link` when known) gains profile `p` (your character
-- by default) over the gear p's spec is compared with, as its tooltip says:
-- 0 for an item in that gear, at least UPGRADE for one that fills an empty
-- slot; nil when p can't wear it now (or, with Armor
-- type: Class type, it is lighter armor) or it isn't gear. Second result:
-- true when that can't be told yet (the item, or your worn gear, still
-- loading). The marks on quest rewards (QuestWindow.lua) and bag items
-- (BagMarks.lua, `at` "carried": a copy in your bags or bank, Held) go by it.
-- `later`: the gain of gear p can wear only later instead (Tip.LaterGain).
function Tip.Gain(id, link, p, at, later)
    p = p or ns.GetPlayer()
    local item = ns.LinkItem(id, link)
    if not item then
        local Cached = C_Item and C_Item.IsItemDataCachedByID
        return nil, Cached ~= nil and not Cached(id)
    end
    local r = Tip.Verdict(id, link, p, true, at, later)
    -- (r.lighter: lighter armor with Armor type: Class type, Verdict)
    if not r or r.cant or r.reason or r.lighter or (r.unlock ~= nil) ~= (later == true) then return nil end
    if r.worn then return 0 end
    if r.loading or not r.delta then return nil, true end
    -- Anything you can wear beats an empty slot, even with no stat the spec
    -- values (a white chest for a mage, whose weights give armor nothing).
    if r.empty then return math.max(r.delta, UPGRADE) end
    return r.delta
end

-- What item `id` would gain profile `p` over what p's spec is compared with
-- now, for gear p can wear only later; nil otherwise (Tip.Gain is nil for
-- it). Second result as Tip.Gain's. The blue bag arrows go by it, with their
-- own switch (BagMarks.lua); the quest marks, Equip best and the API's
-- IsUpgrade don't (you can't wear it yet).
function Tip.LaterGain(id, link, p, at)
    return Tip.Gain(id, link, p, at, true)
end

-- What item `id` (its `link` when known) would gain profile `p` (your
-- character by default) below 60 at level 60: its main spec at 60
-- (Tip.AtMax, its weights) over the gear it is compared with now, as
-- Tip.Gain's; nil at 60 or when Tip.Gain would be. Second result as
-- Tip.Gain's. The gold bag arrows go by it (BagMarks.lua, Settings: Level 60
-- under Bag upgrades): an upgrade at 60 that isn't one now (user, 12-09; it
-- was a slot's top 3 at 60). `p60`: p at 60 made before (Tip.AtMax(p): the
-- bag arrows keep one for all their items, not a copy an item).
function Tip.SixtyGain(id, link, p, at, p60)
    p = p or ns.GetPlayer()
    p60 = p60 or Tip.AtMax(p)
    if not p60 then return nil end
    p60.compare = p.compare
    return Tip.Gain(id, link, p60, at)
end

---------------------------------------------------------------- drawing

-- "+6.1  (+8%)": the gain, and its share of what it replaces when that says something.
-- (`noPct`: the block being drawn leaves the share out, its Gain % part off: Draw)
local noPct = false
local function DeltaText(d, base)
    local text = string.format("%+.1f", d)
    local pct = not noPct and base and base > 0 and d / base * 100
    if pct and math.abs(pct) >= 1 and math.abs(pct) < 1000 then
        text = text .. string.format("  (%+d%%)", pct < 0 and math.ceil(pct - 0.5) or math.floor(pct + 0.5))
    end
    return text
end

-- The gain itself: a green up arrow and "+6.1" (with `base`, its share of
-- it too), a red down arrow and the loss, or a grey 0.0. `up`: the color of
-- the up arrow and its gain (blue for gear you can wear only later, LaterOn).
local function GainText(d, base, up)
    up = up or GREEN
    if d >= UPGRADE then return Icon("TipUp", up) .. " " .. Color(up, DeltaText(d, base)) end
    if d <= -UPGRADE then return Icon("TipDown", RED) .. " " .. Color(RED, DeltaText(d, base)) end
    return Color(GREY, "0.0")
end

-- The set it changes most, as "Stormshroud Armor 3-piece bonus" (r.setMove: ns.SetChange): the
-- bonus it completes or breaks, the higher of the two piece counts. (Gained or lost: the sign
-- of the gold number beside it.)
local function SetMoveText(r)
    local m = r.setMove
    return m and Color(GREY, string.format(L["%s %d-piece bonus"], ns.SetName(m.set), math.max(m.from, m.to))) or nil
end

local function VsText(r)
    if r.vsText then return Color(GREY, r.vsText) end -- (an enchant against the one on your gear: Tip.AddEnchant)
    if not r.vs then return "" end
    -- (with a worn piece of its limit category coming off too: "vs Mantle, Gloves")
    if r.limitMate and #r.vs > 1 then
        return Color(GREY, string.format(L["vs %s"], string.format(L["%s, %s"], ns.WornItemName(r.vs[1]),
            ns.WornItemName(r.vs[2]))))
    end
    local vs = #r.vs > 1 and L["vs both hands"] or string.format(L["vs %s"], ns.WornItemName(r.vs[1]))
    return Color(GREY, vs)
end

-- An option line's right side (HandVerdict's or SlotVerdict's r.options): its hand
-- when it says one ("Main Hand"), then what comes off: "vs Dirk", "vs both
-- hands", "Fills an empty slot", or with your main hand moving over, "vs
-- Dirk, Cutlass to off hand" (no "vs" when the off hand was empty).
local function HandText(o)
    local text
    if o.empty then
        text = L["Fills an empty slot"]
    elseif #o.vs > 1 then
        text = L["vs both hands"]
    elseif o.vs[1] then
        text = string.format(L["vs %s"], ns.WornItemName(o.vs[1]))
    end
    if o.moved then
        local move = string.format(L["%s to off hand"], ns.WornItemName(o.moved))
        text = text and string.format(L["%s, %s"], text, move) or move
    end
    text = Color(GREY, text or "")
    if o.label then text = Color(LIGHT, o.label) .. "  " .. text end
    return text
end

-- The item is in the gear compared with (Tip.Compare's `source`): Equipped,
-- the best you have, or in the set.
local function HaveText(source)
    if source == "bags" or source == "bank" then return L["Best you have"] end
    if type(source) == "number" then return string.format(L["In %s"], ns.EquipmentSetInfo(source) or "?") end
    return L["Equipped"]
end

-- A line (two columns with `right`); its colors are in the text.
-- While the Tooltip editor's preview is drawn (`tags`: Tip.Preview), which
-- part each line's two sides show is noted, as Tag set it last.
local tags, tagLeft, tagRight
-- (the part the source box is in the preview: its items are yours, so Source
-- on all items; Source on inspect while that one is hovered)
local sourcePart = "source"
local function Tag(left, right) tagLeft, tagRight = left, right end
local function Line(tooltip, left, right)
    if right then tooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1) else tooltip:AddLine(left, 1, 1, 1) end
    if tags and (tagLeft or tagRight) and (right or left ~= " ") then -- (not a spacer)
        tags[tooltip:NumLines()] = { left = tagLeft, right = right and right ~= "" and tagRight or nil }
    end
end

-- Puts the tooltip's lines from line `first` on in the font of its body text
-- (line 2): GameTooltipText, or a UI addon's own. A tooltip reuses its text
-- lines from item to item, and a font set on a line stays: EllesmereUI sets
-- its smaller font on the lines a tooltip has when it shows, so the block
-- would change size partway down. Line 2's font object (Tip.UseFont, below);
-- a file only where SetFontObject can't undo one already set (EllesmereUI
-- before 9.9.1). (UI.lua calls it for the lines it adds under the block too.)
-- The spacer lines' font size (ShowBoxes), and whether a font size is it.
local SPACER = 6
local function IsSpacerSize(size)
    return type(size) == "number" and not (issecretvalue and issecretvalue(size)) and math.abs(size - SPACER) <= 0.5
end

-- Fonts go on the tooltip's lines as font OBJECTS, not as a file (SetFont):
-- the game's tooltip fonts are font families, a file per script (Latin,
-- Cyrillic, Chinese, Korean), and GetFont names only the client's own (on an
-- English client the Latin FRIZQT__, no Cyrillic at all). A line given that
-- file draws every other script as squares, and keeps it until a reload, on
-- every tooltip after (user, 12-18, from Discord: UALL's Ukrainian tooltips
-- in squares once the window had shown its tooltips, which font from line 2).
-- A file only on a line that has one of its own already (another addon's
-- SetFont): its other scripts are gone anyway.

-- Whether line `fs` draws in `obj`'s font, not a file set on it (a secret
-- value can't be compared: taken as yes).
function Tip.SameFont(fs, obj)
    local p1, s1, f1 = fs:GetFont()
    local p2, s2, f2 = obj:GetFont()
    -- (each by itself: no table on every line of every fill, and none
    -- skipped after a nil, as ipairs over them did)
    local secret = issecretvalue
    if secret and (secret(p1) or secret(s1) or secret(f1) or secret(p2) or secret(s2) or secret(f2)) then
        return true
    end
    return p1 == p2 and type(s1) == "number" and type(s2) == "number" and math.abs(s1 - s2) < 0.5
        and (f1 or "") == (f2 or "")
end

-- Puts font object `obj` on line `fs`; on a line with a file of its own,
-- which SetFontObject doesn't take off, file `path` at `size` instead.
function Tip.UseFont(fs, obj, path, size, flags)
    if obj then
        fs:SetFontObject(obj)
        if Tip.SameFont(fs, obj) then return end
    end
    if path and size then fs:SetFont(path, size, flags or "") end
end

-- The spacer lines' font: GameTooltipText's file at SPACER (a spacer is a
-- space: no other script to lose). Made the first time.
function Tip.SpacerObject()
    if not Tip.spacerObject and CreateFont then
        local path, _, flags
        if GameTooltipText then path, _, flags = GameTooltipText:GetFont() end
        local font = CreateFont("ForeverLevelingBiSTooltipSpacer")
        font:SetFont(path or "Fonts\\FRIZQT__.TTF", SPACER, flags or "")
        Tip.spacerObject = font
    end
    return Tip.spacerObject
end

-- Puts line `fs` in the spacers' font (its object; on a line with a file of
-- its own, that file at SPACER).
function Tip.ToSpacer(fs)
    local obj = Tip.SpacerObject()
    if obj then
        fs:SetFontObject(obj)
        if IsSpacerSize(select(2, fs:GetFont())) then return end
    end
    local path, _, flags = fs:GetFont()
    if path then fs:SetFont(path, SPACER, flags or "") end
end

-- The font of the tooltip's body text: line 2's when the block starts under
-- it (`first` > 2), else GameTooltipText's. Never the spacers' size: a line 2
-- left in it (Heal) would put the whole block in it. Its file, size and
-- flags, and its font object (nil when line 2 has a file of its own: then
-- the file).
local function BodyFont(name, first)
    local body = first > 2 and _G[name .. "TextLeft2"]
    local path, size, flags, obj
    if body then
        path, size, flags = body:GetFont()
        obj = body.GetFontObject and body:GetFontObject()
        if type(obj) ~= "table" or obj == Tip.spacerObject or not Tip.SameFont(body, obj) then obj = nil end
    end
    if (not path or IsSpacerSize(size)) and GameTooltipText then
        path, size, flags = GameTooltipText:GetFont()
        obj = GameTooltipText
    end
    return path, size, flags, obj
end

function Tip.NormalFont(tooltip, first)
    local name = tooltip.GetName and tooltip:GetName()
    if not name then return end
    local path, size, flags, obj = BodyFont(name, first)
    if not (path or obj) then return end
    for n = first, tooltip:NumLines() do
        local left, right = _G[name .. "TextLeft" .. n], _G[name .. "TextRight" .. n]
        if left then Tip.UseFont(left, obj, path, size, flags) end
        if right then Tip.UseFont(right, obj, path, size, flags) end
    end
end

-- Every spec gets a row of the same shape, so the columns line up: a bar at
-- the left edge for how close the item comes to the best you can get for the
-- slot (in My gear's colors; full and orange, with a star after the name, for
-- the best in slot; empty when that doesn't apply), the spec's icon and name,
-- and on the right its score (or why it isn't for the spec). The boxes' other
-- text starts in one column, under the spec names (INDENT is as wide as the
-- bar), so it reads as one piece: the main spec's lines, Can't equip. Those
-- lines put their icon where the spec icon is and their text where the spec
-- name is; a line without an icon leaves the icon's place blank (ICON_SLOT,
-- the size of an icon in text and its space). The upgrade arrow is drawn
-- over the gain line's ICON_SLOT (ShowUpgrade). The gap after the bar is a
-- blank of fixed width, not spaces (their width depends on the font).
-- With the Bars part off (the Tooltip editor), no bars and no INDENT: the
-- rows start with the spec's icon, the other lines under it (Draw).
local GAP_WIDTH = 7
local GAP = "|T" .. MEDIA .. "Blank:1:" .. GAP_WIDTH .. "|t"
local BAR_INDENT = "|T" .. MEDIA .. "Blank:1:" .. BAR_WIDTH .. "|t" .. GAP
local INDENT = BAR_INDENT
local ICON_BLANK = "|T" .. MEDIA .. "Blank:0|t" -- as big as an icon in text
local ICON_SLOT = ICON_BLANK .. " "
-- The header (logo and title) starts at the left edge, over the bars.
local LOGO_SIZE = 14
local HEADER = "|T" .. MEDIA .. "Icon:" .. LOGO_SIZE .. ":" .. LOGO_SIZE .. "|t" .. GAP

---------------------------------------------------------------- source

-- Where another player's item comes from, on the gear of someone you
-- inspect (user, 11-30), in a box of its own under the specs' (Draw):
--
--   +----------------------------------------------------------+
--   | [#] Ironspine                Scarlet Monastery: Graveyard |
--   +----------------------------------------------------------+
--
-- A square in the source's color (the lists' sections': ns.SOURCE_COLOR),
-- who or what on the left and where on the right: a boss and its dungeon,
-- a quest (gold, with its level) and its zone, a profession and the skill, a
-- BoE's mob (or World drop) and its place, a vendor and their zone. A vendor
-- with a reputation or a price gets them on a second line, the standing red
-- while you don't have it (as the lists'). One source, the data's first:
-- more are a grey "+3" after it. An item the data lacks gets no box.
-- The Tooltip editor's Source on inspect turns it off (ns.db.tooltipSource =
-- false); Source on all items (ns.db.tooltipSourceAll = true) shows it on
-- every item's tooltip, yours too (your bags, links, rewards), of the
-- sources on your side, and on inspected gear whatever the other says.
-- The window's own item tooltips have the same box, always, with a line for
-- every source the row has (UI.lua ShowItemTooltip, Tip.SourceLines), and
-- under a crafted one how its pattern is learned.
local SQUARE = 8
local SQUARE_SLOT = "|T" .. MEDIA .. "Blank:1:" .. SQUARE .. "|t" .. GAP -- a second line starts under the first's text

local function Square(c)
    return string.format("|TInterface\\Buttons\\WHITE8X8:%d:%d:0:0:8:8:0:8:0:8:%d:%d:%d|t", SQUARE, SQUARE,
        math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

local function SourceOn()
    if forced == "source" or forced == "sourceAll" then return true end
    return ns.db ~= nil and ns.db.tooltipSource ~= false
end

-- The other player whose worn item the tooltip shows: a unit, for a tooltip
-- filled from an equipped slot of a unit that isn't you (the Inspect
-- frame's slots, and any addon's that fills it the same way), else true for
-- one of the Inspect frame's own filled another way. Nil for your own gear,
-- a bag's, a link.
local function Inspected(tooltip)
    local info = tooltip.GetPrimaryTooltipInfo and tooltip:GetPrimaryTooltipInfo()
    local args = info and type(info.getterArgs) == "table" and info.getterArgs
    if args and Plain(info.getterName) == "GetInventoryItem" then
        local unit = Plain(args[1])
        if type(unit) ~= "string" or unit == "player" then return nil end
        if UnitIsUnit and Plain(UnitIsUnit(unit, "player")) ~= false then return nil end
        return unit
    end
    local inspect = rawget(_G, "InspectFrame")
    local owner = inspect and tooltip.GetOwner and tooltip:GetOwner()
    while owner do
        if owner == inspect then return true end
        owner = owner.GetParent and owner:GetParent()
    end
    return nil
end

-- Source `s` as the box's lines, each { left, right }; `more`: how many
-- sources the item has besides it.
local function SourceLines(s, more, yours)
    local left, right, under, cost
    if s.type == "quest" then
        left = Color(GOLD, ns.QuestName(s.id, s.name)) .. (s.level and Color(GREY, " [" .. s.level .. "]") or "")
        right = ns.ZoneName(s.zoneId)
    elseif s.type == "drop" then
        left, right = ns.NpcName(s.npcId, s.npc), ns.PlaceName(s.zoneId, s.zone)
    elseif s.type == "crafted" then
        -- The skill after it, as a quest's level (on the right it read as a
        -- score): grey, or with `yours` (your skill) green when it is enough,
        -- else red. On the right, how its pattern is learned (UI.CraftHow).
        local c = yours and (yours >= (s.skill or 0) and GREEN or RED) or GREY
        left = L[s.profession] and (L[s.profession] .. (s.skill and Color(c, " [" .. s.skill .. "]") or ""))
        -- (s.how: an enchanter's enchant says its own, EnchantsView.lua's SourceBox)
        right = s.how or (ns.UI and ns.UI.CraftHow and ns.UI.CraftHow(s))
    elseif s.type == "boe" then
        left = (s.npcId or s.dungeon) and ns.NpcName(s.npcId, s.npc) or L["World drop"]
        right = s.zone and ns.PlaceName(s.zoneId, s.zone) or ns.ZoneName(s.zoneId)
    elseif s.type == "vendor" or s.type == "pvp" then
        left, right = ns.NpcName(s.npcId, s.npc), ns.ZoneName(s.zoneId)
        local standing, reached = ns.VendorStanding(s)
        if standing then
            -- (the standing alone when neither the game nor the data names the faction: ns.DescribeSource)
            local faction = ns.FactionName(s.repFaction)
            under = Color(reached and LIGHT or RED, standing)
            local known = faction ~= string.format(L["faction %d"], s.repFaction)
            if not left then -- (who sells it isn't known yet: the reputation in its place)
                left, right, under = known and faction or L["Vendor"], under, nil
            elseif known then
                under = Color(GREY, faction) .. " " .. under
            end
        end
        local rank, ranked = ns.VendorRank(s)
        if rank then
            rank = Color(ranked == false and RED or LIGHT, rank)
            under = under and (under .. " " .. rank) or rank
        end
        cost = ns.VendorCost(s)
    end
    if not left then left, right = right, nil end -- (a drop the data names no mob for)
    if not left then return nil end
    if more > 0 then left = left .. Color(GREY, " +" .. more) end
    local lines = { { Square(ns.SOURCE_COLOR[ns.SourceKind(s)] or ns.SOURCE_COLOR.all) .. GAP .. left, Color(GREY, right or "") } }
    -- (the price on the left, the standing on the right: a right-aligned line
    -- with an icon in it is drawn a few pixels wider than the game measures
    -- it, so a price there stuck out past the zone above it; user, 11-30)
    if under or cost then lines[2] = { SQUARE_SLOT .. (cost or ""), under or "" } end
    -- (not sold as such: the item that raises the one you have to it, The
    -- Watchers' signets)
    local upgrade = ns.UpgradeItem(s)
    if upgrade then lines[#lines + 1] = { SQUARE_SLOT .. Color(LIGHT, string.format(L["Upgrade: %s"], upgrade)), "" } end
    return lines
end

-- Source `s` as the box's lines for the window's own tooltips, which have
-- every source of the row's; nil for one with nothing to name. `rows`: more
-- lines under it, each { left, right } in the same two columns, the left in
-- light grey under the first line's text, the right in grey, or as it is
-- when the row says `cost` (how a crafted item's pattern is learned:
-- UI.CraftRows). `yours`: your skill in its profession, its required skill
-- green when it is enough, else red (the Crafting patterns tab's).
local function AddRows(lines, rows)
    for _, row in ipairs(rows or {}) do
        -- (a price, `cost`: on the left as it is, icons and all; SourceLines says why)
        lines[#lines + 1] = { SQUARE_SLOT .. (row.cost and row[1] or Color(LIGHT, row[1])), Color(GREY, row[2] or "") }
    end
    return lines
end

-- (Compact, as the block: each source's first line alone; Shift held shows
-- the rest, the standing and price, where a recipe comes from; user, 11-30)
local Compact -- (Settings' Compact: below)
function Tip.SourceLines(s, rows, yours)
    local lines = SourceLines(s, 0, yours)
    if lines and Compact() then return { lines[1] } end
    return lines and AddRows(lines, rows)
end

-- Adds the lines of a source box (SourceLines').
local function SourceRows(tooltip, sources)
    for _, line in ipairs(sources) do Line(tooltip, line[1], line[2]) end
end

-- The source box's lines for item `id` on `tooltip`, nil when it gets none:
-- not another player's item (unless All items is on), Source off, or an item
-- without a source in the data. Of the sources on that player's side
-- (ns.SourcesOf; yours when the game doesn't say theirs, or it's not theirs).
local SourceBoxOf
-- (Two parts, each its own (the Tooltip editor, 12-13): Source on inspect,
-- the gear of a player you inspect; Source on all items, every item's,
-- inspected gear too.)
local function SourceBox(tooltip, id)
    local all = ns.db.tooltipSourceAll == true
    local unit = Inspected(tooltip)
    if unit then
        if not (all or SourceOn()) then return nil end
    elseif all then
        unit = "player"
    else
        return nil
    end
    return SourceBoxOf(id, unit)
end

-- (`unit`: the player whose side's sources count; true, the Inspect frame's)
function SourceBoxOf(id, unit)
    local item = ns.Items[id]
    if not item then return nil end
    local faction = Plain(UnitFactionGroup and UnitFactionGroup(unit == true and "player" or unit))
    if faction ~= "Alliance" and faction ~= "Horde" then faction = UnitFactionGroup and UnitFactionGroup("player") end
    local sources = ns.SourcesOf(item, Plain(faction))
    local lines = sources[1] and SourceLines(sources[1], #sources - 1)
    if not lines then return nil end
    if Compact() then return { lines[1] } end
    -- A crafted one: where its recipe comes from too, as the window's
    -- tooltips have it (UI.CraftRows; user, 11-30), the Waylaid Supplies
    -- vendor of that player's side.
    local s = sources[1]
    if s.type == "crafted" and ns.UI and ns.UI.CraftRows then
        local p = setmetatable({ faction = Plain(faction) }, { __index = ns.GetPlayer() })
        AddRows(lines, ns.UI.CraftRows(s, p))
    end
    return lines
end

---------------------------------------------------------------- parts

-- The parts of the block the Tooltip editor (TooltipEditor.lua; user, 12-12,
-- from adammcd's request "choose which parts show") turns on and off, all
-- on by default, saved for all characters as ns.db.tooltipParts = { [part] =
-- false } for each one off:
--   title   the "Forever Leveling BiS" line
--   score   each spec's score
--   gain    the gain over the gear compared with; off, its Gain % and
--           Compared with go too
--   pct     the gain's share, "(+8%)"
--   vs      Compared with: what the gain on the lines under the main spec's
--           row replaces ("vs X"; a hand's line keeps its hand's name)
--   best    the standing: "86% of best", Best in slot
--   rank    its rank on the right, "#3 Wrist"
--   offs    the off specs' box, and in it (user 12-13: "off spec also gets a
--           detailed settings like able to add ranking"), each off spec's
--   offScore  score on its row
--   offGain   gain over the gear it is compared with
--   offPct    the gain's share of what it replaces (off by default)
--   offVs     the gain on a line of its own under the row, with what it
--             replaces on the right (off by default)
--   offBest   its standing under the row, "86% of best" (off by default)
--   offRank   its rank, "#3 Wrist" (off by default)
--   bars    the bars before the spec names
--   specIcon  the spec's icon on its row (user 12-21: "show/hide ... spec
--           icon or spec name"); the Alts box's rows' too
--   specName  the spec's name on its row (what tells two lines of one spec
--           apart, " · Two-Hand", stays); one of the two is always on (Draw)
--   boxes   the boxes and the warm band behind the block
--   glow    the upgrade's green box and moving arrow (off: a still arrow)
--   wish    the wish list line under the block
--   compare Currently Equipped: the block on the game's comparison tooltips
--           beside the item hovered (Tip.IsComparison; user 12-18, for
--           players who find it noisy or have another addon's there)
--   shift   Shift held shows the whole block (the parts of SHIFTED)
--   alt     Alt held shows what the main spec's score is made of (PARTS.Breakdown)
--   fold    Fold to one row (off by default): the compact block, each spec
--           its row alone, the gain (and score) on its right, no title or
--           standing, the source box its first line; Shift held unfolds it
--           (with Shift shows all on). User 12-13: the presets differ by it
--           alone ("that's the difference between compact default and full
--           default"); before, Compared with off folded it.
--           The folded rows have parts of their own (the editor's Folded
--           rows; user 12-21: "I don't want to show ranking in folded but I
--           do for expanded"), every spec's row alike:
--   foldScore  the score on the row
--   foldGain   the gain over the gear compared with
--   foldPct    the gain's share
--   foldRank   the rank, "#3" (off by default)
--   foldOffs   the off specs' rows
--           so the Main spec and Off specs parts are the unfolded block's
--           alone, and Shift held unfolds it as they have it (not all on, as
--           Shift does with Fold off: the parts of SHIFTED). A fold saved
--           before 12-21 took its rows' numbers from those parts: MoveFold.
-- and four kept under the keys their switches had in Settings before the
-- editor (OWN): Level 60 (tooltip60), Higher-level gear (tooltipLater),
-- Source on inspect (tooltipSource) and Source on all items (tooltipSourceAll).
-- The presets set the parts of SHAPE (Tip.PRESETS): Full, all on but Fold;
-- Compact, Full folded: the old Compact switch's block (an ns.db.tooltipCompact = true saved
-- before the editor becomes it: Migrate). (Minimal, the main spec's row
-- alone, went 12-13, user: "i don't like minimal".)
-- The parts count only while Item tooltips are on (ns.db.tooltip): with
-- them off, the window's own tooltips (which keep the block) show it whole.
-- The Alts box's (user 12-13) are parts too: its rows' Score and Gain %, in
-- SHAPE as the off specs' are (the presets set them); its Show ("alts", off
-- by default, user: "by default alt are off right?" then "Whole box off";
-- nor does Shift show it), Level (the chip before each name, on by default; user: "we should be able
-- to turn it on/off"), Higher-level gear (rows for the characters too low
-- for it yet, on by default; user: "always show", then "I would still like
-- the high level gear for alt be configurable") and Upgrades only (rows only
-- where it is an upgrade) are not, so a preset keeps them as they are; and a part per character,
-- "char:" .. its key (on unless left out: Alts.lua's ns.db.tooltipAltsOff).
local SHAPE = { "title", "score", "gain", "pct", "vs", "best", "rank", "offs",
    "offScore", "offGain", "offPct", "offVs", "offBest", "offRank", "altScore", "altPct",
    "bars", "specIcon", "specName", "boxes", "glow", "fold", "foldScore", "foldGain", "foldPct", "foldRank",
    "foldOffs" }
Tip.SHAPE = SHAPE
-- (the parts off until turned on: saved as true when on, nil when off)
local DEFAULT_OFF = { offPct = true, offVs = true, offBest = true, offRank = true, alts = true,
    altUp = true, fold = true, foldRank = true } -- (the alts' Gain % on: user 12-13)
-- (Compact: Full, folded)
local COMPACT = { fold = true }
Tip.PRESETS = {
    { key = "full", parts = {} },
    { key = "compact", parts = COMPACT },
}
-- Whether part `k` is on in preset `preset` (a part it doesn't name: its default).
local function PresetOn(preset, k)
    local v = preset.parts[k]
    if v == nil then return not DEFAULT_OFF[k] end
    return v
end
local OWN = { sixty = { "tooltip60", true }, later = { "tooltipLater", true }, source = { "tooltipSource", false },
    sourceAll = { "tooltipSourceAll", true } } -- (the key, and true: off by default, = true when on)
local SHIFTED = { title = true, score = true, gain = true, pct = true, vs = true, best = true, rank = true, offs = true,
    offScore = true, offGain = true, altScore = true } -- (Full's: Shift shows the full block)
-- (the parts that show only with the Alts box)
local ALT_PARTS = { altScore = true, altPct = true, altLevel = true, altLater = true, altUp = true }
-- A character's part ("char:Mira Vale-Realm"): its key; nil for any other part.
local function CharPart(key)
    return type(key) == "string" and key:sub(1, 5) == "char:" and key:sub(6) or nil
end
Tip.CharPart = CharPart
-- A name form's part ("altName:initials", the Alts box's names: Alts.lua
-- A.NameForm): its form; nil for any other part. One of them is on.
local function NamePart(key)
    return type(key) == "string" and key:sub(1, 8) == "altName:" and key:sub(9) or nil
end
Tip.NamePart = NamePart

local function Migrate()
    ns.db.tooltipCompact = nil
    local parts = ns.db.tooltipParts or {}
    for k, v in pairs(COMPACT) do parts[k] = v end
    ns.db.tooltipParts = parts
end

-- A fold saved before 12-21, when the folded rows' numbers were the Main spec
-- and Off specs parts' and Shift held showed all: its rows' parts become what
-- those were (the main spec's: the rows are alike now), and with Shift shows
-- all on, the parts Shift showed are on again (Shift unfolds the block as
-- they have it now), so neither view changes. Once (ns.db.tooltipFoldMoved).
function Tip.MoveFold()
    local db = ns.db
    db.tooltipFoldMoved = true
    local parts = db.tooltipParts
    if not (parts and parts.fold) then return end
    local function On(k)
        local v = parts[k]
        if v == nil then return not DEFAULT_OFF[k] end
        return v
    end
    local rows = { foldScore = On("score"), foldGain = On("gain"), foldPct = On("pct"), foldOffs = On("offs") }
    if On("shift") then
        for k in pairs(SHIFTED) do
            if k ~= "altScore" then parts[k] = nil end -- (on: their default; the Alts box's as they are)
        end
    end
    for k, v in pairs(rows) do
        if v == not DEFAULT_OFF[k] then parts[k] = nil else parts[k] = v end
    end
    db.tooltipParts = next(parts) and parts or nil
end

-- Whether part `key` is on, as saved.
function Tip.PartOn(key)
    local db = ns.db
    if not db then return true end
    local char = CharPart(key)
    if char then return not ns.Alts.Off(char) end
    local form = NamePart(key)
    if form then return ns.Alts.NameForm() == form end
    local look = Tip.LookPart(key)
    if look then return Tip.LookKey() == look end
    -- (the BiS for box's parts: its own settings, every character's, BisFor.lua)
    local bis = ns.BisFor and ns.BisFor.Part(key)
    if bis then return ns.BisFor.Get(bis) == true end
    local own = OWN[key]
    if own then
        if own[2] then return db[own[1]] == true end
        return db[own[1]] ~= false
    end
    if db.tooltipCompact then Migrate() end
    if not db.tooltipFoldMoved then Tip.MoveFold() end
    local v = db.tooltipParts and db.tooltipParts[key]
    if v == nil then return not DEFAULT_OFF[key] end
    return v
end

-- Turns part `key` on or off (saved; nothing else is redrawn: the caller does).
function Tip.SetPart(key, on)
    local char = CharPart(key)
    if char then return ns.Alts.SetOff(char, not on) end
    local form = NamePart(key)
    if form then -- (picked, not turned off: another one's pick turns it off)
        if on then ns.Alts.SetNameForm(form) end
        return
    end
    local bis = ns.BisFor and ns.BisFor.Part(key)
    if bis then return ns.BisFor.Set(bis, on and true or false) end
    local look = Tip.LookPart(key)
    if look then -- (picked, as a name form)
        if on then ns.db.tooltipLook = look end
        return
    end
    local own = OWN[key]
    local off = nil -- (saved as false when off, nil when on)
    if not on then off = false end
    if own then
        if own[2] then ns.db[own[1]] = on and true or nil else ns.db[own[1]] = off end
        return
    end
    if ns.db.tooltipCompact then Migrate() end
    if not ns.db.tooltipFoldMoved then Tip.MoveFold() end
    local parts = ns.db.tooltipParts or {}
    if (on and true or false) == not DEFAULT_OFF[key] then
        parts[key] = nil -- (its default)
    else
        parts[key] = on and true or false
    end
    ns.db.tooltipParts = next(parts) and parts or nil
end

-- Sets the parts of SHAPE as preset `key` has them (the others stay).
function Tip.SetPreset(key)
    for _, preset in ipairs(Tip.PRESETS) do
        if preset.key == key then
            for _, k in ipairs(SHAPE) do Tip.SetPart(k, PresetOn(preset, k)) end
        end
    end
end

-- The preset the parts of SHAPE are as, nil for none (Custom).
function Tip.Preset()
    for _, preset in ipairs(Tip.PRESETS) do
        local same = true
        for _, k in ipairs(SHAPE) do
            if Tip.PartOn(k) ~= PresetOn(preset, k) then same = false break end
        end
        if same then return preset.key end
    end
end

-- The block's themes, as the editor lists them: "plain" (Default: the look
-- every window theme had) and the window themes' own (Tip.SKINS; the Modern
-- window theme has none). The one picked is saved (ns.db.tooltipLook; a look
-- since taken out, "modern" or "infinity", reads as none); until one is, it
-- is the window theme's own, Default in a window theme that has none.
Tip.LOOKS = { "plain", "classic", "forever", "elwynn" }
function Tip.LookKey()
    local saved = ns.db and ns.db.tooltipLook
    for _, key in ipairs(Tip.LOOKS) do
        if saved == key then return key end
    end
    local T = ns.Theme
    local theme = T and T.Theme and T.Theme()
    return Tip.SKINS[theme] and theme or "plain"
end

-- The look the block is drawn in (a key of Tip.SKINS), or nil for the default one.
function Tip.Look()
    local key = Tip.LookKey()
    return key ~= "plain" and key or nil
end

-- A theme's part ("look:forever", the editor's Theme chips): its key; nil
-- for any other part. One of them is on.
function Tip.LookPart(key)
    return type(key) == "string" and key:sub(1, 5) == "look:" and key:sub(6) or nil
end

-- Every part back to its default (the editor's Reset; Settings' Reset to defaults).
function Tip.ResetParts()
    ns.db.tooltipParts, ns.db.tooltipCompact, ns.db.tooltipAltsOff, ns.db.tooltipAltName = nil, nil, nil, nil
    ns.db.tooltipLook = nil
    for _, own in pairs(OWN) do ns.db[own[1]] = nil end
    if ns.BisFor then ns.BisFor.Reset() end
end

-- Whether Shift shows the whole block now: held (not while typing: a capital
-- letter in chat), or the editor's Shift button down (Tip.shiftPreview).
local function ShiftHeld()
    if Tip.shiftPreview then return true end
    if not (IsShiftKeyDown and IsShiftKeyDown()) then return false end
    return not (GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus())
end

-- Whether part `key` of SHAPE (or "wish") shows now: on (Gain % and
-- Compared with only while Gain shows), or Shift held (with Fold off: folded,
-- Shift unfolds the block as its parts have it, Compact), or the preview's
-- `forced` one.
local function Shown(key)
    if forced == key or caseForced == key then return true end
    if ns.db == nil or ns.db.tooltip == false then -- (the default Full block: the window's lists still show one)
        if ALT_PARTS[key] or CharPart(key) then return false end
        return not DEFAULT_OFF[key]
    end
    if SHIFTED[key] and Tip.PartOn("shift") and ShiftHeld() and not Tip.PartOn("fold") then return true end
    if not Tip.PartOn(key) then return false end
    if key == "pct" or key == "vs" then return Shown("gain") end
    if key == "offPct" or key == "offVs" then return Shown("offGain") end
    if key == "foldPct" then return Shown("foldGain") end
    if ALT_PARTS[key] or CharPart(key) then return Shown("alts") end
    return true
end
Tip.Shown = Shown

-- Whether a Shift press changes the block: Shift shows all and a part it
-- shows is off (Refill).
local function ShiftMatters()
    if not (ns.db and ns.db.tooltip ~= false and Tip.PartOn("shift")) then return false end
    if Tip.PartOn("fold") then return true end
    for key in pairs(SHIFTED) do
        if not Tip.PartOn(key) then return true end
    end
    return false
end

-- Whether Alt shows what the score is made of now (user, 12-13: "alt hotkey
-- for showing stat weight breakdowns"): the part on and Alt held (not while
-- typing: AltGr is Alt too), or the editor's Alt button down (Tip.altPreview),
-- or the editor's preview showing the part while its chip is hovered.
-- (the Alt view's helpers in one table, PARTS: Tooltip.lua's main chunk is near Lua's 200 locals)
local PARTS = { dps = { dps = true, ohDps = true, rangedDps = true } }
function PARTS.AltOn()
    if forced == "alt" then return true end
    if not Tip.PartOn("alt") then return false end
    if Tip.altPreview then return true end
    if not (IsAltKeyDown and IsAltKeyDown()) then return false end
    return not (GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus())
end

-- The parts of the block being drawn (Draw), for its helpers below.
local show = {}

-- (Best in slot: where the picks were made as one set, WholeSet.lua, one of
-- them, r.pick; else ranked in the slot's top places. The rank and the share
-- of the best stay the item's own.)
local function IsBest(r)
    if r.unlock or r.lighter then return false end
    if r.pick ~= nil then return r.pick end
    return r.rank ~= nil and r.rank <= r.slots
end

local function RowBar(r)
    if IsBest(r) then return Bar(1, BIS) end
    if r.ratio and not r.unlock and not r.lighter then return Bar(r.ratio, TierColor(r.ratio)) end
    return Bar(0, TRACK)
end

-- (the block being drawn has a bonus against the picked enemy type: Draw sets it
-- from its main's `mark`, and every row's score gets the type's icon, Target.lua;
-- and one in the picked place or time of day: `biome`, its icon, Biome.lua; `marked`
-- is the type's key, the Alts box's rows each their character's own: AltRows)
local marked, biomeMarked = nil, nil

-- A row's label as the Spec icon and Spec name parts show it, and the icon
-- in it (nil: none). `who`: a spec line of the block (main, an off spec's,
-- the Level 60 box's), its label's pieces (LineLabels': icon, name, the grey
-- `more`; `own`: a name that isn't the spec's, the Alts box's characters',
-- always shown), else its label as it is; `after`: grey text after it, "Level 60" or a hand's name.
function Tip.RowLabel(who, after)
    local pc = who.pieces
    if not pc then return (who.label or "") .. (after and ("|cff999999 · " .. after .. "|r") or ""), nil end
    local icon = show.specIcon ~= false and pc.icon or nil
    local name = (pc.own or show.specName ~= false) and pc.name or nil
    local grey = pc.more
    if after then grey = grey and (grey .. " · " .. after) or after end
    local text = name or ""
    if grey then text = name and (name .. "|cff999999 · " .. grey .. "|r") or ("|cff999999" .. grey .. "|r") end
    if icon then text = text ~= "" and (icon .. " " .. text) or icon end
    return text, icon
end

-- A spec's row: its bar, `who`'s label (Tip.RowLabel, `after` its grey end)
-- and the star for the best in slot, `right` on the right.
local function SpecRow(tooltip, who, r, right, after)
    if marked and right and right ~= "" then right = ns.TargetMarkText(marked) .. right end
    if biomeMarked and right and right ~= "" then right = ns.BiomeMarkText(biomeMarked) .. right end
    local lead = show.bars == false and "" or (RowBar(r) .. GAP)
    local label, icon = Tip.RowLabel(who, after)
    Line(tooltip, lead .. label .. (IsBest(r) and (" " .. Icon("TipStar", BIS)) or ""), right)
    -- (the preview's lines that start with a bar: the editor outlines them for the Bars part)
    if tags and show.bars ~= false then tags.bars[#tags.bars + 1] = tooltip:NumLines() end
    -- (and their labels, for the Spec icon and Spec name parts: what comes before the label, its icon)
    if tags then
        tags.labels[#tags.labels + 1] = { line = tooltip:NumLines(), lead = lead, icon = icon,
            own = who.pieces and who.pieces.own }
    end
    -- (and the block's own: the Classic look's borders go round them, Tip.Classic.Rims)
    if Tip.barLines and show.bars ~= false then Tip.barLines[#Tip.barLines + 1] = tooltip:NumLines() end
end

-- A folded row's rank (the Folded rows' Rank part), "#3" in grey: the rank of
-- the hand the row names when each hand has a list; nil where the unfolded
-- block has none (gear you can wear only later, the armor type off, not for
-- the spec) and for the best in slot (its star says it).
function Tip.FoldRank(r)
    if not show.foldRank or r.reason or r.unlock or r.lighter or r.cant or IsBest(r) then return nil end
    local o = r
    if r.options and r.options[2] and r.options[1].list and r.options[2].list then o = r.best or r.options[1] end
    return o.rank and Color(GREY, string.format("#%d", o.rank)) or nil
end

-- A bar as the rows' left text starts with (the editor measures it in a
-- line's font, to outline the bars alone).
function Tip.BarText()
    return Bar(1, BIS)
end

-- `a`, `b` or both with a gap between them; "" for neither.
local function Join(a, b)
    if a and a ~= "" and b and b ~= "" then return a .. GAP .. b end
    return (a and a ~= "" and a) or b or ""
end

-- A row's score on its right (`c`: its color, LIGHT for an off spec's), with
-- the Score part on; else nil.
local function ScoreText(r, c)
    if show.score == false or r.reason or not r.score then return nil end
    local text = string.format("%.1f", r.score)
    return c and Color(c, text) or text
end

-- The main spec's standing in words, under its row: the share of the best
-- (and on the right, the rank), Best in slot, or the level you can wear it from.
-- (`r` may be one hand's option of HandVerdict's, with its own rankLabel.)
local function StandingText(r)
    if r.unlock then return Color(ORANGE, string.format(L["Usable at level %d"], r.unlock)) end
    if r.lighter then return Color(GREY, ns.ArmorOffText(true)) end
    local label = r.rankLabel or r.label
    if IsBest(r) then
        -- (r.bestText: an enchant's, "Best enchant")
        return Color(BIS, r.bestText or L["Best in slot"]), r.rankLabel and Color(GREY, r.rankLabel)
    end
    if r.ratio then
        return Color(TierColor(r.ratio), string.format(L["%d%% of best"], math.floor(r.ratio * 100 + 1e-6))), -- (as UI.Tiers.Pct)
            r.rank and Color(GREY, string.format(L["#%d %s"], r.rank, label))
    end
end

-- A set bonus's own score (r.setGain, ns.SetChange): gold, red for a bonus it breaks.
local function SetGainText(gain)
    return Color(gain < 0 and RED or GOLD, string.format("%+.1f", gain))
end

-- A set line's icon place (the Total's arrow column): the picked enemy type's icon
-- (Target.lua) when a bonus that comes or goes (r.setMove, between its two piece
-- counts) has a part against that type, "+30 Attack Power against Undead"
-- (Data/TargetEffects.lua's sets); else blank.
local function SetSlot(r)
    local key, m = ns.Target(), r.setMove
    local sets = key and m and ns.TargetEffects and ns.TargetEffects.sets
    local lo, hi = m and math.min(m.from, m.to) or 0, m and math.max(m.from, m.to) or 0
    for _, row in ipairs(sets and sets[m.set.id] or {}) do
        local n = row.pieces or 1
        if n > lo and n <= hi and ns.TargetCounts(row.type, key) then
            return "|T" .. ns.TargetIcon(key) .. ":0:0:0:0:64:64:5:59:5:59|t " -- (as big as ICON_BLANK)
        end
    end
    -- (a leveling set's proc, worth more against the type or in the place picked)
    local place, time = ns.Biome()
    for _, row in ipairs(m and m.set.effects or {}) do
        if row.pieces > lo and row.pieces <= hi then
            if key and row.type and ns.TargetCounts(row.type, key) then
                return "|T" .. ns.TargetIcon(key) .. ":0:0:0:0:64:64:5:59:5:59|t "
            end
            for _, area in ipairs(row.area or {}) do
                if ns.BiomeShare(area, place, time) > 0 then return ns.BiomeMarkText(area) end
            end
        end
    end
    return ICON_SLOT
end

-- A gain with a set bonus in it (r.setGain) is told as a sum: the item against
-- what it replaces alone, in grey (`right`: "vs A Belt"), then the bonus it
-- completes or breaks; the caller's gain line under them is the whole, "Total":
--
--        +7.0                                vs A Belt
--       -20.0          Battlegear of Valor 3-piece bonus
--   [v] -13.0  (-9%)                             Total
--
-- Returns the right text and the base for that gain line (the share is the
-- whole's, as on the compact rows, so the item's line has none).
local function SetParts(tooltip, r, right, base)
    if not r.setGain then return right, base end
    Line(tooltip, INDENT .. ICON_SLOT .. Color(GREY, string.format("%+.1f", r.delta - r.setGain)), right)
    Line(tooltip, INDENT .. SetSlot(r) .. SetGainText(r.setGain), SetMoveText(r))
    return Color(GREY, L["Total"]), base
end

-- A line for option `o` (a hand, ring or trinket of r.options) in Draw's `layout`;
-- `lead`: the verdict's own, whose arrow (`upSlot`, Draw's UP_SLOT) moves
-- when it's an upgrade (an empty hand always is). `later`: gear you can wear
-- only later (LaterOn): its gains in blue, with still arrows, none the upgrade's.
local function OptionLine(tooltip, layout, upSlot, o, lead, later)
    local right, base = SetParts(tooltip, o, show.vs == false and (o.label and Color(LIGHT, o.label) or nil)
        or HandText(o), not o.empty and o.base or nil)
    if later then
        -- (`later` true: blue; or a color of its own, the Level 60 box's gold)
        local c = later == true and BLUE or later
        local gain = o.empty and (Icon("TipUp", c) .. " " .. Color(c, string.format("%+.1f", o.delta)))
            or GainText(o.delta, base, c)
        Line(tooltip, INDENT .. gain, right)
    elseif lead and (o.empty or o.delta >= UPGRADE) then
        local gain = o.empty and string.format("%+.1f", o.delta) or DeltaText(o.delta, base)
        Line(tooltip, INDENT .. upSlot .. Color(GREEN, gain), right)
        if show.glow ~= false then layout.upgrade = tooltip:NumLines() end
    elseif o.empty then
        Line(tooltip, INDENT .. Icon("TipUp", GREEN) .. " " .. Color(GREEN, string.format("%+.1f", o.delta)),
            right)
    else
        Line(tooltip, INDENT .. GainText(o.delta, base), right)
    end
end

-- Compact: what a spec's row says where the full block has its score: its gain
-- alone (the best of its hands or worn rings; with `share`, its share of what
-- it replaces too: every spec's row has it, the scores aren't shown), else why there is none: why it isn't for the spec, the
-- level it can be worn from, or that it is in the gear compared with
-- (`source`). With `upSlot` (the main spec's row), an upgrade's number comes
-- after it: its arrow's place. Then the hand to name after the spec (a
-- dual-wield line's, "Second copy"), and true for that upgrade.
-- With the Gain part off, no gain: only why there is none, or Equipped.
local function ShortText(r, source, share, upSlot)
    if r.reason then return Color(GREY, r.reason) end
    local base = share and not r.empty and (r.best or r).base or nil
    local hand = r.best and r.best.label or nil
    local noGain = show.gain == false
    if r.unlock then
        -- (Higher-level gear on: the level, then the gain in blue, no upgrade arrow)
        local lvl = Color(ORANGE, string.format(L["lvl %d"], r.unlock))
        if r.loading or not r.delta or noGain then return lvl end
        local gain = r.empty and (Icon("TipUp", BLUE) .. " " .. Color(BLUE, string.format("%+.1f", r.delta)))
            or GainText(r.delta, base, BLUE)
        return lvl .. GAP .. gain, hand
    end
    if r.worn then return Color(BLUE, HaveText(source)), r.wornLabel end
    if r.lighter then
        -- (Armor type: Class type: the gain in grey, no upgrade arrow; the main spec's row names why)
        local why = upSlot and Color(GREY, ns.ArmorOffText(true)) or nil
        if r.loading or not r.delta or noGain then return why or "" end
        local gain = r.empty and (Icon("TipUp", GREY) .. " " .. Color(GREY, string.format("%+.1f", r.delta)))
            or GainText(r.delta, base, GREY)
        return why and (why .. GAP .. gain) or gain, hand
    end
    if r.loading or not r.delta or noGain then return "" end
    if upSlot and (r.empty or r.delta >= UPGRADE) then
        return upSlot .. Color(GREEN, DeltaText(r.delta, base)), hand, true
    end
    return GainText(r.delta, base), hand
end

-- Verdict `r`'s standing lines under its gain: one, or one per hand when a
-- one-hander has a list for each. The share of the best with the "% of best"
-- part on, the rank with Rank on; the level it can be worn from (or the
-- armor type off) whatever they say, but not on the compact block (`compact`),
-- whose row says it.
local function Standings(tooltip, r, compact)
    if compact then return end -- (folded: the row alone)
    local perHand = r.options and r.options[2] and r.options[1].list and r.options[2].list
    Tag("best", "rank")
    for i = 1, perHand and #r.options or 1 do
        local standing, rank = StandingText(perHand and r.options[i] or r)
        if r.unlock or r.lighter then
            -- (the level it can be worn from, the armor type: whatever the parts say)
        else
            if show.best == false then standing = nil end
            if show.rank == false then rank = nil end
        end
        if standing or rank then Line(tooltip, INDENT .. ICON_SLOT .. (standing or ""), rank) end
    end
end

-- The Level 60 box (Settings: Level 60 under Item tooltips; Lines' main.sixty):
-- the main spec at level 60, its gain over the same gear in gold with still
-- arrows (no upgrade box: you can't use it at 60 yet), and where it stands
-- in the slot's level 60 list:
--
--   | [bar]  [icon] Fury · Level 60                        31.4 |
--   |        [up]   +12.0  (+62%)        vs Bloodspattered Wristbands |
--   |               94% of best                       #2 Wrist |
--
-- Compact: its row, the gain (and the score, and the rank, with the Folded
-- rows' Score and Rank on) on the right.
local function SixtyRows(tooltip, six, compact)
    local r = six.r
    local level = string.format(L["Level %d"], ns.MAX_LEVEL)
    Tag("sixty", "sixty")
    if compact then
        local right
        if r.worn then
            right = Color(BLUE, HaveText(six.source))
        elseif r.delta and not r.loading and show.gain ~= false then
            right = GainText(r.delta, show.pct ~= false and not r.empty and (r.best or r).base or nil, GOLD)
        end
        SpecRow(tooltip, six, r, Join(Join(right, ScoreText(r)), Tip.FoldRank(r)), level)
        Standings(tooltip, r, true)
        return
    end
    SpecRow(tooltip, six, r, ScoreText(r) or "", level)
    Tag("gain", "vs")
    if r.worn then
        Line(tooltip, INDENT .. CHECK .. " " .. Color(BLUE, HaveText(six.source)),
            r.wornLabel and Color(LIGHT, r.wornLabel))
    elseif show.gain == false then
        -- (Gain off: no gain lines)
    elseif r.options then
        if not r.loading then
            for _, o in ipairs(r.options) do
                OptionLine(tooltip, nil, nil, o, false, GOLD)
            end
        end
    elseif r.delta and not r.loading then
        local right, base = SetParts(tooltip, r,
            r.empty and Color(GREY, L["Fills an empty slot"]) or (show.vs ~= false and VsText(r) or nil),
            not r.empty and r.base or nil)
        if r.empty then
            Line(tooltip, INDENT .. Icon("TipUp", GOLD) .. " " .. Color(GOLD, string.format("%+.1f", r.delta)), right)
        else
            Line(tooltip, INDENT .. GainText(r.delta, base, GOLD), right)
        end
    end
    Standings(tooltip, r)
end

-- The Alt view (user, 12-13: "how much each stat contributes to total score,
-- including procs"; the editor's Alt shows stats): with Alt held, the block is
-- the main spec's row with its score, and under it what that score is made
-- of, the largest first, each with a bar for its share of the whole:
--
--   | [bar]  [icon] Fury                                   84.2 |
--   | [bar]         +12 Strength                           30.0 |
--   | [bar]         +1% crit                               22.1 |
--   | [bar]         41.2 Weapon DPS                        14.4 |
--   | [bar]         Effect                                  5.7 |
--
-- The item's stats, its weapon's DPS and speed, its effect (a proc, an on-use
-- or equip spell: Data/ItemEffects.lua), its bonus against the picked enemy
-- type (its icon), a bonus up only in some area or at a time of day (the
-- biome's icon, "+21 Spell power (Snowy)": only with that place or time
-- picked), its hit where that counts against
-- caps: the scorer's parts (ns.SlotScorer's third result), in the gear the
-- spec is compared with. Nothing else shows: no gain, standing, off specs,
-- Level 60 or source. The parts that add nothing are left out, one that takes
-- score away (a weapon slower or faster than the spec likes) is red.
-- (the stats' names in PARTS, made on first use: pct, speed, label by stat key; dps, the
-- weapon DPS keys)
function PARTS.Text(part)
    if not PARTS.label then
        PARTS.pct, PARTS.speed, PARTS.label = {}, {}, {}
        for _, st in ipairs(ns.WeightStats) do PARTS.label[st.key] = st.label end
        for _, st in ipairs(ns.PctStats) do PARTS.pct[st.key] = st end
        for _, st in ipairs(ns.SpeedStats) do PARTS.speed[st.key] = st end
    end
    local PART_PCT, PART_SPEED, PART_LABEL, PART_DPS = PARTS.pct, PARTS.speed, PARTS.label, PARTS.dps
    local kind = part.kind
    if kind == "effect" then return L["Effect"] end
    if kind == "target" then return string.format(L["vs %s"], ns.TargetName(ns.Target())) end
    if kind == "area" then
        -- "+21 Spell power (Snowy)"; an effect doubled there, "Effect (Volcanic)"
        local where = ns.BiomeName(part.area)
        if part.times then return string.format(L["%s (%s)"], L["Effect"], where) end
        local stat, value = next(part.stats or {})
        if stat and next(part.stats, stat) == nil then
            return string.format(L["%s (%s)"], PARTS.Text({ stat = stat, value = value }), where)
        end
        return where
    end
    if kind == "weaponType" then return ns.WeaponTypeLabel(part.subclass) end
    if kind == "hit" then return ns.PctLabel(PART_PCT.hitPct, part.value) end
    if kind == "racial" then return ns.PctLabel(PART_PCT.critPct, part.value) end
    if kind == "honor" then return ns.HonorGearLabel(part.share) end
    local stat, value = part.stat, part.value
    if PART_PCT[stat] then return ns.PctLabel(PART_PCT[stat], value) end
    if PART_SPEED[stat] then -- ("2.3 s speed", "2.25 s speed")
        return string.format(PART_SPEED[stat].format, (string.format("%.2f", value):gsub("0$", "")))
    end
    local label = PART_LABEL[stat] or stat
    if PART_DPS[stat] then return string.format("%.1f %s", value, label) end
    return string.format(value == math.floor(value) and "%+d %s" or "%+.1f %s", value, label)
end

-- A part's icon, in the place of a spec's: the biome's for an area's bonus,
-- the enemy type's for a bonus against it, your side's PvP emblem for Honor
-- gear's (as an Honor cost shows it: ns.HonorIcon); else blank.
function PARTS.Icon(part)
    if part.kind == "honor" then
        local icon = ns.HonorIcon(UnitFactionGroup("player"))
        if icon then return "|T" .. icon .. "|t " end
    end
    local path = (part.kind == "area" and ns.BiomeIcon(part.area)) or (part.kind == "target" and ns.TargetIcon(ns.Target()))
    if not path then return ICON_SLOT end
    return "|T" .. path .. ":0:0:0:0:64:64:5:59:5:59|t " -- (as big as ICON_BLANK)
end

-- What main spec line `main`'s score is made of while Alt shows it (PARTS.AltOn):
-- the scorer's parts for its item (r.scorer, r.scoreKey: Verdict), or a
-- sample's made-up ones (main.parts: SampleLines); nil when Alt doesn't, or
-- for a line with no score (Can't equip, Not for...).
function PARTS.Breakdown(main)
    local r = main.r
    if r.cant or r.reason or not r.score or not PARTS.AltOn() then return nil end
    if main.parts then return main.parts end
    local parts = main.item and r.scorer and r.scorer.parts
    return parts and parts(main.item, r.scoreKey) or nil
end

function PARTS.Rows(tooltip, parts)
    local whole = 0
    for _, part in ipairs(parts) do whole = whole + math.abs(part.score) end
    Tag("alt", "alt")
    for _, part in ipairs(parts) do
        if math.abs(part.score) >= 0.05 then -- (else it would read 0.0)
            local c = part.score < 0 and RED or LIGHT
            local bar = show.bars == false and "" or (Bar(math.abs(part.score) / whole, part.score < 0 and RED or GOLD) .. GAP)
            Line(tooltip, bar .. PARTS.Icon(part) .. Color(LIGHT, PARTS.Text(part)), Color(c, string.format("%.1f", part.score)))
            if tags and show.bars ~= false then tags.bars[#tags.bars + 1] = tooltip:NumLines() end
            if Tip.barLines and show.bars ~= false then Tip.barLines[#Tip.barLines + 1] = tooltip:NumLines() end
        end
    end
end

-- `main`: { label, r, source } (r: the spec's verdict, against the gear
-- `source`, Tip.Compare); each of `offs`: { label, r, source }. Returns
-- where the boxes go: { boxes = { { first line, last line } }, spacers = { line },
-- band = { first line, last line }, upgrade = the main spec's gain line when
-- the item is an upgrade for it, anchor = the line the block is found by when
-- another addon moves it (Follow) }. `plain`: text only, for a tooltip with no
-- boxes or band (Tip.AddLines): the upgrade's arrow is in its line's text,
-- and the only spacers are a blank line before the title and between the boxes.
-- `compact`: no title, and each spec only its row, the gain on its right
-- (ShortText); the main spec's arrow is over that right text
-- (layout.upgradeRight), and the band starts at the first spacer
-- (layout.bandTop). Plain, one blank line and then the rows.
-- `sources`: the lines of a last box, where the item comes from (SourceBox).
-- The parts the Tooltip editor turns off are left out (show: Shown, set by
-- Draw): with Fold to one row on, the block is the compact one (Compact).
-- With Alt held (PARTS.AltOn), the main spec's row and what its score is made of,
-- nothing else (PARTS.Breakdown).
-- The Alts box's rows (main.alts: Alt.Lines), each in an off spec's row
-- shape: the bar, the spec's icon, the level chip (the Level part), the
-- name in its class color; on the right the gain (Gain %: its share too),
-- then the score (Score). A row's left side is its character's part in the
-- editor's preview (a click there leaves that character out).
local function AltRows(tooltip, alts)
    local level, before = Shown("altLevel"), noPct
    noPct = not show.altPct
    for _, a in ipairs(alts) do
        local r = a.r
        local base = show.altPct and not r.empty and (r.best or r).base or nil
        local gain
        if r.unlock then
            gain = Join(Color(ORANGE, string.format(L["lvl %d"], r.unlock)), GainText(r.delta, base, BLUE))
        else
            gain = GainText(r.delta, base, r.lighter and GREY or nil)
        end
        local score = show.altScore and r.score and Color(LIGHT, string.format("%.1f", r.score)) or nil
        -- (the icon its spec's, with the Spec icon part; the name the character's, always)
        local who = { pieces = { icon = ns.SpecIcon(a.class, a.spec), own = true,
            name = (level and (LevelChip(a.level) .. " ") or "") .. ClassColored(a.class, a.name) } }
        Tag(a.part or ("char:" .. a.key), (show.altScore and "altScore") or (show.altPct and "altPct") or nil)
        -- (its own Enemy type and Biome picks' marks, not yours: Alt.Lines)
        marked, biomeMarked = a.mark, a.biome
        SpecRow(tooltip, who, r, Join(gain, score))
    end
    noPct = before
end

-- The BiS for box (BisFor.lua; `box`, BF.Box's), after the Alts box: its
-- head in grey ("Ranking for", or "Your raid"; on the right the list and the
-- level, or the players inspected of the group's), then a row each, as the
-- mock's look A (Design canvas Kf5dkByByrT8bHRtkXAHht, 12-21): the bar (the
-- item's share of the list's best), the spec's icon (a player known by class
-- alone: the class's round one, the spec after the name in grey), the level
-- chip (someone in the box below 60), the spec and class or the player's name
-- in the class's color; on the right a player's gain over what they wear
-- (Gain %: its share too), the tag (BiS in orange, else #N in grey; none past
-- the Top N) and the share of the best (% of best; on every row).
-- PARTS.BIS_ROWS rows (one more shows whole); Shift held, all of them, else a
-- last "+N more" row (BisFor.lua fills the tooltip again as Shift goes down or
-- up while there are more: BF.more).
PARTS.BIS_ROWS = 6
PARTS.CLASS_ICONS = "Interface\\TargetingFrame\\UI-Classes-Circles"
-- (its places on the texture: the game's CLASS_ICON_TCOORDS, else these, the same)
PARTS.CLASS_TCOORDS = { WARRIOR = { 0, 0.25, 0, 0.25 }, MAGE = { 0.25, 0.49609375, 0, 0.25 },
    ROGUE = { 0.49609375, 0.7421875, 0, 0.25 }, DRUID = { 0.7421875, 0.98828125, 0, 0.25 },
    HUNTER = { 0, 0.25, 0.25, 0.5 }, SHAMAN = { 0.25, 0.49609375, 0.25, 0.5 },
    PRIEST = { 0.49609375, 0.7421875, 0.25, 0.5 }, WARLOCK = { 0.7421875, 0.98828125, 0.25, 0.5 },
    PALADIN = { 0, 0.25, 0.5, 0.75 } }
-- A class's round icon at the text's height, as WishLists.lua's.
function PARTS.ClassIcon(classFile)
    local t = (CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[classFile]) or PARTS.CLASS_TCOORDS[classFile]
    if not t then return "" end
    return string.format("|T%s:0:0:0:0:256:256:%d:%d:%d:%d|t", PARTS.CLASS_ICONS, t[1] * 256, t[2] * 256,
        t[3] * 256, t[4] * 256)
end
function PARTS.ClassName(classFile)
    for _, c in ipairs(ns.Classes) do
        if c.file == classFile then return c.name end
    end
    return classFile
end
function PARTS.BisFor(tooltip, box)
    local rows, bars, max = box.rows, show.bars ~= false, PARTS.BIS_ROWS
    local all = ShiftHeld() or #rows <= max + 1
    ns.BisFor.more = #rows > max + 1
    Tag("bisFor", box.group and (box.insp and "bisInsp" or "bisGrp") or "bisFor")
    Line(tooltip, Color(GREY, box.head), Color(GREY, box.right))
    local before = noPct
    noPct = not box.gainPct
    for i = 1, all and #rows or max do
        local row = rows[i]
        local lead = bars and ((row.ratio and Bar(row.ratio, TierColor(row.ratio)) or Bar(0, TRACK)) .. GAP) or ""
        local chip = box.low and row.level and (LevelChip(row.level) .. " ") or ""
        local tag = row.rank and (row.bis and Color(BIS, L["BiS"]) or Color(GREY, string.format("#%d", row.rank)))
        -- (on every row, BiS and inspected players' too: user 12-21, "show it on every row")
        local pct = box.pct and row.ratio
            and Color(TierColor(row.ratio), string.format("%d%%", math.floor(row.ratio * 100 + 1e-6))) or nil
        local left, right
        if row.kind == "spec" then
            -- ("Holy Priest"; Chinese with no space between, 神圣牧师)
            local zh = GetLocale and (GetLocale() == "zhCN" or GetLocale() == "zhTW")
            left = ns.SpecIcon(row.class, row.spec) .. " "
                .. ClassColored(row.class, ns.SpecLabel(row.spec, row.class) .. (zh and "" or " ") .. PARTS.ClassName(row.class))
            right = Join(tag, pct)
            Tag("bisFor", pct and "bisPct" or "bisFor")
        elseif row.kind == "member" then
            left = ns.SpecIcon(row.class, row.spec) .. " " .. chip .. ClassColored(row.class, row.name)
            local gain = row.empty and (Icon("TipUp", GREEN) .. " " .. Color(GREEN, string.format("%+.1f", row.delta)))
                or GainText(row.delta, row.base)
            right = Join(Join(gain, tag), pct)
            -- (its share lit by % of best's chip too: TooltipEditor.lua's Lit)
            Tag("bisFor", box.gainPct and "bisGainPct" or (pct and "bisPct") or "bisFor")
        else
            left = PARTS.ClassIcon(row.class) .. " " .. chip .. ClassColored(row.class, row.name) .. " "
                .. Color(GREY, ns.SpecLabel(row.spec, row.class))
            -- (with Inspect on, "Not inspected" in grey where their gain will
            -- be: user 12-21, "how do I know if a user is not inspected?"; with
            -- it off every row is by class, the head saying so)
            right = Join(Join(box.insp and Color(GREY, L["Not inspected"]) or nil, tag), pct)
            Tag("bisFor", pct and "bisPct" or "bisFor")
        end
        Line(tooltip, lead .. left, right ~= "" and right or nil)
        -- (the lines that start with a bar: the editor's Bars outline, the Classic look's rims)
        if tags and bars then tags.bars[#tags.bars + 1] = tooltip:NumLines() end
        if Tip.barLines and bars then Tip.barLines[#Tip.barLines + 1] = tooltip:NumLines() end
    end
    noPct = before
    if not all then
        Tag("bisFor", "bisFor")
        Line(tooltip, (bars and BAR_INDENT or "") .. Color(GREY, string.format(L["+%d more"], #rows - max)),
            Color(GREY, L["Hold Shift"]))
    end
end

local function DrawBlock(tooltip, main, offs, plain, compact, sources)
    local layout = { boxes = {}, spacers = {}, indent = INDENT, flat = not show.boxes, look = Tip.Look() }
    -- (the Classic look: the lines that start with a bar, SpecRow; Draw clears it)
    Tip.barLines = layout.look == "classic" and {} or nil
    layout.bars = Tip.barLines
    Tip.drawLook = layout.look or false -- (Bar's; Draw clears it)
    local alts = show.alts and main.alts and main.alts[1] and main.alts or nil
    marked, biomeMarked = main.mark and ns.Target() or nil, main.biome
    local top, head
    -- (else ShowUpgrade's arrow goes there; Upgrade glow off: a still arrow in the text)
    local UP_SLOT = (plain or not show.glow) and (Icon("TipUp", GREEN) .. " ") or ICON_SLOT
    local function Upgrade(right)
        if show.glow then layout.upgrade, layout.upgradeRight = tooltip:NumLines(), right end
    end
    -- A spacer line (ShowBoxes makes it short) before each box, and one after the last.
    local function Spacer()
        Line(tooltip, " ")
        layout.spacers[#layout.spacers + 1] = tooltip:NumLines()
    end
    local function Open()
        if not plain or (#layout.boxes > 0 and not compact) then Spacer() end
        top = tooltip:NumLines() + 1
        head = head or top - 1 -- (no title: the band runs from the line before the first row)
    end
    local function Close()
        layout.boxes[#layout.boxes + 1] = { top, tooltip:NumLines() }
    end
    -- The band runs from the title to the spacer under the last box, which
    -- is the source's when there is one. The alts' box comes before it.
    local function Finish()
        if alts then
            Open()
            AltRows(tooltip, alts)
            Close()
        end
        if main.bisFor then
            Open()
            PARTS.BisFor(tooltip, main.bisFor)
            Close()
        end
        if sources and sources[1] then
            Open()
            Tag(sourcePart, sourcePart)
            SourceRows(tooltip, sources)
            Close()
        end
        if not plain then Spacer() end
        layout.band = { head, tooltip:NumLines() }
        return layout
    end

    local r = main.r
    if show.title then
        Line(tooltip, " ")
        Tag("title")
        -- (a look's own TITLE: Elwynn's antique gold)
        local skin = Tip.SKINS[layout.look]
        Line(tooltip, HEADER .. Color(skin and skin.TITLE or GOLD, "Forever Leveling BiS"))
        head = tooltip:NumLines()
        layout.title = head -- (the Forever look's box goes round it: Place)
    elseif plain then
        Line(tooltip, " ")
    else
        layout.bandTop = 0 -- (no blank line over it: clear of the game's last line)
    end
    Open()
    layout.anchor = show.title and head or top
    if r.cant then
        -- Your class can't wear it in any spec: nothing more to say.
        Tag()
        Line(tooltip, INDENT .. CROSS .. " " .. Color(RED, L["Can't equip"]), Color(GREY, r.cant))
        Close()
        return Finish()
    end

    -- Alt held: the row with its score (whatever the Score part says: it is
    -- the sum), then its parts; no other box, the source's neither.
    local parts = PARTS.Breakdown(main)
    if parts then
        Tag()
        SpecRow(tooltip, main, r, string.format("%.1f", r.score))
        PARTS.Rows(tooltip, parts)
        Close()
        sources, alts = nil, nil
        return Finish()
    end

    -- Your main spec: its row, then the item against the gear it is compared
    -- with, and its standing. Compact: its row with the gain, the score and
    -- the rank, as the Folded rows' parts have them (Draw), nothing under it.
    if compact then
        Tag(nil, (show.gain == false and show.score ~= false) and "foldScore" or "foldGain")
        local right, hand, up = ShortText(r, main.source, true, UP_SLOT)
        SpecRow(tooltip, main, r, Join(Join(right, ScoreText(r)), Tip.FoldRank(r)), hand)
        if up then Upgrade(true) end
        Standings(tooltip, r, true)
    else
        Tag(nil, "score")
        SpecRow(tooltip, main, r, r.reason and "" or (ScoreText(r) or ""))
    end
    if compact then
        -- (nothing more under the row)
    elseif r.reason then
        Tag()
        Line(tooltip, INDENT .. CROSS .. " " .. Color(RED, r.reason))
    else
        Tag("gain", "vs")
        if r.worn then
            Line(tooltip, INDENT .. CHECK .. " " .. Color(BLUE, HaveText(main.source)),
                r.wornLabel and Color(LIGHT, r.wornLabel))
        elseif show.gain == false then
            -- (Gain off: no gain lines, only the standing)
        elseif r.options then
            -- A line per hand it can go in (main hand first), or worn ring or trinket it could replace.
            if not r.loading then
                for _, o in ipairs(r.options) do
                    OptionLine(tooltip, layout, UP_SLOT, o, o == r.best, r.unlock ~= nil)
                end
            end
        else
            -- (with a set bonus in the gain: the item's own line and the bonus's
            -- first, and the gain line is their Total, SetParts)
            local right, base = r.empty and Color(GREY, r.emptyText or L["Fills an empty slot"])
                or (show.vs ~= false and VsText(r) or nil), not r.empty and r.base or nil
            if r.delta and not r.loading then right, base = SetParts(tooltip, r, right, base) end
            if r.unlock and r.delta and not r.loading then
                -- (Higher-level gear on: its gain in blue, a still arrow, no upgrade box)
                if r.empty then
                    Line(tooltip, INDENT .. Icon("TipUp", BLUE) .. " " .. Color(BLUE, string.format("%+.1f", r.delta)), right)
                else
                    Line(tooltip, INDENT .. GainText(r.delta, base, BLUE), right)
                end
            elseif r.lighter and r.delta and not r.loading then
                -- (Armor type: Class type: its gain in grey, a still arrow, no upgrade box)
                if r.empty then
                    Line(tooltip, INDENT .. Icon("TipUp", GREY) .. " " .. Color(GREY, string.format("%+.1f", r.delta)), right)
                else
                    Line(tooltip, INDENT .. GainText(r.delta, base, GREY), right)
                end
            elseif r.empty then
                -- (r.emptyText: an enchant on gear with none, "No enchant")
                Line(tooltip, INDENT .. UP_SLOT .. Color(GREEN, string.format("%+.1f", r.delta)), right)
                Upgrade()
            elseif r.delta and not r.loading and r.delta >= UPGRADE then
                Line(tooltip, INDENT .. UP_SLOT .. Color(GREEN, DeltaText(r.delta, base)), right)
                Upgrade()
            elseif r.delta and not r.loading then
                Line(tooltip, INDENT .. GainText(r.delta, base), right)
            end
        end
        Standings(tooltip, r)
    end
    Close()

    -- Other specs, in their own box: a row each, its score after the gain
    -- over the gear it is compared with, or the level it can be worn from.
    -- An item already in that gear says so in the main spec's words ("Best
    -- you have", "In" the set), without the check: for an off spec it isn't
    -- "equipped", worn or not. Their own parts (offScore... offRank): the
    -- gain's share, the gain on a line under the row with what it replaces
    -- (Compared with), the standing and rank under that, as the main spec's.
    if #offs > 0 and show.offs then
        Open()
        for _, o in ipairs(offs) do
            local right, or_ = nil, o.r
            local score = show.offScore and not or_.reason and or_.score
                and Color(LIGHT, string.format("%.1f", or_.score)) or nil
            local gain = show.offGain and or_.delta and not or_.loading
            local base = show.offPct and not or_.empty and (or_.best or or_).base or nil
            local vsOn = gain and show.offVs and not (or_.reason or or_.unlock or or_.worn or or_.lighter)
            local vs = vsOn and (or_.best and HandText(or_.best) -- (a hand, ring or trinket: the best one's)
                or or_.empty and Color(GREY, L["Fills an empty slot"]) or VsText(or_))
            if or_.reason then
                right = Color(GREY, or_.reason)
            elseif or_.unlock then
                -- (Higher-level gear on: its gain too, in blue)
                right = Join(Color(ORANGE, string.format(L["lvl %d"], or_.unlock)),
                    Join(gain and GainText(or_.delta, base, BLUE) or nil, score))
            elseif or_.worn then
                right = Join(Color(BLUE, o.theirs and L["Equipped"] or HaveText(o.source)), score)
            elseif or_.lighter then
                right = Join(gain and GainText(or_.delta, base, GREY) or nil, score)
            elseif gain and not vsOn then
                right = Join(GainText(or_.delta, base), score)
            else
                right = score or ""
            end
            if compact then -- (folded: the Folded rows' parts, Draw, and the rank after the rest)
                Tag("foldOffs", (gain and not or_.worn) and "foldGain" or "foldScore")
                right = Join(right, Tip.FoldRank(or_))
            else
                Tag("offs", (gain and not vsOn and not or_.worn) and "offGain" or "offScore")
            end
            SpecRow(tooltip, o, or_, right)
            if vsOn then
                -- (Compared with: the gain under the row, against what it replaces;
                -- with a set bonus in it, the item's part and the bonus's first, as
                -- the main spec's, SetParts, the gain line their Total)
                Tag("offGain", "offVs")
                local r2, b2 = SetParts(tooltip, or_, vs, base)
                Line(tooltip, INDENT .. GainText(or_.delta, b2), r2)
            elseif gain and or_.setGain and not (compact or or_.reason or or_.unlock or or_.worn) then
                -- With a set bonus in its gain, the gain's two parts under the row (the
                -- off specs' numbers are on the right): the item against what it
                -- replaces alone, then the bonus; the row's gain is their sum.
                Tag("offGain", "offGain")
                local alone = or_.best and HandText(or_.best)
                    or or_.empty and Color(GREY, L["Fills an empty slot"]) or VsText(or_)
                Line(tooltip, INDENT .. ICON_SLOT .. alone, Color(GREY, string.format("%+.1f", or_.delta - or_.setGain)))
                Line(tooltip, INDENT .. SetSlot(or_) .. SetMoveText(or_), SetGainText(or_.setGain))
            end
            if (show.offBest or show.offRank or (o.full and not compact)) and not (or_.reason or or_.unlock or or_.lighter) then
                local standing, rank = StandingText(or_)
                if not (show.offBest or (o.full and not compact)) then standing = nil end
                if not (show.offRank or (o.full and not compact)) then rank = nil end
                if standing or rank then
                    Tag("offBest", "offRank")
                    Line(tooltip, INDENT .. ICON_SLOT .. (standing or ""), rank)
                end
            end
        end
        Close()
    end

    -- Level 60 (Settings, below 60): the main spec at 60 in a last box of its own.
    if main.sixty then
        Open()
        SixtyRows(tooltip, main.sixty, compact)
        Close()
    end
    return Finish()
end

local function Draw(tooltip, main, offs, plain, compact, sources)
    for _, k in ipairs(SHAPE) do show[k] = Shown(k) end
    if compact then -- (folded: each spec its row alone, its numbers the Folded rows' parts, every row's alike)
        show.title, show.offVs, show.offBest, show.offRank = false, false, false, false
        show.score, show.gain, show.pct = show.foldScore, show.foldGain, show.foldPct
        show.offScore, show.offGain, show.offPct, show.offs = show.foldScore, show.foldGain, show.foldPct, show.foldOffs
    end
    if not (show.specIcon or show.specName) then show.specName = true end -- (a row says whose it is)
    show.alts = Shown("alts") -- (outside SHAPE: no preset sets it)
    noPct, INDENT = not show.pct, show.bars and BAR_INDENT or ""
    local ok, layout = pcall(DrawBlock, tooltip, main, offs, plain, compact, sources)
    noPct, INDENT = false, BAR_INDENT
    Tip.barLines, Tip.drawLook = nil, nil
    Tag()
    for k in pairs(show) do show[k] = nil end
    if not ok then error(layout, 0) end
    return layout
end

---------------------------------------------------------------- boxes

-- Each box is a faint panel with a thin border, drawn on the tooltip itself
-- (its BORDER layer: over the tooltip's background, under its text). It is
-- pinned to its first and last lines, so it follows them whatever their font,
-- and reaches BOX_X left of them (the bars' edge) and BOX_Y above and below.
-- Its right edge stays BOX_X in from the tooltip's as the tooltip resizes.
-- The spacer lines before each box and after the last are SPACER points high.
-- Under the boxes, the whole block (from BAND_Y above the title to the last
-- spacer) sits on a band of faint warm tint (an enchant's: violet, its boxes'
-- edges too; layout.tint), BAND_X in from the tooltip's
-- edges, down to its bottom while nothing follows the block. Boxes and bands
-- are hidden when the tooltip is cleared. On an upgrade for the main spec, its
-- box is green and the gain line's arrow moves (ShowUpgrade).
-- It is all anchors: Lua never reads a size or position, which Midnight makes
-- secret when a line's text is (arithmetic on them errors).
local BOX_X, BOX_Y = 5, 3
local BAND_X, BAND_Y = 1, 4
-- [tooltip] = { box, ..., used = boxes shown, bands = { band }, bandsUsed = bands shown, spacers = { line },
-- upgrade = the upgrade's arrow and motion, made on first use }
local boxSets = {}

-- An invisible texture to anchor to. Pinned by two opposite corners, one to a
-- line and one to the tooltip, it lends a third corner that takes its x from
-- the tooltip and its y from the line, as a single anchor can't.
local function NewCorner(tooltip)
    local t = tooltip:CreateTexture(nil, "BORDER")
    t:SetAlpha(0)
    return t
end

-- (the BORDER layer's sublevels: the band 3, a box's fill 4, an upgrade's
-- light 5, a cut corner's ground 6, the edges 7)
local function NewBox(tooltip)
    local b = { fill = tooltip:CreateTexture(nil, "BORDER", nil, 4), edges = {}, corner = NewCorner(tooltip) }
    for i = 1, 4 do b.edges[i] = tooltip:CreateTexture(nil, "BORDER", nil, 7) end
    return b
end

-- An enchant's block (Tip.AddEnchant) is tinted in the enchants' violet
-- (EnchantsView.lua's V.GET: the sparkles, the Enchants view's sections), not
-- an item's warm band, so it doesn't read as gear (user, 12-04).
local TINT_ENCHANT = { 0.73, 0.64, 1 }
local BAND_WARM = { 1, 0.6, 0.2, 0.08 } -- light orange
local BAND_ENCHANT = { 0.73, 0.64, 1, 0.1 }

-- The Forever look's pieces (Tip.Skin, by Bar): a box's corners are cut CUT
-- across, each a piece of the ground's color over the box's corner
-- (Media\Forever\TipCutOut: the ground is opaque, so the box ends at the
-- cut) and the cut's line over that (TipCutLine), the straight edges running
-- between them (Outline). The ground is BAND_X in from the tooltip's edges,
-- clear of a round-cornered border. An upgrade's light is a green gradient
-- over the box's fill, strongest at its bottom, brightening and fading every
-- RISE_TIME seconds (Animate); faint, the box's text is over it (user, 12-18,
-- on the first one, 0.52 at its bottom: "a little bit hard to read", the grey
-- standing and "vs" lines lost in the green).
do
    local S = Tip.Skin
    -- (a look's: KEY, where a box or band keeps its pieces; Paint and Hide, a
    -- box's; Ground, the band's; CUT, BAND_X, GROUND; NO_EDGES, its boxes have
    -- no straight edges; NO_GLOW, no glow behind the upgrade's arrow; ALONE,
    -- its box can stand without the ground, Tip.AddSources)
    S.KEY = "cut"
    S.CUT, S.BAND_X = 6, 4
    S.GROUND = { 17 / 255, 14 / 255, 11 / 255, 1 }
    S.FILL = { 22 / 255, 17 / 255, 13 / 255 }
    S.EDGE = { 160 / 255, 124 / 255, 69 / 255 }
    S.RISE, S.RISE_LOW, S.RISE_TIME = { 0.16, 0 }, 0.4, 1.8 -- (its alpha at the bottom and top; its dimmest, of 1)

    -- Box `b`'s cut corners and upgrade light, made the first time.
    function S.Cut(tooltip, b)
        if b.cut then return b.cut end
        local cut = { out = {}, line = {} }
        for i, point in ipairs({ "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }) do
            local flipX, flipY = i % 2 == 0, i > 2 -- (the art is the top left corner's)
            for _, piece in ipairs({ { "out", "TipCutOut", 6 }, { "line", "TipCutLine", 7 } }) do
                local t = tooltip:CreateTexture(nil, "BORDER", nil, piece[3])
                t:SetTexture(MEDIA .. "Forever\\" .. piece[2])
                t:SetTexCoord(flipX and 1 or 0, flipX and 0 or 1, flipY and 1 or 0, flipY and 0 or 1)
                t:SetSize(S.CUT, S.CUT)
                t:SetPoint(point, b.fill, point)
                cut[piece[1]][i] = t
            end
        end
        cut.rise = tooltip:CreateTexture(nil, "BORDER", nil, 5)
        cut.rise:SetAllPoints(b.fill)
        cut.rise:SetColorTexture(1, 1, 1, 1)
        local r, g, bl = Rgb(GREEN)
        local ok = CreateColor and pcall(cut.rise.SetGradient, cut.rise, "VERTICAL",
            CreateColor(r, g, bl, S.RISE[1]), CreateColor(r, g, bl, S.RISE[2]))
        if not ok then cut.rise:SetColorTexture(r, g, bl, 0.15) end -- (no gradients: evenly lit)
        b.cut = cut
        return cut
    end

    function S.HideCut(b)
        for i = 1, 4 do
            b.cut.out[i]:Hide()
            b.cut.line[i]:Hide()
        end
        b.cut.rise:Hide()
    end
    S.Hide = S.HideCut

    -- A box's colors: dark, its edge bronze, (`green`) an upgrade's green with
    -- the light on, or `tint` (an enchant's block).
    function S.Paint(tooltip, b, green, tint)
        local cut = S.Cut(tooltip, b)
        local r, g, bl, a = S.EDGE[1], S.EDGE[2], S.EDGE[3], 1
        if green then
            r, g, bl = Rgb(GREEN)
        elseif tint then
            r, g, bl, a = tint[1], tint[2], tint[3], 0.7
        end
        b.fill:SetColorTexture(S.FILL[1], S.FILL[2], S.FILL[3], 1)
        for _, e in ipairs(b.edges) do e:SetColorTexture(r, g, bl, a) end
        for i = 1, 4 do
            cut.out[i]:SetVertexColor(S.GROUND[1], S.GROUND[2], S.GROUND[3], 1)
            cut.line[i]:SetVertexColor(r, g, bl, a)
            cut.out[i]:Show()
            cut.line[i]:Show()
        end
        cut.rise:SetShown(green and true or false)
    end
end

-- The Elwynn look's pieces (Tip.Elwynn, by Bar). Its ground is a moss green
-- gradient of its own over the band, whose fill is clear. A box
-- has no edges: one frame (E.Frame) goes round all of a block's boxes, a line
-- px thick on their outer edges, its corners a quarter ring ROUND across
-- (Media\Elwynn\TipVineCorner), with a line between each two boxes, half way
-- down the room between them. That room's height is the spacer line's, which
-- Lua can't read: an invisible texture spans it, and the line is pinned to
-- the middle of its sides. The vine is one color all round, the whole of it
-- leaf green on an upgrade. The leaves (TipSprigBig, TipSprigSmall;
-- tools/tipart.py) lie over the frame's top left and bottom right corners,
-- which are SPRIG[3] in from the pieces'.
do
    local E = Tip.Elwynn
    E.KEY, E.NO_EDGES, E.NO_GLOW, E.ALONE = "elw", true, true, true
    E.BAND_X = 4
    E.GROUND = { 0, 0, 0, 0 } -- (the band's own fill: clear, E.Ground's over it)
    E.SKY = { { 98 / 255, 134 / 255, 48 / 255, 0.06 }, { 98 / 255, 134 / 255, 48 / 255, 0.15 } } -- (its bottom, its top)
    E.FILL = { 8 / 255, 10 / 255, 5 / 255, 0.5 }
    E.WASH = { { 30 / 255, 50 / 255, 14 / 255, 0.2 }, { 72 / 255, 112 / 255, 30 / 255, 0.34 } } -- (an upgrade's: bottom, top)
    E.LINE, E.LINE_GREEN = { 141 / 255, 140 / 255, 70 / 255 }, { 164 / 255, 230 / 255, 96 / 255 }
    E.ROUND = 5
    E.SPRIG = { 40, 26, 10 } -- (the big piece across, the small one, the corner's place in them)

    -- A box's colors: dark, clear under the wash (`green`: an upgrade's), or
    -- faint `tint` (an enchant's block).
    function E.Paint(tooltip, b, green, tint)
        if not b.elw then
            b.elw = { wash = tooltip:CreateTexture(nil, "BORDER", nil, 5) }
            b.elw.wash:SetAllPoints(b.fill)
            Tip.Fade(b.elw.wash, "VERTICAL", E.WASH[1], E.WASH[2])
        end
        if green then
            b.fill:SetColorTexture(0, 0, 0, 0)
        elseif tint then
            b.fill:SetColorTexture(tint[1], tint[2], tint[3], 0.09)
        else
            b.fill:SetColorTexture(E.FILL[1], E.FILL[2], E.FILL[3], E.FILL[4])
        end
        b.elw.wash:SetShown(green and true or false)
    end

    -- (a box's pieces or a band's)
    function E.Hide(b)
        for _, t in pairs(b.elw) do t:Hide() end
    end

    -- Band `b`'s ground (`tint`: an enchant's block, in that).
    function E.Ground(tooltip, b, tint)
        if not b.elw then
            b.elw = { sky = tooltip:CreateTexture(nil, "BORDER", nil, 3) }
            b.elw.sky:SetAllPoints(b.fill)
        end
        local c = tint or E.SKY[1]
        Tip.Fade(b.elw.sky, "VERTICAL", { c[1], c[2], c[3], E.SKY[1][4] }, { c[1], c[2], c[3], E.SKY[2][4] })
        b.elw.sky:Show()
    end

    -- The vine round `boxes` (a block's, top to bottom), its lines `px`
    -- thick, one color all round: leaf green on an `upgrade`, else olive, or
    -- `tint` (an enchant's block). One frame a block (set.vines).
    function E.Frame(tooltip, set, boxes, upgrade, tint, px)
        set.vines = set.vines or {}
        set.vinesUsed = (set.vinesUsed or 0) + 1
        local f = set.vines[set.vinesUsed]
        if not f then
            f = { lines = {}, corners = {}, gaps = {} }
            for i = 1, 4 do -- (top left, top right, bottom left, bottom right; the art is the first)
                local t = tooltip:CreateTexture(nil, "BORDER", nil, 6)
                local flipX, flipY = i % 2 == 0, i > 2
                t:SetTexture(MEDIA .. "Elwynn\\TipVineCorner")
                t:SetTexCoord(flipX and 1 or 0, flipX and 0 or 1, flipY and 1 or 0, flipY and 0 or 1)
                t:SetSize(E.ROUND, E.ROUND)
                f.corners[i] = t
            end
            f.big, f.small = tooltip:CreateTexture(nil, "BORDER", nil, 7), tooltip:CreateTexture(nil, "BORDER", nil, 7)
            f.big:SetTexture(MEDIA .. "Elwynn\\TipSprigBig")
            f.big:SetSize(E.SPRIG[1], E.SPRIG[1])
            f.small:SetTexture(MEDIA .. "Elwynn\\TipSprigSmall")
            f.small:SetSize(E.SPRIG[2], E.SPRIG[2])
            set.vines[set.vinesUsed] = f
        end
        local n, used = #boxes, 0
        local first, last = boxes[1].fill, boxes[n].fill
        local c = upgrade and E.LINE_GREEN or tint or E.LINE
        local R = E.ROUND
        -- A straight piece of the line.
        local function Run()
            used = used + 1
            f.lines[used] = f.lines[used] or tooltip:CreateTexture(nil, "BORDER", nil, 6)
            local t = f.lines[used]
            t:ClearAllPoints()
            t:SetColorTexture(c[1], c[2], c[3], 1)
            t:Show()
            return t
        end
        local top, bottom, left, right = Run(), Run(), Run(), Run()
        top:SetPoint("TOPLEFT", first, "TOPLEFT", R, 0)
        top:SetPoint("TOPRIGHT", first, "TOPRIGHT", -R, 0)
        top:SetHeight(px)
        bottom:SetPoint("BOTTOMLEFT", last, "BOTTOMLEFT", R, 0)
        bottom:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT", -R, 0)
        bottom:SetHeight(px)
        left:SetPoint("TOPLEFT", first, "TOPLEFT", 0, -R)
        left:SetPoint("BOTTOMLEFT", last, "BOTTOMLEFT", 0, R)
        left:SetWidth(px)
        right:SetPoint("TOPRIGHT", first, "TOPRIGHT", 0, -R)
        right:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT", 0, R)
        right:SetWidth(px)
        for i = 1, n - 1 do -- (the line under box `i`, across the room between it and the next)
            f.gaps[i] = f.gaps[i] or NewCorner(tooltip)
            local gap = f.gaps[i]
            gap:ClearAllPoints()
            gap:SetPoint("TOPLEFT", boxes[i].fill, "BOTTOMLEFT")
            gap:SetPoint("BOTTOMRIGHT", boxes[i + 1].fill, "TOPRIGHT")
            local rule = Run()
            rule:SetPoint("LEFT", gap, "LEFT")
            rule:SetPoint("RIGHT", gap, "RIGHT")
            rule:SetHeight(px)
        end
        for i = used + 1, #f.lines do f.lines[i]:Hide() end
        for i, point in ipairs({ "TOPLEFT", "TOPRIGHT", "BOTTOMLEFT", "BOTTOMRIGHT" }) do
            f.corners[i]:ClearAllPoints()
            f.corners[i]:SetPoint(point, i <= 2 and first or last, point)
            f.corners[i]:SetVertexColor(c[1], c[2], c[3], 1)
            f.corners[i]:Show()
        end
        f.big:ClearAllPoints()
        f.big:SetPoint("TOPLEFT", first, "TOPLEFT", -E.SPRIG[3], E.SPRIG[3])
        f.big:Show()
        f.small:ClearAllPoints()
        f.small:SetPoint("BOTTOMRIGHT", last, "BOTTOMRIGHT", E.SPRIG[3], -E.SPRIG[3])
        f.small:Show()
    end

    function E.HideFrames(set)
        for _, f in ipairs(set.vines or {}) do
            for _, t in ipairs(f.lines) do t:Hide() end
            for _, t in ipairs(f.corners) do t:Hide() end
            f.big:Hide()
            f.small:Hide()
        end
        set.vinesUsed = 0
    end
end

-- The Classic look's pieces (Tip.Classic, by Bar), all the game's own files.
-- A box's border is the tooltips' (UI-Tooltip-Border: eight 16-wide cells in
-- a row, the left, right, top and bottom edges, then the four corners, the
-- top and bottom ones lying on their side), each piece EDGE across, its
-- outside OUT past the box's place, the box's color IN inside it, so it ends
-- under the border's line; an upgrade's has the quest log's title
-- highlight over its fill, grey made green, its alpha between PULSE's two
-- every PULSE_TIME seconds (Animate). The band has no fill: the tooltips'
-- divider lies along its top. A bar's border (C.Rims) is the skill bars'
-- (256 x 32: the lines' middles 4 and 252 across, 8 and 22 down), one
-- texture stretched so those fall on the bar's sides; it is over the text
-- the bar is in, so on a frame of its own over the tooltip, and placed by
-- the bar's width measured in the line's font (a |T's size and an anchor's
-- offset needn't be in the same units: ShowUpgrade).
do
    local C = Tip.Classic
    C.KEY, C.NO_EDGES, C.NO_GLOW, C.ALONE = "cls", true, true, true
    C.BAND_X, C.RULE_X = 4, 6
    C.GROUND = { 0, 0, 0, 0 }
    C.FILL = { 22 / 255, 22 / 255, 36 / 255, 0.8 }
    C.EDGE, C.OUT, C.IN = 12, 1, 2
    C.DIM = { 0.62, 0.62, 0.62 }
    -- (0.6 to 0.22 every 1.6 s at first: user 12-18, "weaker and slower")
    C.PULSE, C.PULSE_TIME = { 0.3, 0.1 }, 3.2
    C.BAR_TEXT = "|T" .. MEDIA .. "Blank:1:" .. BAR_WIDTH .. "|t"

    -- Box `b`'s border and upgrade light, made the first time.
    function C.Pieces(tooltip, b)
        if b.cls then return b.cls end
        local cls = { edge = {} }
        local e, o = C.EDGE, C.OUT
        -- Cell `cell` of the border's file, a texel in from its sides: a
        -- corner, a `side` edge (its whole length), or a top or bottom edge,
        -- which lies on its side in the file (`turned`).
        local function New(cell, side, turned)
            local t = tooltip:CreateTexture(nil, "BORDER", nil, 7)
            local l, r = (cell * 16 + 1) / 128, (cell * 16 + 15) / 128
            t:SetTexture("Interface\\Tooltips\\UI-Tooltip-Border")
            if turned then
                t:SetTexCoord(l, 1, r, 1, l, 0, r, 0)
            elseif side then
                t:SetTexCoord(l, r, 0, 1)
            else
                t:SetTexCoord(l, r, 1 / 16, 15 / 16)
            end
            cls.edge[#cls.edge + 1] = t
            return t
        end
        local tl, tr, bl, br = New(4), New(5), New(6), New(7)
        for _, t in ipairs(cls.edge) do t:SetSize(e, e) end
        tl:SetPoint("TOPLEFT", b.fill, "TOPLEFT", -o, o)
        tr:SetPoint("TOPRIGHT", b.fill, "TOPRIGHT", o, o)
        bl:SetPoint("BOTTOMLEFT", b.fill, "BOTTOMLEFT", -o, -o)
        br:SetPoint("BOTTOMRIGHT", b.fill, "BOTTOMRIGHT", o, -o)
        local left, right, top, bottom = New(0, true), New(1, true), New(2, nil, true), New(3, nil, true)
        left:SetPoint("TOPLEFT", tl, "BOTTOMLEFT")
        left:SetPoint("BOTTOMRIGHT", bl, "TOPRIGHT")
        right:SetPoint("TOPLEFT", tr, "BOTTOMLEFT")
        right:SetPoint("BOTTOMRIGHT", br, "TOPRIGHT")
        top:SetPoint("TOPLEFT", tl, "TOPRIGHT")
        top:SetPoint("BOTTOMRIGHT", tr, "BOTTOMLEFT")
        bottom:SetPoint("TOPLEFT", bl, "TOPRIGHT")
        bottom:SetPoint("BOTTOMRIGHT", br, "BOTTOMLEFT")
        cls.glow = tooltip:CreateTexture(nil, "BORDER", nil, 5)
        cls.glow:SetTexture("Interface\\QuestFrame\\UI-QuestLogTitleHighlight")
        cls.glow:SetBlendMode("ADD")
        if cls.glow.SetDesaturated then cls.glow:SetDesaturated(true) end -- (its own color is gold)
        cls.glow:SetVertexColor(Rgb(GREEN))
        -- (the box's color, IN inside its fill's place: under the border's line, not past it)
        cls.back = tooltip:CreateTexture(nil, "BORDER", nil, 4)
        cls.back:SetPoint("TOPLEFT", b.fill, "TOPLEFT", C.IN, -C.IN)
        cls.back:SetPoint("BOTTOMRIGHT", b.fill, "BOTTOMRIGHT", -C.IN, C.IN)
        cls.glow:SetAllPoints(cls.back)
        cls.glow:SetAlpha(C.PULSE[1])
        b.cls = cls
        return cls
    end

    -- A box's colors: dark blue-grey in a grey border, (`green`) an
    -- upgrade's green one with the light on, or `tint` (an enchant's block).
    function C.Paint(tooltip, b, green, tint)
        local cls = C.Pieces(tooltip, b)
        local r, g, bl = C.DIM[1], C.DIM[2], C.DIM[3]
        if green then
            r, g, bl = Rgb(GREEN)
        elseif tint then
            r, g, bl = tint[1], tint[2], tint[3]
        end
        b.fill:SetColorTexture(0, 0, 0, 0)
        cls.back:SetColorTexture(C.FILL[1], C.FILL[2], C.FILL[3], C.FILL[4])
        cls.back:Show()
        for _, t in ipairs(cls.edge) do
            t:SetVertexColor(r, g, bl, 1)
            t:Show()
        end
        cls.glow:SetShown(green and true or false)
    end

    -- (a box's pieces or a band's)
    function C.Hide(b)
        for _, t in ipairs(b.cls.edge or {}) do t:Hide() end
        if b.cls.glow then b.cls.glow:Hide() end
        if b.cls.back then b.cls.back:Hide() end
        if b.cls.rule then b.cls.rule:Hide() end
    end

    -- The divider along band `b`'s top (`tint`: an enchant's block, in that).
    function C.Ground(tooltip, b, tint)
        if not b.cls then
            b.cls = { rule = tooltip:CreateTexture(nil, "BORDER", nil, 4) }
            b.cls.rule:SetTexture("Interface\\Common\\UI-TooltipDivider-Transparent")
            b.cls.rule:SetPoint("LEFT", b.fill, "TOPLEFT", C.RULE_X, 0)
            b.cls.rule:SetPoint("RIGHT", b.fill, "TOPRIGHT", -C.RULE_X, 0)
            b.cls.rule:SetHeight(8)
        end
        if tint then b.cls.rule:SetVertexColor(tint[1], tint[2], tint[3], 1) else b.cls.rule:SetVertexColor(1, 1, 1, 1) end
        b.cls.rule:Show()
    end

    -- The borders round the bars of `lines` (a block's lines that start with
    -- a bar; `At`: a line's font string; `Measure`: ShowUpgrade's). None when
    -- the bar can't be measured.
    function C.Rims(tooltip, set, lines, At, Measure)
        if not (lines and lines[1]) then return end
        if not set.over then
            set.over = CreateFrame("Frame", nil, tooltip)
            set.over:SetAllPoints()
            set.over.ruler = set.over:CreateFontString(nil, "OVERLAY")
            set.over.ruler:SetPoint("TOPLEFT")
            set.over.ruler:SetAlpha(0)
            set.over.rims = {}
        end
        local over, width = set.over, nil
        for _, n in ipairs(lines) do
            local line = At(n)
            width = width or (line and Measure(over, line, C.BAR_TEXT))
            if line and width then
                set.rims = (set.rims or 0) + 1
                local t = over.rims[set.rims]
                if not t then
                    t = over:CreateTexture(nil, "ARTWORK")
                    t:SetTexture("Interface\\PaperDollInfoFrame\\UI-Character-Skills-BarBorder")
                    over.rims[set.rims] = t
                end
                local sx, sy = width / 248, C.BAR_H * width / BAR_WIDTH / 14 -- (units a texel)
                t:ClearAllPoints()
                t:SetSize(256 * sx, 32 * sy)
                t:SetPoint("LEFT", line, "LEFT", -4 * sx, -sy) -- (its lines' middle is a texel over the file's)
                t:Show()
            end
        end
        over:Show()
    end

    function C.HideRims(set)
        if set.over then
            for _, t in ipairs(set.over.rims) do t:Hide() end
            set.over:Hide()
        end
        set.rims = 0
    end
end

-- A box's colors: faint white, (`green`) the quest panel's best-pick green, or
-- faint `tint` (an enchant's block). A look's own: its Paint (Tip.SKINS).
local function Paint(b, green, tint, look, tooltip, px)
    -- (a box is used again in another look: that one's pieces go)
    for key, other in pairs(Tip.SKINS) do
        if key ~= look and b[other.KEY] then other.Hide(b) end
    end
    local skin = Tip.SKINS[look]
    if skin then return skin.Paint(tooltip, b, green, tint, px) end
    local r, g, bl = 1, 1, 1
    if green then
        r, g, bl = Rgb(GREEN)
    elseif tint then
        r, g, bl = tint[1], tint[2], tint[3]
    end
    b.fill:SetColorTexture(r, g, bl, green and 0.12 or 0.06)
    for _, e in ipairs(b.edges) do e:SetColorTexture(r, g, bl, green and 0.9 or tint and 0.3 or 0.15) end
end

-- The upgrade's motion: the arrow rises BOB points and back every BOB_TIME
-- seconds, starting BOB_LOW under its spot (it stays clear of the spec icon above).
local BOB, BOB_LOW, BOB_TIME = 3, -1, 1

-- One frame of the motion, timed from when the tooltip started showing the
-- item (u.start), not from when it was last drawn: a tooltip refreshes by
-- clearing and drawing again (a bag item's five times a second), and the
-- motion carries on through it. A tooltip hidden and shown again without
-- being drawn again (as when an item is equipped) has no u.start: the motion
-- starts over.
local function Animate(u)
    u.start = u.start or GetTime()
    local up = 0.5 - 0.5 * math.cos(2 * math.pi * (GetTime() - u.start) / BOB_TIME) -- 0 to 1 and back
    u.arrow:SetPoint("CENTER", u.line, "LEFT", u.column + u.icon / 2, BOB_LOW + BOB * up)
    u.glow:SetAlpha(0.2 + 0.5 * up)
    if u.rise then -- (the Forever look's light in the upgrade's box, in its own time)
        local S = Tip.Skin
        local lit = 0.5 - 0.5 * math.cos(2 * math.pi * (GetTime() - u.start) / S.RISE_TIME)
        u.rise:SetAlpha(S.RISE_LOW + (1 - S.RISE_LOW) * lit)
    end
    if u.pulse then -- (the Classic look's light in the upgrade's box)
        local C = Tip.Classic
        local lit = 0.5 + 0.5 * math.cos(2 * math.pi * (GetTime() - u.start) / C.PULSE_TIME)
        u.pulse:SetAlpha(C.PULSE[2] + (C.PULSE[1] - C.PULSE[2]) * lit)
    end
end

-- The green up arrow over the gain line's ICON_SLOT, on a soft green glow.
-- On a frame of its own over the tooltip, which drives the motion.
local function NewUpgrade(tooltip)
    local u = CreateFrame("Frame", nil, tooltip)
    u:SetAllPoints()
    u:Hide()
    u.arrow = u:CreateTexture(nil, "OVERLAY")
    u.arrow:SetTexture(MEDIA .. "TipUp")
    u.arrow:SetVertexColor(Rgb(GREEN))
    u.glow = u:CreateTexture(nil, "ARTWORK")
    u.glow:SetTexture(MEDIA .. "Glow")
    u.glow:SetBlendMode("ADD")
    u.glow:SetVertexColor(Rgb(GREEN))
    u.glow:SetPoint("CENTER", u.arrow, "CENTER")
    u.ruler = u:CreateFontString(nil, "OVERLAY") -- (measures text: Measure)
    u.ruler:SetPoint("TOPLEFT")
    u.ruler:SetAlpha(0)
    u:SetScript("OnUpdate", Animate)
    return u
end

-- The width of `text` in the font of tooltip line `line`, in the units
-- anchors use; nil when it can't be known.
local function Measure(u, line, text)
    local path, size, flags = line:GetFont()
    if not path then return nil end
    u.ruler:SetFont(path, size, flags or "")
    u.ruler:SetText(text)
    local width = u.ruler:GetStringWidth()
    if type(width) ~= "number" or (issecretvalue and issecretvalue(width)) or width <= 0 then return nil end
    return width
end

-- Shows the upgrade's arrow on gain line `line`. The arrow goes where the
-- line's ICON_SLOT is, as big as an icon in its text
-- (the arrow fills 26/32 of its texture). Both are measured in the line's
-- font, not taken from BAR_WIDTH and GAP_WIDTH: a size in a text's |T and an
-- anchor's offset needn't be in the same units (in the game, an arrow placed
-- 55 from the line's edge sat 11 right of the 55-wide INDENT). The motion
-- starts over only for another item (`key`) or once the tooltip has been hidden.
-- `right` (the compact block): `line` is the row's right text, whose first
-- thing is the ICON_SLOT; a tooltip's right text is as wide as what it says,
-- so its left edge is where that starts.
local function ShowUpgrade(tooltip, set, line, key, right, indent)
    set.upgrade = set.upgrade or NewUpgrade(tooltip)
    local u = set.upgrade
    if not u.start or u.key ~= key then u.start, u.key = GetTime(), key end
    u.line = line
    u:Show()
    -- (`indent`: the block's INDENT, "" with the Bars part off)
    indent = indent or BAR_INDENT
    u.column = (right or indent == "") and 0 or Measure(u, line, indent) or (BAR_WIDTH + GAP_WIDTH)
    u.icon = Measure(u, line, ICON_BLANK) or 13
    u.arrow:SetSize(u.icon * 32 / 26, u.icon * 32 / 26)
    u.glow:SetSize(u.icon * 2.4, u.icon * 2.4)
    -- (the Forever look: the box's own light, set.rise, in place of the glow behind the arrow)
    u.rise = set.rise
    u.glow:SetShown(not (set.rise or set.noGlow)) -- (nor in the Elwynn and Classic looks)
    u.pulse = set.pulse -- (the Classic look: the box's light)
    Animate(u)
end

local function NewBand(tooltip)
    local fill = tooltip:CreateTexture(nil, "BORDER", nil, 3) -- (its color: Place, by the block)
    return { fill = fill, top = NewCorner(tooltip), bottom = NewCorner(tooltip) }
end

-- The box's border, `px` thick (the side edges stop short of the corners, so
-- the corners aren't drawn twice). `cut` (a look's cut corners): every edge
-- stops that far from the corners, which have their own lines.
local function Outline(b, px, cut)
    local top, bottom, left, right = b.edges[1], b.edges[2], b.edges[3], b.edges[4]
    local x, y = cut or 0, cut or px
    for _, e in ipairs(b.edges) do e:ClearAllPoints() end -- (a box is used again, in another look too)
    top:SetPoint("TOPLEFT", b.fill, "TOPLEFT", x, 0)
    top:SetPoint("TOPRIGHT", b.fill, "TOPRIGHT", -x, 0)
    top:SetHeight(px)
    bottom:SetPoint("BOTTOMLEFT", b.fill, "BOTTOMLEFT", x, 0)
    bottom:SetPoint("BOTTOMRIGHT", b.fill, "BOTTOMRIGHT", -x, 0)
    bottom:SetHeight(px)
    left:SetPoint("TOPLEFT", b.fill, "TOPLEFT", 0, -y)
    left:SetPoint("BOTTOMLEFT", b.fill, "BOTTOMLEFT", 0, y)
    left:SetWidth(px)
    right:SetPoint("TOPRIGHT", b.fill, "TOPRIGHT", 0, -y)
    right:SetPoint("BOTTOMRIGHT", b.fill, "BOTTOMRIGHT", 0, y)
    right:SetWidth(px)
end

-- Ends each band at the tooltip's bottom while nothing follows its block,
-- else under the block's last line.
local function FitBands(tooltip)
    local set = boxSets[tooltip]
    if not set then return end
    for i = 1, set.bandsUsed do
        local b = set.bands[i]
        if tooltip:NumLines() == b.lastLine then
            b.fill:SetPoint("BOTTOMRIGHT", tooltip, "BOTTOMRIGHT", -(b.inset or BAND_X), b.inset or BAND_X)
        else
            b.fill:SetPoint("BOTTOMRIGHT", b.bottom, "BOTTOMRIGHT")
        end
    end
end

-- Takes the boxes, bands and arrow off and gives the spacer lines their font
-- back: the tooltip's next lines reuse them. Always, whatever size the line
-- reports now: a spacer left in its font showed as a squeezed stat line on
-- the next item (11-26, with EllesmereUI 9.9.1, which no longer sets its font
-- on a line it has fonted once, so nothing put it right until a reload).
local function Unplace(set)
    for _, b in ipairs(set) do
        b.fill:Hide()
        for _, e in ipairs(b.edges) do e:Hide() end
        for _, skin in pairs(Tip.SKINS) do
            if b[skin.KEY] then skin.Hide(b) end
        end
    end
    for _, b in ipairs(set.bands) do
        b.fill:Hide()
        for _, skin in pairs(Tip.SKINS) do
            if b[skin.KEY] then skin.Hide(b) end
        end
    end
    Tip.Elwynn.HideFrames(set)
    Tip.Classic.HideRims(set)
    for _, s in ipairs(set.spacers) do Tip.UseFont(s.line, s.obj, s.path, s.size, s.flags) end
    if set.upgrade then set.upgrade:Hide() end
    set.used, set.bandsUsed, set.spacers, set.green, set.rise = 0, 0, {}, nil, nil
    set.pulse, set.noGlow = nil, nil
end

local function HideBoxes(tooltip)
    local set = boxSets[tooltip]
    if not set then return end
    Unplace(set)
    set.blocks = {}
end

-- A line in the spacers' font that isn't a spacer now gets the body font: the
-- game's text would be squeezed in it (Unplace). Before a block is drawn and
-- when the tooltip shows, so one left that way is put right on the next
-- tooltip, whatever it shows. True when a line was.
local function Heal(tooltip)
    local set = boxSets[tooltip]
    local name = set and tooltip.GetName and tooltip:GetName()
    if not name then return false end
    local path, size, flags, obj
    local healed = false
    for n = 2, tooltip:NumLines() or 0 do
        local line = _G[name .. "TextLeft" .. n]
        local lineSize = line and select(2, line:GetFont())
        if IsSpacerSize(lineSize) then
            local spacer = false
            for _, s in ipairs(set.spacers) do
                if s.line == line then spacer = true break end
            end
            if not spacer then
                if not path then path, size, flags, obj = BodyFont(name, 2) end -- (GameTooltipText's)
                if not path or IsSpacerSize(size) then return healed end
                Tip.UseFont(line, obj, path, size, flags)
                healed = true
            end
        end
    end
    return healed
end

-- Puts the spacer lines in their small font. True when one wasn't in it:
-- EllesmereUI sets its font on every line when the tooltip shows.
local function SpacerFont(tooltip)
    local set = boxSets[tooltip]
    local changed = false
    for _, s in ipairs(set and set.spacers or {}) do
        local path, size = s.line:GetFont()
        if path and not IsSpacerSize(size) then
            Tip.ToSpacer(s.line)
            changed = true
        end
    end
    return changed
end

-- Draws the spacers, boxes, band and arrow of a block's `layout` (Draw) on its
-- lines, after any already drawn (`key`: the item, as the tooltip shows it).
local function Place(tooltip, set, layout, key)
    local name = tooltip:GetName()
    local function At(n) return _G[name .. "TextLeft" .. n] end
    for _, n in ipairs(layout.spacers) do
        local line = At(n)
        local path, size, flags, obj
        if line then
            path, size, flags = line:GetFont()
            obj = line.GetFontObject and line:GetFontObject()
            if type(obj) ~= "table" or obj == Tip.spacerObject then obj = nil end
        end
        -- (a line already in the spacers' font, one left in it or a spacer twice, goes back to the body font)
        if path and IsSpacerSize(size) then path, size, flags, obj = BodyFont(name, 2) end
        if path and not IsSpacerSize(size) then
            -- (put back as it was: its font object, else, a line with a file of its own, the file)
            set.spacers[#set.spacers + 1] = { line = line, obj = obj, path = path, size = size, flags = flags or "" }
        end
    end
    SpacerFont(tooltip)
    local px = PixelUtil and PixelUtil.GetNearestPixelSize(1, tooltip:GetEffectiveScale(), 1) or 1
    local forever = layout.look == "forever"
    local skin = Tip.SKINS[layout.look] -- (the block in a look)
    local group = {} -- (the block's boxes, top to bottom: the Elwynn look's frame goes round them)
    -- (the Boxes part off, layout.flat: neither boxes nor band, the spacers still apart)
    -- A box round lines `first` to `last` (`green`: the upgrade's).
    local function Box(first, last, green)
        set.used = set.used + 1
        set[set.used] = set[set.used] or NewBox(tooltip)
        local b = set[set.used]
        b.fill:SetPoint("TOPLEFT", first, "TOPLEFT", -BOX_X, BOX_Y)
        b.corner:SetPoint("BOTTOMLEFT", last, "BOTTOMLEFT", 0, -BOX_Y)
        b.corner:SetPoint("TOPRIGHT", tooltip, "TOPRIGHT", -BOX_X, 0)
        b.fill:SetPoint("BOTTOMRIGHT", b.corner, "BOTTOMRIGHT")
        Outline(b, px, skin and skin.CUT)
        Paint(b, green, layout.tint, layout.look, tooltip, px)
        if green then
            set.green, set.rise = b.fill, forever and b.cut.rise or nil
            set.pulse, set.noGlow = layout.look == "classic" and b.cls.glow or nil, skin and skin.NO_GLOW
        end
        b.fill:Show()
        for _, e in ipairs(b.edges) do e:SetShown(not (skin and skin.NO_EDGES)) end -- (a look whose boxes have none)
        group[#group + 1] = b
    end
    for i, lines in ipairs(layout.flat and {} or layout.boxes) do
        local first, last = At(lines[1]), At(lines[2])
        if first and last then Box(first, last, i == 1 and layout.upgrade ~= nil) end
    end
    if layout.look == "elwynn" and group[1] then
        Tip.Elwynn.Frame(tooltip, set, group, layout.upgrade ~= nil, layout.tint, px)
    elseif layout.look == "classic" then
        Tip.Classic.Rims(tooltip, set, layout.bars, At, Measure)
    end
    -- (the Forever look: the title in a box of its own, as the rows are; user,
    -- 12-18: "shouldn't the title be in a bracket as well? same as the
    -- tooltip?". Before that a leather band behind it, then a line under it.)
    local title = forever and not layout.flat and layout.title and At(layout.title)
    if title then Box(title, title, false) end
    local arrowLine = layout.upgrade and _G[name .. (layout.upgradeRight and "TextRight" or "TextLeft") .. layout.upgrade]
    if arrowLine then ShowUpgrade(tooltip, set, arrowLine, key, layout.upgradeRight, layout.indent) end
    local head, last = not layout.flat and layout.band and At(layout.band[1]), layout.band and At(layout.band[2])
    if head and last then
        set.bandsUsed = set.bandsUsed + 1
        set.bands[set.bandsUsed] = set.bands[set.bandsUsed] or NewBand(tooltip)
        local b = set.bands[set.bandsUsed]
        b.lastLine = layout.band[2]
        local c = skin and skin.GROUND or layout.tint and BAND_ENCHANT or BAND_WARM
        b.inset = skin and skin.BAND_X or BAND_X
        b.fill:SetColorTexture(c[1], c[2], c[3], c[4])
        for key, other in pairs(Tip.SKINS) do -- (a band is used again in another look: that one's pieces go)
            if key ~= layout.look and b[other.KEY] then other.Hide(b) end
        end
        if skin and skin.Ground then skin.Ground(tooltip, b, layout.tint, px) end
        b.top:SetPoint("TOPRIGHT", head, "TOPLEFT", 0, layout.bandTop or BAND_Y)
        b.top:SetPoint("BOTTOMLEFT", tooltip, "BOTTOMLEFT", b.inset, 0)
        b.fill:SetPoint("TOPLEFT", b.top, "TOPLEFT")
        b.bottom:SetPoint("BOTTOMLEFT", last, "BOTTOMLEFT")
        b.bottom:SetPoint("TOPRIGHT", tooltip, "TOPRIGHT", -b.inset, 0)
        b.fill:Show()
    end
    FitBands(tooltip)
end

-- A line's text, or nil when it has none or it is secret (Midnight: never compared).
local function Readable(text)
    if issecretvalue and issecretvalue(text) then return nil end
    return type(text) == "string" and text or nil
end

-- The line nearest to `index` whose text is `text`; nil when none is.
local function FindLine(name, total, index, text)
    for d = 0, total do
        for _, n in ipairs(d == 0 and { index } or { index - d, index + d }) do
            local line = n >= 1 and n <= total and _G[name .. "TextLeft" .. n]
            if line and Readable(line:GetText()) == text then return n end
        end
    end
end

-- Moves every line of a block's `layout` `by` lines.
local function ShiftLayout(layout, by)
    for i, n in ipairs(layout.spacers) do layout.spacers[i] = n + by end
    for _, lines in ipairs(layout.boxes) do lines[1], lines[2] = lines[1] + by, lines[2] + by end
    if layout.band then layout.band[1], layout.band[2] = layout.band[1] + by, layout.band[2] + by end
    if layout.upgrade then layout.upgrade = layout.upgrade + by end
    if layout.title then layout.title = layout.title + by end
    for i, n in ipairs(layout.bars or {}) do layout.bars[i] = n + by end
end

-- Another addon may move the tooltip's lines after the block is drawn without
-- clearing it: ItemTree keeps its "... for the full tree" hint the last line
-- by writing each line's text one line up (fonts stay put). The spacers' small
-- font and the boxes are on the lines, not their text, so they then sat one
-- line off, the spec rows in the spacers' tiny font. So each block's title is
-- looked for after every Show: when it moved, the block's lines move with it
-- (a Gap, without a title, with the block before it); when it is gone, the
-- boxes go.
local following
local function Follow(tooltip)
    local set = boxSets[tooltip]
    if following or not (set and set.blocks[1]) then return end
    local name, total = tooltip.GetName and tooltip:GetName(), tooltip:NumLines()
    if not (name and total) then return end
    local by, moved = 0, false
    for _, block in ipairs(set.blocks) do
        if block.text then
            local at = FindLine(name, total, block.head, block.text)
            if not at then return HideBoxes(tooltip) end
            by, block.head = at - block.head, at
        end
        if by ~= 0 then
            ShiftLayout(block.layout, by)
            moved = true
        end
    end
    if not moved then return end
    following = true
    local ok, err = pcall(function()
        Unplace(set)
        for _, block in ipairs(set.blocks) do Place(tooltip, set, block.layout, block.key) end
        pcall(tooltip.Show, tooltip) -- (Show fits the lines again)
    end)
    following = false
    if not ok then error(err, 0) end
end

-- Shows the boxes and band of a block's `layout` (Draw), after any already
-- shown, and the upgrade's arrow and green box when it is one (`key`: the
-- item, as the tooltip shows it).
local function ShowBoxes(tooltip, layout, key)
    local name = tooltip.GetName and tooltip:GetName()
    if not name then return end
    local set = boxSets[tooltip]
    if not set then
        set = { used = 0, bands = {}, bandsUsed = 0, spacers = {}, blocks = {} }
        boxSets[tooltip] = set
        tooltip:HookScript("OnTooltipCleared", HideBoxes)
        tooltip:HookScript("OnSizeChanged", function(t)
            Follow(t)
            FitBands(t)
        end)
        tooltip:HookScript("OnShow", function(t)
            local healed = Heal(t)
            if SpacerFont(t) or healed then pcall(t.Show, t) end -- (Show fits the lines again)
        end)
        tooltip:HookScript("OnHide", function()
            if set.upgrade then set.upgrade.start = nil end -- (the next hover starts the motion over)
        end)
        -- (ItemTree's move ends with a Show that needn't change the size)
        if tooltip.Show then hooksecurefunc(tooltip, "Show", Follow) end
    end
    local block = { layout = layout, key = key }
    -- (found again by its title; the compact block, which has none, by its first row)
    local at = layout.anchor or (layout.band and layout.band[1])
    local head = at and _G[name .. "TextLeft" .. at]
    if head then block.head, block.text = at, Readable(head:GetText()) end
    set.blocks[#set.blocks + 1] = block
    Place(tooltip, set, layout, key)
end

-- What the Look parts drew on `tooltip` (the Tooltip editor outlines them as
-- their chips are hovered): { boxes = the boxes and bands, glow = the green
-- box and the moving arrow }, the regions shown.
function Tip.LookRegions(tooltip)
    local out = { boxes = {}, glow = {} }
    local set = boxSets[tooltip]
    if not set then return out end
    for i = 1, set.used do
        if set[i].fill:IsShown() then table.insert(out.boxes, set[i].fill) end
    end
    for i = 1, set.bandsUsed do
        if set.bands[i].fill:IsShown() then table.insert(out.boxes, set.bands[i].fill) end
    end
    if set.green and set.green:IsShown() then table.insert(out.glow, set.green) end
    if set.upgrade and set.upgrade:IsShown() then table.insert(out.glow, set.upgrade.arrow) end
    return out
end

---------------------------------------------------------------- hooks

-- Whether the tooltip belongs to the window, one of its side panels or a
-- frame of ours elsewhere that adds the block itself (owns.addsBlock: My gear
-- beside the Character frame), as their rows do (UI.lua ShowItemTooltip).
-- Not a part of the window that shows plain item tooltips (owns.plainTips:
-- the docked wish list, whose lines are the tracker's): those get the block
-- here, as anywhere else.
local function FromWindow(tooltip)
    local main = ns.UI and ns.UI.Frame and ns.UI.Frame()
    local owner = tooltip.GetOwner and tooltip:GetOwner()
    while owner do
        if owner.plainTips then return false end
        if (main and owner == main) or owner.addsBlock then return true end
        owner = owner.GetParent and owner:GetParent()
    end
    return false
end

local function DisplayedLink(tooltip)
    if TooltipUtil and TooltipUtil.GetDisplayedItem then
        local _, link = TooltipUtil.GetDisplayedItem(tooltip)
        if link then return link end
    end
    if tooltip.GetItem then return select(2, tooltip:GetItem()) end
end

---------------------------------------------------------------- alts

-- The Alts box (user 12-13: "design account wise BOE tooltip so player can
-- see the gain/lost for their alt's main spec"; mock canvas
-- TdwyrZ5oYJE3QukNvWtx5X): on gear that can still go to another character
-- of yours, a box of its own under the others, a row per alt it is for:
--
--   +----------------------------------------------------------+
--   | [bar]  [icon] [30] Tessa                 [up] +6.4  17.4 |
--   | [bar]  [icon] [36] Borin                 [up] +0.8  15.1 |
--   | [bar]  [icon] [33] Mira                  [dn] -3.5   5.0 |
--   +----------------------------------------------------------+
--
-- Each is that character's main spec (Alts.lua) against the gear it last
-- wore, in its own weapon setup: the spec's icon (which tells the class
-- too), its level on a chip (the Level part), its name in its class color,
-- then the gain (Gain %: its share too) and the score (Score), as an off
-- spec's row. The bar: where it stands in that character's own lists. Those
-- that can wear it only later too, whatever Higher-level gear says (orange
-- "lvl 40", the gain in blue, as yours; after the others; user 12-13: a
-- level 1 hunter left off a level 6 bow, "always show"). Not one
-- it isn't for (Can't equip, Not for...), nor one wearing it already. With
-- Upgrades only, only those it is an upgrade for. The best gain first,
-- MAX at most; the editor can leave a character out ("char:" parts).
-- (its helpers in one table: the file's main chunk is near Lua's 200 locals)
local Alt = { MAX = 4 }
-- How it binds (Enum.ItemBind) when it can change hands: on equip, on use,
-- to the account (both kinds; these never bind to you), warbound until equipped.
Alt.TRADE_BINDS = { [2] = true, [3] = true, [7] = true, [8] = true, [9] = true }
Alt.ACCOUNT_BINDS = { [7] = true, [8] = true }
-- (the binds that go through the account, not the mail: to any character of
-- yours, either faction, any realm; the others by mail only, Alts.SameSide)
Alt.ANYWHERE = { [7] = true, [8] = true, [9] = true }

-- Whether item `id` (`link`) can still go to another character of yours:
-- it binds on equip or use and this copy (`at`, TipSpot) isn't bound to you
-- yet, or it binds to the account. A link, a quest reward, a vendor's, the
-- Auction House's (no `at`): by how it binds alone. Not what you wear, the
-- window's worn rows (`at` true) or someone else's gear (at.other).
-- Second result: how it binds.
function Alt.Tradeable(id, link, at)
    if at == true or at == "carried" then return false end
    local Info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local bind = Info and select(14, Info(link or id))
    if not Alt.TRADE_BINDS[bind] then return false end
    if Alt.ACCOUNT_BINDS[bind] or type(at) ~= "table" then return true, bind end
    if at.other or at.equip then return false end
    if at.bag and at.slot then
        local C = C_Container
        local info = C and C.GetContainerItemInfo and C.GetContainerItemInfo(at.bag, at.slot)
        return type(info) == "table" and Plain(info.isBound) == false, bind
    end
    -- (a GUID alone, as the loot window's: bound when the game says so)
    local ok, loc = pcall(function() return C_Item.GetItemLocation(at.guid) end)
    if ok and loc then
        local known, bound = pcall(C_Item.IsBound, loc)
        if known then return Plain(bound) == false, bind end
    end
    return true, bind
end

-- Whether verdict `r` is an upgrade: it fills an empty slot, or gains UPGRADE.
function Alt.IsUp(r)
    return r.empty or (r.delta or 0) >= UPGRADE
end

-- Alt rows `rows` ({ r, name... }), gear they can wear now first, each the
-- best gain first; Alt.MAX of them.
function Alt.Sort(rows)
    table.sort(rows, function(a, b)
        local la, lb = a.r.unlock ~= nil, b.r.unlock ~= nil
        if la ~= lb then return lb end
        if a.r.delta ~= b.r.delta then return a.r.delta > b.r.delta end
        return a.name < b.name
    end)
    for i = #rows, Alt.MAX + 1, -1 do rows[i] = nil end
    return rows
end

-- The Alts box's rows for item `id` (`link`; `item`, its data): { r, key,
-- name, class, spec, level } a character. Their standing (the bars) only
-- while Bars shows (it ranks their lists). Gear that goes by mail (not
-- `anywhere`, Alt.ANYWHERE): only the characters it can reach, your faction
-- on your realm (user 12-13: "alliance and horde can't see each other").
-- Those too low for it yet only with the Alts' Higher-level gear part
-- (altLater, on by default; not your own Higher-level gear's switch).
-- The gains first, for every character (no rankings: tens of milliseconds
-- each at 60); the standing then only for the Alt.MAX rows shown, so a first
-- hover ranks at most that many. Each row's marks: its character's own Enemy
-- type and Biome picks (mark, biome; ns.AltEntry).
function Alt.Lines(id, link, item, anywhere)
    local rows, upOnly, ranked, later = {}, Tip.PartOn("altUp"), Shown("bars"), Shown("altLater")
    for _, a in ipairs(ns.Alts.List()) do
        if (not a.off or forced == "char:" .. a.key) and (anywhere or ns.Alts.SameSide(a)) then
            local p = ns.Alts.Profile(a)
            local s = p and State(p, "worn")
            local r = s and Verdict(s, item, id, true, nil, true)
            if r and r.delta and not (r.cant or r.reason or r.worn or r.loading) and not (upOnly and not Alt.IsUp(r))
                and (later or not r.unlock) then
                rows[#rows + 1] = { r = r, s = s, key = a.key, name = a.name, class = a.class, spec = a.spec,
                                    level = a.level, entry = a.entry }
            end
        end
    end
    Alt.Sort(rows)
    for _, row in ipairs(rows) do
        -- (the same verdict with its standing: the gain is as the first one's)
        if ranked then row.r = Verdict(row.s, item, id, nil, nil, true) or row.r end
        row.mark = ns.TargetMarked(id, item, row.entry) and ns.Target(row.entry) or nil
        row.biome = ns.BiomeMarked(id, item, row.entry)
        row.s, row.entry = nil, nil
    end
    return rows
end

-- What the block says about item `id` for profile `p`: its main spec's line
-- and its off specs' (as Draw takes them), nil when there's nothing to say.
-- `at`: which copy of it this is (Held), each line against its own gear.
-- main.alts: the Alts box's rows, on gear that can change hands (Alt.Lines).
-- WoW Mentor (12-27): the rows for item `id` (`item`) when the player you inspect wears it
-- (the Inspect panel shown, its ranking done): { r, label, pieces, full } each, their PvE
-- spec's (the Inspect panel's) then its PvP (the Inspect PvP panel's); {} otherwise.
function Tip.TheirRows(id, item)
    local out = {}
    local ok = pcall(function()
        local IP = ns.InspectPanel
        local panel = IP and IP.Panel and IP.Panel()
        local cur = IP and IP.Current and IP.Current()
        if not (panel and panel:IsShown() and cur and cur.result and cur.result.p and item and item.slot) then return end
        local g = GroupOf(item)
        if not g then return end
        local theirs = false
        for _, w in ipairs(cur.result.gear and cur.result.gear[g.key] or {}) do
            if w.id == id then theirs = true end
        end
        if not theirs then return end
        local who = cur.unit and UnitName and UnitName(cur.unit) or nil
        local sets = { cur.result }
        local pvp = ns.PvPPanels and ns.PvPPanels.ThemData and ns.PvPPanels.ThemData()
        if pvp and pvp.p and pvp.p.classFile == cur.result.p.classFile then sets[2] = pvp end
        local profs = {}
        for i, d in ipairs(sets) do profs[i] = d.p end
        local _, pieces = Tip.LineLabels(profs)
        for i, d in ipairs(sets) do
            local list = d.ranked and d.ranked[g.key] and d.ranked[g.key].all or {}
            local r = { worn = true, slots = g.slots or 1, label = (ns.GroupLabel and ns.GroupLabel(g, d.p)) or g.label or "" }
            for n, e in ipairs(list) do
                if e.id == id then r.score, r.rank = e.score, n break end
            end
            if not r.score and ns.SlotScorer then
                local fine, score = pcall(ns.SlotScorer, d.p, d.gear)
                if fine and score then r.score = score(item, g.key) end
            end
            local best = list[1] and list[1].score
            if r.score and best and best > 0 then r.ratio = math.min(1, r.score / best) end
            if r.score then
                local pc = pieces[i] or {}
                local more = d.p.pvp and "PvP" or nil
                if who then more = more and (more .. " · " .. who) or who end
                local piece = { icon = pc.icon, name = pc.name, more = more }
                out[#out + 1] = { r = r, label = Tip.RowLabel({ pieces = piece }), pieces = piece, full = true, theirs = true }
            end
        end
    end)
    return ok and out or {}
end

local function Lines(id, link, p, at)
    local item = ns.LinkItem(id, link)
    local source = Tip.Compare(p.spec)
    local s = State(p, source)
    local r = s and Verdict(s, item, id, nil, at)
    if not r then return nil end
    local main = { r = r, source = source, mark = ns.TargetMarked(id, item), biome = ns.BiomeMarked(id, item),
        item = item } -- (item: what its score is made of, for the Alt view: PARTS.Breakdown)
    local lines, offs = { p }, {}
    if not r.cant and OwnClass(p) then
        local all = Tip.SpecLines(p)
        -- (the Tooltip editor's preview with no off spec set up: the one Add
        -- off spec would add stands in, so the off specs' box shows; user 12-13)
        if fakeOff and #all < 2 then
            local e = Tip.NextEntry(p)
            if e then all[2] = Tip.EntryProfile(p, e) end
        end
        for n = 2, #all do
            local ep = all[n]
            local os = State(ep, ep.compare)
            local or_ = os and Verdict(os, item, id, nil, at)
            if or_ then
                lines[#lines + 1] = ep
                offs[#offs + 1] = { r = or_, source = ep.compare }
            end
        end
    end
    -- WoW Mentor (12-27): the main line's PvP twin (PvP.lua), first of the others: the same
    -- spec with its PvP weights, against the same gear ("Affliction · PvP").
    -- (12-27, user: "shows scores, percentage ect for the pve and not pvp"): its % of best and
    -- rank too (full); a PvP main line (the window ranking for PvP) gets its PvE twin instead.
    if not r.cant and OwnClass(p) and ns.PvP and ns.PvP.On() and ns.PvPProfile then
        local ok, twin
        if p.pvp then
            twin = Tip.Profile(p, p.spec, p.setup)
            twin.pvp, twin.weights, ok = nil, nil, true
        else
            ok, twin = pcall(ns.PvPProfile, p)
        end
        local ts = ok and twin and State(twin, source)
        local tr = ts and Verdict(ts, item, id, nil, at)
        if tr then
            table.insert(lines, 2, twin)
            table.insert(offs, 1, { r = tr, source = source, full = true })
        end
    end
    local labels, pieces = Tip.LineLabels(lines)
    main.label, main.pieces = labels[1], pieces[1]
    for i, o in ipairs(offs) do o.label, o.pieces = labels[i + 1], pieces[i + 1] end
    -- WoW Mentor (12-27): an item the player you inspect wears: their PvE and PvP rows, its
    -- score for them, % of their best and rank (the Inspect panel's ranking, its PvP panel's).
    for _, o in ipairs(Tip.TheirRows(id, item)) do offs[#offs + 1] = o end
    -- Level 60 on, below 60: the main spec at 60 against the same gear (not
    -- for an item it can't use there: Not for, Blacklisted...).
    local p60 = not r.cant and SixtyOn() and Tip.AtMax(p)
    local s60 = p60 and State(p60, source)
    local r60 = s60 and Verdict(s60, item, id, nil, at)
    if r60 and not (r60.cant or r60.reason) then
        main.sixty = { r = r60, source = source, label = main.label, pieces = main.pieces }
    end
    if Shown("alts") and ns.Alts then
        local ok, bind = Alt.Tradeable(id, link, at)
        if ok then main.alts = Alt.Lines(id, link, item, Alt.ANYWHERE[bind]) end
    end
    -- The BiS for box (BisFor.lua): who else it is for; not in the Alt view.
    if ns.BisFor and not PARTS.AltOn() then main.bisFor = ns.BisFor.Box(id, link, item, forced) end
    return main, offs
end

-- Whether the block is the compact one now: Fold to one row on, and not
-- while Shift held unfolds it (Shift shows all on). Only while Item tooltips
-- are on: with them off, the window's own tooltips (which keep the block)
-- show the full one. The editor's preview folds it for the chip of Fold or
-- of a folded rows' part hovered (foldScore...), and unfolds it for a hovered
-- chip whose part is the unfolded block's (UNFOLDED: the Main spec and Off
-- specs groups', since 12-21 the unfolded block's alone). (Declared above, for the source box.)
local UNFOLDED = { title = true, score = true, gain = true, pct = true, vs = true, best = true, rank = true,
    offs = true, offScore = true, offGain = true, offPct = true, offVs = true, offBest = true, offRank = true }
function Compact()
    if forced == "fold" or caseForced == "fold" then return true end
    if type(forced) == "string" and forced:sub(1, 4) == "fold" then return true end
    if forced and UNFOLDED[forced] then return false end
    if ns.db == nil or ns.db.tooltip == false or not Tip.PartOn("fold") then return false end
    return not (Tip.PartOn("shift") and ShiftHeld())
end

-- Shift pressed or released with Compact on: a tooltip that shows the block
-- is filled again, so the block changes at once and not on the next hover.
-- One of the game's with RefreshData, which is what the game itself calls
-- when an item's data arrives: it clears the tooltip, fills it from what it
-- was last set to and runs the item hooks again (Annotate). A bag item's
-- tooltip is filled again every 0.2 s anyway. One of the window's own (the
-- hooks leave those alone: FromWindow) by the hovered row's OnEnter, which
-- filled it: the game's lines, the block, then the window's lines.
local function Refill(tooltip)
    if not (tooltip and tooltip.IsShown and tooltip:IsShown()) then return end
    local set = boxSets[tooltip]
    if not (set and set.blocks[1]) then return end
    if FromWindow(tooltip) then
        local owner = tooltip:GetOwner()
        local enter = owner and owner.GetScript and owner:GetScript("OnEnter")
        if enter then enter(owner, true) end
    elseif type(tooltip.RefreshData) == "function" then
        pcall(tooltip.RefreshData, tooltip)
    end
end

-- The BiS for box's lists made or a player read (BisFor.lua), or Shift with
-- rows held back: the item tooltips that show a block filled again.
function Tip.BisRefill()
    Refill(GameTooltip)
    Refill(ItemRefTooltip)
end

-- Adds the block for item `id` (its `link` when known: random suffixes, items
-- the data lacks) to `tooltip`, for profile `p`: your character by default,
-- or the profile the window shows (another class gets no comparison with your
-- gear, nor your off specs). `at`: which copy of it this is (Held). The
-- compact block when Settings says so (Compact). Returns the main spec's
-- verdict, nil when nothing was added (not gear, or no stat weights).
-- `sources`: a last box's lines, where the item comes from (SourceBox, or
-- the window's: Tip.SourceLines).
function Tip.AddBlock(tooltip, id, link, p, at, sources)
    p = p or ns.GetPlayer()
    local main, offs = Lines(id, link, p, at)
    if not main then return nil end
    Heal(tooltip) -- (the game's lines, before ours go under them)
    local first = tooltip:NumLines() + 1
    local layout = Draw(tooltip, main, offs, nil, Compact(), sources)
    Tip.NormalFont(tooltip, first)
    ShowBoxes(tooltip, layout, link or id)
    return main.r
end

---------------------------------------------------------------- the editor's samples

-- The Tooltip editor's preview items (TooltipEditor.lua; user 12-13: "fake
-- an item and show fake tooltips for everything", "make all the edge cases
-- right"): a case each, its numbers made up but drawn by the same code as a
-- real item's (Draw), so every part and look can be seen, whatever the
-- character wears or carries: an upgrade (the green box and the moving
-- arrow), the best in slot (the full orange bar, the star), a downgrade, one
-- you wear, gear you can wear only later (blue, Higher-level gear), one that
-- is better at level 60 only (the Level 60 box's gold gain), one that
-- completes a set bonus (the gain told as a sum: the item, the bonus, Total;
-- user 12-13: "you should give examples for gear set comparison"), a
-- one-hand weapon (a line for each hand, the better one the upgrade) and one
-- you can't equip. Each borrows an item of the data's for its name, icon, stats and
-- source (`id`; `vs`: the worn one it is compared with), with the main
-- spec's numbers, the off specs' and the Level 60 box's (score, base: what
-- it replaces scores; rank, ratio: where it stands; set: the bonus it
-- completes is worth, `pieces` its set's piece counts from and to; hands:
-- a weapon's, the same per hand with `vs` each; effect: the share of the
-- main spec's score a made-up proc takes, for the Alt view: PARTS.Sample). `tip`: what it shows, for
-- the editor's tooltip on it (with %d, the level cap). `label`: its name in
-- the editor (with %d, the level cap). `force`: the part it is about, shown
-- (dimmed, by the editor) while it is off. (Higher-level gear's case has none:
-- off, it shows what the tooltip then does, "Usable at level N" and no gain,
-- so its chip's click shows the difference; user 12-13.)
local SAMPLES = {
    { key = "upgrade", label = "Upgrade", tip = "Better than what you wear.", id = 9512, vs = 6340,
      main = { score = 48.2, base = 39.6, rank = 2, ratio = 0.93 },
      off = { score = 36.4, base = 31.0, rank = 1, ratio = 1 },
      sixty = { score = 71.5, base = 60.2, rank = 4, ratio = 0.86 } },
    { key = "bis", label = "Best in slot", tip = "The best you can get for the slot.", id = 7686, vs = 1076,
      main = { score = 41.0, base = 27.5, rank = 1, ratio = 1 },
      off = { score = 22.8, base = 24.0, rank = 9, ratio = 0.71 },
      sixty = { score = 33.0, base = 21.4, rank = 6, ratio = 0.8 } },
    { key = "down", label = "Downgrade", tip = "Worse than what you wear.", id = 2039, vs = 7686,
      main = { score = 22.4, base = 30.8, rank = 17, ratio = 0.58 },
      off = { score = 26.0, base = 24.1, rank = 6, ratio = 0.77 },
      sixty = { score = 30.2, base = 41.0, rank = 23, ratio = 0.52 } },
    { key = "worn", label = "Equipped", tip = "One you're wearing.", id = 6693, worn = true,
      main = { score = 30.8, rank = 8, ratio = 0.74 },
      off = { score = 24.1, rank = 11, ratio = 0.66 },
      sixty = { score = 41.0, rank = 12, ratio = 0.7 } },
    -- (the game's comparison tooltip beside the one hovered: one you wear,
    -- under the game's grey "Currently Equipped"; no block with its part off,
    -- so the chip's click shows the difference; the cloak the Upgrade case
    -- replaces, its numbers that case's `base`; `beside`: the case of the
    -- item hovered, drawn beside it by the editor, as the game shows the two:
    -- user 12-18, "currently equipped example should show 2 items")
    { key = "compare", label = "Currently Equipped", tip = "The tooltip of what you wear, beside the item you hover.",
      id = 6340, worn = true, compare = true, beside = "upgrade",
      main = { score = 39.6, rank = 9, ratio = 0.77 },
      off = { score = 31.0, rank = 3, ratio = 0.85 },
      sixty = { score = 60.2, rank = 15, ratio = 0.72 } },
    { key = "later", label = "Higher-level gear", tip = "Gear you can't wear yet.", id = 11626, vs = 9512, unlock = true,
      main = { score = 61.0, base = 48.2 },
      off = { score = 40.2, base = 36.4 },
      sixty = { score = 80.4, base = 71.5, rank = 2, ratio = 0.95 } },
    { key = "sixty", label = "Level %d", tip = "Better once you're level %d.", id = 286984, vs = 9243, force = "sixty",
      main = { score = 18.6, base = 20.7, rank = 12, ratio = 0.66 },
      off = { score = 15.2, base = 14.9, rank = 10, ratio = 0.7 },
      sixty = { score = 52.3, base = 38.0, rank = 1, ratio = 1 } },
    { key = "set", label = "Set bonus", tip = "Completes a set bonus.", id = 10399, vs = 3313, pieces = { 2, 3 },
      main = { score = 27.4, base = 29.0, set = 9.2, rank = 3, ratio = 0.88 },
      off = { score = 19.6, base = 20.8, set = 6.1, rank = 5, ratio = 0.8 },
      sixty = { score = 12.0, base = 14.5, set = 3.0, rank = 30, ratio = 0.45 } },
    { key = "hands", label = "Weapons", tip = "A one-hand weapon: a line for each hand.", id = 1937,
      main = { score = 38.2, effect = 0.2, hands = { { score = 38.2, base = 30.5, vs = 16890, rank = 4, ratio = 0.84 },
          { score = 14.1, base = 11.0, vs = 5192, rank = 2, ratio = 0.93 } } },
      off = { score = 29.0, hands = { { score = 29.0, base = 31.2, vs = 16890, rank = 9, ratio = 0.7 },
          { score = 10.4, base = 9.1, vs = 5192, rank = 5, ratio = 0.81 } } },
      sixty = { score = 20.5, hands = { { score = 20.5, base = 44.0, vs = 16890, rank = 40, ratio = 0.38 },
          { score = 7.6, base = 16.2, vs = 5192, rank = 31, ratio = 0.41 } } } },
    -- (another class's set piece: the warlock's, a warlock gets the priest's)
    -- (gear you can trade: the Alts box, a row per other character of yours,
    -- `alts` their made-up numbers in turn, one they can wear only later;
    -- stand-ins for a character with none: Alt.Sample)
    { key = "alts", label = "Alts", tip = "Gear you can trade, and what it gives your other characters.", id = 2951,
      vs = 1491, force = "alts",
      main = { score = 21.0, base = 22.4, rank = 7, ratio = 0.81 },
      off = { score = 17.2, base = 15.9, rank = 4, ratio = 0.88 },
      sixty = { score = 12.4, base = 18.0, rank = 34, ratio = 0.4 },
      alts = { { score = 17.4, base = 11.0, ratio = 0.92 }, { score = 15.1, base = 14.3, ratio = 0.7 },
          { score = 5.0, base = 8.5, ratio = 0.3 }, { score = 17.0, base = 11.8, unlock = true } } },
    -- (the BiS for box, BisFor.lua: who else a raid trinket is for, every
    -- spec or your raid's stand-ins with Party and raid on, BF.Sample; your
    -- own numbers a Protection warrior's, as the mock's)
    { key = "bisfor", label = "Ranking for other specs", tip = "Who else it is best for.", id = 278304, vs = 13965, force = "bisFor",
      bisFor = true,
      main = { score = 14.8, base = 17.9, rank = 9, ratio = 0.61 },
      off = { score = 21.6, base = 17.4, rank = 2, ratio = 0.97 },
      sixty = { score = 14.8, base = 17.9, rank = 9, ratio = 0.61 } },
    { key = "cant", label = "Can't equip", tip = "Gear your class can't wear.", cant = true, id = 16701, class = "WARLOCK", other = { id = 16695, class = "PRIEST" } },
}
Tip.SAMPLES = SAMPLES

-- Case `c` for profile `p`: the one it shows (the other class's piece for
-- that class's own player).
local function SampleCase(c, p)
    if c.other and p.classFile == c.class then return c.other end
    return c
end

-- The level a case of gear you can wear only later asks for: a few above yours.
local function SampleUnlock(p)
    return math.min(p.level + 5, ns.MAX_LEVEL)
end

-- Its id (the item its name, icon and source are from), for profile `p`.
function Tip.SampleId(c, p)
    return SampleCase(c, p or ns.GetPlayer()).id
end

-- What marks case `c` on its button in the editor, at a glance: the mark
-- its tooltip shows (the up arrow in green, blue or gold; the best in slot's
-- star; the down arrow; the check; the cross; the weapons sign), or for the
-- set bonus its piece count ("3/5"). Returns the texture and its color (0-1)
-- or nil and the text, and the text's color.
local BADGES = {
    upgrade = { MEDIA .. "TipUp", GREEN }, bis = { MEDIA .. "TipStar", BIS }, down = { MEDIA .. "TipDown", RED },
    worn = { "Interface\\RaidFrame\\ReadyCheck-Ready" }, later = { MEDIA .. "TipUp", BLUE },
    sixty = { MEDIA .. "TipUp", GOLD }, hands = { MEDIA .. "SignWeapons" },
    cant = { "Interface\\RaidFrame\\ReadyCheck-NotReady" }, alts = { MEDIA .. "Character", GOLD },
    compare = { MEDIA .. "TipRight" }, -- (beside the one hovered)
    bisfor = { MEDIA .. "SignClass", BIS },
}
function Tip.SampleBadge(c)
    local b = BADGES[c.key]
    if b then
        if b[2] then return b[1], Rgb(b[2]) end
        return b[1], 1, 1, 1
    end
    local set = c.pieces and ns.LevelSetOf and ns.LevelSetOf[c.id]
    if set then
        local r, g, bl = Rgb(GOLD)
        return nil, string.format("%d/%d", c.pieces[2], #set.items), r, g, bl
    end
end

-- The game's lines for case `c` on `tooltip` (cleared), as the game's own
-- item tooltip has them: the name in its quality's color, the slot (and its
-- armor type), the plain stats; the class it is for (red) on one you can't
-- equip, the level it needs (red) on one you can wear only later.
function Tip.SampleHead(tooltip, c, p)
    p = p or ns.GetPlayer()
    local own = SampleCase(c, p)
    local item = ns.Items[own.id]
    if not item then return end
    -- (ours, not the game's CURRENTLY_EQUIPPED: zhCN's 当前装备 should read 已装备, user 12-18)
    if c.compare then tooltip:AddLine(L["Currently Equipped"], 0.5, 0.5, 0.5) end
    tooltip:AddLine(ns.QualityHex(item.quality) .. (ns.ItemName(own.id) or item.name) .. "|r")
    local slot = item.slot == 13 and L["One-Hand"] or nil
    for _, g in ipairs(ns.SlotGroups) do
        if g.inv and g.inv[item.slot] then slot = g.label end
    end
    local kind = ((item.class == 4 and item.subclass and item.subclass >= 1 and item.subclass <= 4)
        or (item.class == 2 and item.subclass)) and GetItemSubClassInfo and GetItemSubClassInfo(item.class, item.subclass) or nil
    if kind then tooltip:AddDoubleLine(slot or "", kind, 1, 1, 1, 1, 1, 1) else tooltip:AddLine(slot or "", 1, 1, 1) end
    local w = item.weapon
    if w and w.min and w.max and w.speed then
        tooltip:AddDoubleLine(string.format(DAMAGE_TEMPLATE or "%s - %s Damage", w.min, w.max),
            string.format("%s %.2f", WEAPON_SPEED or "Speed", w.speed), 1, 1, 1, 1, 1, 1)
        tooltip:AddLine(string.format(DPS_TEMPLATE or "(%s damage per second)", string.format("%.1f", w.dps or 0)), 1, 1, 1)
    end
    for _, k in ipairs({ { "str", "STRENGTH" }, { "agi", "AGILITY" }, { "sta", "STAMINA" }, { "int", "INTELLECT" },
            { "spi", "SPIRIT" } }) do
        local v = item.stats and item.stats[k[1]]
        if v and v > 0 then
            tooltip:AddLine(string.format("+%d %s", v, _G["ITEM_MOD_" .. k[2] .. "_SHORT"] or k[2]), 1, 1, 1)
        end
    end
    if c.cant then
        local names = LOCALIZED_CLASS_NAMES_MALE or {}
        tooltip:AddLine(string.format(ITEM_CLASSES_ALLOWED or "Classes: %s", names[own.class] or own.class),
            1, 0.13, 0.13)
    end
    if c.unlock then
        tooltip:AddLine(string.format(ITEM_MIN_LEVEL or "Requires Level %d", SampleUnlock(p)), 1, 0.13, 0.13)
    end
end

-- A case's made-up score split into parts, for the Alt view (PARTS.Breakdown): the
-- borrowed item's own for your spec (the scorer's, against what you wear),
-- scaled to add up to `score`; for a spec that values nothing on it, its
-- plain stats by size. `effect`: the share of the score a made-up effect
-- takes (the weapon's: a proc), so its line can be seen.
PARTS.plain = { str = true, agi = true, sta = true, int = true, spi = true }
function PARTS.Sample(item, p, score, effect)
    if not (item and score) then return nil end
    local s = State(p, "worn")
    local g = GroupOf(item)
    local parts = s and s.parts and s.parts(item, g and g.key or "mainhand") or {}
    local sum = 0
    for _, part in ipairs(parts) do sum = sum + part.score end
    if sum <= 0 then
        parts, sum = {}, 0
        for stat, value in pairs(item.stats or {}) do
            if PARTS.plain[stat] and value > 0 then
                parts[#parts + 1] = { stat = stat, value = value, score = value }
                sum = sum + value
            end
        end
    end
    local out = {}
    for _, part in ipairs(parts) do
        if part.kind ~= "effect" or not effect then
            local copy = {}
            for k, v in pairs(part) do copy[k] = v end
            out[#out + 1] = copy
        elseif effect then
            sum = sum - part.score
        end
    end
    local rest = score * (1 - (effect or 0))
    for _, part in ipairs(out) do part.score = sum > 0 and part.score * rest / sum or 0 end
    if effect then out[#out + 1] = { kind = "effect", score = score * effect } end
    table.sort(out, function(a, b)
        local x, y = math.abs(a.score), math.abs(b.score)
        if x ~= y then return x > y end
        return (a.stat or a.kind) < (b.stat or b.kind)
    end)
    return out
end

-- Case `c`'s block, as Lines gives a real item's: its main spec's line, its
-- off specs' (yours, or the one standing in: Tip.PreviewLines), its Level 60
-- box. Verdict's rules kept: gear you can wear only later has no standing,
-- and its gain only with Higher-level gear on (LaterOn); the Level 60 box
-- with Level 60 on (SixtyOn); one you can't equip, nothing but that.
-- The Alts case's rows: your other characters (Alts.lua; one left out only
-- while its chip is hovered), else stand-ins in four classes about your
-- level; the lowest of them (of two or more) too low to wear it yet, with
-- the case's `unlock` numbers, the others its other `alts` numbers in turn.
-- Their rules as Alt.Lines': Higher-level gear, Upgrades only.
Alt.STAND_INS = { { "Tessa Moon", "HUNTER", "beastmastery", 2 }, { "Borin Stone", "PALADIN", "retribution", 6 },
    { "Mira Dawn", "PRIEST", "holy", 3 }, { "Kael Leaf", "DRUID", "feral", -6 } }
function Alt.Sample(c, p)
    local chars, reach = {}, false
    for _, a in ipairs(ns.Alts.List()) do
        -- (its item binds on equip: your faction on your realm, as Alt.Lines;
        -- stand-ins only while none is, not while those are left out)
        if ns.Alts.SameSide(a) then
            reach = true
            if not a.off or forced == "char:" .. a.key then chars[#chars + 1] = a end
        end
    end
    if not reach then
        for i, s in ipairs(Alt.STAND_INS) do
            chars[i] = { key = s[1], name = ns.Alts.ShortName(s[1]), class = s[2], spec = s[3], part = "alts",
                         level = math.max(1, math.min(ns.MAX_LEVEL, p.level + s[4])) }
        end
    end
    local rows, upOnly, now, later, low = {}, Tip.PartOn("altUp"), {}, nil, nil
    for _, n in ipairs(c.alts) do
        if n.unlock then later = n else now[#now + 1] = n end
    end
    for i, a in ipairs(chars) do
        if chars[2] and (not low or a.level < chars[low].level) then low = i end
    end
    local k = 0
    for i, a in ipairs(chars) do
        local n = i == low and later
        if not n then
            k = k + 1
            n = now[(k - 1) % #now + 1]
        end
        local r = { score = n.score, base = n.base, delta = n.score - n.base, ratio = n.ratio, slots = 1 }
        if n.unlock then r.unlock, r.ratio = math.min(a.level + 4, ns.MAX_LEVEL), nil end
        if not (upOnly and not Alt.IsUp(r)) and (not r.unlock or Shown("altLater")) then
            rows[#rows + 1] = { r = r, key = a.key, part = a.part, name = a.name, class = a.class, spec = a.spec,
                                level = a.level }
        end
    end
    return Alt.Sort(rows)
end

local function SampleLines(c, p)
    local item = ns.Items[SampleCase(c, p).id]
    local label
    for _, g in ipairs(ns.SlotGroups) do
        if item and g.inv and g.inv[item.slot] then label = ns.GroupLabel(g, p) end
    end
    local all, labels, pieces = Tip.PreviewLines(p)
    if c.cant then
        return { r = { cant = L["Other classes only"] }, source = "equipped", label = labels[1] }, {}
    end
    local function Verdict_(n, sixty)
        local r = { score = n.score, slots = 1, label = label, rank = n.rank, ratio = n.ratio }
        if n.hands then
            -- (a line per hand, as HandVerdict's options; the better one leads)
            r.options = {}
            for i, h in ipairs(n.hands) do
                local hand = i == 1 and L["Main Hand"] or L["Off Hand"]
                local o = { hand = i == 1 and "mainhand" or "offhand", label = hand, rankLabel = hand,
                    base = h.base, delta = h.score - h.base, vs = { { id = h.vs } }, list = {}, slots = 1,
                    rank = h.rank, ratio = h.ratio }
                r.options[i] = o
                if not r.best or o.delta > r.best.delta then r.best = o end
            end
            r.delta, r.vs, r.base = r.best.delta, r.best.vs, r.best.base
            r.rank, r.ratio = r.best.rank, r.best.ratio -- (the row's bar: the leading hand's)
            return r
        end
        if c.worn then
            r.worn = true
        elseif n.base then
            r.base, r.delta, r.vs = n.base, n.score - n.base, { { id = c.vs } }
            local set = n.set and ns.LevelSetOf and ns.LevelSetOf[c.id]
            if set then
                r.delta, r.setGain = r.delta + n.set, n.set
                r.setMove = { set = set, from = c.pieces[1], to = c.pieces[2] }
            end
        end
        if c.unlock and not sixty then
            r.unlock, r.rank, r.ratio = SampleUnlock(p), nil, nil
            if not LaterOn() then r.base, r.delta, r.vs = nil, nil, nil end
        end
        return r
    end
    local main = { r = Verdict_(c.main), source = "equipped", label = labels[1], pieces = pieces[1] }
    main.parts = PARTS.Sample(item, p, main.r.score, c.main.effect)
    local offs = {}
    for n = 2, #all do
        offs[#offs + 1] = { r = Verdict_(c.off), source = "equipped", label = labels[n], pieces = pieces[n] }
    end
    if SixtyOn() then
        main.sixty = { r = Verdict_(c.sixty, true), source = "equipped", label = labels[1], pieces = pieces[1] }
    end
    if c.alts and Shown("alts") then main.alts = Alt.Sample(c, p) end
    if c.bisFor and ns.BisFor then main.bisFor = ns.BisFor.Sample(forced) end
    return main, offs
end

-- The Tooltip editor's preview (TooltipEditor.lua): item `id` (`link`) on
-- `tooltip`, the game's lines already there, as item tooltips show it: the
-- block, its source box with Source on all items on (the preview's items are
-- yours), the wish list line. (tags.bars: the lines that start with a bar;
-- tags.labels: the spec rows, each its line, what comes before its label and its icon: SpecRow.)
-- With no off spec set up, one stands in (Lines: fakeOff), so the off specs'
-- box and its parts can be seen. Part `force` (one hovered in the editor) is shown though
-- it is off. `at`: which copy of it this is (Held: { equip = slot } for one
-- you wear). `sample`: one of SAMPLES instead of a real item (its game lines
-- there already: Tip.SampleHead), its made-up block. Returns which part each
-- line's two sides show, { [line] = { left = part, right = part } }, and the
-- main spec's verdict.
function Tip.Preview(tooltip, id, link, force, at, sample)
    tags, forced, fakeOff, caseForced = { bars = {}, labels = {} }, force, true, sample and sample.force
    sourcePart = force == "source" and "source" or "sourceAll"
    local ok, r = pcall(function()
        local all = forced == "source" or forced == "sourceAll" or ns.db.tooltipSourceAll == true
        local r
        -- (the comparison tooltip's case, Currently Equipped off: the game's lines alone)
        if sample and sample.compare and not Shown("compare") then return nil end
        if sample then
            local p = ns.GetPlayer()
            id, link = Tip.SampleId(sample, p), nil
            local main, offs = SampleLines(sample, p)
            Heal(tooltip)
            local first = tooltip:NumLines() + 1
            local layout = Draw(tooltip, main, offs, nil, Compact(), all and SourceBoxOf(id, "player") or nil)
            Tip.NormalFont(tooltip, first)
            ShowBoxes(tooltip, layout, "sample:" .. sample.key)
            r = main.r
        else
            r = Tip.AddBlock(tooltip, id, link, nil, at, all and SourceBoxOf(id, "player") or nil)
        end
        -- (an item on no list gets the line your first list would give it, so the part can be seen)
        local wish = Shown("wish") and ns.WishList
            and (ns.WishList.TipText(id, link) or ns.WishList.SampleTipText())
        if wish then
            if r then Tip.Gap(tooltip) end
            local first = tooltip:NumLines() + 1
            Tag("wish")
            Line(tooltip, wish)
            Tip.NormalFont(tooltip, first)
        end
        return r
    end)
    local out = tags
    tags, forced, sourcePart, fakeOff, caseForced = nil, nil, "source", false, nil
    Tag()
    if not ok then error(r, 0) end
    return out, r
end

-- An enchant's block on a tooltip of the window's (EnchantsView.lua's ShowTip),
-- under the game's lines for its spell or its item, in the shape of an item's
-- (user, 12-04: "matching our existing style"):
--
--     [logo] Forever Leveling BiS
--   +----------------------------------------------------------+
--   | [bar]  [icon] Protection                             23.8 |
--   |        [up]   +6.0  (+34%)   vs Stamina +3 and Armor +24  |
--   |               86% of best                       #2 Chest  |
--   +----------------------------------------------------------+
--   +----------------------------------------------------------+
--   | [#] Leatherworking [175]                 Pattern: Trainer |
--   +----------------------------------------------------------+
--
-- Profile `p`'s row with the enchant's score, its gain over the enchant on
-- your gear (the green box and the arrow for a better one), where it stands
-- among the slot's, then where it comes from (`sources`: the last box's
-- lines). `r`: its verdict in Verdict's shape (score; worn, or delta with base
-- and vsText, or empty with emptyText; ratio, rank, slots, label, pick,
-- bestText; key, the enchant's id; enchant, the enchant), nil for one we can't price: the source box
-- alone. Compact as an item's block. Returns whether anything was added.
function Tip.AddEnchant(tooltip, p, r, sources)
    if not r then return Tip.AddSources(tooltip, sources, TINT_ENCHANT) end
    Heal(tooltip)
    local first = tooltip:NumLines() + 1
    local labels, pieces = Tip.LineLabels({ p })
    local main = { r = r, label = labels[1], pieces = pieces[1], mark = ns.TargetEnchantMarked(r.enchant) }
    local layout = Draw(tooltip, main, {}, nil, Compact(), sources)
    layout.tint = TINT_ENCHANT -- (violet, not an item's warm band: Paint, Place)
    Tip.NormalFont(tooltip, first)
    ShowBoxes(tooltip, layout, r.key)
    return true
end

-- The source box by itself, on a tooltip of the window's that got no block
-- (AddBlock gave nil): `sources` as AddBlock takes them. Returns whether it
-- added one. `tint`: its box's color (an enchant's: Tip.AddEnchant).
function Tip.AddSources(tooltip, sources, tint)
    if not (sources and sources[1]) then return false end
    Heal(tooltip)
    local first = tooltip:NumLines() + 1
    -- (a look whose box stands by itself too, ALONE: Elwynn's in its vine,
    -- Classic's in its border; Forever's cut corners need the
    -- ground under them, which a box alone hasn't)
    local skin = Tip.SKINS[Tip.Look()]
    local layout = { boxes = {}, spacers = {}, tint = tint, look = skin and skin.ALONE and Tip.Look() or nil }
    Line(tooltip, " ")
    layout.spacers[1] = tooltip:NumLines()
    SourceRows(tooltip, sources)
    layout.boxes[1] = { layout.spacers[1] + 1, tooltip:NumLines() }
    Line(tooltip, " ")
    layout.spacers[2] = tooltip:NumLines()
    Tip.NormalFont(tooltip, first)
    ShowBoxes(tooltip, layout)
    return true
end

-- The block as text only, on a tooltip of another addon's that has no lines
-- of the game's tooltip to put boxes on (Dialogue UI's: DialogueUI.lua). It
-- takes AddLine and AddDoubleLine, and a blank line with AddBlankLine when it
-- has one (a line of " " would be as tall as text). Compact when Settings says
-- so, as the game's tooltips (full with Shift held when it is drawn: it isn't
-- ours to fill again). Returns the main spec's verdict, nil when nothing was added.
function Tip.AddLines(tooltip, id, link, p)
    p = p or ns.GetPlayer()
    local main, offs = Lines(id, link, p)
    if not main then return nil end
    local n = 0
    local out = {}
    function out.NumLines() return n end
    function out.AddLine(_, text, ...)
        n = n + 1
        if text == " " and tooltip.AddBlankLine then return tooltip:AddBlankLine() end
        return tooltip:AddLine(text, ...)
    end
    function out.AddDoubleLine(_, ...)
        n = n + 1
        return tooltip:AddDoubleLine(...)
    end
    Draw(out, main, offs, true, Compact())
    return main.r
end

-- ItemTree keeps its "... for the full tree" hint the tooltip's last line,
-- moving it under the lines added after its block (Follow), but only on the
-- next frame or a resize: an equipped or bag item's tooltip is filled again
-- every 0.2 s, and each time it was drawn once with the hint above the block,
-- so the block, its band's foot and ItemTree's rule flickered. So it is asked
-- to move it now, after the block's last lines and before the tooltip's Show.
function Tip.HintLast(tooltip)
    local itemTree = rawget(_G, "ItemTree")
    local module = type(itemTree) == "table" and rawget(itemTree, "Tooltip")
    local keep = type(module) == "table" and module.KeepHintLast
    if type(keep) == "function" then pcall(keep, tooltip) end
end

-- A short spacer line under the block, so lines added after it (UI.lua)
-- don't sit on the band's bottom edge.
function Tip.Gap(tooltip)
    Line(tooltip, " ")
    ShowBoxes(tooltip, { boxes = {}, spacers = { tooltip:NumLines() } })
end

-- Where the item the tooltip shows is, for telling the very item the gear
-- compared with uses from another copy of it (Held: a ring, trinket or
-- one-hander that gear has one of is else judged as a second one): { equip }
-- when it is filled from one of your equipped slots (the Character frame's,
-- or an addon's that fills it the same way), { bag, slot } from one of your
-- bag or bank slots, and its item's GUID (tooltip `data`, else the
-- tooltip's own). Nil for a quest's reward, a link: no copy of yours. It runs
-- on every fill (a bag item's, every 0.2 s), so it is one reused table.
local spot = {}
-- The comparison tooltips beside an item's (your gear it would replace, the
-- game's "Currently Equipped"): they get the block too (user, 12-18: "the
-- tooltip is only showing on the hovered item not the equipped item"),
-- always for your character, whatever the window plans: the gear is yours.
function Tip.IsComparison(tooltip)
    return tooltip ~= nil and (tooltip == rawget(_G, "ShoppingTooltip1") or tooltip == rawget(_G, "ShoppingTooltip2")
        or tooltip == rawget(_G, "ItemRefShoppingTooltip1") or tooltip == rawget(_G, "ItemRefShoppingTooltip2"))
end

local function TipSpot(tooltip, data)
    local info = tooltip.GetPrimaryTooltipInfo and tooltip:GetPrimaryTooltipInfo()
    local getter = info and Plain(info.getterName)
    local args = info and type(info.getterArgs) == "table" and info.getterArgs
    spot.equip, spot.bag, spot.slot, spot.other = nil, nil, nil, nil
    local guid = Plain((type(data) == "table" and data.guid) or (info and info.tooltipData and info.tooltipData.guid))
    spot.guid = type(guid) == "string" and guid or nil
    if args and getter == "GetInventoryItem" then
        local unit, slot = Plain(args[1]), Plain(args[2])
        if type(slot) == "number" and slot >= 1 and slot <= 19 and type(unit) == "string"
            and (unit == "player" or (UnitIsUnit and UnitIsUnit(unit, "player"))) then
            spot.equip = slot
        else
            spot.other = true -- (someone else's: the Alts box's Tradeable)
        end
    elseif args and getter == "GetBagItem" then
        local bag, slot = Plain(args[1]), Plain(args[2])
        if type(bag) == "number" and type(slot) == "number" then spot.bag, spot.slot = bag, slot end
    elseif spot.guid and Tip.IsComparison(tooltip) and C_Item and C_Item.GetItemLocation then
        -- (the comparison tooltips' item, by its GUID: the one you wear, as its slot's)
        local ok, loc = pcall(C_Item.GetItemLocation, spot.guid)
        local slot = ok and loc and loc.IsEquipmentSlot and loc:IsEquipmentSlot() and Plain(loc:GetEquipmentSlot())
        if type(slot) == "number" and slot >= 1 and slot <= 19 then spot.equip = slot end
    end
    if not (spot.guid or spot.equip or spot.bag or spot.other) then return nil end
    return spot
end

local function Annotate(tooltip, data)
    local link = DisplayedLink(tooltip)
    local id = link and tonumber(link:match("item:(%d+)"))
    -- (Already on this fill when it went in ahead of ItemTree's block: AheadOfItemTree.)
    local set = boxSets[tooltip]
    if id and set and set.blocks[1] and set.link == link then return end
    -- An item on a wish list says which (WishList.lua: the list's star and
    -- name), under the block, or by itself on an item with no block (on an
    -- Account list for another character's class); once a fill.
    local wish = id and Shown("wish") and ns.WishList and ns.WishList.TipText(id, link)
    if wish then
        local name = tooltip.GetName and tooltip:GetName()
        for i = 1, name and tooltip:NumLines() or 0 do
            local left = _G[name .. "TextLeft" .. i]
            if left and Plain(left:GetText()) == wish then wish = nil break end
        end
    end
    -- (another player's item, on someone you inspect: where it comes from, the block's last box)
    local block = id and Tip.AddBlock(tooltip, id, link, nil, TipSpot(tooltip, data), SourceBox(tooltip, id))
    if not (block or wish) then return end
    local gap = block
    if block then
        boxSets[tooltip].link = link
        -- The pick for its price in the game's quest windows says why (QuestWindow.lua).
        local owner = tooltip.GetOwner and tooltip:GetOwner()
        local lines = owner and ns.QuestWindow and ns.QuestWindow.TipLines(owner)
        if lines and lines[1] then
            Tip.Gap(tooltip)
            gap = false
            local first = tooltip:NumLines() + 1
            for _, text in ipairs(lines) do tooltip:AddLine(text, 1, 1, 1, true) end
            Tip.NormalFont(tooltip, first)
        end
    end
    if wish then
        if gap then Tip.Gap(tooltip) end
        local first = tooltip:NumLines() + 1
        tooltip:AddLine(wish, 1, 1, 1)
        Tip.NormalFont(tooltip, first)
    end
    Tip.HintLast(tooltip)
    tooltip:Show() -- (Show fits the new lines)
end

-- The window's own item tooltips (UI.lua ShowItemTooltip) add the block and
-- their lines themselves, right after the game fills the tooltip. An item the
-- game hadn't loaded yet is filled again when its data arrives (RefreshData:
-- the tooltip is cleared and only the game's lines and the item hooks' come
-- back), which took the block off: none on a first hover, all there on the
-- next (user screenshot 11-30). So the window's fill is remembered
-- (Tip.WindowFill), and the game filling that tooltip again for the same
-- owner fills it again the window's way, on the next frame (not inside the
-- game's fill), through the owner's OnEnter as Refill does. The window's own
-- fill doesn't count (`filling`), so it can't repeat itself.
local windowFill, filling
function Tip.WindowFill(tooltip, owner, fill)
    windowFill, filling = nil, true
    local ok, err = pcall(fill)
    filling = false
    windowFill = { tooltip = tooltip, owner = owner }
    if not ok then error(err, 0) end
end

local function RefillWindow(tooltip)
    local w = windowFill
    if filling or not w or w.tooltip ~= tooltip or w.waiting or not (C_Timer and C_Timer.After) then return end
    local owner = tooltip.GetOwner and tooltip:GetOwner()
    if owner ~= w.owner then return end
    w.waiting = true
    C_Timer.After(0, function()
        if windowFill ~= w or not tooltip:IsShown() or tooltip:GetOwner() ~= owner then return end
        local enter = owner.GetScript and owner:GetScript("OnEnter")
        if enter then enter(owner, true) end
    end)
end

local reported -- a broken hook would error on every hover: report the first error only
local function OnItem(tooltip, data)
    local compare = Tip.IsComparison(tooltip)
    if tooltip ~= GameTooltip and tooltip ~= ItemRefTooltip and not compare then return end
    if not (ns.db and ns.charDB) then return end
    -- (the editor's Currently Equipped part off: nothing on them, the wish list line neither)
    if compare and not Tip.PartOn("compare") then return end
    -- (a comparison tooltip's owner is the item's tooltip: one of the window's too)
    if not compare and FromWindow(tooltip) then return RefillWindow(tooltip) end -- (the block there even with Item tooltips off)
    if ns.db.tooltip == false then return end
    local ok, err = pcall(Annotate, tooltip, data)
    if not ok and not reported then
        reported = true
        if geterrorhandler then geterrorhandler()(err) else error(err) end
    end
end

-- ItemTree's block is meant to be a tooltip's last (its "... for the full
-- tree" hint the last line), and it places its rule by measuring the lines as
-- the tooltip is filled: lines added under it moved the hint (Follow) and made
-- the rule jump for a frame each time the game filled the tooltip again (bag
-- items, every 0.2 s). So with ItemTree, the block goes in just before ItemTree
-- draws its own: ItemTree's item pass (looked up on every call) runs ours first.
-- Our own post call then finds the block there and leaves it. It also checks
-- the wrap is still in place on every item tooltip (ItemTree may set its item
-- pass again after login), and puts it back if not; without ItemTree, or
-- without that pass, nothing is done and the block goes under ItemTree's.
local wrapped -- (our wrap of ItemTree's item pass)
local function AheadOfItemTree()
    local itemTree = rawget(_G, "ItemTree")
    local module = type(itemTree) == "table" and rawget(itemTree, "Tooltip")
    local draw = type(module) == "table" and rawget(module, "OnItem")
    if type(draw) ~= "function" or draw == wrapped then return end
    wrapped = function(tooltip, data, source, ...)
        if source == nil or source == "item" then OnItem(tooltip, data) end
        return draw(tooltip, data, source, ...)
    end
    module.OnItem = wrapped
end

local function PostCall(tooltip, data)
    AheadOfItemTree()
    OnItem(tooltip, data)
end

-- Hooks run in the order they were added, so the block goes under the lines
-- of addons that hook items at load or at login (Syndicator's item counts,
-- Auctionator's prices): it is added a frame after login.
local function Hook()
    AheadOfItemTree()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, PostCall)
    else
        for _, tooltip in ipairs({ GameTooltip, ItemRefTooltip }) do
            if tooltip and tooltip.HookScript then tooltip:HookScript("OnTooltipSetItem", PostCall) end
        end
    end
end

-- Talents swapped (and at login, for a swap missed): the main spec follows, when
-- the active set is linked to another line; else only Settings changes (its dot
-- on the active set). ACTIVE_TALENT_GROUP_CHANGED comes once per swap, with
-- GetActiveSpecGroup() already the new set (logged in game, 12-17).
local function TalentsChanged()
    if Tip.SyncTalents() then
        local p = ns.GetPlayer()
        ns.Printf(L["Main spec: %s"], Tip.SpecLabel(p, p.spec) .. " · "
            .. ns.SetupName(p.classFile, p.spec, ns.GetWeaponSetupPref(p)))
        ns.QuestWindow.Refresh()
        ns.UI.Refresh()
    else
        ns.Settings.Update()
    end
end

-- Your bags, bank or sets changed (and the bank opened or closed: Equipped.lua):
-- only the states with gear other than what you wear (a set's items may be in
-- your bags) are dropped, the rest don't change.
function Tip.OwnedChanged()
    for key in pairs(states) do
        if key:find("|", 1, true) then states[key] = nil end
    end
end

local events = CreateFrame("Frame")
-- (Skills: Player.lua calls UI.Refresh, and so Tip.Invalidate, only when one changes what you can wear.)
for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP",
    "GET_ITEM_INFO_RECEIVED", "BAG_UPDATE_DELAYED", "EQUIPMENT_SETS_CHANGED", "PLAYERBANKSLOTS_CHANGED",
    "ACTIVE_TALENT_GROUP_CHANGED", "MODIFIER_STATE_CHANGED", "PLAYER_REGEN_ENABLED" }) do
    pcall(events.RegisterEvent, events, e)
end
events.flbisTalents = true -- (the dev addon's fake talent swap sends its event here)
events:SetScript("OnEvent", function(_, event, key)
    if event == "MODIFIER_STATE_CHANGED" then
        -- Shift shows the whole block in place of the parts the editor left
        -- (Refill); Alt, what the score is made of (PARTS.AltOn).
        local shift, alt = key == "LSHIFT" or key == "RSHIFT", key == "LALT" or key == "RALT"
        if ((shift and ShiftMatters()) or (alt and Tip.PartOn("alt")))
            and not (GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()) then
            Refill(GameTooltip)
            Refill(ItemRefTooltip)
        end
    elseif event == "PLAYER_REGEN_ENABLED" then
        -- (a tooltip shown in combat without its standing: LazyRanked)
        if rankLater then
            rankLater = nil
            Refill(GameTooltip)
            Refill(ItemRefTooltip)
        end
    elseif event == "PLAYER_LOGIN" then
        local function Login()
            Hook()
            TalentsChanged()
        end
        if C_Timer and C_Timer.After then C_Timer.After(0, Login) else Login() end
    elseif event == "ACTIVE_TALENT_GROUP_CHANGED" then
        TalentsChanged()
    elseif event == "BAG_UPDATE_DELAYED" or event == "EQUIPMENT_SETS_CHANGED"
        or event == "PLAYERBANKSLOTS_CHANGED" then
        Tip.OwnedChanged()
    -- Any item loading would rebuild far too often: only while worn gear waits on one
    -- (yours, or an alt's). Your gear or level changing leaves the alts' states.
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        if loading then states, loading = {}, nil end
        -- (an alt's state only when the item is one its gear waits on: any item
        -- loading dropped them all, and each was ranked again)
        if altLoading then
            altLoading = nil
            for k, s in pairs(altStates) do
                if s.waits then
                    if ns.WornWaiting(s.gear, key) then altStates[k] = nil else altLoading = true end
                end
            end
        end
    else
        states, loading = {}, nil
    end
end)
