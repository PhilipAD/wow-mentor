"""Reference knowledge the fight review leans on: researched, dated, with a source on every entry.

Update this file when the research changes (Wowhead Forever guides, ForeverDB spell pages, Blizzard hotfix lists, wowfdb ratings).
`UPDATED` drives the "reference data is N days old" warning, so stale advice shows itself instead of hiding.
"""
import time

UPDATED = "2026-12-26"
SOURCES = {
    "wh-aff": "Wowhead Forever Affliction rotation and leveling guides (Zephan, 22 Dec)",
    "iv-aff": "Icy Veins Forever Affliction leveling guide (17 Dec)",
    "st": "Swing Timer real-log study, 12 Dec (level 60 Affliction: 88% active time median)",
    "wh-dest": "Wowhead Forever Destruction rotation guide",
    "wfdb": "wowfdb.com Affliction PvP ratings, 25 Nov",
    "camp": "wowcamp.fun Warlock PvP guide, 18 Dec",
    "hotfix": "Blizzard hotfix lists, 5 Nov to 18 Dec",
    "tavern": "Warcraft Tavern Warlock leveling guide",
}

# class: (verdict, key move, why). Verdicts from wowfdb Affliction ratings (25 Nov); the why lines re-checked 26 Dec 2026 against
# Blizzard's hotfixes to 18 Dec, wowcamp.fun Warlock PvP (18 Dec) and timesaver.gg Demonology PvP (5 Dec). Kept short: the PvP panel shows them.
MATCHUPS = {
    "Druid": ("favored", "Corruption", "DoTs tick through the forms. Shifting clears Exhaustion, and he removes curses and banes: reapply."),
    "Hunter": ("favored", "Siphon Life", "Fight inside 8 yd behind cover. The Felhunter eats traps; Viper Sting is a poison it cannot take."),
    "Mage": ("even", "DoTs before Counterspell", "Counterspell locks Shadow for 10 sec: land DoTs, Fear and Coil first. Searing Pain and Immolate still work."),
    "Paladin": ("even", "Fear after the bubble", "He cannot remove curses, so Tongues stays. The bubble clears your DoTs: DoT again after it."),
    "Priest": ("unfavored", "Felhunter", "Devour Fear Ward and Shield, then Fear. Death Coil ignores Fear Ward. He cannot remove Tongues."),
    "Rogue": ("even", "Death Coil", "Will to Survive on Kidney Shot, then Coil and Fear. Keep a DoT on him; his Sap keeps him stealthed."),
    "Shaman": ("even", "Curse of Tongues", "Kill Tremor before Fear; pop Grounding with Corruption before Coil. He cannot remove curses."),
    "Warlock": ("even", "Fear", "Bait his Spell Lock with Searing Pain, Shadow Ward on cooldown. An Orc's Shatter Curse clears bane and curse."),
    "Warrior": ("even", "Fear, but not in Berserker Rage", "Berserker Rage: 10 sec Fear immunity, Coil still lands. Mortal Strike hits 50% harder since 15 Dec."),
}

# a spell seen from an enemy player tells us the class
CLASS_OF = {
    "Rogue": ("Sinister Strike", "Backstab", "Eviscerate", "Kick", "Cheap Shot", "Kidney Shot", "Gouge", "Garrote", "Ambush", "Sap", "Shank", "Blind", "Mutilate", "Hemorrhage", "Rupture"),
    "Mage": ("Frostbolt", "Fireball", "Polymorph", "Counterspell", "Frost Nova", "Blink", "Arcane Missiles", "Pyroblast", "Fire Blast", "Cone of Cold", "Scorch", "Ignite", "Arcane Explosion", "Frostfire Bolt", "Ice Lance", "Arcane Blast", "Arcane Wrath"),
    "Paladin": ("Judgement", "Holy Light", "Divine Shield", "Hammer of Justice", "Seal of Command", "Crusader Strike", "Consecration", "Lay on Hands", "Exorcism", "Holy Shock", "Hammer of Wrath"),
    "Priest": ("Power Word: Shield", "Smite", "Mind Blast", "Shadow Word: Pain", "Mind Flay", "Psychic Scream", "Flash Heal", "Renew", "Holy Fire", "Penance", "Devouring Plague", "Mana Burn"),
    "Druid": ("Moonfire", "Wrath", "Rejuvenation", "Entangling Roots", "Starfire", "Rake", "Rip", "Maul", "Swipe", "Bash", "Regrowth", "Lacerate", "Primal Bite"),
    "Hunter": ("Aimed Shot", "Auto Shot", "Serpent Sting", "Arcane Shot", "Multi-Shot", "Concussive Shot", "Scatter Shot", "Freezing Trap", "Wing Clip", "Strider Kick", "Viper Sting", "Explosive Trap"),
    "Shaman": ("Lightning Bolt", "Earth Shock", "Flame Shock", "Frost Shock", "Chain Lightning", "Healing Wave", "Stormstrike", "Grounding Totem", "Riptide", "Chain Heal", "Purge"),
    "Warrior": ("Heroic Strike", "Mortal Strike", "Charge", "Rend", "Hamstring", "Overpower", "Whirlwind", "Pummel", "Intercept", "Bloodthirst", "Spearing Strike", "Execute", "Intimidating Shout"),
    "Warlock": ("Shadow Bolt", "Corruption", "Fear", "Immolate", "Curse of Agony", "Bane of Agony", "Death Coil", "Drain Life", "Searing Pain", "Howl of Terror", "Siphon Life", "Wrack", "Incinerate", "Shadowburn", "Conflagrate"),
}

# generic, researched guidance by fight kind: (text, source key)
BY_KIND = {
    "boss": [("Boss order: Amplify Curse + Bane of Agony, your curse, Corruption, Siphon Life, then Wrack as the filler (Drain Life before you have Wrack). Shadow Bolt only on a Shadow Trance proc. Never Bane of Doom with Wrack; no new Bane with under 12 sec left.", "wh-aff")],
    "pack3": [("3 or more mobs: if the pack dies in about 20s, channel Hellfire at once (in a dungeon, on the tank); if it lives longer, Corruption on each first, then Hellfire. Hellfire is the top damage of the best Forever Affliction dungeon logs.", "wh-aff")],
    "pack4": [("3 or more mobs: if the pack dies in about 20s, channel Hellfire at once (in a dungeon, on the tank); if it lives longer, Corruption on each first, then Hellfire. Rain of Fire when you cannot stand in the pack.", "wh-aff")],
    "pack2": [("2 mobs: DoT the second mob (Corruption, plus Agony and Siphon Life if it lives 30s). Wrack only speeds the DoTs on the mob you channel it on. Hellfire is not worth it for 2.", "wh-aff")],
    "pack1": [("Corruption on every mob; Bane of Agony and Siphon Life only if it lives long enough; Immolate only on mobs with a lot of health. Fill with Drain Life (it heals you, +20% since 11 Dec), finish with the wand, Shadow Bolt only on a Shadow Trance proc. A curse sits beside the Bane: Weakness on hard hitters, Tongues on casters.", "wh-aff")],
}
# active_pct 90 = his goal "under 10% idle"; real level-60 Forever Affliction players median 88% active (Swing Timer, 12 Dec)
BENCH = {"dot_uptime_boss": 0.90, "active_pct": 90}


def days_old(today=None):
    t = time.mktime(time.strptime(UPDATED, "%Y-%m-%d"))
    return int((((today or time.time()) - t)) // 86400)


def class_from_spells(spells):
    best, n = None, 0
    for cls, names in CLASS_OF.items():
        hits = len([s for s in spells if s in names])
        if hits > n:
            best, n = cls, hits
    return best if n else None


def matchup_tip(cls):
    m = MATCHUPS.get(cls)
    if not m:
        return None
    v, key, why = m
    return "%s: rated %s for you. Key: %s. %s (%s)" % (cls, v, key, why, SOURCES["wfdb"])
