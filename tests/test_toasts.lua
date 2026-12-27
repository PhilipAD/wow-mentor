-- Toasts: each new one appears under the last, none overlap, and they move up when the top one goes.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI = WoWFeedUI
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end
local function tick(sec)
	for _ = 1, math.floor(sec / 0.05) do
		W.advance(0.05)
		for _, f in ipairs(W.frames) do local u = f.scripts.OnUpdate; if u and rawget(f, "busy") ~= nil then u(f, 0.05) end end
	end
end
check(UI.showToast({ title = "Druid near", text = "one", ttl = 2 }), "first shows")
tick(0.3)
check(UI.showToast({ title = "Outnumbered", text = "two", ttl = 6 }), "second shows")
tick(0.3)
check(UI.showToast({ text = "three", ttl = 6 }), "third shows")
local toasts = {}
for _, f in ipairs(W.frames) do if rawget(f, "busy") then toasts[#toasts + 1] = f end end
table.sort(toasts, function(a, b) return a.seq < b.seq end)
check(#toasts == 3, "three toasts")
local a, b, c = toasts[1], toasts[2], toasts[3]
check(a.cy == -110, "the first is at the top: " .. tostring(a.cy))
check(b.cy <= a.cy - a:GetHeight(), "the second is under the first, not over it: " .. tostring(b.cy))
check(c.cy <= b.cy - b:GetHeight(), "the third is under the second")
local bWas = b.cy
tick(3.5)                                              -- the first one fades out and goes
check(not a.busy and not a.shown, "the first is gone")
check(b.cy == -110, "the second moved up to the top: " .. tostring(b.cy))
check(b.cy > bWas and c.cy <= b.cy - b:GetHeight() and c.cy > bWas - c:GetHeight() - 20, "the third moved up under it: " .. tostring(c.cy))
UI.showToast({ text = "four", ttl = 6 })
local d
for _, f in ipairs(W.frames) do if rawget(f, "busy") and rawget(f, "seq") and (not d or f.seq > d.seq) then d = f end end
check(d.cy <= c.cy - c:GetHeight(), "a new one goes under the last: " .. tostring(d.cy))
if fails > 0 then os.exit(1) end
io.write("toasts ok\n")
