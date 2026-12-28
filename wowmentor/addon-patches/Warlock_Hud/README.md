Warlock HUD 1.3.2 (third-party). Our changes (diff: changes.diff):
- The "no demon" reminder shows your summon spell (Felhunter, else Voidwalker, else Imp), not Sense Demons.
- Soul Harvest's proc (mana regen) is tinted blue with a blue glow: the game gives it the same icon as
  Shadow and Flame's Shadow buff (+10% Shadow damage).
- The Spell Damage Elixir slot also knows Forever's 1-hour Greater Arcane Elixir buff (17539).
- Hover any HUD icon for what it is and what its colours mean (WoWMentor_Hover.lua; the hover areas take
  no clicks). Test: tests/test_whud_hover.lua
Audited 12-28 against Wowhead Forever and Foreverhead: every other icon's spell or item ID matches its label.
The update guard on both Macs (~/.wowmentor/bin/wowmentor-overlay.py) re-applies these after an update.
