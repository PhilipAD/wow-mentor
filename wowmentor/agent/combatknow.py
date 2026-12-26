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
    "camp": "wowcamp.fun Warlock PvP guide, 27 Nov",
    "hotfix": "Blizzard hotfix lists, 5 Nov to 18 Dec",
    "tavern": "Warcraft Tavern Warlock leveling guide",
}

# class: (verdict, key move, why)  from wowfdb Affliction ratings (25 Nov)
MATCHUPS = {
    "Druid": ("favored", "Corruption", "DoTs keep ticking through the forms."),
    "Hunter": ("favored", "Siphon Life", "DoT pressure; traps and Scatter Shot are their answers."),
    "Mage": ("even", "DoTs before Counterspell", "Counterspell locks Shadow, so Fear and Death Coil are blocked: land DoTs, Fear and Coil before the lockout."),
    "Paladin": ("even", "Fear after the bubble", "The bubble resets your DoTs."),
    "Priest": ("unfavored", "Curse of Exhaustion", "Fear Ward and Power Word: Shield blunt control and damage; pressure with DoTs and kite."),
    "Rogue": ("even", "Death Coil", "Stun chains from stealth are the danger: save Coil, keep distance."),
    "Shaman": ("even", "Curse of Exhaustion", "Tremor Totem removes Fear from its group."),
    "Warlock": ("even", "Fear", "Mirror match that becomes a Fear war; your Felhunter eats their DoTs."),
    "Warrior": ("even", "Fear, but not in Berserker Stance", "Berserker Rage makes them Fear immune for 10s: DoT while they run at you."),
}

# a spell seen from an enemy player tells us the class
CLASS_OF = {
    "Rogue": ("Sinister Strike", "Backstab", "Eviscerate", "Kick", "Cheap Shot", "Kidney Shot", "Gouge", "Garrote", "Ambush", "Sap", "Shank", "Blind"),
    "Mage": ("Frostbolt", "Fireball", "Polymorph", "Counterspell", "Frost Nova", "Blink", "Arcane Missiles", "Pyroblast", "Fire Blast", "Cone of Cold", "Scorch", "Ignite", "Arcane Explosion", "Frostfire Bolt"),
    "Paladin": ("Judgement", "Holy Light", "Divine Shield", "Hammer of Justice", "Seal of Command", "Crusader Strike", "Consecration", "Lay on Hands", "Exorcism"),
    "Priest": ("Power Word: Shield", "Smite", "Mind Blast", "Shadow Word: Pain", "Mind Flay", "Psychic Scream", "Flash Heal", "Renew", "Holy Fire"),
    "Druid": ("Moonfire", "Wrath", "Rejuvenation", "Entangling Roots", "Starfire", "Rake", "Rip", "Maul", "Swipe", "Bash", "Regrowth"),
    "Hunter": ("Aimed Shot", "Auto Shot", "Serpent Sting", "Arcane Shot", "Multi-Shot", "Concussive Shot", "Scatter Shot", "Freezing Trap", "Wing Clip"),
    "Shaman": ("Lightning Bolt", "Earth Shock", "Flame Shock", "Frost Shock", "Chain Lightning", "Healing Wave", "Stormstrike", "Grounding Totem"),
    "Warrior": ("Heroic Strike", "Mortal Strike", "Charge", "Rend", "Hamstring", "Overpower", "Whirlwind", "Pummel", "Intercept", "Bloodthirst"),
    "Warlock": ("Shadow Bolt", "Corruption", "Fear", "Immolate", "Curse of Agony", "Bane of Agony", "Death Coil", "Drain Life", "Searing Pain", "Howl of Terror"),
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
