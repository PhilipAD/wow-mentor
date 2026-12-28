-- WoW Mentor (12-28, user: "hover over the icons and it tell me what they are in case I forget").
-- Every HUD icon gets a tooltip: what it is, and what its colors mean. The hover areas only see the
-- mouse moving over them; clicks go through to the world as before (Frame:SetMouseClickEnabled).
WarlockHudHover = {}
local H = WarlockHudHover

local ROW = {
    main = "Grey: not on your target. Coloured with a timer: ticking. Faded: no target you can attack. Red: target out of range.",
    cd = "Shows the cooldown when it is used. Hidden until learned.",
    buff = "Grey: you have it. Pulsing red: missing, put it back on.",
    consume = "Grey with a timer: active. Pulsing red: missing.",
    proc = "Shows only while active, with a glow and its time left.",
}

-- key = { title, what it does / what to do, row legend }
local T = {
    corruption = { "Corruption", "Your Shadow damage-over-time on the target.", "main" },
    immolate = { "Immolate", "Your Fire damage-over-time on the target.", "main" },
    bane = { "Bane slot", "Curse of Agony / Doom style banes: the one ticking on your target.", "main" },
    curse = { "Curse slot", "The curse you have on the target (Agony, Weakness, Tongues, Exhaustion...).", "main" },
    drain = { "Drain slot", "Drain Life / Drain Soul / Drain Mana while you channel it on the target.", "main" },
    siphonlife = { "Siphon Life", "Your Siphon Life on the target (talent).", "main" },
    demonicbrand = { "Demonic Brand", "Demonic Brand on the target (talent).", "main" },
    improvedshadowbolt = { "Shadow Vulnerability", "Improved Shadow Bolt's +Shadow damage taken on the target (talent).", "main" },
    fear = { "Fear", "Fear on your target: lit while it is feared.", "main" },
    banish = { "Banish", "Banish on your target (demons and elementals).", "main" },
    healthstone = { "Healthstone", "Your Healthstone: use it to heal. Shows its cooldown.", "cd" },
    soulstone = { "Soulstone", "Your Soulstone: put it on yourself (or a healer) to come back after dying.", "cd" },
    conflagrate = { "Conflagrate", "Burst Fire hit on a target with your Immolate. Pulses when Immolate is on the target.", "cd" },
    deathcoil = { "Death Coil", "Horror (3 s, they run) plus a heal. Your best answer to a melee on you.", "cd" },
    shadowward = { "Shadow Ward", "Absorbs Shadow damage: use it against other warlocks and shadow priests.", "cd" },
    soulfire = { "Soul Fire", "Big Fire nuke (costs a shard).", "cd" },
    feldomination = { "Fel Domination", "Your next demon summon is near-instant (talent).", "cd" },
    torment = { "Torment (Voidwalker)", "Voidwalker taunt.", "cd" },
    suffering = { "Suffering (Voidwalker)", "Voidwalker area taunt.", "cd" },
    phaseshift = { "Phase Shift (Imp)", "Imp can't be attacked (and stops attacking).", "cd" },
    lashofpain = { "Lash of Pain (Succubus)", "Succubus Shadow hit.", "cd" },
    soothingkiss = { "Soothing Kiss (Succubus)", "Lowers the target's damage.", "cd" },
    devourmagic = { "Devour Magic (Felhunter)", "Removes a magic effect: purge enemy buffs or cleanse yours.", "cd" },
    spelllock = { "Spell Lock (Felhunter)", "Interrupts a cast and silences: save it for heals and big casts.", "cd" },
    racial1 = { "Racial ability", "Your race's ability and its cooldown.", "cd" },
    racial2 = { "Racial ability", "Your race's second ability and its cooldown.", "cd" },
    demon = { "No demon out", "Flashing red: no demon is summoned and no Demonic Sacrifice buff is on you. Summon your pet to clear it (Sense Demons won't).", nil },
    armor = { "Demon Armor / Demon Skin", "Your armor buff: armor and health regen.", "buff" },
    fort = { "Fortitude", "Priest Stamina buff.", "buff" },
    motw = { "Mark of the Wild", "Druid stats buff.", "buff" },
    int = { "Arcane Intellect", "Mage Intellect buff.", "buff" },
    spirit = { "Divine Spirit", "Priest Spirit buff.", "buff" },
    kings = { "Blessing of Kings", "Paladin +stats buff.", "buff" },
    salv = { "Blessing of Salvation", "Paladin less-threat buff.", "buff" },
    thorns = { "Thorns", "Druid Thorns: red when a Druid in your group could give it.", "buff" },
    burningshadow = { "Burning Shadow", "Demonic Sacrifice of your Imp: more Shadow damage.", "buff" },
    felstamina = { "Fel Stamina", "Demonic Sacrifice of your Voidwalker: health over time.", "buff" },
    touchoffire = { "Touch of Fire", "Demonic Sacrifice of your Succubus: more Fire damage.", "buff" },
    felenergy = { "Fel Energy", "Demonic Sacrifice of your Felhunter: mana over time.", "buff" },
    soullink = { "Soul Link", "Shares damage with your demon (talent). Red: your demon is out but Soul Link is off.", "buff" },
    breath = { "Unending Breath", "Breathe underwater. Shown only while active.", "buff" },
    wellfed = { "Well Fed", "Food buff.", "consume" },
    flask = { "Flask of Supreme Power", "Spell damage flask.", "consume" },
    spelldamage = { "Arcane Elixir", "Spell damage elixir (Lesser, normal or Greater Arcane Elixir).", "consume" },
    shadow = { "Elixir of Shadow Power", "Shadow damage elixir.", "consume" },
    fire = { "Firepower elixir", "Fire damage elixir.", "consume" },
    manaregen = { "Mageblood", "Mana regeneration elixir.", "consume" },
    owl = { "Elixir of the Owl", "Intellect and spell crit elixir.", "consume" },
    wickedregen = { "Elixir of Wicked Regeneration", "Health and mana regeneration elixir.", "consume" },
    greaterfortitude = { "Elixir of Greater Fortitude", "Maximum health elixir.", "consume" },
    phalanx = { "Elixir of the Phalanx", "Health and armor elixir.", "consume" },
    whale = { "Elixir of the Whale", "Spirit and crit elixir.", "consume" },
    powerinfusion = { "Power Infusion", "A priest's damage buff on you.", "proc" },
    nightfall = { "Nightfall (Shadow Trance)", "Your next Shadow Bolt is instant: cast it now.", "proc" },
    decimation = { "Decimation", "Soul Fire is 40% faster and free.", "proc" },
    soulharvest = { "Soul Harvest", "Blue: mana regen +100%, also while casting (after a Drain Soul kill).", "proc" },
    shadowandflame_shadow = { "Shadow and Flame: Shadow", "+10% Shadow damage for 20 s (after Conflagrate).", "proc" },
    shadowandflame_flame = { "Shadow and Flame: Flame", "+10% Fire damage for 20 s (after Shadowburn).", "proc" },
}
H.TEXT = T

local function Show(frame)
    local e = T[frame.hoverKey]
    if not (e and GameTooltip) then return end
    GameTooltip:SetOwner(frame, "ANCHOR_RIGHT")
    local title = e[1]
    if (frame.hoverKey == "racial1" or frame.hoverKey == "racial2") and frame.hoverSpell and C_Spell and C_Spell.GetSpellName then
        local ok, name = pcall(C_Spell.GetSpellName, frame.hoverSpell)
        if ok and type(name) == "string" then title = name end
    end
    GameTooltip:SetText(title, 1, 0.82, 0)
    GameTooltip:AddLine(e[2], 1, 1, 1, true)
    if e[3] and ROW[e[3]] then GameTooltip:AddLine(ROW[e[3]], 0.6, 0.6, 0.6, true) end
    GameTooltip:Show()
end

-- Hover on `frame` for `key`; clicks pass through where the client allows it.
function H.Attach(frame, key, spellID)
    if not (frame and T[key]) then return end
    frame.hoverKey, frame.hoverSpell = key, spellID
    if frame.hoverOn then return end
    frame.hoverOn = true
    local ok = pcall(function()
        frame:SetMouseMotionEnabled(true)
        frame:SetMouseClickEnabled(false)
    end)
    if not ok then pcall(frame.EnableMouse, frame, true) end
    frame:HookScript("OnEnter", Show)
    frame:HookScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
end

-- A hover area of `size` centered at `x` on `anchor` (the HUD's icon rows), one per anchor and key.
local spots = setmetatable({}, { __mode = "k" })
function H.Spot(anchor, x, size, key, spellID)
    if not (anchor and x and T[key]) then return end
    if InCombatLockdown and InCombatLockdown() then return end
    spots[anchor] = spots[anchor] or {}
    local f = spots[anchor][key]
    if not f then
        f = CreateFrame("Frame", nil, anchor)
        spots[anchor][key] = f
    end
    f:SetSize(size, size)
    f:ClearAllPoints()
    f:SetPoint("CENTER", anchor, "CENTER", x, 0)
    f:SetFrameLevel((anchor:GetFrameLevel() or 1) + 8)
    f:Show()
    H.Attach(f, key, spellID)
end

-- Before a rebuild: hide every hover area (the rebuild shows the ones still placed).
function H.Reset()
    for _, byKey in pairs(spots) do
        for _, f in pairs(byKey) do f:Hide() end
    end
end
