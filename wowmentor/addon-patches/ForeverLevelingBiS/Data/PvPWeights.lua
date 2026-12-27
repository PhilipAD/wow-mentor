local _, ns = ...

-- PvP stat weights per class and spec (local addition, PvP.lua lays them over
-- the default weights). Researched 10 Dec 2026 from timesaver.gg and aotc.gg
-- Forever PvP pages; survivalmelee and bear are inferred. Same keys and scale
-- as the default weights (spell power or attack power = 1).
-- Warlocks updated 13 Dec 2026 (timesaver.gg, aotc.gg, conquestcapped.com,
-- foreverdb.net): Intellect 0.40, Spirit 0.25 (Forever's Life Tap scales
-- with Spirit), Spell Penetration 0.40 (little resistance while leveling).
-- Warlocks re-checked 27 Dec 2026, changed only where two sources agree: foreverdb.net
-- PvP BiS weights (per rating: 10 hit / 14 crit rating = 1%), conquestcapped.com PvP stat pages,
-- aotc.gg and timesaver.gg PvP priorities. Affliction: Stamina 1.10 (both above spell power's
-- 1.00), crit 5.5 per 1% (4.9 and 5.7), hit 3 (Suppression already covers most of the 4% PvP
-- cap), Spell Penetration 0.25 (Forever's Spell Pierce barely helps DoT ticks: timesaver, wowsims
-- forever issue 76). Demonology: Stamina 1.40, hit 9 (no Suppression), crit 5, armor 0.03.
-- Destruction: hit 9. Spirit stays 0.25: Life Tap scales with Spirit on Forever (wowhead.com/forever
-- spell 1455, bindonforever.com spell 11689).
ns.PvPWeights = {
  WARRIOR = {
    arms       = { sta = 1.10, str = 2.20, agi = 1.00, atkpwr = 1.00, critPct = 22, hitPct = 18, armor = 0.04, dps = 10, healthrgn = 0.5 },
    fury       = { sta = 1.20, str = 2.20, agi = 1.00, atkpwr = 1.00, critPct = 22, hitPct = 15, armor = 0.04, dps = 7, healthrgn = 0.5 },
    protection = { sta = 1.50, str = 2.00, agi = 0.90, atkpwr = 1.00, critPct = 15, hitPct = 16, armor = 0.08, defrtng = 0.70, block = 0.30, dps = 5, healthrgn = 0.5 },
  },
  PALADIN = {
    holy        = { sta = 0.60, int = 0.45, spi = 0.20, splheal = 1.00, splpwr = 1.00, holsplpwr = 0.05, critPct = 6, manargn = 1.00, armor = 0.005 },
    protection  = { sta = 1.30, str = 0.30, int = 0.60, splpwr = 1.00, holsplpwr = 1.00, splheal = 0.40, critPct = 5, hitPct = 6, defrtng = 0.60, armor = 0.03, block = 0.30, manargn = 0.80 },
    retribution = { sta = 1.20, str = 2.20, agi = 0.80, int = 0.60, atkpwr = 1.00, splpwr = 0.90, holsplpwr = 0.90, splheal = 0.30, critPct = 22, hitPct = 16, armor = 0.03, dps = 9, manargn = 1.00 },
  },
  HUNTER = {
    beastmastery  = { sta = 1.00, agi = 2.50, int = 0.60, rgdatkpwr = 1.00, atkpwr = 1.00, critPct = 25, hitPct = 15, armor = 0.03, rangedDps = 12, manargn = 1.00 },
    marksmanship  = { sta = 1.00, agi = 2.50, int = 0.60, rgdatkpwr = 1.00, atkpwr = 1.00, critPct = 25, hitPct = 16, armor = 0.03, rangedDps = 14, manargn = 1.00 },
    survival      = { sta = 1.05, agi = 2.50, int = 0.55, rgdatkpwr = 1.00, atkpwr = 1.00, critPct = 24, hitPct = 15, armor = 0.03, rangedDps = 11, manargn = 1.00 },
    survivalmelee = { sta = 1.10, agi = 1.60, str = 1.00, int = 0.40, atkpwr = 1.00, rgdatkpwr = 0.20, critPct = 22, hitPct = 16, hastertng = 0.50, armor = 0.04, dps = 8, rangedDps = 2, manargn = 0.80 },
  },
  ROGUE = {
    assassination = { sta = 1.00, agi = 1.80, str = 1.00, atkpwr = 1.00, critPct = 24, hitPct = 18, armor = 0.03, dps = 6 },
    combat        = { sta = 1.00, agi = 1.75, str = 1.00, atkpwr = 1.00, critPct = 20, hitPct = 20, armor = 0.03, dps = 8 },
    subtlety      = { sta = 1.30, agi = 1.70, str = 1.00, atkpwr = 1.00, critPct = 20, hitPct = 16, armor = 0.03, dps = 6 },
  },
  PRIEST = {
    discipline = { sta = 0.90, int = 0.50, spi = 0.35, splheal = 1.00, splpwr = 1.00, spldmg = 0.10, critPct = 7, manargn = 1.00, armor = 0.005 },
    holy       = { sta = 0.85, int = 0.45, spi = 0.40, splheal = 1.00, splpwr = 1.00, spldmg = 0.05, holsplpwr = 0.05, critPct = 6, manargn = 1.00, armor = 0.005 },
    shadow     = { sta = 1.00, int = 0.35, spi = 0.15, splpwr = 1.00, spldmg = 1.00, shasplpwr = 1.00, splheal = 0.10, critPct = 9, hitPct = 8, hastertng = 0.40, splpen = 0.80, armor = 0.01, manargn = 0.80 },
  },
  SHAMAN = {
    elemental   = { sta = 0.60, int = 0.60, spi = 0.15, splpwr = 1.00, spldmg = 1.00, natsplpwr = 1.00, firsplpwr = 0.30, frosplpwr = 0.20, splheal = 0.20, critPct = 7, hitPct = 8, hastertng = 0.40, splpen = 0.60, armor = 0.01, manargn = 1.00 },
    enhancement = { sta = 1.20, str = 2.00, agi = 1.00, int = 0.60, atkpwr = 1.00, splpwr = 0.70, natsplpwr = 0.40, firsplpwr = 0.20, frosplpwr = 0.10, splheal = 0.20, critPct = 22, hitPct = 16, hastertng = 0.50, armor = 0.03, dps = 9, manargn = 0.80 },
    restoration = { sta = 0.80, int = 0.45, spi = 0.30, splheal = 1.00, splpwr = 1.00, spldmg = 0.10, natsplpwr = 0.05, critPct = 6, manargn = 1.00, armor = 0.005 },
  },
  MAGE = {
    arcane = { sta = 0.60, int = 0.60, spi = 0.15, splpwr = 1.00, spldmg = 1.00, arcsplpwr = 1.00, firsplpwr = 0.20, frosplpwr = 0.20, critPct = 8, hitPct = 8, hastertng = 0.40, splpen = 0.80, armor = 0.01, manargn = 0.80 },
    fire   = { sta = 0.70, int = 0.45, spi = 0.12, splpwr = 1.00, spldmg = 1.00, firsplpwr = 1.00, frosplpwr = 0.15, arcsplpwr = 0.10, critPct = 9, hitPct = 9, hastertng = 0.40, splpen = 0.70, armor = 0.01, manargn = 0.80 },
    frost  = { sta = 0.80, int = 0.45, spi = 0.10, splpwr = 1.00, spldmg = 1.00, frosplpwr = 1.00, arcsplpwr = 0.20, firsplpwr = 0.10, critPct = 7, hitPct = 8, hastertng = 0.40, splpen = 0.70, armor = 0.01, manargn = 0.80 },
  },
  WARLOCK = {
    affliction  = { sta = 1.10, int = 0.40, spi = 0.25, splpwr = 1.00, shasplpwr = 1.00, critPct = 5.5, hitPct = 3, splpen = 0.25, armor = 0.02 },
    demonology  = { sta = 1.40, int = 0.40, spi = 0.25, splpwr = 1.00, spldmg = 1.00, shasplpwr = 1.00, firsplpwr = 0.10, critPct = 5, hitPct = 9, splpen = 0.40, armor = 0.03 },
    destruction = { sta = 0.95, int = 0.40, spi = 0.25, splpwr = 1.00, spldmg = 1.00, shasplpwr = 0.90, firsplpwr = 0.40, critPct = 9, hitPct = 9, hastertng = 0.40, splpen = 0.40, armor = 0.02 },
  },
  DRUID = {
    balance     = { sta = 1.00, int = 0.45, spi = 0.20, splpwr = 1.00, spldmg = 1.00, natsplpwr = 0.80, arcsplpwr = 0.50, splheal = 0.60, critPct = 6, hitPct = 8, hastertng = 0.40, splpen = 0.60, armor = 0.01, manargn = 1.00 },
    feral       = { sta = 1.40, str = 2.00, agi = 2.10, int = 0.40, atkpwr = 1.00, feratkpwr = 1.00, splheal = 0.40, splpwr = 0.30, critPct = 22, hitPct = 16, armor = 0.05, manargn = 0.50 },
    bear        = { sta = 1.60, str = 1.80, agi = 1.60, int = 0.30, atkpwr = 1.00, feratkpwr = 1.00, splheal = 0.30, critPct = 14, hitPct = 12, defrtng = 0.80, armor = 0.12 },
    restoration = { sta = 0.75, int = 0.45, spi = 0.40, splheal = 1.00, splpwr = 1.00, spldmg = 0.10, natsplpwr = 0.05, critPct = 5, manargn = 1.00, armor = 0.005 },
  },
}
