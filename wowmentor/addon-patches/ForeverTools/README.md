# ForeverTools 1.15.0: minimap rim fix

ExtraSkins.lua: `MinimapButtonRim` draws a copy of a minimap button's picture over it. The addon list
button's loop rimmed every texture on the button, including those copies, so each redraw stacked one
more copy with its own show/hide hook. After enough redraws one show or hide ran a hook chain deep
enough to overflow the C stack ("C stack overflow" at ExtraSkins.lua:1552, 2,056 errors in one
session, and the game's "AddOns are experiencing a large number of errors" warning).

Fix: the copies are remembered (`S.rimCopies`) and never rimmed themselves. Diff: changes.diff.
Test: tests/test_ft_minimap_rim.lua (fails on the old code with a 301-deep stack).
Installed on the MacBook only (the Mac mini has no ForeverTools); kept through updates by the overlay guard.
