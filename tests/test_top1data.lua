-- the shipped Top1Data loads and every item is well formed
dofile("wowmentor/addon/Top1/Top1Data.lua")
assert(type(Top1Data) == "table" and type(Top1Data.items) == "table", "data loads")
local CAD = { daily=1, weekly=1, biweekly=1, monthly=1, event=1, lockout=1, cooldown=1 }
local GOAL = { ["pvp-rank"]=1, ["pvp-gear"]=1, ["pve-gear"]=1, ["pve-dps"]=1, level60=1, legacy=1, gold=1, profession=1, rep=1, fun=1 }
local seen = {}
for i, it in ipairs(Top1Data.items) do
	assert(type(it.id) == "string" and not seen[it.id], "id " .. i); seen[it.id] = true
	assert(type(it.name) == "string" and #it.name > 0, it.id .. " name")
	assert(CAD[it.cadence], it.id .. " cadence " .. tostring(it.cadence))
	assert(GOAL[it.goal], it.id .. " goal " .. tostring(it.goal))
	assert(it.contrib, it.id .. " contrib")
	for _, w in ipairs(it.windows or {}) do assert(w.from:match("^%d%d%d%d%-%d%d%-%d%d$") and w.to:match("^%d%d%d%d%-%d%d%-%d%d$"), it.id .. " window") end
	if it.x or it.y then assert(it.zone and type(it.x) == "number" and type(it.y) == "number", it.id .. " coords") end
end
assert(#Top1Data.items >= 20, "items")
print("top1data ok (" .. #Top1Data.items .. " items)")
