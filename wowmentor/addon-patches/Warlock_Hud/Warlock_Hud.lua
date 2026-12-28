-- Blizzard selects and renders each aura; this addon never reads target aura
-- data or computes a timer. Each spell rank has its own aura ID.
local SPELLS = WarlockHudEffects.Spells
local ICON_SIZE = 48
local COOLDOWN_ICON_SIZE = 24
local BUFF_ICON_SIZE = 24
local consumeState = { size = 24, keys = {
    "wellfed", "flask", "spelldamage", "shadow", "fire", "wizardoil",
    "manaregen", "owl", "wickedregen", "greaterfortitude", "phalanx", "whale",
}, glows = {} }
local PROC_ICON_SIZE = 32
-- Adjacent one-pixel borders overlap to form one shared divider.
local ICON_SPACING = 1
local BORDER_SIZE = 1
local ICON_CROP = (1 - 1 / 1.3) / 2
local IN_RANGE_COLOR = CreateColor(1, 1, 1, 1)
local OUT_OF_RANGE_COLOR = CreateColor(1, 0.2, 0.2, 1)

local container
local hudRoot
local rowFrames = {}
local soulstoneLabel
local armorGlow
local wellFedGlow
local shardState = {}
local playerAuraContainer
local wellFedSlotCreated = false
local icons = {}
local itemIcons = {}
local spellCooldownIcons = {}
local groupBuffIcons = {}
WarlockHudRowVisibility = {
    masks = {},
    containers = {},
}
local lastGroupCasterClasses = {}
local pendingSpecRebuild = false
local pendingKnownRebuild = false
local pendingDemonRebuild = false
local events = CreateFrame("Frame")
local ARMOR_IDS = { 687, 696, 706, 1086, 11733, 11734, 11735 }
local ARMOR_SPELL = { name = "Demon Armor", ids = ARMOR_IDS }
local SOUL_SHARD_ID = WarlockHudShards.ItemID
local IsSoulShardBag = WarlockHudShards.IsSoulShardBag
local MAIN_KEYS = WarlockHudEffects.MainKeys
local MAIN_KEY_SET = {}
for _, key in ipairs(MAIN_KEYS) do MAIN_KEY_SET[key] = true end
local DOT_DEFAULT_SLOTS = WarlockHudEffects.DefaultSlots
local COOLDOWN_KEYS = WarlockHudPlayerEffects.CooldownKeys
local BUFF_KEYS = WarlockHudPlayerEffects.BuffKeys
local PROC_KEYS = WarlockHudPlayerEffects.ProcKeys
local PROCS = WarlockHudPlayerEffects.Procs
local BUFFS = WarlockHudPlayerEffects.Buffs
local STONES = WarlockHudPlayerEffects.Stones
local SACRIFICE_BUFFS = {}
local SACRIFICE_KEYS = { "burningshadow", "felstamina", "touchoffire", "felenergy" }
local SACRIFICE_KEY_SET = {}
for _, key in ipairs(SACRIFICE_KEYS) do SACRIFICE_KEY_SET[key] = true end
for _, buff in ipairs(BUFFS) do
    if SACRIFICE_KEY_SET[buff.key] then SACRIFICE_BUFFS[buff.key] = buff end
end
local profile
local wellFedIDs = WarlockHudPlayerEffects.WellFedIDs
-- Keep both locales: spell-name lookup is also the fallback when an aura ID
-- is not in the static list or has not yet been learned on this character.
local WELL_FED_NAMES = { "Well Fed", "Satt" }
consumeState.effects = WarlockHudPlayerEffects.Consumables
consumeState.oilEnchantIDs = WarlockHudPlayerEffects.OilEnchantIDs
consumeState.firestoneEnchantIDs = WarlockHudPlayerEffects.FirestoneEnchantIDs
consumeState.spellstoneEnchantIDs = WarlockHudPlayerEffects.SpellstoneEnchantIDs
consumeState.firestoneEnchantIconID = WarlockHudPlayerEffects.FirestoneEnchantIconID
consumeState.spellstoneEnchantIconID = WarlockHudPlayerEffects.SpellstoneEnchantIconID
local buffIDs = {}
local buffSlotCreated = {}

for _, buff in ipairs(BUFFS) do
    buffIDs[buff.key] = {}
    for _, id in ipairs(buff.ids) do buffIDs[buff.key][id] = true end
end

local function LearnBuffs()
    if not C_UnitAuras or not C_UnitAuras.GetAuraDataBySpellName
        or InCombatLockdown()
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) then
        return
    end
    for _, buff in ipairs(BUFFS) do
        for _, name in ipairs(buff.names) do
            local ok, spellID = pcall(function()
                local aura = C_UnitAuras.GetAuraDataBySpellName("player", name, "HELPFUL")
                if aura then return aura.spellId end
            end)
            if ok and (not issecretvalue or not issecretvalue(spellID))
                and type(spellID) == "number" and not buffIDs[buff.key][spellID] then
                buffIDs[buff.key][spellID] = true
                WarlockHudDB.buffIDs = WarlockHudDB.buffIDs or {}
                WarlockHudDB.buffIDs[buff.key] = WarlockHudDB.buffIDs[buff.key] or {}
                WarlockHudDB.buffIDs[buff.key][spellID] = true
                local targetContainer = buff.key == "soullink"
                    and WarlockHudRowVisibility.containers.pet or playerAuraContainer
                if targetContainer and buffSlotCreated[buff.key] then
                    targetContainer:SetAuraSlotCandidateFilters(buff.key,
                        { includeSpellIDs = buffIDs[buff.key] })
                    targetContainer:UpdateAllAuras()
                end
            end
        end
    end
end

local function LearnWellFed()
    if not C_UnitAuras or not C_UnitAuras.GetAuraDataBySpellName
        or InCombatLockdown()
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) then
        return
    end
    local learned = false
    for _, name in ipairs(WELL_FED_NAMES) do
        local ok, spellID = pcall(function()
            local aura = C_UnitAuras.GetAuraDataBySpellName("player", name, "HELPFUL")
            if aura then return aura.spellId end
        end)
        if ok and not (issecretvalue and issecretvalue(spellID))
            and type(spellID) == "number" and not wellFedIDs[spellID] then
            wellFedIDs[spellID] = true
            WarlockHudDB.wellFedIDs = WarlockHudDB.wellFedIDs or {}
            WarlockHudDB.wellFedIDs[spellID] = true
            learned = true
        end
    end
    if learned and consumeState.auraContainer and wellFedSlotCreated then
        consumeState.auraContainer:SetAuraSlotCandidateFilters("Well Fed", { includeSpellIDs = wellFedIDs })
        consumeState.auraContainer:UpdateAllAuras()
    end
end

local function LearnConsumables()
    if not C_UnitAuras or not C_UnitAuras.GetAuraDataBySpellName
        or InCombatLockdown()
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret
            and C_Secrets.ShouldAurasBeSecret()) then return end
    for _, effect in ipairs(consumeState.effects) do
        for _, name in ipairs(effect.learnNames or {}) do
            local ok, spellID = pcall(function()
                local aura = C_UnitAuras.GetAuraDataBySpellName("player", name, "HELPFUL")
                if aura then return aura.spellId end
            end)
            if ok and (not issecretvalue or not issecretvalue(spellID))
                and type(spellID) == "number" and not effect.ids[spellID] then
                effect.ids[spellID] = true
                WarlockHudDB.consumeIDs = WarlockHudDB.consumeIDs or {}
                WarlockHudDB.consumeIDs[effect.key] = WarlockHudDB.consumeIDs[effect.key] or {}
                WarlockHudDB.consumeIDs[effect.key][spellID] = true
                if consumeState.auraContainer and consumeState.slots
                    and consumeState.slots[effect.key] then
                    consumeState.auraContainer:SetAuraSlotCandidateFilters(
                        effect.label, { includeSpellIDs = effect.ids })
                    consumeState.auraContainer:UpdateAllAuras()
                end
            end
        end
    end
end

local DEFAULT_SUMMON_KEYWORDS = WarlockHudProfile.DefaultSummonKeywords
local NormalizeSummonKeywords = WarlockHudProfile.NormalizeSummonKeywords
local NormalizeProfile = WarlockHudProfile.CreateNormalizer({
    consume = consumeState.keys, cooldown = COOLDOWN_KEYS,
    buff = BUFF_KEYS, proc = PROC_KEYS,
})

local function ActiveTalentGroup()
    local getters = {}
    if C_SpecializationInfo and C_SpecializationInfo.GetActiveSpecGroup then
        getters[#getters + 1] = C_SpecializationInfo.GetActiveSpecGroup
    end
    if GetActiveTalentGroup then getters[#getters + 1] = GetActiveTalentGroup end
    for _, getter in ipairs(getters) do
        local ok, group = pcall(getter)
        if ok and (not issecretvalue or not issecretvalue(group))
            and (group == 1 or group == 2) then
            return group
        end
    end
end

local function InitializeProfiles()
    if type(WarlockHudDB) ~= "table" then WarlockHudDB = {} end
    WarlockHudOnboarding.Migrate(WarlockHudDB)
    if type(WarlockHudDB.wellFedIDs) == "table" then
        for spellID, known in pairs(WarlockHudDB.wellFedIDs) do
            if type(spellID) == "number" and known then wellFedIDs[spellID] = true end
        end
    end
    if type(WarlockHudDB.consumeIDs) == "table" then
        for _, effect in ipairs(consumeState.effects) do
            local ids = WarlockHudDB.consumeIDs[effect.key]
            if type(ids) == "table" then
                for spellID, known in pairs(ids) do
                    if type(spellID) == "number" and known then
                        effect.ids[spellID] = true
                    end
                end
            end
        end
    end
    if type(WarlockHudDB.buffIDs) == "table" then
        for key, ids in pairs(WarlockHudDB.buffIDs) do
            if buffIDs[key] and type(ids) == "table" then
                for spellID, known in pairs(ids) do
                    if type(spellID) == "number" and known then buffIDs[key][spellID] = true end
                end
            end
        end
    end
    if type(WarlockHudDB.profiles) ~= "table" then
        -- Keep positions from versions that stored them at the top level.
        WarlockHudDB.profiles = { Default = NormalizeProfile({
            x = WarlockHudDB.x, y = WarlockHudDB.y,
            cooldownX = WarlockHudDB.cooldownX, cooldownY = WarlockHudDB.cooldownY,
        }) }
    end
    if not next(WarlockHudDB.profiles) then
        WarlockHudDB.profiles.Default = NormalizeProfile({})
    end
    for name, savedProfile in pairs(WarlockHudDB.profiles) do
        WarlockHudDB.profiles[name] = NormalizeProfile(savedProfile)
    end
    if type(WarlockHudDB.activeProfile) ~= "string"
        or not WarlockHudDB.profiles[WarlockHudDB.activeProfile] then
        WarlockHudDB.activeProfile = WarlockHudDB.profiles.Default and "Default"
            or next(WarlockHudDB.profiles)
    end
    if WarlockHudDB.autoSpecProfiles and type(WarlockHudDB.specProfiles) == "table" then
        local group = ActiveTalentGroup()
        local assigned = group and WarlockHudDB.specProfiles[group]
        if assigned and WarlockHudDB.profiles[assigned] then
            WarlockHudDB.activeProfile = assigned
        end
    end
    profile = WarlockHudDB.profiles[WarlockHudDB.activeProfile]
    ICON_SIZE = profile.mainSize
    COOLDOWN_ICON_SIZE = profile.cooldownSize
    BUFF_ICON_SIZE = profile.buffSize
    consumeState.size = profile.consumeSize
    PROC_ICON_SIZE = profile.procSize
end

local playerClass, playerGUID
local function PlayerIdentity()
    if not playerClass then _, playerClass = UnitClass("player") end
    if not playerGUID then playerGUID = UnitGUID("player") end
    return playerClass, playerGUID
end

local function IsAddonEnabled()
    local class, character = PlayerIdentity()
    local overrides = WarlockHudDB and WarlockHudDB.characterEnabled
    local choice = character and overrides and overrides[character]
    if choice ~= nil then return choice == true end
    return class == "WARLOCK"
end

local function SetAddonEnabled(value)
    local _, character = PlayerIdentity()
    if not character then return end
    WarlockHudDB.characterEnabled = WarlockHudDB.characterEnabled or {}
    WarlockHudDB.characterEnabled[character] = value and true or false
    if WarlockHudRefreshWandBinding then WarlockHudRefreshWandBinding() end
end

local function Enabled(key)
    return profile and profile.enabled[key] ~= false
end

local function GetDotDefaultSpell(key)
    local selected = profile and profile.defaultDotIcons
        and profile.defaultDotIcons[key]
    local slot = DOT_DEFAULT_SLOTS[key]
    if not selected or not slot then return nil end
    for _, spell in ipairs(SPELLS) do
        if spell.slot == slot and spell.group ~= 2
            and spell.name == selected then return spell end
    end
end

local CastSpellTexture = WarlockHudSpellbook.CastSpellTexture
local KnownSpellID = WarlockHudSpellbook.KnownSpellID
local KnownSpell = WarlockHudSpellbook.KnownSpell
local LearnedAnySpell = WarlockHudSpellbook.LearnedAnySpell
local KnowsDemonicBrand = WarlockHudSpellbook.KnowsDemonicBrand
local KnowsShadowAndFlame = WarlockHudSpellbook.KnowsShadowAndFlame
local KnowsImprovedShadowBolt = WarlockHudSpellbook.KnowsImprovedShadowBolt
local PetSpellID = WarlockHudSpellbook.PetSpellID
local DRAIN_SOUL_SPELL
for _, spell in ipairs(SPELLS) do
    if spell.name == "Drain Soul" then DRAIN_SOUL_SPELL = spell; break end
end
WarlockHudRowVisibility.KnowsDemonicBrand = KnowsDemonicBrand
WarlockHudRowVisibility.ConflagrateSpellID = WarlockHudSpellbook.ConflagrateSpellID

local function FeatureSpellLearned(key)
    if key == "soulshards" then
        return DRAIN_SOUL_SPELL ~= nil
            and LearnedAnySpell({ DRAIN_SOUL_SPELL.name }, DRAIN_SOUL_SPELL.ids)
    end
    for _, stone in ipairs(STONES) do
        local stoneKey = stone.name == "Healthstone" and "healthstone" or "soulstone"
        if stoneKey == key then
            return LearnedAnySpell(stone.learnNames, stone.learnIDs)
        end
    end
    return true
end

function WarlockHudRowVisibility.RefreshConflagrate()
    local entry = groupBuffIcons.conflagrate
    if not entry then return end
    if C_Secrets and C_Secrets.ShouldAurasBeSecret
        and C_Secrets.ShouldAurasBeSecret() then
        entry.icon:SetDesaturated(true)
        entry.glow:Hide()
        return
    end
    local immolateActive = false
    for _, button in ipairs(entry.immolateButtons) do
        local ok, shown = pcall(button.IsShown, button)
        if not ok or (issecretvalue and issecretvalue(shown)) then
            entry.icon:SetDesaturated(true)
            entry.glow:Hide()
            return
        end
        if shown then
            immolateActive = true
            break
        end
    end
    entry.icon:SetDesaturated(not immolateActive)
    entry.glow:SetShown(immolateActive)
    if not immolateActive then entry.icon:SetAlpha(1) end
end

local function VisibleOrder(order)
    local visible = {}
    for _, key in ipairs(order) do
        local hasSpell = true
        if key == "demonicbrand" then
            hasSpell = KnowsDemonicBrand() and Enabled("Demonic Brand")
        elseif key == "improvedshadowbolt" then
            hasSpell = KnowsImprovedShadowBolt()
        elseif key == "shadowandflame_shadow"
            or key == "shadowandflame_flame" then
            hasSpell = KnowsShadowAndFlame()
        elseif key == "fear" or key == "banish" or MAIN_KEY_SET[key] then
            hasSpell = false
            for _, spell in ipairs(SPELLS) do
                local spellKey = spell.group == 2
                    and (spell.name == "Banish" and "banish" or "fear")
                    or MAIN_KEYS[spell.slot]
                if spellKey == key and Enabled(spell.name) and KnownSpell(spell) then
                    hasSpell = true
                    break
                end
            end
        elseif key == "healthstone" or key == "soulstone" then
            hasSpell = FeatureSpellLearned(key) or profile.enabled[key] == true
        elseif key == "armor" then
            hasSpell = KnownSpell(ARMOR_SPELL)
        elseif key == "soullink" then
            hasSpell = KnownSpellID(19028) == true
        elseif key == "conflagrate" then
            hasSpell = WarlockHudRowVisibility.ConflagrateSpellID() ~= nil
        elseif key == "deathcoil" or key == "shadowward"
            or key == "soulfire" or key == "feldomination" then
            hasSpell = false
            for _, spell in ipairs(WarlockHudPlayerEffects.WarlockCooldowns) do
                if spell.key == key then
                    for _, spellID in ipairs(spell.ids) do
                        if KnownSpellID(spellID) == true then
                            hasSpell = true
                            break
                        end
                    end
                    break
                end
            end
        elseif key == "torment" or key == "suffering"
            or key == "phaseshift" or key == "lashofpain"
            or key == "soothingkiss" or key == "devourmagic"
            or key == "spelllock" then
            local spellName
            for _, petCooldown in ipairs(WarlockHudPlayerEffects.PetCooldowns) do
                if key == petCooldown.key then
                    spellName = petCooldown.name
                    break
                end
            end
            hasSpell = spellName ~= nil and PetSpellID(spellName) ~= nil
        elseif key == "demon" then
            hasSpell = KnownSpellID(688) == true
                and groupBuffIcons.demonLayoutVisible == true
        end
        if Enabled(key) and hasSpell then
            visible[#visible + 1] = key
        end
    end
    return visible
end

local function Position(order, key, size)
    for i, value in ipairs(order) do
        if value == key then
            return (i - (#order + 1) / 2) * (size + ICON_SPACING)
        end
    end
end

local RACIALS = WarlockHudPlayerEffects.Racials

local function RowPlacement(key, mainOrder, utilityOrder)
    local x = Position(mainOrder, key, ICON_SIZE)
    -- (WoW Mentor: each placed icon gets its hover tooltip, WoWMentor_Hover.lua)
    if x then
        if WarlockHudHover then pcall(WarlockHudHover.Spot, rowFrames.hudAnchor, x, ICON_SIZE, key) end
        return rowFrames.hudAnchor, x, ICON_SIZE, true
    end
    x = Position(utilityOrder, key, COOLDOWN_ICON_SIZE)
    if x then
        if WarlockHudHover then pcall(WarlockHudHover.Spot, rowFrames.cooldownAnchor, x, COOLDOWN_ICON_SIZE, key) end
        return rowFrames.cooldownAnchor, x, COOLDOWN_ICON_SIZE, false
    end
end

local function MakeBorder(anchor, x, iconSize)
    iconSize = iconSize or ICON_SIZE
    local border = CreateFrame("Frame", nil, anchor)
    border:SetSize(iconSize + 2 * BORDER_SIZE, iconSize + 2 * BORDER_SIZE)
    border:SetPoint("CENTER", anchor, "CENTER", x, 0)
    border:SetFrameStrata(hudRoot:GetFrameStrata())
    border:SetFrameLevel(hudRoot:GetFrameLevel() + 3)
    local edges = {
        { "TOP", iconSize + 2 * BORDER_SIZE, BORDER_SIZE },
        { "BOTTOM", iconSize + 2 * BORDER_SIZE, BORDER_SIZE },
        { "LEFT", BORDER_SIZE, iconSize + 2 * BORDER_SIZE },
        { "RIGHT", BORDER_SIZE, iconSize + 2 * BORDER_SIZE },
    }
    for _, edgeInfo in ipairs(edges) do
        local edge = border:CreateTexture(nil, "OVERLAY")
        edge:SetSize(edgeInfo[2], edgeInfo[3])
        edge:SetPoint(edgeInfo[1], border, edgeInfo[1])
        edge:SetColorTexture(0, 0, 0, 1)
    end
    return border
end

local function MakeNativeButtonBorder(button, iconSize)
    local edges = {
        { "TOP", iconSize + 2 * BORDER_SIZE, BORDER_SIZE, 0, BORDER_SIZE },
        { "BOTTOM", iconSize + 2 * BORDER_SIZE, BORDER_SIZE, 0, -BORDER_SIZE },
        { "LEFT", BORDER_SIZE, iconSize + 2 * BORDER_SIZE, -BORDER_SIZE, 0 },
        { "RIGHT", BORDER_SIZE, iconSize + 2 * BORDER_SIZE, BORDER_SIZE, 0 },
    }
    for _, edgeInfo in ipairs(edges) do
        local edge = button:CreateTexture(nil, "OVERLAY")
        edge:SetSize(edgeInfo[2], edgeInfo[3])
        edge:SetPoint(edgeInfo[1], button, edgeInfo[1], edgeInfo[4], edgeInfo[5])
        edge:SetColorTexture(0, 0, 0, 1)
    end
end

local function MakeReminderGlow(anchor, x, border, iconSize, red)
    local glow = CreateFrame("Frame", nil, anchor)
    -- The border texture has transparent padding. Give it room outside the
    -- icon so the yellow pulse remains visible after row-three icons move.
    glow:SetSize(iconSize + 16, iconSize + 16)
    glow:SetPoint("CENTER", anchor, "CENTER", x, 0)
    glow:SetFrameStrata(hudRoot:GetFrameStrata())
    glow:SetFrameLevel(hudRoot:GetFrameLevel() + 1)
    local texture = glow:CreateTexture(nil, "OVERLAY")
    texture:SetAllPoints(glow)
    texture:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    texture:SetBlendMode("ADD")
    glow.texture = texture
    if red then
        texture:SetVertexColor(1, 0.12, 0.12, 1)
    else
        texture:SetVertexColor(1, 0.75, 0, 1)
    end
    glow:SetScript("OnUpdate", function(self, elapsed)
        self.pulseTime = (self.pulseTime or 0) + elapsed
        local alpha = 0.25 + 0.75 * (0.5 + 0.5 * math.sin(self.pulseTime * 6))
        self:SetAlpha(alpha)
        if self.pulseIcon then self.pulseIcon:SetAlpha(alpha) end
    end)
    glow:Hide()
    return glow
end

local function Report(message)
    print("|cffff7a7aWarlock HUD:|r " .. message)
end

local GetSoulShardCount = WarlockHudShards.GetCount

local function UpdateShardCount()
    WarlockHudShards.UpdateDisplay(shardState, profile)
end

local function DestroyOneShard()
    if InCombatLockdown() then
        Report("Destroy soul shards after combat.")
        return false
    end
    if GetCursorInfo and GetCursorInfo() then
        Report("Clear your cursor before destroying a shard.")
        return false
    end
    if not GetCursorInfo or not C_Container or not C_Container.GetContainerItemID
        or not C_Container.GetContainerNumSlots
        or not C_Container.GetContainerNumFreeSlots or not DeleteCursorItem then
        Report("Soul shard deletion is unavailable on this client.")
        return false
    end
    local count = C_Item and C_Item.GetItemCount and C_Item.GetItemCount(SOUL_SHARD_ID)
    if type(count) ~= "number" then
        Report("Soul shard count is unavailable on this client.")
        return false
    end
    if count <= profile.shardKeepCount then return false end
    for bag = 0, 4 do
        if IsSoulShardBag(bag) == false then
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            if C_Container.GetContainerItemID(bag, slot) == SOUL_SHARD_ID then
                local info = C_Container.GetContainerItemInfo
                    and C_Container.GetContainerItemInfo(bag, slot)
                if not info or not info.isLocked then
                    local stacked = info and info.stackCount and info.stackCount > 1
                    local pickup = stacked and C_Container.SplitContainerItem
                        or C_Container.PickupContainerItem
                    if not pickup then return false end
                    local ok
                    if stacked then
                        ok = pcall(pickup, bag, slot, 1)
                    else
                        ok = pcall(pickup, bag, slot)
                    end
                    if not ok then
                        Report("Could not pick up a soul shard.")
                        return false
                    end
                    local kind, itemID = GetCursorInfo()
                    if kind ~= "item" or itemID ~= SOUL_SHARD_ID then
                        if ClearCursor then ClearCursor() end
                        Report("No soul shard was picked up.")
                        return false
                    end
                    if not pcall(DeleteCursorItem) then
                        if ClearCursor then ClearCursor() end
                        Report("The client did not allow shard deletion.")
                        return false
                    end
                    UpdateShardCount()
                    return true
                end
            end
        end
        end
    end
    return false
end

local function DestroyShardClick()
    DestroyOneShard()
    UpdateShardCount()
end
shardState.click = DestroyShardClick

local function UpdateVisualState()
    local hasAttackableTarget = UnitExists("target")
        and not UnitIsDeadOrGhost("target")
        and UnitCanAttack("player", "target")
    if container then
        container:SetAlpha(hasAttackableTarget and 1 or 0.5)
    end
    if WarlockHudRowVisibility.containers.utility then
        WarlockHudRowVisibility.containers.utility:SetAlpha(
            hasAttackableTarget and 1 or 0.5)
    end
    for _, entry in ipairs(icons) do
        entry.icon:SetAlpha(hasAttackableTarget and 1 or 0.5)
        entry.border:SetAlpha(hasAttackableTarget and 1 or 0.5)
    end
    for _, entry in ipairs(itemIcons) do
        local soulstonePulsing = entry.stone
            and entry.stone.name == "Soulstone"
            and entry.glow and entry.glow:IsShown()
        if not soulstonePulsing then entry.icon:SetAlpha(1) end
        entry.border:SetAlpha(1)
    end
end

local function RowAlpha(key)
    if not profile then return end
    local editMode = EditModeManagerFrame and EditModeManagerFrame:IsShown()
    if key == "consumes" and profile.consumesEnabled == false and not editMode then
        return 0
    end
    if key == "buffs" and profile.buffsEnabled == false and not editMode then
        return 0
    end
    local settings = profile.showOutOfCombat or {}
    return (InCombatLockdown() or editMode or settings[key] ~= false) and 1 or 0
end

local function UpdateRowVisibility()
    for key, mask in pairs(WarlockHudRowVisibility.masks) do
        local alpha = RowAlpha(key)
        mask:SetAlpha(alpha)
        if key == "shards" and shardState.button then
            shardState.button:EnableMouse(alpha == 1)
        end
    end
end
WarlockHudRowVisibility.Update = UpdateRowVisibility

local function UpdateStones()
    if not C_Item or not C_Item.GetItemCooldown then
        return
    end
    for _, entry in ipairs(itemIcons) do
        local chosen = entry.itemID or entry.stone.defaultID
        local owned = false
        for _, itemID in ipairs(entry.stone.ids) do
            if C_Item.GetItemCount and C_Item.GetItemCount(itemID) > 0 then
                chosen = itemID
                owned = true
                break
            end
        end
        if entry.itemID ~= chosen then
            entry.itemID = chosen
            local texture = C_Item.GetItemIconByID and C_Item.GetItemIconByID(chosen)
            if texture then
                entry.icon:SetTexture(texture)
            end
        end
        local start, duration = C_Item.GetItemCooldown(chosen)
        local showOnlyActive = profile and profile.onlyActiveCooldowns == true
        local cooldownActive
        if (not issecretvalue or (not issecretvalue(start)
            and not issecretvalue(duration)))
            and type(start) == "number" and type(duration) == "number" then
            cooldownActive = duration > 0 and start + duration > GetTime()
        end
        if start and duration then
            -- Avoid restarting the native swipe every polling tick. Keep secret
            -- cooldown values on the widget's native path without comparing them.
            local readable = not issecretvalue
                or (not issecretvalue(start) and not issecretvalue(duration))
            local changed = not readable or entry.lastCooldownStart ~= start
                or entry.lastCooldownDuration ~= duration
            if changed then
                local ok = pcall(entry.cooldown.SetCooldown,
                    entry.cooldown, start, duration)
                if ok and readable then
                    entry.lastCooldownStart = start
                    entry.lastCooldownDuration = duration
                end
            end
        end
        if entry.stone.name == "Soulstone" then
            local ready
            if (not issecretvalue
                or (not issecretvalue(start) and not issecretvalue(duration)))
                and type(start) == "number" and type(duration) == "number" then
                ready = duration <= 0 or start + duration <= GetTime()
            elseif not owned then
                -- An uncreated stone has no usable item cooldown to wait for.
                ready = true
            end
            local target = WarlockHudSoulstoneAssignmentTarget
                and WarlockHudSoulstoneAssignmentTarget()
            local status = target and WarlockHudSoulstoneAuraStatus
                and WarlockHudSoulstoneAuraStatus(target)
            local stones = profile.stones
            local flashEnabled = not stones
                or stones.soulstoneReadyFlash ~= false
            local applied = status == true
            local flash = flashEnabled and ready == true
            if WarlockHudSoulstoneWarningState then
                WarlockHudSoulstoneWarningState.owned = owned
                WarlockHudSoulstoneWarningState.ready = ready
                WarlockHudSoulstoneWarningState.status = status
                WarlockHudSoulstoneWarningState.target = target
                WarlockHudSoulstoneWarningState.flash = flash and true or false
                WarlockHudSoulstoneWarningState.cooldown =
                    (not issecretvalue or (not issecretvalue(start)
                        and not issecretvalue(duration)))
                    and (tostring(start) .. "/" .. tostring(duration)) or "secret"
            end
            entry.glow:SetShown(flash and true or false)
            entry.icon:SetDesaturated(not (owned or applied or flash))
            entry.icon:SetVertexColor(1, flash and 0.3 or 1,
                flash and 0.3 or 1, 1)
            if not flash then entry.icon:SetAlpha(1) end
        else
            entry.icon:SetDesaturated(not owned)
        end
        local reminderActive = entry.stone.name == "Soulstone"
            and entry.glow and entry.glow:IsShown()
        local shown = not showOnlyActive or cooldownActive ~= false
            or reminderActive
        if entry.icon then entry.icon:SetShown(shown) end
        if entry.border then entry.border:SetShown(shown) end
        if entry.cooldown.SetShown then
            entry.cooldown:SetShown(shown and not reminderActive)
        end
        if entry.glow then entry.glow:SetShown(shown
            and entry.glow:IsShown()) end
    end
end

WarlockHudSoulstoneWarningState = {}

function WarlockHudSoulstoneWarningTraceState()
    if not WarlockHudTraceAssignment then return end
    local state = WarlockHudSoulstoneWarningState
    WarlockHudTraceAssignment("STATE", "soulstoneHUD target="
        .. tostring(state.target or "NONE") .. " aura="
        .. tostring(state.status) .. " owned=" .. tostring(state.owned)
        .. " ready=" .. tostring(state.ready)
        .. " cooldown=" .. tostring(state.cooldown)
        .. " flash=" .. tostring(state.flash), true)
end

function WarlockHudRefreshSoulstoneWarning()
    UpdateStones()
end

local function SpellCooldownActive(spellID)
    if C_Spell and C_Spell.GetSpellCooldown then
        local ok, info = pcall(C_Spell.GetSpellCooldown, spellID)
        if ok and type(info) == "table" then
            local active = info.isActive
            if type(active) == "boolean"
                and (not issecretvalue or not issecretvalue(active)) then
                return active
            end
            local start, duration = info.startTime, info.duration
            if (not issecretvalue or (not issecretvalue(start)
                and not issecretvalue(duration)))
                and type(start) == "number" and type(duration) == "number" then
                return duration > 0 and start > 0 and start + duration > GetTime()
            end
        end
    end
    if C_Spell and C_Spell.GetSpellCooldownDuration then
        local ok, duration = pcall(C_Spell.GetSpellCooldownDuration,
            spellID, true)
        if ok and duration and duration.IsZero then
            local zeroOk, isZero = pcall(duration.IsZero, duration)
            if zeroOk and type(isZero) == "boolean"
                and (not issecretvalue or not issecretvalue(isZero)) then
                return not isZero
            end
        end
    end
end

local function UpdateSpellCooldowns()
    for _, entry in ipairs(spellCooldownIcons) do
        local active = SpellCooldownActive(entry.spellID)
        if C_Spell and C_Spell.GetSpellCooldownDuration then
            local ok, duration = pcall(C_Spell.GetSpellCooldownDuration,
                entry.spellID, true)
            if ok and duration then
                pcall(entry.cooldown.SetCooldownFromDurationObject,
                    entry.cooldown, duration)
            end
        end
        local shown = not (profile and profile.onlyActiveCooldowns == true)
            or active ~= false
        if entry.icon then entry.icon:SetShown(shown) end
        if entry.border then entry.border:SetShown(shown) end
        if entry.cooldown.SetShown then entry.cooldown:SetShown(shown) end
        if active == nil and profile and profile.onlyActiveCooldowns == true then
            -- If the duration is restricted or unavailable, keep the native
            -- cooldown visible rather than infer a ready state in Lua.
            if entry.icon then entry.icon:SetShown(true) end
            if entry.border then entry.border:SetShown(true) end
            if entry.cooldown.SetShown then entry.cooldown:SetShown(true) end
        end
    end
    for _, entry in ipairs(icons) do
        if entry.spell and entry.spell.group == 2 then
            local spellID = C_Spell and C_Spell.GetSpellIDForSpellIdentifier
                and C_Spell.GetSpellIDForSpellIdentifier(entry.spell.name)
                or entry.spell.ids[1]
            local active = spellID and SpellCooldownActive(spellID)
            local shown = not (profile and profile.onlyActiveCooldowns == true)
                or active ~= false
            if entry.icon then entry.icon:SetShown(shown) end
            if entry.border then entry.border:SetShown(shown) end
        end
    end
end

function WarlockHudRefreshCooldownVisibility()
    UpdateStones()
    UpdateSpellCooldowns()
end

local function ConfigureCooldownNumbers(cooldown)
    if cooldown.SetHideCountdownNumbers then
        cooldown:SetHideCountdownNumbers(false)
    end
    if cooldown.SetCountdownMillisecondsThreshold then
        cooldown:SetCountdownMillisecondsThreshold(0)
    end
    if cooldown.SetCountdownAbbrevThreshold then
        cooldown:SetCountdownAbbrevThreshold(3600)
    end
    if cooldown.SetCountdownFont then
        local name = "WarlockHudCooldownCountdownFont"
        local font = _G[name] or (CreateFont and CreateFont(name))
        if font then
            local size = math.min(12, profile and profile.fontTimerSize or 10)
            local ok, applied = pcall(font.SetFont, font,
                WarlockHudFonts.Path(profile), size, "OUTLINE")
            if not ok or applied == false then
                font:SetFont(STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF",
                    size, "OUTLINE")
            end
            font:SetShadowColor(0, 0, 0, 1)
            font:SetShadowOffset(1, -1)
            cooldown:SetCountdownFont(name)
        end
    end
end

local function ReadPlayerBuffNames(names)
    if not C_UnitAuras or not C_UnitAuras.GetAuraDataBySpellName
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret
            and C_Secrets.ShouldAurasBeSecret()) then return nil end
    for _, name in ipairs(names) do
        local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName,
            "player", name, "HELPFUL")
        if not ok or (issecretvalue and issecretvalue(aura)) then return nil end
        if aura then return true end
    end
    return false
end

local function ReadPlayerBuffIDs(spellIDs)
    if InCombatLockdown() or not C_UnitAuras
        or not C_UnitAuras.GetPlayerAuraBySpellID
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret
            and C_Secrets.ShouldAurasBeSecret()) then return nil end
    for spellID in pairs(spellIDs) do
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
        if not ok or (issecretvalue and issecretvalue(aura)) then return nil end
        if aura then return true end
    end
    return false
end

local function SetMissingGlow(glow, status, colorActive)
    if not glow then return end
    if status ~= nil and glow.pulseIcon and profile then
        glow.pulseIcon:SetDesaturated((status == true)
            ~= (colorActive ~= false))
    end
    local missing = status == false
    glow:SetShown(missing)
    if not missing and glow.pulseIcon then glow.pulseIcon:SetAlpha(1) end
end

local function UpdateArmorGlow()
    SetMissingGlow(armorGlow, ReadPlayerBuffNames({ "Demon Armor", "Demon Skin" }),
        profile.colorActiveBuffs)
end

local function UpdateWellFedGlow()
    local active = ReadPlayerBuffIDs(wellFedIDs)
    if active ~= true then
        local named = ReadPlayerBuffNames(WELL_FED_NAMES)
        if named == true then active = true
        elseif active == nil then active = named end
    end
    SetMissingGlow(wellFedGlow, active, profile.colorActiveConsumes)
    if wellFedGlow and profile.consumeReminders.wellfed == false then
        wellFedGlow:Hide()
        if wellFedGlow.pulseIcon then wellFedGlow.pulseIcon:SetAlpha(1) end
    end
end

local function ReadConsumableEffect(effect)
    if InCombatLockdown() or not C_UnitAuras
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret
            and C_Secrets.ShouldAurasBeSecret()) then return nil end
    if not C_UnitAuras.GetPlayerAuraBySpellID then
        return ReadPlayerBuffNames(effect.names)
    end
    for spellID in pairs(effect.ids) do
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
        if not ok or (issecretvalue and issecretvalue(aura)) then return nil end
        if aura then return true end
    end
    return false
end

local function ReadWeaponCoating()
    -- Weapon coatings are not UNIT_AURA data. Check each returned field below;
    -- the global secret-aura state must not suppress an otherwise readable
    -- empty weapon-enchant list (which confirms the buff is missing).
    if InCombatLockdown() or not C_Item or not C_Item.GetWeaponEnchantInfo then
        return nil
    end
    local ok, status, remainingMs = pcall(function()
        local oilFound, oilRemaining = false, nil
        local slots = { 0, 1, 2 }
        for _, slot in ipairs(slots) do
            local enchants = C_Item.GetWeaponEnchantInfo(slot)
            if (issecretvalue and issecretvalue(enchants))
                or type(enchants) ~= "table" then return nil end
            for _, enchant in ipairs(enchants) do
                if (issecretvalue and issecretvalue(enchant))
                    or type(enchant) ~= "table" then return nil end
                local present, enchantType, id, iconID = enchant.hasEnchant,
                    enchant.enchantType, enchant.enchantID, enchant.enchantIconID
                if issecretvalue and (issecretvalue(present)
                    or issecretvalue(enchantType) or issecretvalue(id)
                    or issecretvalue(iconID)) then return nil end
                local firestoneIcon = iconID ~= nil
                    and iconID == consumeState.firestoneEnchantIconID
                local spellstoneIcon = iconID ~= nil
                    and iconID == consumeState.spellstoneEnchantIconID
                if present and type(id) ~= "number"
                    and not firestoneIcon and not spellstoneIcon then
                    return nil
                end
                if present then
                    local timeLeft = enchant.timeLeft
                    if (issecretvalue and issecretvalue(timeLeft)) or type(timeLeft) ~= "number" then
                        timeLeft = nil
                    end
                    if consumeState.firestoneEnchantIDs[id] or firestoneIcon then
                        return "firestone", timeLeft
                    end
                    if spellstoneIcon or (consumeState.spellstoneEnchantIDs
                        and consumeState.spellstoneEnchantIDs[id]) then
                        return "spellstone", timeLeft
                    end
                    if consumeState.oilEnchantIDs[id] then
                        oilFound, oilRemaining = true, oilRemaining or timeLeft
                    end
                end
            end
        end
        return oilFound and "oil" or false, oilRemaining
    end)
    if not ok or (issecretvalue and issecretvalue(status)) then return nil end
    if issecretvalue and issecretvalue(remainingMs) then remainingMs = nil end
    return status, remainingMs
end
local function UpdateConsumableGlows()
    if not profile then return end
    for _, effect in ipairs(consumeState.effects) do
        local glow = consumeState.glows[effect.key]
        if glow then
            SetMissingGlow(glow, ReadConsumableEffect(effect),
                profile.colorActiveConsumes)
            if not profile.consumeReminders[effect.key] then
                glow:Hide()
                glow.pulseIcon:SetAlpha(1)
            end
        end
    end
    local oilGlow = consumeState.glows.wizardoil
    if oilGlow then
        local coating, remainingMs = ReadWeaponCoating()
        local coatingActive = coating == "firestone" or coating == "spellstone"
            or coating == "oil"
        local coatingStatus
        if coatingActive then coatingStatus = true
        elseif coating == false then coatingStatus = false end
        SetMissingGlow(oilGlow, coatingStatus, profile.colorActiveConsumes)
        if coating ~= nil and consumeState.oilIcon then
            local previousCoating = consumeState.coating
            consumeState.coating = coating
            local texture = coating == "firestone" and consumeState.firestoneTexture
                or coating == "spellstone" and consumeState.spellstoneTexture
                or consumeState.oilTexture
            consumeState.oilIcon:SetTexture(texture)
            if coatingActive and type(remainingMs) == "number"
                and remainingMs > 0 and consumeState.coatingCooldown then
                local seconds = remainingMs / 1000
                local duration = math.max(seconds, coating == "oil" and 1800 or 7200)
                local now = GetTime()
                consumeState.coatingExpiresAt = now + seconds
                local shown = pcall(consumeState.coatingCooldown.SetCooldown,
                    consumeState.coatingCooldown, now + seconds - duration, duration)
                consumeState.coatingCooldown:SetShown(shown)
            elseif not coatingActive or previousCoating ~= coating or remainingMs == 0 then
                consumeState.coatingExpiresAt = nil
                if consumeState.coatingCooldown then
                    consumeState.coatingCooldown:Hide()
                end
            end
        end
        if not profile.consumeReminders.wizardoil then
            oilGlow:Hide()
            oilGlow.pulseIcon:SetAlpha(1)
        end
    end
end

local function ReadGroupBuff(buff)
    if not C_UnitAuras or not C_UnitAuras.GetPlayerAuraBySpellID
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) then
        return nil
    end
    local uncertain = false
    for spellID in pairs(buffIDs[buff.key]) do
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
        if ok and (not issecretvalue or not issecretvalue(aura)) then
            if aura ~= nil then return true end
        else
            uncertain = true
        end
    end
    if uncertain then
        if not C_UnitAuras.GetAuraDataBySpellName then return nil end
        for _, name in ipairs(buff.names) do
            local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName,
                "player", name, "HELPFUL")
            if not ok or (issecretvalue and issecretvalue(aura)) then return nil end
            if aura ~= nil then return true end
        end
    end
    return false
end

local GroupCasterClasses
local function ObserveAuraSet(unit, spellIDs, names)
    if InCombatLockdown() or not C_UnitAuras
        or not C_UnitAuras.GetPlayerAuraBySpellID
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret
            and C_Secrets.ShouldAurasBeSecret()) then
        return { known = false }
    end
    local uncertain = false
    local function Snapshot(aura)
        if not aura then return nil end
        if issecretvalue and issecretvalue(aura) then uncertain = true; return nil end
        local result = { active = true }
        local fields = { "spellId", "name", "icon", "duration", "expirationTime" }
        for _, key in ipairs(fields) do
            local value = aura[key]
            if issecretvalue and issecretvalue(value) then
                if key == "duration" or key == "expirationTime" then
                    result.durationUnavailable = true
                else
                    uncertain = true
                    return nil
                end
            elseif key == "name" and type(value) == "string" then
                result.name = value
            elseif key == "icon" and (type(value) == "number" or type(value) == "string") then
                result.icon = value
            elseif key == "spellId" and type(value) == "number" then
                result.spellID = value
            elseif (key == "duration" or key == "expirationTime")
                and type(value) == "number" then
                result[key] = value
            end
        end
        if result.expirationTime and result.duration and GetTime then
            local now = GetTime()
            if type(now) == "number" and not (issecretvalue and issecretvalue(now)) then
                result.remaining = math.max(0, result.expirationTime - now)
            else
                result.durationUnavailable = true
            end
        else
            result.durationUnavailable = true
        end
        return result
    end
    for spellID in pairs(spellIDs or {}) do
        local ok, aura = pcall(C_UnitAuras.GetPlayerAuraBySpellID, spellID)
        if not ok or (issecretvalue and issecretvalue(aura)) then
            uncertain = true
        elseif aura then
            local snapshot = Snapshot(aura)
            if snapshot then return { known = true, aura = snapshot } end
        end
    end
    if names and C_UnitAuras.GetAuraDataBySpellName then
        for _, name in ipairs(names) do
            local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName,
                unit or "player", name, "HELPFUL")
            if not ok or (issecretvalue and issecretvalue(aura)) then
                uncertain = true
            elseif aura then
                local snapshot = Snapshot(aura)
                if snapshot then return { known = true, aura = snapshot } end
            end
        end
    end
    return { known = not uncertain, active = false }
end

local function ObserveReadyCheckEffect(key)
    if key == "wellfed" then
        return ObserveAuraSet("player", wellFedIDs, WELL_FED_NAMES)
    end
    for _, effect in ipairs(consumeState.effects) do
        if effect.key == key then
            local ids = {}
            for spellID in pairs(effect.ids) do ids[spellID] = true end
            if WarlockHudDB and WarlockHudDB.consumeIDs
                and WarlockHudDB.consumeIDs[key] then
                for spellID in pairs(WarlockHudDB.consumeIDs[key]) do ids[spellID] = true end
            end
            local names = {}
            for _, name in ipairs(effect.names or {}) do names[#names + 1] = name end
            for _, name in ipairs(effect.learnNames or {}) do names[#names + 1] = name end
            return ObserveAuraSet("player", ids, names)
        end
    end
    local buff
    for _, entry in ipairs(WarlockHudPlayerEffects.Buffs) do
        if entry.key == key then buff = entry; break end
    end
    if buff then return ObserveAuraSet("player", buffIDs[key], buff.names) end
    if key == "armor" then
        local ids = {}
        for _, spellID in ipairs(ARMOR_IDS) do ids[spellID] = true end
        return ObserveAuraSet("player", ids, { "Demon Armor", "Demon Skin" })
    end
    if key == "sacrifice" then
        local combined = { known = true, active = false }
        for _, sacrificeKey in ipairs(SACRIFICE_KEYS) do
            local snapshot = ObserveReadyCheckEffect(sacrificeKey)
            if not snapshot.known then combined.known = false end
            if snapshot.aura then combined.active, combined.aura = true, snapshot.aura; return combined end
        end
        return combined
    end
    return { known = false }
end

local function ReadyCheckGroupProvider(key)
    local byKey = { int = "MAGE", motw = "DRUID", fort = "PRIEST",
        spirit = "PRIEST", kings = "PALADIN", salv = "PALADIN" }
    local class = byKey[key]
    if not class then return false end
    local classes = GroupCasterClasses()
    return classes and classes[class] == true or false
end

local function KnowsDemonicSacrificeTalent()
    local spellKnown = KnownSpellID and KnownSpellID(18788)
    if GetNumTalents and GetTalentInfo then
        local localizedName
        if C_Spell and C_Spell.GetSpellName then
            local ok, name = pcall(C_Spell.GetSpellName, 18788)
            if ok and not (issecretvalue and issecretvalue(name)) then
                localizedName = name
            end
        elseif GetSpellInfo then
            local ok, name = pcall(GetSpellInfo, 18788)
            if ok and not (issecretvalue and issecretvalue(name)) then
                localizedName = name
            end
        end
        local ok, count = pcall(GetNumTalents, 2)
        if ok and type(count) == "number" then
            for index = 1, count do
                local found, name, _, _, _, rank = pcall(GetTalentInfo, 2, index)
                if found and (name == "Demonic Sacrifice"
                    or (localizedName and name == localizedName)) then
                    return type(rank) == "number" and rank > 0
                end
            end
            if localizedName then return false end
        end
    end
    return spellKnown == true
end

local function DemonPresence()
    if not UnitExists or not UnitIsDeadOrGhost then return nil end
    local ok, exists, dead = pcall(function()
        local present = UnitExists("pet")
        return present, present and UnitIsDeadOrGhost("pet")
    end)
    if not ok or (issecretvalue and (issecretvalue(exists) or issecretvalue(dead))) then
        return nil
    end
    if exists and not dead then return true end
    return false
end

local function ReadDemonologyBuff(buff)
    if InCombatLockdown() then return nil end
    return ReadGroupBuff(buff)
end

function WarlockHudRowVisibility.DemonLayoutNeeded()
    if DemonPresence() ~= false then return false end
    local anyActive, allInactive = false, true
    for _, key in ipairs(SACRIFICE_KEYS) do
        local state = ReadDemonologyBuff(SACRIFICE_BUFFS[key])
        if state == true then anyActive = true end
        if state ~= false then allInactive = false end
    end
    return not anyActive and allInactive
end

local function ReadSoulLink()
    if InCombatLockdown() or not C_UnitAuras
        or not C_UnitAuras.GetAuraDataBySpellName
        or (C_Secrets and C_Secrets.ShouldAurasBeSecret
            and C_Secrets.ShouldAurasBeSecret()) then return nil end
    for _, unit in ipairs({ "pet", "player" }) do
        local ok, aura = pcall(C_UnitAuras.GetAuraDataBySpellName,
            unit, "Soul Link", "HELPFUL")
        if not ok or (issecretvalue and issecretvalue(aura)) then return nil end
        if aura then return true end
    end
    return false
end

local function UpdateDemonology()
    if not profile then return end
    local pet = DemonPresence()
    groupBuffIcons.sacrificeStates = groupBuffIcons.sacrificeStates or {}
    local sacrifice, allSacrificesInactive = false, true
    for _, key in ipairs(SACRIFICE_KEYS) do
        local state = ReadDemonologyBuff(SACRIFICE_BUFFS[key])
        if state ~= nil then groupBuffIcons.sacrificeStates[key] = state end
        if groupBuffIcons.sacrificeStates[key] == true then sacrifice = true end
        if state ~= false then allSacrificesInactive = false end
        local holder = groupBuffIcons.holders and groupBuffIcons.holders[key]
        if holder then holder:SetShown(groupBuffIcons.sacrificeStates[key] == true) end
    end
    local demonReminder = groupBuffIcons.demonReminder
    if demonReminder then
        local missing = pet == false and allSacrificesInactive
        demonReminder.icon:SetShown(missing)
        demonReminder.border:SetShown(missing)
        demonReminder.glow:SetShown(missing)
        if not missing then demonReminder.icon:SetAlpha(1) end
    end
    if (pet == true or sacrifice or allSacrificesInactive)
        and groupBuffIcons.demonLayoutVisible ~= (pet == false and allSacrificesInactive) then
        pendingDemonRebuild = true
    end
    local soulLinkReminder = groupBuffIcons.soulLinkReminder
    if soulLinkReminder then
        local active = ReadSoulLink()
        local missing = pet == true and active == false
        soulLinkReminder.icon:SetShown(missing)
        soulLinkReminder.border:SetShown(missing)
        soulLinkReminder.glow:SetShown(missing)
        if not missing then soulLinkReminder.icon:SetAlpha(1) end
        if active ~= nil then groupBuffIcons.soulLinkState = active end
        soulLinkReminder.holder:SetShown(pet == true
            or groupBuffIcons.soulLinkState == true)
    end
end

GroupCasterClasses = function()
    if InCombatLockdown() then return lastGroupCasterClasses end
    local classes = {}
    if not IsInGroup() then
        lastGroupCasterClasses = classes
        return classes
    end
    local raid = IsInRaid()
    local count = GetNumGroupMembers()
    for index = 1, raid and count or count - 1 do
        local unit = (raid and "raid" or "party") .. index
        local ok, class = pcall(function() return select(2, UnitClass(unit)) end)
        if ok and class and (not issecretvalue or not issecretvalue(class)) then
            classes[class] = true
        end
    end
    lastGroupCasterClasses = classes
    return classes
end

local function UpdateGroupBuffs()
    if not profile then return end
    UpdateDemonology()
    local classes = GroupCasterClasses()
    for _, entry in ipairs(groupBuffIcons) do
        if not entry.buff.activeOnly then
            local hasBuff = ReadGroupBuff(entry.buff)
            if hasBuff ~= nil then entry.hasBuff = hasBuff end
            local hasCaster = classes[entry.buff.casterClass] and true or false
            entry.hasCaster = hasCaster
            -- During restricted aura states, the last readable value may say
            -- "active" after the native aura button has already disappeared.
            -- Show the reminder icon for a present caster so its border never
            -- becomes an empty square; leave native aura rendering alone.
            entry.icon:SetShown(hasCaster
                and (hasBuff == nil or entry.hasBuff ~= true))
            entry.border:SetShown(hasCaster
                or (hasBuff ~= nil and entry.hasBuff == true))
            -- A caster being present does not prove the buff is absent. Keep
            -- the placeholder during unknown aura states, but only pulse on
            -- a confirmed missing result.
            entry.glow:SetShown(hasCaster and hasBuff == false)
            if hasBuff ~= false and entry.icon then entry.icon:SetAlpha(1) end
        end
    end
    local visible = 0
    local breathHolder
    for _, key in ipairs(profile.buffOrder) do
        local holder = groupBuffIcons.holders and groupBuffIcons.holders[key]
        if holder then
            if key == "breath" then
                breathHolder = holder
            else
                local shown = key == "armor"
                    or (SACRIFICE_KEY_SET[key]
                        and groupBuffIcons.sacrificeStates
                        and groupBuffIcons.sacrificeStates[key] == true)
                    or (key == "soullink" and groupBuffIcons.soulLinkReminder
                        and groupBuffIcons.soulLinkReminder.holder:IsShown())
                if not shown then
                    for _, entry in ipairs(groupBuffIcons) do
                        if entry.buff.key == key then
                            shown = entry.hasBuff == true or entry.hasCaster
                            break
                        end
                    end
                end
                holder:SetShown(shown and true or false)
                if shown then
                    holder:ClearAllPoints()
                    holder:SetPoint("CENTER", rowFrames.buffAnchor, "LEFT",
                        visible * (BUFF_ICON_SIZE + ICON_SPACING) + BUFF_ICON_SIZE / 2, 0)
                    visible = visible + 1
                end
            end
        end
    end
    if breathHolder then
        breathHolder:ClearAllPoints()
        breathHolder:SetPoint("CENTER", rowFrames.buffAnchor, "LEFT",
            visible * (BUFF_ICON_SIZE + ICON_SPACING) + BUFF_ICON_SIZE / 2, 0)
        breathHolder:Show()
    end
end

local function SetRangeColor(icon, inRange)
    if not icon then
        return
    end
    if (not issecretvalue or not issecretvalue(inRange)) and inRange == nil then
        icon:SetVertexColor(1, 1, 1)
    else
        icon:SetVertexColorFromBoolean(inRange, IN_RANGE_COLOR, OUT_OF_RANGE_COLOR)
    end
end

local function UpdateRange()
    if not C_Spell or not C_Spell.IsSpellInRange then
        return
    end

    for _, entry in ipairs(icons) do
        local inRange = C_Spell.IsSpellInRange(entry.rangeSpell.name, "target")
        SetRangeColor(entry.icon, inRange)
    end
end

local assignmentFlashes = {}
local activeAssignmentWarnings = {}
function WarlockHudPositionAssignmentHighlights()
    for key, frame in pairs(assignmentFlashes) do
        frame:Hide()
        if activeAssignmentWarnings[key] then
            for _, entry in ipairs(icons) do
                if entry.key == key then
                    frame:ClearAllPoints()
                    frame:SetPoint("CENTER", entry.icon, "CENTER")
                    frame:Show()
                    break
                end
            end
        end
    end
end

function WarlockHudPrepareAssignmentFlash(root, size)
    assignmentFlashes = {}
    for _, key in ipairs({ "curse", "bane" }) do
        local frame = CreateFrame("Frame", nil, root)
        frame:SetFrameLevel(root:GetFrameLevel() + 6)
        frame:SetSize(size, size)
        local tint = frame:CreateTexture(nil, "OVERLAY")
        tint:SetAllPoints(frame)
        tint:SetColorTexture(0.48, 0.12, 0.82, 0.5)
        local edges = {
            { "BOTTOM", "TOP", 0, 0, size + 8, 3, 0.85 },
            { "TOP", "BOTTOM", 0, 0, size + 8, 3, 0.85 },
            { "RIGHT", "LEFT", 0, 0, 3, size + 8, 0.85 },
            { "LEFT", "RIGHT", 0, 0, 3, size + 8, 0.85 },
            { "BOTTOM", "TOP", 0, 3, size + 14, 3, 0.3 },
            { "TOP", "BOTTOM", 0, -3, size + 14, 3, 0.3 },
            { "RIGHT", "LEFT", -3, 0, 3, size + 14, 0.3 },
            { "LEFT", "RIGHT", 3, 0, 3, size + 14, 0.3 },
        }
        for _, edge in ipairs(edges) do
            local glow = frame:CreateTexture(nil, "OVERLAY")
            glow:SetSize(edge[5], edge[6])
            glow:SetPoint(edge[1], frame, edge[2], edge[3], edge[4])
            glow:SetColorTexture(0.68, 0.28, 1, edge[7])
            glow:SetBlendMode("ADD")
        end
        frame:Hide()
        assignmentFlashes[key] = frame
    end
end
local function BuildShardRow(saved)
    if profile.enabled.soulshards ~= false
        and (FeatureSpellLearned("soulshards")
            or profile.enabled.soulshards == true) then
        local shardSize = profile.shardSize
        local shardAnchor = CreateFrame("Frame", nil, WarlockHudRowVisibility.masks.shards)
        shardState.anchor = shardAnchor
        shardAnchor:SetSize(shardSize, shardSize)
        shardAnchor:SetMovable(true)
        shardAnchor:SetClampedToScreen(true)
        if type(saved.shardX) == "number" and type(saved.shardY) == "number" then
            shardAnchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT",
                saved.shardX * UIParent:GetWidth(), saved.shardY * UIParent:GetHeight())
        elseif PlayerFrame then
            shardAnchor:SetPoint("RIGHT", PlayerFrame, "TOPLEFT", -8, -44)
        else
            shardAnchor:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", 100, 210)
        end
        local shardMover = CreateFrame("Button", nil, shardAnchor)
        shardState.mover = shardMover
        shardMover:SetAllPoints(shardAnchor)
        shardMover:SetFrameStrata("DIALOG")
        shardMover:EnableMouse(true)
        shardMover:RegisterForDrag("LeftButton")
        local shardShade = shardMover:CreateTexture(nil, "BACKGROUND")
        shardShade:SetAllPoints(shardMover)
        shardShade:SetColorTexture(0, 0.65, 0.85, 0.25)
        local shardLabel = shardMover:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
        shardLabel:SetPoint("BOTTOM", shardMover, "TOP", 0, 5)
        shardLabel:SetText("Soul Shards")
        shardMover:SetScript("OnDragStart", function()
            if not InCombatLockdown() then shardAnchor:StartMoving() end
        end)
        shardMover:SetScript("OnDragStop", function()
            shardAnchor:StopMovingOrSizing()
            local centerX, centerY = shardAnchor:GetCenter()
            if centerX and centerY then
                local grid = EditModeManagerFrame and EditModeManagerFrame.Grid
                if grid and grid:IsShown() and type(grid.gridSpacing) == "number"
                    and grid.gridSpacing > 0 then
                    local gridX, gridY = grid:GetCenter()
                    if gridX and gridY then
                        local spacing = grid.gridSpacing
                        centerX = gridX + math.floor((centerX - gridX) / spacing + 0.5) * spacing
                        centerY = gridY + math.floor((centerY - gridY) / spacing + 0.5) * spacing
                        shardAnchor:ClearAllPoints()
                        shardAnchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX, centerY)
                    end
                end
                profile.shardX = centerX / UIParent:GetWidth()
                profile.shardY = centerY / UIParent:GetHeight()
            end
        end)
        shardMover:Hide()
        local shardButton = CreateFrame("Button", nil, shardAnchor)
        shardState.button = shardButton
        shardButton:SetSize(shardSize, shardSize)
        shardButton:SetPoint("CENTER", shardAnchor, "CENTER")
        shardButton:RegisterForClicks("LeftButtonUp")
        local icon = shardButton:CreateTexture(nil, "ARTWORK")
        icon:SetAllPoints(shardButton)
        icon:SetTexture(C_Item and C_Item.GetItemIconByID
            and C_Item.GetItemIconByID(SOUL_SHARD_ID)
            or "Interface\\Icons\\INV_Misc_Gem_Amethyst_02")
        icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
        shardState.icon = icon
        local shardCountText = shardButton:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        shardState.countText = shardCountText
        shardCountText:SetPoint("BOTTOMRIGHT", shardButton, "BOTTOMRIGHT", -2, 2)
        shardCountText:SetTextColor(1, 1, 1)
        WarlockHudFonts.Apply(shardCountText, profile, "fontIconSize", 12)
        shardButton:SetScript("OnClick", shardState.click)
        shardButton:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Soul Shards")
            GameTooltip:AddLine("Click to destroy one shard from a regular bag.", 1, 1, 1)
            GameTooltip:AddLine("Stops when regular bags are clear or " ..
                profile.shardKeepCount .. " shards remain.", 1, 1, 1)
            GameTooltip:AddLine("Unavailable in combat.", 1, 1, 1)
            GameTooltip:Show()
        end)
        shardButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
        MakeBorder(shardAnchor, 0, shardSize)
        shardState.glow = MakeReminderGlow(shardAnchor, 0, nil, shardSize)
        shardState.glow.pulseIcon = icon
        UpdateShardCount()
    end
end

local function BuildProcAnchor(saved, procOrder)
    local procWidth = math.max(1, #procOrder * PROC_ICON_SIZE
        + math.max(0, #procOrder - 1) * ICON_SPACING)
    rowFrames.procAnchor = CreateFrame("Frame", nil, WarlockHudRowVisibility.masks.procs)
    rowFrames.procAnchor:SetSize(procWidth, PROC_ICON_SIZE)
    rowFrames.procAnchor:SetMovable(true)
    rowFrames.procAnchor:SetClampedToScreen(true)
    if type(saved.procX) == "number" and type(saved.procY) == "number" then
        rowFrames.procAnchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT",
            saved.procX * UIParent:GetWidth(), saved.procY * UIParent:GetHeight())
    else
        rowFrames.procAnchor:SetPoint("BOTTOM", rowFrames.hudAnchor, "TOP", 0, 12)
    end
    rowFrames.procMover = CreateFrame("Button", nil, rowFrames.procAnchor)
    rowFrames.procMover:SetAllPoints(rowFrames.procAnchor)
    rowFrames.procMover:SetFrameStrata("DIALOG")
    rowFrames.procMover:EnableMouse(true)
    rowFrames.procMover:RegisterForDrag("LeftButton")
    local procShade = rowFrames.procMover:CreateTexture(nil, "BACKGROUND")
    procShade:SetAllPoints(rowFrames.procMover)
    procShade:SetColorTexture(0, 0.65, 0.85, 0.25)
    local procLabel = rowFrames.procMover:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    procLabel:SetPoint("BOTTOM", rowFrames.procMover, "TOP", 0, 5)
    procLabel:SetText("Warlock HUD Procs")
    rowFrames.procMover:SetScript("OnDragStart", function()
        if not InCombatLockdown() then rowFrames.procAnchor:StartMoving() end
    end)
    rowFrames.procMover:SetScript("OnDragStop", function()
        rowFrames.procAnchor:StopMovingOrSizing()
        local centerX, centerY = rowFrames.procAnchor:GetCenter()
        if centerX and centerY then
            local grid = EditModeManagerFrame and EditModeManagerFrame.Grid
            if grid and grid:IsShown() and type(grid.gridSpacing) == "number"
                and grid.gridSpacing > 0 then
                local gridX, gridY = grid:GetCenter()
                if gridX and gridY then
                    local spacing = grid.gridSpacing
                    centerX = gridX + math.floor((centerX - gridX) / spacing + 0.5) * spacing
                    centerY = gridY + math.floor((centerY - gridY) / spacing + 0.5) * spacing
                    rowFrames.procAnchor:ClearAllPoints()
                    rowFrames.procAnchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX, centerY)
                end
            end
            profile.procX = centerX / UIParent:GetWidth()
            profile.procY = centerY / UIParent:GetHeight()
        end
    end)
    rowFrames.procMover:Hide()
end

local function BuildBuffAnchor(saved, buffOrder)
    local buffWidth = math.max(1, #buffOrder * BUFF_ICON_SIZE
        + math.max(0, #buffOrder - 1) * ICON_SPACING)
    rowFrames.buffAnchor = CreateFrame("Frame", nil, WarlockHudRowVisibility.masks.buffs)
    rowFrames.buffAnchor:SetSize(buffWidth, BUFF_ICON_SIZE)
    rowFrames.buffAnchor:SetMovable(true)
    rowFrames.buffAnchor:SetClampedToScreen(true)
    if type(saved.buffX) == "number" and type(saved.buffY) == "number" then
        if not saved.buffLeftAligned then
            saved.buffX = saved.buffX - buffWidth / (2 * UIParent:GetWidth())
            saved.buffLeftAligned = true
        end
        rowFrames.buffAnchor:SetPoint("LEFT", UIParent, "BOTTOMLEFT",
            saved.buffX * UIParent:GetWidth(), saved.buffY * UIParent:GetHeight())
    elseif PlayerFrame then
        local fullWidth = #BUFF_KEYS * BUFF_ICON_SIZE
            + (#BUFF_KEYS - 1) * ICON_SPACING
        rowFrames.buffAnchor:SetPoint("LEFT", PlayerFrame, "TOP",
            -fullWidth / 2, 12 + BUFF_ICON_SIZE / 2)
    else
        rowFrames.buffAnchor:SetPoint("LEFT", UIParent, "BOTTOMLEFT",
            180, 210 + BUFF_ICON_SIZE / 2)
    end
    rowFrames.buffMover = CreateFrame("Button", nil, rowFrames.buffAnchor)
    rowFrames.buffMover:SetAllPoints(rowFrames.buffAnchor)
    rowFrames.buffMover:SetFrameStrata("DIALOG")
    rowFrames.buffMover:EnableMouse(true)
    rowFrames.buffMover:RegisterForDrag("LeftButton")
    local buffShade = rowFrames.buffMover:CreateTexture(nil, "BACKGROUND")
    buffShade:SetAllPoints(rowFrames.buffMover)
    buffShade:SetColorTexture(0, 0.65, 0.85, 0.25)
    local buffLabel = rowFrames.buffMover:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    buffLabel:SetPoint("BOTTOM", rowFrames.buffMover, "TOP", 0, 5)
    buffLabel:SetText("Warlock HUD Buffs")
    rowFrames.buffMover:SetScript("OnDragStart", function()
        if not InCombatLockdown() then rowFrames.buffAnchor:StartMoving() end
    end)
    rowFrames.buffMover:SetScript("OnDragStop", function()
        rowFrames.buffAnchor:StopMovingOrSizing()
        local leftX = rowFrames.buffAnchor:GetLeft()
        local _, centerY = rowFrames.buffAnchor:GetCenter()
        if leftX and centerY then
            local grid = EditModeManagerFrame and EditModeManagerFrame.Grid
            if grid and grid:IsShown() and type(grid.gridSpacing) == "number"
                and grid.gridSpacing > 0 then
                local gridX, gridY = grid:GetCenter()
                if gridX and gridY then
                    local spacing = grid.gridSpacing
                    leftX = gridX + math.floor((leftX - gridX) / spacing + 0.5) * spacing
                    centerY = gridY + math.floor((centerY - gridY) / spacing + 0.5) * spacing
                    rowFrames.buffAnchor:ClearAllPoints()
                    rowFrames.buffAnchor:SetPoint("LEFT", UIParent, "BOTTOMLEFT", leftX, centerY)
                end
            end
            profile.buffX = leftX / UIParent:GetWidth()
            profile.buffY = centerY / UIParent:GetHeight()
            profile.buffLeftAligned = true
        end
    end)
    rowFrames.buffMover:Hide()
end

local function BuildConsumeAnchor(saved, consumeOrder)
    local consumeWidth = math.max(1, #consumeOrder * consumeState.size
        + math.max(0, #consumeOrder - 1) * ICON_SPACING)
    consumeState.anchor = CreateFrame("Frame", nil, WarlockHudRowVisibility.masks.consumes)
    consumeState.anchor:SetSize(consumeWidth, consumeState.size)
    consumeState.anchor:SetMovable(true)
    consumeState.anchor:SetClampedToScreen(true)
    if type(saved.consumeX) == "number" and type(saved.consumeY) == "number" then
        if not saved.consumeLeftAligned then
            local buffCenterX, buffCenterY = rowFrames.buffAnchor:GetCenter()
            local defaultY = buffCenterY
                and buffCenterY + (BUFF_ICON_SIZE + consumeState.size) / 2 + 18
            if buffCenterX and defaultY and rowFrames.buffAnchor:GetLeft()
                and math.abs(saved.consumeX * UIParent:GetWidth() - buffCenterX) < 1
                and math.abs(saved.consumeY * UIParent:GetHeight() - defaultY) < 1 then
                saved.consumeX = rowFrames.buffAnchor:GetLeft() / UIParent:GetWidth()
            else
                saved.consumeX = saved.consumeX - consumeWidth / (2 * UIParent:GetWidth())
            end
            saved.consumeLeftAligned = true
        end
        consumeState.anchor:SetPoint("LEFT", UIParent, "BOTTOMLEFT",
            saved.consumeX * UIParent:GetWidth(), saved.consumeY * UIParent:GetHeight())
    else
        local buffLeftX = rowFrames.buffAnchor:GetLeft()
        local _, buffCenterY = rowFrames.buffAnchor:GetCenter()
        buffLeftX = buffLeftX or UIParent:GetWidth() / 2
        buffCenterY = buffCenterY or UIParent:GetHeight() / 2
        local consumeY = buffCenterY + (BUFF_ICON_SIZE + consumeState.size) / 2 + 18
        consumeState.anchor:SetPoint("LEFT", UIParent, "BOTTOMLEFT", buffLeftX, consumeY)
        saved.consumeX = buffLeftX / UIParent:GetWidth()
        saved.consumeY = consumeY / UIParent:GetHeight()
        saved.consumeLeftAligned = true
    end
    consumeState.mover = CreateFrame("Button", nil, consumeState.anchor)
    consumeState.mover:SetAllPoints(consumeState.anchor)
    consumeState.mover:SetFrameStrata("DIALOG")
    consumeState.mover:EnableMouse(true)
    consumeState.mover:RegisterForDrag("LeftButton")
    local consumeShade = consumeState.mover:CreateTexture(nil, "BACKGROUND")
    consumeShade:SetAllPoints(consumeState.mover)
    consumeShade:SetColorTexture(0, 0.65, 0.85, 0.25)
    local consumeLabel = consumeState.mover:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    consumeLabel:SetPoint("BOTTOM", consumeState.mover, "TOP", 0, 5)
    consumeLabel:SetText("Warlock HUD Consumes")
    consumeState.mover:SetScript("OnDragStart", function()
        if not InCombatLockdown() then consumeState.anchor:StartMoving() end
    end)
    consumeState.mover:SetScript("OnDragStop", function()
        consumeState.anchor:StopMovingOrSizing()
        local leftX = consumeState.anchor:GetLeft()
        local _, centerY = consumeState.anchor:GetCenter()
        if leftX and centerY then
            local grid = EditModeManagerFrame and EditModeManagerFrame.Grid
            if grid and grid:IsShown() and type(grid.gridSpacing) == "number"
                and grid.gridSpacing > 0 then
                local gridX, gridY = grid:GetCenter()
                if gridX and gridY then
                    local spacing = grid.gridSpacing
                    leftX = gridX + math.floor((leftX - gridX) / spacing + 0.5) * spacing
                    centerY = gridY + math.floor((centerY - gridY) / spacing + 0.5) * spacing
                    consumeState.anchor:ClearAllPoints()
                    consumeState.anchor:SetPoint("LEFT", UIParent, "BOTTOMLEFT", leftX, centerY)
                end
            end
            profile.consumeX = leftX / UIParent:GetWidth()
            profile.consumeY = centerY / UIParent:GetHeight()
            profile.consumeLeftAligned = true
        end
    end)
    consumeState.mover:Hide()
    return consumeWidth
end

local function BuildCooldownAnchor(saved, cooldownOrder)
    -- Size the Edit Mode mover to the saved layout, even if no Utility spells
    -- are currently available to render.
    cooldownOrder = type(saved.cooldownOrder) == "table"
        and saved.cooldownOrder or cooldownOrder
    local cooldownWidth = math.max(1, #cooldownOrder * COOLDOWN_ICON_SIZE
        + math.max(0, #cooldownOrder - 1) * ICON_SPACING)
    rowFrames.cooldownAnchor = CreateFrame("Frame", nil, WarlockHudRowVisibility.masks.utility)
    rowFrames.cooldownAnchor:SetSize(cooldownWidth, COOLDOWN_ICON_SIZE)
    rowFrames.cooldownAnchor:SetMovable(true)
    rowFrames.cooldownAnchor:SetClampedToScreen(true)
    if type(saved) == "table" and type(saved.cooldownX) == "number"
        and type(saved.cooldownY) == "number" then
        rowFrames.cooldownAnchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT",
            saved.cooldownX * UIParent:GetWidth(), saved.cooldownY * UIParent:GetHeight())
    else
        rowFrames.cooldownAnchor:SetPoint("CENTER", rowFrames.hudAnchor, "CENTER", 0, -60)
    end
    rowFrames.cooldownMover = CreateFrame("Button", nil, rowFrames.cooldownAnchor)
    rowFrames.cooldownMover:SetAllPoints(rowFrames.cooldownAnchor)
    rowFrames.cooldownMover:SetFrameStrata("DIALOG")
    rowFrames.cooldownMover:EnableMouse(true)
    rowFrames.cooldownMover:RegisterForDrag("LeftButton")
    local cooldownShade = rowFrames.cooldownMover:CreateTexture(nil, "BACKGROUND")
    cooldownShade:SetAllPoints(rowFrames.cooldownMover)
    cooldownShade:SetColorTexture(0, 0.65, 0.85, 0.25)
    local cooldownLabel = rowFrames.cooldownMover:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    cooldownLabel:SetPoint("BOTTOM", rowFrames.cooldownMover, "TOP", 0, 5)
    cooldownLabel:SetText("Warlock HUD Cooldowns")
    rowFrames.cooldownMover:SetScript("OnDragStart", function()
        if not InCombatLockdown() then
            rowFrames.cooldownAnchor:StartMoving()
        end
    end)
    rowFrames.cooldownMover:SetScript("OnDragStop", function()
        rowFrames.cooldownAnchor:StopMovingOrSizing()
        local centerX, centerY = rowFrames.cooldownAnchor:GetCenter()
        if centerX and centerY then
            local grid = EditModeManagerFrame and EditModeManagerFrame.Grid
            if grid and grid:IsShown() and type(grid.gridSpacing) == "number"
                and grid.gridSpacing > 0 then
                local gridX, gridY = grid:GetCenter()
                if gridX and gridY then
                    local spacing = grid.gridSpacing
                    centerX = gridX + math.floor((centerX - gridX) / spacing + 0.5) * spacing
                    centerY = gridY + math.floor((centerY - gridY) / spacing + 0.5) * spacing
                    rowFrames.cooldownAnchor:ClearAllPoints()
                    rowFrames.cooldownAnchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX, centerY)
                end
            end
            profile.cooldownX = centerX / UIParent:GetWidth()
            profile.cooldownY = centerY / UIParent:GetHeight()
        end
    end)
    rowFrames.cooldownMover:Hide()
    return cooldownWidth
end

local function BuildMainAnchor(saved, mainOrder)
    -- Size the Edit Mode mover to the saved layout, even if no target spells
    -- are currently available to render.
    mainOrder = type(saved.mainOrder) == "table" and saved.mainOrder or mainOrder
    local rowWidth = math.max(1, #mainOrder * ICON_SIZE + math.max(0, #mainOrder - 1) * ICON_SPACING)
    rowFrames.hudAnchor = CreateFrame("Frame", nil, WarlockHudRowVisibility.masks.main)
    rowFrames.hudAnchor:SetSize(rowWidth, ICON_SIZE)
    rowFrames.hudAnchor:SetMovable(true)
    rowFrames.hudAnchor:SetClampedToScreen(true)
    if type(saved) == "table" and type(saved.x) == "number" and type(saved.y) == "number" then
        rowFrames.hudAnchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT",
            saved.x * UIParent:GetWidth(), saved.y * UIParent:GetHeight())
    else
        rowFrames.hudAnchor:SetPoint("CENTER", UIParent, "CENTER", 0, -120)
    end

    rowFrames.editMover = CreateFrame("Button", nil, rowFrames.hudAnchor)
    rowFrames.editMover:SetAllPoints(rowFrames.hudAnchor)
    rowFrames.editMover:SetFrameStrata("DIALOG")
    rowFrames.editMover:EnableMouse(true)
    rowFrames.editMover:RegisterForDrag("LeftButton")
    local moverShade = rowFrames.editMover:CreateTexture(nil, "BACKGROUND")
    moverShade:SetAllPoints(rowFrames.editMover)
    moverShade:SetColorTexture(0, 0.65, 0.85, 0.25)
    local moverLabel = rowFrames.editMover:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    moverLabel:SetPoint("BOTTOM", rowFrames.editMover, "TOP", 0, 5)
    moverLabel:SetText("Warlock HUD")
    rowFrames.editMover:SetScript("OnDragStart", function()
        if not InCombatLockdown() then
            rowFrames.hudAnchor:StartMoving()
        end
    end)
    rowFrames.editMover:SetScript("OnDragStop", function()
        rowFrames.hudAnchor:StopMovingOrSizing()
        local centerX, centerY = rowFrames.hudAnchor:GetCenter()
        if centerX and centerY then
            local grid = EditModeManagerFrame and EditModeManagerFrame.Grid
            if grid and grid:IsShown() and type(grid.gridSpacing) == "number"
                and grid.gridSpacing > 0 then
                local gridX, gridY = grid:GetCenter()
                if gridX and gridY then
                    local spacing = grid.gridSpacing
                    centerX = gridX + math.floor((centerX - gridX) / spacing + 0.5) * spacing
                    centerY = gridY + math.floor((centerY - gridY) / spacing + 0.5) * spacing
                    rowFrames.hudAnchor:ClearAllPoints()
                    rowFrames.hudAnchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT", centerX, centerY)
                end
            end
            profile.x = centerX / UIParent:GetWidth()
            profile.y = centerY / UIParent:GetHeight()
        end
    end)
    rowFrames.editMover:Hide()
    return rowWidth
end

-- Estimate from successful player casts. The native button owns aura visibility.
local flashProbe, flashBySpellID, flashFamilyByID = {}, {}, {}
local function StopRefreshFlash(entry)
    if entry.timer then
        entry.timer:Cancel()
        entry.timer = nil
    end
    entry.animation:Stop()
    entry.recastPulse:Stop()
    entry.recast:Hide()
end

local function ClearRefreshFlashes()
    for _, entry in pairs(flashProbe) do StopRefreshFlash(entry) end
end

local function FlashTargetGUID()
    local ok, guid = pcall(UnitGUID, "target")
    if ok and (not issecretvalue or not issecretvalue(guid)) and type(guid) == "string" then
        return guid
    end
end

local RECAST_FLASH_SECONDS = 2
local function ScheduleRefreshFlash(entry, expires, now)
    StopRefreshFlash(entry)
    entry.currentExpiry = expires
    local seconds = profile and profile[entry.setting] or 3
    if seconds == 0 or not expires then return end
    local function PlayRecast()
        entry.timer = nil
        entry.animation:Stop()
        local remaining = expires + RECAST_FLASH_SECONDS - GetTime()
        if remaining <= 0 then return end
        entry.recast:Show()
        entry.recastPulse:Play()
        entry.status = "estimated recast window"
        entry.timer = C_Timer.NewTimer(remaining, function()
            entry.timer = nil
            entry.recastPulse:Stop()
            entry.recast:Hide()
            entry.status = "estimate expired"
        end)
    end
    local function PlayWarning()
        entry.timer = nil
        local remaining = expires - GetTime()
        if remaining <= 0 then PlayRecast(); return end
        entry.animation:Play()
        entry.status = "estimated warning played"
        entry.timer = C_Timer.NewTimer(remaining, PlayRecast)
    end
    if expires - now <= seconds then
        PlayWarning()
    else
        entry.timer = C_Timer.NewTimer(expires - now - seconds, PlayWarning)
    end
end

local function AttachRefreshFlash(anchor, x, iconSize, spell, ids)
    -- Let the native visibility driver handle target death during combat.
    local living = CreateFrame("Frame", nil, anchor)
    living:SetSize(iconSize, iconSize)
    living:SetPoint("CENTER", anchor, "CENTER", x, 0)
    living:SetFrameLevel(anchor:GetFrameLevel())
    living:EnableMouse(false)
    RegisterStateDriver(living, "visibility", "[@target,exists,nodead] show; hide")
    local recast = living:CreateTexture(nil, "OVERLAY", nil, 1)
    recast:SetSize(iconSize, iconSize)
    recast:SetPoint("CENTER", living, "CENTER")
    recast:SetColorTexture(1, 0.06, 0.03, 0.72)
    recast:Hide()
    local recastPulse = recast:CreateAnimationGroup()
    recastPulse:SetLooping("BOUNCE")
    local redFade = recastPulse:CreateAnimation("Alpha")
    redFade:SetFromAlpha(1)
    redFade:SetToAlpha(0.15)
    redFade:SetDuration(0.5)

    -- Both cues inherit visibility; yellow draws above the native icon.
    local overlay = CreateFrame("Frame", nil, living)
    overlay:SetAllPoints(living)
    overlay:SetFrameLevel(hudRoot:GetFrameLevel() + 6)
    overlay:EnableMouse(false)
    local glow = overlay:CreateTexture(nil, "OVERLAY", nil, 7)
    glow:SetAllPoints(overlay)
    glow:SetColorTexture(1, 0.72, 0.1, 1)
    glow:SetAlpha(0)
    local animation = glow:CreateAnimationGroup()
    animation:SetLooping("BOUNCE")
    local fade = animation:CreateAnimation("Alpha")
    fade:SetFromAlpha(0)
    fade:SetToAlpha(0.9)
    fade:SetDuration(0.5)
    local entry = { living = living, recast = recast, recastPulse = recastPulse, animation = animation, name = spell.name, duration = spell.flashDuration,
        family = spell.slot, setting = spell.slot == 2 and "baneFlashSeconds"
            or spell.slot == 3 and "curseFlashSeconds" or "dotFlashSeconds",
        expiresByGUID = {}, status = "waiting for cast" }
    flashProbe[spell.name] = entry
    for id in pairs(ids) do flashBySpellID[id] = entry end
end

local function BuildTargetAuraSlots(auraContainer, utilityAuras, mainOrder, utilityOrder, rowWidth)
    auraContainer:SetSize(rowWidth, ICON_SIZE)
    auraContainer:SetPoint("CENTER", rowFrames.hudAnchor, "CENTER")
    local countdownFontReady = WarlockHudFonts.ConfigureCountdown(
        "WarlockHudTargetCountdownFont", profile, "fontTimerSize", 14)

    flashProbe, flashBySpellID, flashFamilyByID = {}, {}, {}
    local baseCreated = {}
    for _, spell in ipairs(SPELLS) do
        local includeSpellIDs = {}
        local currentSpellID = C_Spell and C_Spell.GetSpellIDForSpellIdentifier
            and C_Spell.GetSpellIDForSpellIdentifier(spell.name)
        local talentKnown = spell.name == "Demonic Brand" and KnowsDemonicBrand()
            or spell.name == "Improved Shadow Bolt" and KnowsImprovedShadowBolt()
        local available = Enabled(spell.name)
        if spell.talentEffect then
            available = available and talentKnown
        else
            available = available and KnownSpell(spell)
        end
        for _, spellID in ipairs(spell.ids) do
            includeSpellIDs[spellID] = true
        end
        if currentSpellID and not spell.talentEffect then
            includeSpellIDs[currentSpellID] = true
        end
        if spell.flashDuration and (spell.slot == 2 or spell.slot == 3) then
            for id in pairs(includeSpellIDs) do flashFamilyByID[id] = spell.slot end
        end
        local groupKey = spell.group == 2
            and (spell.name == "Banish" and "banish" or "fear")
            or MAIN_KEYS[spell.slot]
        local anchor, x, iconSize, inMain = RowPlacement(groupKey, mainOrder, utilityOrder)
        if x and available
            and next(includeSpellIDs) then
            if not baseCreated[groupKey] then
                local assigned = WarlockHudAssignmentSpell
                    and WarlockHudAssignmentSpell(groupKey)
                local preview = assigned or spell
                local selected = profile.defaultDotIcons
                    and profile.defaultDotIcons[groupKey]
                if selected and not assigned and spell.group ~= 2 then
                    for _, candidate in ipairs(SPELLS) do
                        if candidate.slot == spell.slot
                            and candidate.name == selected then
                            preview = candidate
                            break
                        end
                    end
                end
                local previewID = C_Spell and C_Spell.GetSpellIDForSpellIdentifier
                    and C_Spell.GetSpellIDForSpellIdentifier(preview.name)
                    or preview.ids[1]
                local icon = anchor:CreateTexture(nil, "ARTWORK")
                icon:SetSize(iconSize, iconSize)
                icon:SetPoint("CENTER", anchor, "CENTER", x, 0)
                icon:SetTexture(CastSpellTexture(preview, previewID)
                    or CastSpellTexture(spell, currentSpellID))
                icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
                if spell.group ~= 2 then
                    icon:SetDesaturated(profile.colorActiveDoTs ~= false)
                end
                icons[#icons + 1] = {
                    spell = spell, key = groupKey,
                    rangeSpell = spell.name == "Demonic Brand"
                        and { name = "Searing Pain" }
                        or spell.name == "Improved Shadow Bolt"
                            and { name = "Shadow Bolt" } or preview,
                    icon = icon, border = MakeBorder(anchor, x, iconSize),
                }
                baseCreated[groupKey] = true
            end

            if spell.flashDuration then
                AttachRefreshFlash(anchor, x, iconSize, spell, includeSpellIDs)
            end

            (inMain and auraContainer or utilityAuras):AddAuraSlot(
                spell.name, "HARMFUL|PLAYER", {
                candidateFilters = {
                    includeSpellIDs = includeSpellIDs,
                },
                initializeFrame = function(button)
                    button:SetSize(iconSize, iconSize)
                    button:ClearAllPoints()
                    button:SetPoint("CENTER", anchor, "CENTER", x, 0)
                    if spell.name == "Immolate" and groupBuffIcons.conflagrate then
                        local entry = groupBuffIcons.conflagrate
                        entry.immolateButtons[#entry.immolateButtons + 1] = button
                    end

                    local auraIcon = button:CreateTexture(nil, "ARTWORK")
                    auraIcon:SetAllPoints(button)
                    auraIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
                    if spell.group ~= 2 then
                        auraIcon:SetDesaturated(profile.colorActiveDoTs == false)
                    end
                    button:SetIcon(auraIcon)
                    if spell.group ~= 2 then
                        -- Forever can supply a question-mark aura texture for a
                        -- custom effect. This slot represents one cast spell,
                        -- so its known cast texture can cover that placeholder
                        -- while Blizzard still owns visibility and duration.
                        local castTexture = CastSpellTexture(spell, currentSpellID)
                        if castTexture then
                            local castIcon = button:CreateTexture(nil, "OVERLAY")
                            castIcon:SetAllPoints(button)
                            castIcon:SetTexture(castTexture)
                            castIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP,
                                ICON_CROP, 1 - ICON_CROP)
                            castIcon:SetDesaturated(profile.colorActiveDoTs == false)
                        end
                    end

                    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
                    cooldown:SetAllPoints(button)
                    cooldown:SetDrawBling(false)
                    cooldown:SetDrawEdge(false)
                    if spell.group == 2 then
                        cooldown:SetHideCountdownNumbers(true)
                    else
                        cooldown:SetCountdownMillisecondsThreshold(
                            profile.dotTimerMilliseconds and 10 or 0)
                        cooldown:SetReverse(true)
                        if countdownFontReady and cooldown.SetCountdownFont then
                            cooldown:SetCountdownFont("WarlockHudTargetCountdownFont")
                        end
                    end
                    button:SetDurationCooldown(cooldown)
                    if spell.talentEffect and button.SetApplicationCount then
                        -- Blizzard writes application counts directly to this
                        -- FontString, including while aura data is secret.
                        local count = button:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
                        count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2)
                        WarlockHudFonts.Apply(count, profile, "fontIconSize", 14)
                        button:SetApplicationCount(count, {})
                    end
                end,
            })
        end
    end
end

local function Build()
    if container then
        return
    end

    InitializeProfiles()
    if not IsAddonEnabled() then return end

    -- Build once at a safe time. The completed container can update in combat.
    if InCombatLockdown() or
        (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) then
        return
    end
    LearnConsumables()

    if not C_AddOns or not C_AddOns.LoadAddOn then
        Report("C_AddOns.LoadAddOn is unavailable.")
        return
    end

    if not C_AddOns.IsAddOnLoaded("Blizzard_AuraContainer") then
        local loaded, reason = C_AddOns.LoadAddOn("Blizzard_AuraContainer")
        if not loaded then
            Report("Could not load Blizzard_AuraContainer: " .. tostring(reason))
            return
        end
    end

    hudRoot = CreateFrame("Frame", nil, UIParent)
    hudRoot:SetAllPoints(UIParent)
    hudRoot:SetFrameStrata(PlayerFrame and PlayerFrame:GetFrameStrata() or "LOW")
    hudRoot:SetFrameLevel(PlayerFrame and PlayerFrame:GetFrameLevel() or 1)
    for _, key in ipairs({ "main", "utility", "consumes", "buffs", "procs", "shards" }) do
        local mask = CreateFrame("Frame", nil, hudRoot)
        mask:SetAllPoints(UIParent)
        WarlockHudRowVisibility.masks[key] = mask
    end
    WarlockHudPrepareAssignmentFlash(WarlockHudRowVisibility.masks.main, ICON_SIZE)

    local auraContainer = CreateFrame("AuraContainer", nil,
        WarlockHudRowVisibility.masks.main, "CustomAuraContainerTemplate")
    if not auraContainer or type(auraContainer.AddAuraSlot) ~= "function" then
        Report("CustomAuraContainerTemplate is unavailable on this client.")
        return
    end
    local playerAuras = CreateFrame("AuraContainer", nil,
        WarlockHudRowVisibility.masks.buffs, "CustomAuraContainerTemplate")
    if not playerAuras or type(playerAuras.AddAuraSlot) ~= "function" then
        Report("Could not create the player buff container.")
        return
    end
    local consumeAuras = CreateFrame("AuraContainer", nil,
        WarlockHudRowVisibility.masks.consumes, "CustomAuraContainerTemplate")
    if not consumeAuras or type(consumeAuras.AddAuraSlot) ~= "function" then
        Report("Could not create the consumables aura container.")
        return
    end
    local petAuras = CreateFrame("AuraContainer", nil,
        WarlockHudRowVisibility.masks.buffs, "CustomAuraContainerTemplate")
    if not petAuras or type(petAuras.AddAuraSlot) ~= "function" then
        Report("Could not create the pet buff container.")
        return
    end
    local utilityAuras = CreateFrame("AuraContainer", nil,
        WarlockHudRowVisibility.masks.utility, "CustomAuraContainerTemplate")
    local procAuras = CreateFrame("AuraContainer", nil,
        WarlockHudRowVisibility.masks.procs, "CustomAuraContainerTemplate")
    if not utilityAuras or not procAuras then
        Report("Could not create the utility or proc aura container.")
        return
    end
    -- Native aura buttons cover their reminder glow within the HUD stratum.
    auraContainer:SetFrameLevel(hudRoot:GetFrameLevel() + 2)
    utilityAuras:SetFrameLevel(hudRoot:GetFrameLevel() + 2)
    playerAuras:SetFrameStrata(hudRoot:GetFrameStrata())
    playerAuras:SetFrameLevel(hudRoot:GetFrameLevel() + 2)
    consumeAuras:SetFrameStrata(hudRoot:GetFrameStrata())
    consumeAuras:SetFrameLevel(hudRoot:GetFrameLevel() + 2)
    petAuras:SetFrameStrata(hudRoot:GetFrameStrata())
    petAuras:SetFrameLevel(hudRoot:GetFrameLevel() + 2)
    procAuras:SetFrameStrata(hudRoot:GetFrameStrata())
    procAuras:SetFrameLevel(hudRoot:GetFrameLevel() + 2)
    WarlockHudRowVisibility.containers.utility = utilityAuras
    WarlockHudRowVisibility.containers.procs = procAuras
    WarlockHudRowVisibility.containers.pet = petAuras
    WarlockHudRowVisibility.containers.consumes = consumeAuras
    LearnWellFed()
    LearnBuffs()
    groupBuffIcons.demonLayoutVisible = WarlockHudRowVisibility.DemonLayoutNeeded()

    local mainOrder = VisibleOrder(profile.mainOrder)
    local cooldownOrder = VisibleOrder(profile.cooldownOrder)
    local buffOrder = VisibleOrder(profile.buffOrder)
    local consumeOrder = VisibleOrder(profile.consumeOrder)
    local procOrder = VisibleOrder(profile.procOrder)
    local saved = profile
    local rowWidth = BuildMainAnchor(saved, mainOrder)

    local cooldownWidth = BuildCooldownAnchor(saved, cooldownOrder)

    BuildBuffAnchor(saved, buffOrder)

    local consumeWidth = BuildConsumeAnchor(saved, consumeOrder)

    BuildProcAnchor(saved, procOrder)

    for _, stone in ipairs(STONES) do
        local anchor, x, iconSize = RowPlacement(
            stone.name == "Healthstone" and "healthstone" or "soulstone",
            mainOrder, cooldownOrder)
        if x then
        local icon = anchor:CreateTexture(nil, "ARTWORK")
        icon:SetSize(iconSize, iconSize)
        icon:SetPoint("CENTER", anchor, "CENTER", x, 0)
        icon:SetTexture(C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(stone.defaultID))
        icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
        if stone.name == "Soulstone" then
            soulstoneLabel = anchor:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            soulstoneLabel:SetPoint("TOP", anchor, "BOTTOM", 0, -5)
            soulstoneLabel:SetWidth(220)
            soulstoneLabel:SetJustifyH("CENTER")
            WarlockHudFonts.Apply(soulstoneLabel, profile, "fontIconSize", 10)
        end
        local cooldown = CreateFrame("Cooldown", nil, anchor, "CooldownFrameTemplate")
        cooldown:SetAllPoints(icon)
        cooldown:SetDrawBling(false)
        cooldown:SetDrawEdge(false)
        ConfigureCooldownNumbers(cooldown)
        local border = MakeBorder(anchor, x, iconSize)
        local glow
        if stone.name == "Soulstone" then
            glow = MakeReminderGlow(anchor, x, border, iconSize, true)
            glow.pulseIcon = icon
        end
        itemIcons[#itemIcons + 1] = {
            stone = stone, icon = icon, border = border, cooldown = cooldown,
            glow = glow,
        }
        end
    end

    local _, _, raceID = UnitRace("player")
    for index, racial in ipairs(RACIALS[raceID] or {}) do
        local anchor, x, iconSize = RowPlacement("racial" .. index, mainOrder, cooldownOrder)
        if x and WarlockHudHover then pcall(WarlockHudHover.Spot, anchor, x, iconSize, "racial" .. index, racial[2]) end
        if x then
        local icon = anchor:CreateTexture(nil, "ARTWORK")
        icon:SetSize(iconSize, iconSize)
        icon:SetPoint("CENTER", anchor, "CENTER", x, 0)
        icon:SetTexture(C_Spell.GetSpellTexture(racial[2]))
        icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
        local cooldown = CreateFrame("Cooldown", nil, anchor, "CooldownFrameTemplate")
        cooldown:SetAllPoints(icon)
        cooldown:SetDrawBling(false)
        cooldown:SetDrawEdge(false)
        ConfigureCooldownNumbers(cooldown)
        spellCooldownIcons[#spellCooldownIcons + 1] = {
            spellID = racial[2], icon = icon, cooldown = cooldown,
            border = MakeBorder(anchor, x, iconSize),
        }
        end
    end

    local conflagrateID = WarlockHudRowVisibility.ConflagrateSpellID()
    local conflagrateAnchor, conflagrateX, conflagrateSize = RowPlacement(
        "conflagrate", mainOrder, cooldownOrder)
    if conflagrateID and conflagrateX then
        local icon = conflagrateAnchor:CreateTexture(nil, "ARTWORK")
        icon:SetSize(conflagrateSize, conflagrateSize)
        icon:SetPoint("CENTER", conflagrateAnchor, "CENTER", conflagrateX, 0)
        icon:SetTexture(C_Spell.GetSpellTexture(conflagrateID))
        icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
        local cooldown = CreateFrame("Cooldown", nil, conflagrateAnchor, "CooldownFrameTemplate")
        cooldown:SetAllPoints(icon)
        cooldown:SetDrawBling(false)
        cooldown:SetDrawEdge(false)
        ConfigureCooldownNumbers(cooldown)
        spellCooldownIcons[#spellCooldownIcons + 1] = {
            spellID = conflagrateID, icon = icon, cooldown = cooldown,
            border = MakeBorder(conflagrateAnchor, conflagrateX, conflagrateSize),
        }
        local glow = MakeReminderGlow(conflagrateAnchor, conflagrateX, nil,
            conflagrateSize)
        glow.pulseIcon = icon
        groupBuffIcons.conflagrate = {
            icon = icon, glow = glow, immolateButtons = {},
        }
        icon:SetDesaturated(true)
    end

    for _, spell in ipairs(WarlockHudPlayerEffects.WarlockCooldowns) do
        local spellID
        for _, rankID in ipairs(spell.ids) do
            if KnownSpellID(rankID) == true then
                spellID = rankID
                break
            end
        end
        local anchor, x, iconSize = RowPlacement(
            spell.key, mainOrder, cooldownOrder)
        if spellID and x then
            local icon = anchor:CreateTexture(nil, "ARTWORK")
            icon:SetSize(iconSize, iconSize)
            icon:SetPoint("CENTER", anchor, "CENTER", x, 0)
            icon:SetTexture(C_Spell.GetSpellTexture(spellID))
            icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
            local cooldown = CreateFrame("Cooldown", nil, anchor,
                "CooldownFrameTemplate")
            cooldown:SetAllPoints(icon)
            cooldown:SetDrawBling(false)
            cooldown:SetDrawEdge(false)
            ConfigureCooldownNumbers(cooldown)
            spellCooldownIcons[#spellCooldownIcons + 1] = {
                spellID = spellID, icon = icon, cooldown = cooldown,
                border = MakeBorder(anchor, x, iconSize),
            }
        end
    end

    for _, petSpell in ipairs(WarlockHudPlayerEffects.PetCooldowns) do
        local spellID = PetSpellID(petSpell.name)
        local anchor, x, iconSize = RowPlacement(
            petSpell.key, mainOrder, cooldownOrder)
        if spellID and x then
            local icon = anchor:CreateTexture(nil, "ARTWORK")
            icon:SetSize(iconSize, iconSize)
            icon:SetPoint("CENTER", anchor, "CENTER", x, 0)
            icon:SetTexture(C_Spell.GetSpellTexture(spellID))
            icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
            local cooldown = CreateFrame("Cooldown", nil, anchor,
                "CooldownFrameTemplate")
            cooldown:SetAllPoints(icon)
            cooldown:SetDrawBling(false)
            cooldown:SetDrawEdge(false)
            ConfigureCooldownNumbers(cooldown)
            spellCooldownIcons[#spellCooldownIcons + 1] = {
                spellID = spellID, icon = icon, cooldown = cooldown,
                border = MakeBorder(anchor, x, iconSize),
            }
        end
    end

    local demonAnchor, demonX, demonSize = RowPlacement("demon", mainOrder, cooldownOrder)
    if demonX then
        local icon = demonAnchor:CreateTexture(nil, "ARTWORK")
        icon:SetSize(demonSize, demonSize)
        icon:SetPoint("CENTER", demonAnchor, "CENTER", demonX, 0)
        -- WoW Mentor (12-28, user: "it shows Sense Demons but when I cast it it still flashes red"): the
        -- reminder means no demon out and no Demonic Sacrifice, which Sense Demons can't fix, so it shows
        -- the summon you would cast (Felhunter, else Voidwalker, else Imp).
        local summonID
        for _, name in ipairs({ "Summon Felhunter", "Summon Voidwalker", "Summon Imp" }) do
            local ok, id = pcall(C_Spell.GetSpellIDForSpellIdentifier, name)
            if ok and id and not (issecretvalue and issecretvalue(id)) then summonID = id break end
        end
        icon:SetTexture(C_Spell.GetSpellTexture(summonID or 691))
        icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
        icon:SetVertexColor(1, 0.3, 0.3, 1)
        local border = MakeBorder(demonAnchor, demonX, demonSize)
        local glow = MakeReminderGlow(demonAnchor, demonX, border,
            demonSize, true)
        glow.pulseIcon = icon
        groupBuffIcons.demonReminder = { icon = icon, border = border, glow = glow }
        icon:Hide()
        border:Hide()
    end

    BuildShardRow(saved)

    BuildTargetAuraSlots(auraContainer, utilityAuras, mainOrder, cooldownOrder, rowWidth)

    for _, key in ipairs(buffOrder) do
        local holder = CreateFrame("Frame", nil, rowFrames.buffAnchor)
        holder:SetSize(BUFF_ICON_SIZE, BUFF_ICON_SIZE)
        holder:SetPoint("CENTER", rowFrames.buffAnchor, "CENTER",
            Position(buffOrder, key, BUFF_ICON_SIZE), 0)
        groupBuffIcons.holders = groupBuffIcons.holders or {}
        groupBuffIcons.holders[key] = holder
        if WarlockHudHover then pcall(WarlockHudHover.Attach, holder, key) end
    end
    local armorX = Position(buffOrder, "armor", BUFF_ICON_SIZE)
    if armorX then
    local armorHolder = groupBuffIcons.holders.armor
    local armorIcon = armorHolder:CreateTexture(nil, "ARTWORK")
    armorIcon:SetSize(BUFF_ICON_SIZE, BUFF_ICON_SIZE)
    armorIcon:SetPoint("CENTER", armorHolder, "CENTER")
    armorIcon:SetTexture(C_Spell.GetSpellTexture(
        C_Spell.GetSpellIDForSpellIdentifier("Demon Armor")
        or C_Spell.GetSpellIDForSpellIdentifier("Demon Skin") or 706))
    armorIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
    armorIcon:SetDesaturated(profile.colorActiveBuffs ~= false)
    local armorBorder = MakeBorder(armorHolder, 0, BUFF_ICON_SIZE)
    armorGlow = MakeReminderGlow(armorHolder, 0, armorBorder, BUFF_ICON_SIZE)
    armorGlow.pulseIcon = armorIcon

    local armorIDs = {}
    for _, spellID in ipairs(ARMOR_IDS) do
        armorIDs[spellID] = true
    end
    for _, spellName in ipairs({ "Demon Armor", "Demon Skin" }) do
        local currentArmorID = C_Spell.GetSpellIDForSpellIdentifier(spellName)
        if currentArmorID then
            armorIDs[currentArmorID] = true
            local known = false
            for _, spellID in ipairs(ARMOR_IDS) do
                if spellID == currentArmorID then known = true break end
            end
            if not known then ARMOR_IDS[#ARMOR_IDS + 1] = currentArmorID end
        end
    end
    playerAuras:AddAuraSlot("Demon Armor / Demon Skin", "HELPFUL|PLAYER", {
        candidateFilters = { includeSpellIDs = armorIDs },
        initializeFrame = function(button)
            button:SetSize(BUFF_ICON_SIZE, BUFF_ICON_SIZE)
            button:ClearAllPoints()
            button:SetPoint("CENTER", armorHolder, "CENTER")
            local auraIcon = button:CreateTexture(nil, "ARTWORK")
            auraIcon:SetAllPoints(button)
            auraIcon:SetDesaturated(profile.colorActiveBuffs == false)
            auraIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
            button:SetIcon(auraIcon)
            local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
            cooldown:SetAllPoints(button)
            cooldown:SetDrawBling(false)
            cooldown:SetDrawEdge(false)
            cooldown:SetHideCountdownNumbers(true)
            cooldown:SetReverse(true)
            button:SetDurationCooldown(cooldown)
        end,
    })
    end

    local consumeHolders = {}
    for index, key in ipairs(consumeOrder) do
        local holder = CreateFrame("Frame", nil, consumeState.anchor)
        holder:SetSize(consumeState.size, consumeState.size)
        holder:SetPoint("CENTER", consumeState.anchor, "LEFT",
            (index - 1) * (consumeState.size + ICON_SPACING)
                + consumeState.size / 2, 0)
        consumeHolders[key] = holder
        if WarlockHudHover then pcall(WarlockHudHover.Attach, holder, key) end
    end
    local foodX = Position(consumeOrder, "wellfed", consumeState.size)
    if foodX then
        local foodHolder = consumeHolders.wellfed
        wellFedSlotCreated = true
        local foodIcon = foodHolder:CreateTexture(nil, "ARTWORK")
        foodIcon:SetSize(consumeState.size, consumeState.size)
        foodIcon:SetPoint("CENTER", foodHolder, "CENTER")
        foodIcon:SetTexture(C_Spell.GetSpellTexture(19705) or "Interface\\Icons\\INV_Misc_Food_15")
        foodIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
        foodIcon:SetDesaturated(profile.colorActiveConsumes ~= false)
        local foodBorder = MakeBorder(foodHolder, 0, consumeState.size)
        wellFedGlow = MakeReminderGlow(foodHolder, 0, foodBorder, consumeState.size)
        wellFedGlow.pulseIcon = foodIcon
        consumeAuras:AddAuraSlot("Well Fed", "HELPFUL", {
            candidateFilters = { includeSpellIDs = wellFedIDs },
            initializeFrame = function(button)
                button:SetSize(consumeState.size, consumeState.size)
                button:ClearAllPoints()
                button:SetPoint("CENTER", foodHolder, "CENTER")
                local auraIcon = button:CreateTexture(nil, "ARTWORK")
                auraIcon:SetAllPoints(button)
                auraIcon:SetDesaturated(profile.colorActiveConsumes == false)
                auraIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
                button:SetIcon(auraIcon)
                local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
                cooldown:SetAllPoints(button)
                cooldown:SetDrawBling(false)
                cooldown:SetDrawEdge(false)
                cooldown:SetHideCountdownNumbers(true)
                cooldown:SetReverse(true)
                button:SetDurationCooldown(cooldown)
            end,
        })
    end

    consumeState.glows = {}
    consumeState.slots = {}
    for _, effect in ipairs(consumeState.effects) do
        local holder = consumeHolders[effect.key]
        if holder then
            local icon = holder:CreateTexture(nil, "ARTWORK")
            icon:SetAllPoints(holder)
            icon:SetTexture(C_Item and C_Item.GetItemIconByID
                and C_Item.GetItemIconByID(effect.itemID)
                or C_Spell.GetSpellTexture(next(effect.ids)))
            icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
            icon:SetDesaturated(profile.colorActiveConsumes ~= false)
            local border = MakeBorder(holder, 0, consumeState.size)
            local glow = MakeReminderGlow(holder, 0, border, consumeState.size, true)
            glow.pulseIcon = icon
            consumeState.glows[effect.key] = glow
            consumeState.slots[effect.key] = true
            consumeAuras:AddAuraSlot(effect.label, "HELPFUL|PLAYER", {
                candidateFilters = { includeSpellIDs = effect.ids },
                initializeFrame = function(button)
                    button:SetSize(consumeState.size, consumeState.size)
                    button:ClearAllPoints()
                    button:SetPoint("CENTER", holder, "CENTER")
                    local auraIcon = button:CreateTexture(nil, "ARTWORK")
                    auraIcon:SetAllPoints(button)
                    auraIcon:SetDesaturated(profile.colorActiveConsumes == false)
                    auraIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP,
                        ICON_CROP, 1 - ICON_CROP)
                    button:SetIcon(auraIcon)
                    local cooldown = CreateFrame("Cooldown", nil, button,
                        "CooldownFrameTemplate")
                    cooldown:SetAllPoints(button)
                    cooldown:SetDrawBling(false)
                    cooldown:SetDrawEdge(false)
                    cooldown:SetHideCountdownNumbers(true)
                    cooldown:SetReverse(true)
                    button:SetDurationCooldown(cooldown)
                end,
            })
        end
    end
    local oilHolder = consumeHolders.wizardoil
    consumeState.oilIcon, consumeState.oilTexture = nil, nil
    consumeState.firestoneTexture, consumeState.spellstoneTexture = nil, nil
    consumeState.coating = nil
    consumeState.coatingCooldown, consumeState.coatingExpiresAt = nil, nil
    if oilHolder then
        oilHolder:EnableMouse(true)
        oilHolder:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            local coatingNames = {
                firestone = "Firestone", spellstone = "Spellstone", oil = "Wizard Oil",
            }
            GameTooltip:SetText(coatingNames[consumeState.coating] or "Weapon Buff")
            GameTooltip:AddLine("Tracks Wizard Oil, Firestone, or Spellstone on your weapon.",
                1, 1, 1, true)
            if coatingNames[consumeState.coating] then
                if consumeState.coatingExpiresAt then
                    local seconds = math.max(0, math.floor(
                        consumeState.coatingExpiresAt - GetTime()))
                    local hours = math.floor(seconds / 3600)
                    local minutes = math.floor((seconds % 3600) / 60)
                    local label = hours > 0 and (hours .. "h " .. minutes .. "m")
                        or (minutes .. "m " .. (seconds % 60) .. "s")
                    GameTooltip:AddLine("Remaining: about " .. label,
                        1, 1, 1, true)
                else
                    GameTooltip:AddLine("Remaining time unavailable.",
                        1, 1, 1, true)
                end

            end
            GameTooltip:Show()
        end)
        oilHolder:SetScript("OnLeave", function() GameTooltip:Hide() end)
        local oilIcon = oilHolder:CreateTexture(nil, "ARTWORK")
        oilIcon:SetAllPoints(oilHolder)
        oilIcon:SetTexture(C_Item and C_Item.GetItemIconByID
            and C_Item.GetItemIconByID(20749)
            or "Interface\\Icons\\INV_Potion_104")
        consumeState.oilIcon = oilIcon
        consumeState.oilTexture = oilIcon:GetTexture()
        consumeState.firestoneTexture = 134085
        consumeState.spellstoneTexture = C_Item and C_Item.GetItemIconByID
            and C_Item.GetItemIconByID(5522) or 136121
        oilIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
        oilIcon:SetDesaturated(profile.colorActiveConsumes ~= false)
        local coatingCooldown = CreateFrame("Cooldown", nil, oilHolder,
            "CooldownFrameTemplate")
        coatingCooldown:SetAllPoints(oilHolder)
        coatingCooldown:SetDrawSwipe(true)
        coatingCooldown:SetDrawBling(false)
        coatingCooldown:SetDrawEdge(false)
        coatingCooldown:SetHideCountdownNumbers(true)
        coatingCooldown:SetSwipeColor(0, 0, 0, 0.6)
        coatingCooldown:SetReverse(true)
        coatingCooldown:Hide()
        consumeState.coatingCooldown = coatingCooldown
        local oilBorder = MakeBorder(oilHolder, 0, consumeState.size)
        local oilGlow = MakeReminderGlow(oilHolder, 0, oilBorder,
            consumeState.size, true)
        oilGlow.pulseIcon = oilIcon
        consumeState.glows.wizardoil = oilGlow
    end

    for _, buff in ipairs(BUFFS) do
        local x = Position(buffOrder, buff.key, BUFF_ICON_SIZE)
        if x then
            local holder = groupBuffIcons.holders[buff.key]
            for _, name in ipairs(buff.names) do
                local spellID = C_Spell.GetSpellIDForSpellIdentifier(name)
                if spellID then buffIDs[buff.key][spellID] = true end
            end
            local icon, border, glow
            if not buff.activeOnly then
                icon = holder:CreateTexture(nil, "ARTWORK")
                icon:SetSize(BUFF_ICON_SIZE, BUFF_ICON_SIZE)
                icon:SetPoint("CENTER", holder, "CENTER")
                icon:SetTexture(C_Spell.GetSpellTexture(buff.ids[1])
                    or (buff.key == "salv" and C_Spell.GetSpellTexture(buff.ids[2]))
                    or buff.iconTexture
                    or "Interface\\Icons\\INV_Misc_QuestionMark")
                icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
                icon:SetDesaturated(profile.colorActiveBuffs ~= false)
                border = MakeBorder(holder, 0, BUFF_ICON_SIZE)
                glow = MakeReminderGlow(holder, 0, border, BUFF_ICON_SIZE, true)
                glow.pulseIcon = icon
            elseif buff.key == "soullink" then
                icon = holder:CreateTexture(nil, "ARTWORK")
                icon:SetAllPoints(holder)
                icon:SetTexture(C_Spell.GetSpellTexture(19028)
                    or "Interface\\Icons\\Spell_Shadow_GatherShadows")
                icon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
                icon:SetDesaturated(profile.colorActiveBuffs ~= false)
                border = MakeBorder(holder, 0, BUFF_ICON_SIZE)
                glow = MakeReminderGlow(holder, 0, border, BUFF_ICON_SIZE, true)
                glow.pulseIcon = icon
                groupBuffIcons.soulLinkReminder = { holder = holder, icon = icon,
                    border = border, glow = glow }
                icon:Hide()
                border:Hide()
            end
            groupBuffIcons[#groupBuffIcons + 1] = {
                buff = buff, icon = icon, border = border, glow = glow,
            }
            buffSlotCreated[buff.key] = true
            (buff.key == "soullink" and petAuras or playerAuras):AddAuraSlot(buff.key, "HELPFUL", {
                candidateFilters = { includeSpellIDs = buffIDs[buff.key] },
                initializeFrame = function(button)
                    button:SetSize(BUFF_ICON_SIZE, BUFF_ICON_SIZE)
                    button:ClearAllPoints()
                    button:SetPoint("CENTER", holder, "CENTER")
                    local auraIcon = button:CreateTexture(nil, "ARTWORK")
                    auraIcon:SetAllPoints(button)
                    auraIcon:SetDesaturated(profile.colorActiveBuffs == false)
                    auraIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
                    button:SetIcon(auraIcon)
                    if buff.activeOnly then
                        MakeNativeButtonBorder(button, BUFF_ICON_SIZE)
                    end
                    local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
                    cooldown:SetAllPoints(button)
                    cooldown:SetDrawBling(false)
                    cooldown:SetDrawEdge(false)
                    cooldown:SetHideCountdownNumbers(true)
                    cooldown:SetReverse(true)
                    button:SetDurationCooldown(cooldown)
                end,
            })
        end
    end

    for _, key in ipairs(procOrder) do
        for _, proc in ipairs(PROCS) do
            if proc.key == key then
                local includeSpellIDs = {}
                for _, spellID in ipairs(proc.ids) do includeSpellIDs[spellID] = true end
                local currentID = C_Spell.GetSpellIDForSpellIdentifier(proc.name)
                if currentID then includeSpellIDs[currentID] = true end
                procAuras:AddAuraGroup(proc.key, "HELPFUL", {
                    candidateFilters = { includeSpellIDs = includeSpellIDs },
                    maxFrameCount = 1,
                    layout = { groupSpacing = ICON_SPACING },
                    initializeFrame = function(button)
                        button:SetSize(PROC_ICON_SIZE, PROC_ICON_SIZE)
                        local auraIcon = button:CreateTexture(nil, "ARTWORK")
                        auraIcon:SetAllPoints(button)
                        auraIcon:SetTexCoord(ICON_CROP, 1 - ICON_CROP, ICON_CROP, 1 - ICON_CROP)
                        button:SetIcon(auraIcon)
                        -- WoW Mentor (12-28, user: "ensure they all mean what they mean"): Soul Harvest's
                        -- buff (mana regen) has the very icon of Shadow and Flame's Shadow (+10% Shadow
                        -- damage), inv_elemental_primal_shadow (Wowhead Forever 1242853, 1293816): blue for mana.
                        local manaProc = proc.key == "soulharvest"
                        if WarlockHudHover then pcall(WarlockHudHover.Attach, button, proc.key) end
                        if manaProc then auraIcon:SetVertexColor(0.55, 0.75, 1, 1) end

                        local glow = CreateFrame("Frame", nil, button)
                        glow:SetSize(PROC_ICON_SIZE + 20, PROC_ICON_SIZE + 20)
                        glow:SetPoint("CENTER", button, "CENTER")
                        local glowTexture = glow:CreateTexture(nil, "OVERLAY")
                        glowTexture:SetAllPoints(glow)
                        glowTexture:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
                        glowTexture:SetBlendMode("ADD")
                        if manaProc then glowTexture:SetVertexColor(0.3, 0.6, 1, 1)
                        else glowTexture:SetVertexColor(1, 0.72, 0.12, 1) end
                        local pulse = glow:CreateAnimationGroup()
                        pulse:SetLooping("BOUNCE")
                        local fade = pulse:CreateAnimation("Alpha")
                        fade:SetFromAlpha(0.25)
                        fade:SetToAlpha(1)
                        fade:SetDuration(0.45)
                        pulse:Play()

                        local cooldown = CreateFrame("Cooldown", nil, button, "CooldownFrameTemplate")
                        cooldown:SetAllPoints(button)
                        cooldown:SetDrawBling(false)
                        cooldown:SetDrawEdge(false)
                        cooldown:SetHideCountdownNumbers(false)
                        cooldown:SetReverse(true)
                        button:SetDurationCooldown(cooldown)
                    end,
                })
                break
            end
        end
    end

    playerAuras:SetSize(math.max(1, #buffOrder * BUFF_ICON_SIZE), BUFF_ICON_SIZE)
    playerAuras:SetPoint("CENTER", rowFrames.buffAnchor, "CENTER")
    consumeAuras:SetSize(consumeWidth, consumeState.size)
    consumeAuras:SetPoint("LEFT", consumeState.anchor, "LEFT")
    petAuras:SetSize(math.max(1, #buffOrder * BUFF_ICON_SIZE), BUFF_ICON_SIZE)
    petAuras:SetPoint("CENTER", rowFrames.buffAnchor, "CENTER")
    utilityAuras:SetSize(cooldownWidth, COOLDOWN_ICON_SIZE)
    utilityAuras:SetPoint("CENTER", rowFrames.cooldownAnchor, "CENTER")
    -- Native aura groups resize this container to the active proc count.
    -- Its center stays on the user's saved proc anchor.
    procAuras:SetPoint("CENTER", rowFrames.procAnchor, "CENTER")

    auraContainer:SetUnit("target")
    auraContainer:Show()
    auraContainer:UpdateAllAuras()
    utilityAuras:SetUnit("target")
    utilityAuras:Show()
    utilityAuras:UpdateAllAuras()
    playerAuras:SetUnit("player")
    playerAuras:Show()
    playerAuras:UpdateAllAuras()
    consumeAuras:SetUnit("player")
    consumeAuras:Show()
    consumeAuras:UpdateAllAuras()
    petAuras:SetUnit("pet")
    petAuras:Show()
    petAuras:UpdateAllAuras()
    procAuras:SetUnit("player")
    procAuras:Show()
    procAuras:UpdateAllAuras()
    playerAuraContainer = playerAuras
    consumeState.auraContainer = consumeAuras
    container = auraContainer
    UpdateVisualState()
    UpdateRange()
    UpdateStones()
    UpdateSpellCooldowns()
    WarlockHudRowVisibility.RefreshConflagrate()
    UpdateArmorGlow()
    UpdateWellFedGlow()
    UpdateConsumableGlows()
    UpdateGroupBuffs()
    WarlockHudRowVisibility.Update()
    WarlockHudPositionAssignmentHighlights()
end

local function Rebuild()
    if InCombatLockdown() or
        (C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret()) then
        return false
    end
    ClearRefreshFlashes()
    for _, entry in pairs(flashProbe) do UnregisterStateDriver(entry.living, "visibility") end
    flashProbe, flashBySpellID, flashFamilyByID = {}, {}, {}
    if hudRoot then hudRoot:Hide() end
    hudRoot = nil
    container = nil
    playerAuraContainer = nil
    consumeState.auraContainer = nil
    consumeState.glows, consumeState.slots = {}, nil
    wellFedSlotCreated = false
    buffSlotCreated = {}
    armorGlow = nil
    wellFedGlow = nil
    shardState.button, shardState.countText = nil, nil
    shardState.anchor, shardState.mover = nil, nil
    shardState.icon, shardState.glow = nil, nil
    rowFrames.hudAnchor, rowFrames.editMover, rowFrames.cooldownAnchor, rowFrames.cooldownMover = nil, nil, nil, nil
    soulstoneLabel = nil
    rowFrames.buffAnchor, rowFrames.buffMover = nil, nil
    consumeState.anchor, consumeState.mover = nil, nil
    rowFrames.procAnchor, rowFrames.procMover = nil, nil
    icons, itemIcons, spellCooldownIcons, groupBuffIcons = {}, {}, {}, {}
    WarlockHudRowVisibility.masks = {}
    WarlockHudRowVisibility.containers = {}
    assignmentFlashes = {}
    if not IsAddonEnabled() then
        pendingKnownRebuild = false
        pendingSpecRebuild = false
        pendingDemonRebuild = false
        if WarlockHudRefreshNameplates then WarlockHudRefreshNameplates() end
        return true
    end
    Build()
    if WarlockHudRefreshNameplates then WarlockHudRefreshNameplates() end
    if container then
        pendingKnownRebuild = false
        pendingSpecRebuild = false
        pendingDemonRebuild = false
        return true
    end
    return false
end

local function GetDemoIconTexture(key)
    local function Texture(icon)
        return icon and icon.GetTexture and icon:GetTexture()
    end

    -- Prefer the texture on the real HUD widget. Some icons are selected at
    -- build time (talents and assignments), while weapon coating can change
    -- its texture without rebuilding the HUD.
    if key == "wizardoil" then
        return Texture(consumeState.oilIcon)
    elseif key == "wellfed" then
        return Texture(wellFedGlow and wellFedGlow.pulseIcon)
    elseif key == "armor" then
        return Texture(armorGlow and armorGlow.pulseIcon)
    elseif key == "soulshards" then
        return Texture(shardState.icon)
    elseif key == "conflagrate" or key == "demon" then
        local entry = groupBuffIcons[key == "demon" and "demonReminder" or key]
        return Texture(entry and entry.icon)
    end

    for _, entry in ipairs(icons) do
        if entry.key == key then return Texture(entry.icon) end
    end
    for _, entry in ipairs(itemIcons) do
        local itemKey = entry.stone and entry.stone.name == "Healthstone"
            and "healthstone" or entry.stone and "soulstone"
        if itemKey == key then return Texture(entry.icon) end
    end
    for _, entry in ipairs(groupBuffIcons) do
        if entry.buff and entry.buff.key == key and entry.icon then
            return Texture(entry.icon)
        end
    end
    local consumeGlow = consumeState.glows and consumeState.glows[key]
    if consumeGlow then return Texture(consumeGlow.pulseIcon) end
end

function WarlockHudRefreshAssignmentIcons()
    if not profile then return end
    for _, entry in ipairs(icons) do
        if entry.key == "bane" or entry.key == "curse" then
            local preview = WarlockHudAssignmentSpell
                and WarlockHudAssignmentSpell(entry.key)
                or GetDotDefaultSpell(entry.key) or entry.spell
            entry.rangeSpell = preview
            local id = C_Spell and C_Spell.GetSpellIDForSpellIdentifier
                and C_Spell.GetSpellIDForSpellIdentifier(preview.name)
                or preview.ids[1]
            local texture = CastSpellTexture(preview, id)
            if texture then entry.icon:SetTexture(texture) end
        end
    end
    UpdateRange()
    WarlockHudPositionAssignmentHighlights()
end

function WarlockHudFlashAssignmentSlot(key, show)
    if key == "curse" or key == "bane" then
        activeAssignmentWarnings[key] = show and true or nil
    elseif not show then
        activeAssignmentWarnings.curse = nil
        activeAssignmentWarnings.bane = nil
    end
    WarlockHudPositionAssignmentHighlights()
end

local function UpdateSpecProfile()
    if not WarlockHudDB or not WarlockHudDB.autoSpecProfiles then return end
    local previous = WarlockHudDB.activeProfile
    InitializeProfiles()
    if WarlockHudDB.activeProfile ~= previous then
        if Rebuild() then
            pendingSpecRebuild = false
        else
            pendingSpecRebuild = true
        end
        return true
    end
end

events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED")
events:RegisterEvent("SPELLS_CHANGED")
events:RegisterEvent("PLAYER_TALENT_UPDATE")
events:RegisterEvent("PLAYER_REGEN_ENABLED")
events:RegisterEvent("PLAYER_REGEN_DISABLED")
events:RegisterUnitEvent("UNIT_SPELLCAST_SENT", "player")
events:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
events:RegisterEvent("PLAYER_TARGET_CHANGED")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("BAG_UPDATE_COOLDOWN")
events:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
events:RegisterUnitEvent("UNIT_INVENTORY_CHANGED", "player")
events:RegisterEvent("SPELL_UPDATE_COOLDOWN")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")
events:RegisterUnitEvent("UNIT_AURA", "player", "pet")
events:RegisterUnitEvent("UNIT_PET", "player")
events:RegisterUnitEvent("UNIT_HEALTH", "pet")
local function RefreshFullVisualState()
    UpdateVisualState()
    UpdateArmorGlow()
    UpdateWellFedGlow()
    UpdateConsumableGlows()
    UpdateGroupBuffs()
    UpdateRowVisibility()
end

local sentExpiryCast, sentExpiryTarget
local mtdCastStatus = "no tracked cast observed"
-- If the sent event omits its destination, only use the selected mob when
-- neither alternate targeting token could identify a different unit.
local function SoleFlashTarget(guid)
    if not guid then return nil end
    for _, token in ipairs({ "focus", "mouseover" }) do
        local exists = UnitExists(token)
        if issecretvalue and issecretvalue(exists) then return nil end
        if exists then
            local same = UnitIsUnit(token, "target")
            if (issecretvalue and issecretvalue(same)) or not same then return nil end
        end
    end
    return guid
end
events:SetScript("OnEvent", function(_, event, unit, castGUID, spellID, sentSpellID)
    if event == "UNIT_SPELLCAST_SENT" then
        -- SENT supplies target name, cast GUID, spell ID in that order.
        if not profile or not profile.multiDotExpiryWarnings
            or (issecretvalue and issecretvalue(sentSpellID))
            or (not flashBySpellID[sentSpellID] and not flashFamilyByID[sentSpellID]) then return end
        sentExpiryCast, sentExpiryTarget = nil, nil
        if issecretvalue and (issecretvalue(castGUID) or issecretvalue(spellID)) then return end
        if type(castGUID) ~= "string" or castGUID == "" or type(spellID) ~= "string" then return end
        local destination
        for _, token in ipairs({ "target", "focus", "mouseover" }) do
            local exists = UnitExists(token)
            if issecretvalue and issecretvalue(exists) then return end
            if exists then
                local name = UnitName(token)
                if issecretvalue and issecretvalue(name) then return end
                if name == castGUID then
                    local guid = UnitGUID(token)
                    if (issecretvalue and issecretvalue(guid)) or type(guid) ~= "string"
                        or (destination and destination ~= guid) then return end
                    destination = guid
                end
            end
        end
        sentExpiryCast, sentExpiryTarget = spellID, destination
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        if issecretvalue and issecretvalue(spellID) then return end
        local entry = flashBySpellID[spellID]
        local family = flashFamilyByID[spellID]
        if not entry and not family then return end
        local now, guid = GetTime(), FlashTargetGUID()
        if profile.multiDotExpiryWarnings and WarlockHudMultiTarget then
            local destination
            if sentExpiryTarget and (not issecretvalue or not issecretvalue(castGUID))
                and castGUID == sentExpiryCast then
                destination = sentExpiryTarget
                mtdCastStatus = "matched sent destination"
            elseif not sentExpiryCast then
                destination = SoleFlashTarget(guid)
                mtdCastStatus = destination and "estimated from selected target" or "no unambiguous readable target"
            else
                mtdCastStatus = "sent destination or cast ID did not match"
            end
            sentExpiryCast, sentExpiryTarget = nil, nil
            if destination then
                WarlockHudMultiTarget.RecordExpiry(destination, MAIN_KEYS[family or entry.family],
                    entry and entry.name, entry and (now + entry.duration))
            end
        end
        if family then
            for _, other in pairs(flashProbe) do
                if other.family == family and other ~= entry then
                    if guid then other.expiresByGUID[guid] = nil end
                    ScheduleRefreshFlash(other, nil, now)
                end
            end
        end
        if entry then
            if entry == flashProbe["Bane of Havoc"] then entry.expiresByGUID = {} end
            local expires = now + entry.duration
            for key, deadline in pairs(entry.expiresByGUID) do
                if deadline + RECAST_FLASH_SECONDS <= now then entry.expiresByGUID[key] = nil end
            end
            if guid then entry.expiresByGUID[guid] = expires end
            entry.status = guid and "cast saved for selected target GUID" or "cast timed, GUID unavailable"
            ScheduleRefreshFlash(entry, expires, now)
        end
        return
    elseif event == "PLAYER_TARGET_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
        local guid, now = FlashTargetGUID(), GetTime()
        for _, entry in pairs(flashProbe) do
            if event == "PLAYER_ENTERING_WORLD" then entry.expiresByGUID = {} end
            local expires = guid and entry.expiresByGUID[guid]
            entry.status = not guid and "target GUID unavailable" or "no current estimate"
            if expires and expires > now then entry.status = "restored by target GUID" end
            ScheduleRefreshFlash(entry, expires, now)
        end
    end
    -- Roster and aura events can arrive before PLAYER_LOGIN. Initialize the
    -- profile on the first event so those events cannot block HUD startup.
    if event == "PLAYER_LOGIN" or not profile then InitializeProfiles() end
    if not IsAddonEnabled() then return end
    if event == "ACTIVE_TALENT_GROUP_CHANGED" then
        if not UpdateSpecProfile() then
            if not Rebuild() then pendingKnownRebuild = true end
        end
        return
    end
    if event == "SPELLS_CHANGED" or event == "PLAYER_TALENT_UPDATE" then
        if not Rebuild() then pendingKnownRebuild = true end
        return
    end
    if event == "PLAYER_LOGIN" or event == "PLAYER_REGEN_ENABLED" then
        if pendingSpecRebuild or pendingKnownRebuild then
            if not Rebuild() then Build() end
        else
            Build()
        end
        -- Login can happen while native auras are still protected. Retry the
        -- guarded build when they become available instead of leaving an
        -- initialized addon with no HUD until another rebuild event occurs.
        if not container and (InCombatLockdown()
            or (C_Secrets and C_Secrets.ShouldAurasBeSecret
                and C_Secrets.ShouldAurasBeSecret())) then
            pendingKnownRebuild = true
        end
        RefreshFullVisualState()
        if event == "PLAYER_LOGIN" then
            local version = C_AddOns and C_AddOns.GetAddOnMetadata
                and C_AddOns.GetAddOnMetadata("Warlock_Hud", "Version") or "unknown"
            Report("v" .. version .. " loaded. Tracks Warlock spells, cooldowns, and buffs. Type /whub for settings.")
        end
    elseif event == "PLAYER_REGEN_DISABLED" then
        RefreshFullVisualState()
    elseif event == "BAG_UPDATE_DELAYED" or event == "BAG_UPDATE_COOLDOWN" then
        UpdateStones()
        UpdateShardCount()
        UpdateConsumableGlows()
    elseif event == "PLAYER_EQUIPMENT_CHANGED" then
        UpdateShardCount()
        UpdateConsumableGlows()
    elseif event == "UNIT_INVENTORY_CHANGED" then
        UpdateConsumableGlows()
    elseif event == "SPELL_UPDATE_COOLDOWN" then
        UpdateSpellCooldowns()
    elseif event == "UNIT_AURA" then
        UpdateArmorGlow()
        LearnWellFed()
        LearnConsumables()
        LearnBuffs()
        if playerAuraContainer then playerAuraContainer:UpdateAllAuras() end
        if WarlockHudRowVisibility.containers.pet then
            WarlockHudRowVisibility.containers.pet:UpdateAllAuras()
        end
        if WarlockHudRowVisibility.containers.procs then
            WarlockHudRowVisibility.containers.procs:UpdateAllAuras()
        end
        UpdateWellFedGlow()
        UpdateConsumableGlows()
        UpdateGroupBuffs()
        UpdateRowVisibility()
    elseif event == "UNIT_PET" or event == "UNIT_HEALTH" then
        if event == "UNIT_PET" and WarlockHudRowVisibility.containers.pet then
            WarlockHudRowVisibility.containers.pet:UpdateAllAuras()
        end
        UpdateGroupBuffs()
        if event == "UNIT_PET" then
            if not Rebuild() then pendingKnownRebuild = true end
        else
            UpdateRowVisibility()
        end
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD"
        or event == "ZONE_CHANGED_NEW_AREA" then
        if event == "PLAYER_ENTERING_WORLD" then UpdateSpecProfile() end
        UpdateGroupBuffs()
    elseif event == "PLAYER_TARGET_CHANGED" and container then
        -- Target swaps are not aura changes on the previous target.
        container:UpdateAllAuras()
        WarlockHudRowVisibility.RefreshConflagrate()
        if WarlockHudRowVisibility.containers.utility then
            WarlockHudRowVisibility.containers.utility:UpdateAllAuras()
        end
        UpdateVisualState()
        UpdateRange()
    end
end)

local rangeElapsed = 0
events:SetScript("OnUpdate", function(_, elapsed)
    if not IsAddonEnabled() then return end
    rangeElapsed = rangeElapsed + elapsed
    if rangeElapsed >= 0.2 then
        rangeElapsed = 0
        if pendingSpecRebuild or pendingKnownRebuild or pendingDemonRebuild then Rebuild() end
        if container then
            if soulstoneLabel then
                local status = WarlockHudSoulstoneText and WarlockHudSoulstoneText()
                soulstoneLabel:SetText(status or "")
            end
            WarlockHudRowVisibility.RefreshConflagrate()
            UpdateVisualState()
            UpdateRange()
            UpdateStones()
            UpdateSpellCooldowns()
            if rowFrames.editMover then
                local inEditMode = EditModeManagerFrame and EditModeManagerFrame:IsShown()
                if inEditMode then
                    rowFrames.editMover:Show()
                    rowFrames.cooldownMover:Show()
                    rowFrames.buffMover:Show()
                    consumeState.mover:Show()
                    rowFrames.procMover:Show()
                    if shardState.mover then shardState.mover:Show() end
                else
                    rowFrames.editMover:Hide()
                    rowFrames.cooldownMover:Hide()
                    rowFrames.buffMover:Hide()
                    consumeState.mover:Hide()
                    rowFrames.procMover:Hide()
                    if shardState.mover then shardState.mover:Hide() end
                end
            end
            UpdateRowVisibility()
        end
    end
end)

SLASH_WARLOCKHUD1 = "/whud"
SLASH_WARLOCKHUD2 = "/whub"
local function DebugState()
    local db = WarlockHudDB
    local output = WarlockHudTraceHUD or Report
    if not C_Item or not C_Item.GetWeaponEnchantInfo then
        output("Weapon enchant probe: API unavailable.")
    else
        local ok, enchants = pcall(C_Item.GetWeaponEnchantInfo, 0)
        if not ok or (issecretvalue and issecretvalue(enchants))
            or type(enchants) ~= "table" then
            output("Weapon enchant probe: unavailable or restricted.")
        else
            local found = false
            for index, enchant in ipairs(enchants) do
                if issecretvalue and issecretvalue(enchant) then
                    output("Weapon enchant probe: entry " .. index .. " restricted.")
                elseif type(enchant) == "table" then
                    local present, enchantType, id, timeLeft = enchant.hasEnchant,
                        enchant.enchantType, enchant.enchantID, enchant.timeLeft
                    if issecretvalue and issecretvalue(present) then
                        output("Weapon enchant probe: entry " .. index .. " restricted.")
                    elseif present then
                        local function Field(value)
                            if issecretvalue and issecretvalue(value) then
                                return "restricted"
                            end
                            return type(value) == "number" and tostring(value)
                                or "unavailable"
                        end
                        output("Weapon enchant probe: entry " .. index
                            .. " type=" .. Field(enchantType)
                            .. " ID=" .. Field(id)
                            .. " timeLeft=" .. Field(timeLeft)
                            .. " combat=" .. tostring(InCombatLockdown()))
                        found = true
                    end
                end
            end
            if not found then output("Weapon enchant probe: no readable active enchant.") end
        end
    end
    if WarlockHudMultiTarget and WarlockHudMultiTarget.Debug then
        WarlockHudMultiTarget.Debug()
    end
    local auraSecret = C_Secrets and C_Secrets.ShouldAurasBeSecret
        and C_Secrets.ShouldAurasBeSecret()
    output("HUD: " .. (container and "built" or "not built")
        .. "; enabled: " .. tostring(IsAddonEnabled())
        .. "; pending rebuild: " .. tostring(pendingKnownRebuild
            or pendingSpecRebuild or pendingDemonRebuild)
        .. "; combat: " .. tostring(InCombatLockdown())
        .. "; secret auras: " .. tostring(auraSecret))
    output("Profile: " .. tostring(db and db.activeProfile or "unavailable")
        .. "; spec switching: " .. (db and db.autoSpecProfiles and "on" or "off"))
    if profile then
        for _, row in ipairs({
            { "Target DoTs", profile.mainOrder },
            { "Utility", profile.cooldownOrder },
            { "Buffs", profile.buffOrder },
            { "Consumes", profile.consumeOrder },
            { "Procs", profile.procOrder },
        }) do
            local enabled = {}
            for _, key in ipairs(row[2]) do
                if Enabled(key) then enabled[#enabled + 1] = key end
            end
            output(row[1] .. ": " .. (#enabled > 0 and table.concat(enabled, ", ") or "none"))
        end
        local consumeStates, consumeSlots = {}, {}
        for _, key in ipairs(consumeState.keys) do
            consumeStates[#consumeStates + 1] = key .. "="
                .. (Enabled(key) and "on" or "off") .. "/remind-"
                .. (profile.consumeReminders[key] == true and "on" or "off")
            local glow = key == "wellfed" and wellFedGlow
                or consumeState.glows and consumeState.glows[key]
            local slotBuilt = key == "wellfed" and wellFedSlotCreated or glow ~= nil
            local glowShown = glow and glow.IsShown and glow:IsShown()
            consumeSlots[#consumeSlots + 1] = key .. "="
                .. (slotBuilt and "built" or "absent") .. "/glow-"
                .. (glowShown and "shown" or "hidden")
        end
        output("Consumes config: row="
            .. (profile.consumesEnabled ~= false and "on" or "off")
            .. "; " .. table.concat(consumeStates, ", "))
        output("Consumes slots: " .. table.concat(consumeSlots, ", "))
        local sacrificeStates = {}
        for _, key in ipairs(SACRIFICE_KEYS) do
            local buff = SACRIFICE_BUFFS[key]
            local ids = {}
            for _, spellID in ipairs(buff.ids) do
                ids[#ids + 1] = tostring(spellID)
            end
            local state = ReadDemonologyBuff(buff)
            local active = state == true and "active"
                or state == false and "inactive" or "unknown"
            local holder = groupBuffIcons.holders
                and groupBuffIcons.holders[key]
            sacrificeStates[#sacrificeStates + 1] = key .. "="
                .. (Enabled(key) and "on" or "off") .. "/"
                .. active .. "/slot-"
                .. (buffSlotCreated[key] and "built" or "absent")
                .. "/holder-" .. (holder and "built" or "absent")
                .. "/IDs-" .. table.concat(ids, ",")
        end
        output("Demonic Sacrifice: " .. table.concat(sacrificeStates, "; "))
    end
    output("Trackers: target " .. (container and "ready" or "not initialized")
        .. ", player " .. (playerAuraContainer and "ready" or "not initialized")
        .. "; rebuild pending: " .. ((pendingSpecRebuild or pendingKnownRebuild) and "yes" or "no"))
    if InCombatLockdown() then
        output("Target/range: unavailable during combat.")
    else
        local ok, attackable = pcall(function()
            return UnitExists("target") and not UnitIsDeadOrGhost("target")
                and UnitCanAttack("player", "target")
        end)
        if not ok or (issecretvalue and issecretvalue(attackable)) then
            output("Target/range: unavailable.")
        elseif not attackable then
            output("Target/range: no attackable target.")
        else
            local spell = icons[1] and icons[1].rangeSpell
            local rangeOK, inRange
            if spell and C_Spell and C_Spell.IsSpellInRange then
                rangeOK, inRange = pcall(C_Spell.IsSpellInRange, spell.name, "target")
            end
            local range = "unavailable"
            if rangeOK and (not issecretvalue or not issecretvalue(inRange)) then
                if inRange == true then range = "in range"
                elseif inRange == false then range = "out of range" end
            end
            output("Target: attackable; " .. (spell and spell.name or "spell")
                .. " range: " .. range)
        end
    end
    for _, spell in ipairs(SPELLS) do
        if Enabled(spell.name) then
            output("Tracked " .. spell.name .. " IDs: " .. table.concat(spell.ids, ", "))
        end
    end
end
SlashCmdList.WARLOCKHUD = function(message)
    local readyFixture = type(message) == "string"
        and message:match("^readytest%s*(%S*)$")
    if (message == "rctest" or readyFixture ~= nil) and WarlockHudReadyCheck then
        WarlockHudReadyCheck.StartTest(readyFixture ~= "" and readyFixture or nil)
        return
    end
    if message == "petbuffs" then
        WarlockHudDebug.TracePetBuffs(Report)
        return
    end
    if message == "announceassignments" and WarlockHudAnnounceAssignments then
        WarlockHudAnnounceAssignments()
        return
    end
    if message == "assignments" and WarlockHudOpenAssignments then
        WarlockHudOpenAssignments()
        return
    end
    if message == "assignprobe" and WarlockHudAssignmentProbe then
        WarlockHudAssignmentProbe("show")
        return
    end
    if message == "assignprobe send" and WarlockHudAssignmentProbe then
        WarlockHudAssignmentProbe("send")
        return
    end
    if message == "assignprobe off" and WarlockHudAssignmentProbe then
        WarlockHudAssignmentProbe("off")
        return
    end
    if message == "summonqueue demo" and WarlockHudOpenSummonQueueDemo then
        WarlockHudOpenSummonQueueDemo()
        return
    end
    if (message == "summonqueue" or message == "summons")
        and WarlockHudOpenSummonQueue then
        WarlockHudOpenSummonQueue()
        return
    end
    if message == "summonqueue report" and WarlockHudSummonQueueReport then
        WarlockHudSummonQueueReport()
        return
    end
    if message == "stones" and WarlockHudShowStones then
        WarlockHudShowStones()
        return
    end
    if message == "mtdflash" and WarlockHudMultiTarget then
        local output = WarlockHudTraceHUD or Report
        output("MTD expiry cast: " .. mtdCastStatus)
        output(WarlockHudMultiTarget.ExpiryReport())
        if WarlockHudOpenDebugTrace then WarlockHudOpenDebugTrace() end
        return
    end
    if message == "dotflash" then
        local output = WarlockHudTraceHUD or Report
        local version, build = GetBuildInfo()
        output("DoT flash probe / client " .. tostring(version) .. " build " .. tostring(build))
        for _, name in ipairs({ "Corruption", "Immolate" }) do
            output(name .. ": " .. (flashProbe[name] and flashProbe[name].status or "slot not initialized"))
        end
        if WarlockHudOpenDebugTrace then WarlockHudOpenDebugTrace() end
        return
    end
    if message == "trace" and WarlockHudOpenDebugTrace then
        WarlockHudOpenDebugTrace()
        return
    end
    if message == "targets" and WarlockHudMultiTarget
        and WarlockHudMultiTarget.PrintTargets then
        WarlockHudMultiTarget.PrintTargets()
        return
    end
    if message == "mtd" and WarlockHudMultiTarget
        and WarlockHudMultiTarget.Toggle then
        WarlockHudMultiTarget.Toggle()
        return
    end
    if message == "dotdebug" and WarlockHudMultiTarget
        and WarlockHudMultiTarget.ToggleDamageDebug then
        WarlockHudMultiTarget.ToggleDamageDebug()
        return
    end
    if message == "dotsnapshot" and WarlockHudMultiTarget
        and WarlockHudMultiTarget.DamageSnapshot then
        WarlockHudMultiTarget.DamageSnapshot()
        return
    end
    if message == "mtddebug" and WarlockHudMultiTarget
        and WarlockHudMultiTarget.PrintDebug then
        WarlockHudMultiTarget.PrintDebug()
        return
    end
    if (message == "unitprobe" or message == "unitprobe off")
        and WarlockHudMultiTarget and WarlockHudMultiTarget.Probe then
        WarlockHudMultiTarget.Probe(message == "unitprobe off" and "off" or "on")
        return
    end
    if message == "tradedebug" and WarlockHudToggleTradeDebug then
        WarlockHudToggleTradeDebug()
        return
    end
    if message == "soulstonedebug" and WarlockHudToggleSoulstoneDebug then
        WarlockHudToggleSoulstoneDebug()
        return
    end
    if message == "grimdebug" and WarlockHudToggleGrimoireDebug then
        WarlockHudToggleGrimoireDebug()
        return
    end
    if message == "debug" then
        if WarlockHudOpenDebugTrace then WarlockHudOpenDebugTrace() end
        DebugState()
        return
    end
    if WarlockHudOpenSettings and WarlockHudOpenSettings() then
        return
    end
    Build()
    Report("Settings are unavailable; target tracker: "
        .. (container and "ready" or "not initialized"))
end

WarlockHudAPI = {
    RefreshDotFlash = function()
        if WarlockHudMultiTarget then WarlockHudMultiTarget.SyncExpiry() end
        local now = GetTime()
        for _, entry in pairs(flashProbe) do
            ScheduleRefreshFlash(entry, entry.currentExpiry, now)
        end
    end,
    Stones = STONES,
    FeatureSpellLearned = FeatureSpellLearned,
    IsAddonEnabled = IsAddonEnabled,
    SetAddonEnabled = SetAddonEnabled,
    InitializeProfiles = InitializeProfiles,
    ActiveTalentGroup = ActiveTalentGroup,
    MainKeys = MAIN_KEYS,
    GetMultiTargetEffectOrder = function()
        if not profile then return {} end
        local order = {}
        for _, row in ipairs({ profile.mainOrder, profile.cooldownOrder }) do
            for _, key in ipairs(VisibleOrder(row)) do
                if MAIN_KEY_SET[key] then order[#order + 1] = key end
            end
        end
        return order
    end,
    CooldownKeys = COOLDOWN_KEYS,
    GetWeaponCoatingStatus = ReadWeaponCoating,
    GetWeaponCoating = ReadWeaponCoating,
    ObserveReadyCheckEffect = ObserveReadyCheckEffect,
    ObserveReadyCheckGroupBuff = function(key)
        return ObserveReadyCheckEffect(key)
    end,
    ReadyCheckGroupProvider = ReadyCheckGroupProvider,
    KnowsDemonicSacrificeTalent = KnowsDemonicSacrificeTalent,
    WarlockCooldowns = WarlockHudPlayerEffects.WarlockCooldowns,
    PetCooldowns = WarlockHudPlayerEffects.PetCooldowns,
    PetSpellID = PetSpellID,
    BuffKeys = BUFF_KEYS,
    ConsumeKeys = consumeState.keys,
    Buffs = BUFFS,
    ProcKeys = PROC_KEYS,
    Procs = PROCS,
    Spells = SPELLS,
    DotDefaultSlots = DOT_DEFAULT_SLOTS,
    GetDotDefaultSpell = GetDotDefaultSpell,
    DefaultSummonKeywords = DEFAULT_SUMMON_KEYWORDS,
    NormalizeSummonKeywords = NormalizeSummonKeywords,
    Racials = RACIALS,
    GetProfile = function() return profile end,
    GetDemoAnchors = function()
        if not container or not hudRoot then return nil end
        return {
            root = hudRoot,
            main = rowFrames.hudAnchor,
            utility = rowFrames.cooldownAnchor,
            buffs = rowFrames.buffAnchor,
            consumes = consumeState.anchor,
            procs = rowFrames.procAnchor,
            shards = shardState.anchor,
        }
    end,
    GetDemoIconTexture = GetDemoIconTexture,
    GetDB = function() return WarlockHudDB end,
    NormalizeProfile = NormalizeProfile,
    GetSoulShardCount = GetSoulShardCount,
    RefreshShardWarning = UpdateShardCount,
    RefreshConsumableGlows = function()
        UpdateWellFedGlow()
        UpdateConsumableGlows()
    end,
    RefreshRowVisibility = UpdateRowVisibility,
    RefreshCooldownVisibility = function()
        UpdateStones()
        UpdateSpellCooldowns()
    end,
    Rebuild = Rebuild,
}
