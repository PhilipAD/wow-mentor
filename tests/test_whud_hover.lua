-- Warlock HUD hover tooltips (wowmentor/addon-patches/Warlock_Hud/WoWMentor_Hover.lua): each icon says what it is,
-- the hover areas take no clicks, and the demon reminder says to summon, not to cast Sense Demons.
local function frame()
    local f = { scripts = {}, hooks = {}, level = 3 }
    function f:SetSize(w, h) self.w = w end
    function f:ClearAllPoints() end
    function f:SetPoint(...) self.point = { ... } end
    function f:SetFrameLevel(l) self.level = l end
    function f:GetFrameLevel() return self.level end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:SetMouseMotionEnabled(v) self.motion = v end
    function f:SetMouseClickEnabled(v) self.click = v end
    function f:EnableMouse(v) self.mouse = v end
    function f:HookScript(n, fn) self.hooks[n] = fn end
    return f
end
CreateFrame = function() return frame() end
InCombatLockdown = function() return false end
local tip = { lines = {} }
GameTooltip = tip
function tip:SetOwner(o) self.owner = o; self.lines = {} end
function tip:SetText(t) self.lines[1] = t end
function tip:AddLine(t) self.lines[#self.lines + 1] = t end
function tip:Show() self.shown = true end
function tip:Hide() self.shown = false end
C_Spell = { GetSpellName = function(id) return id == 1259718 and "Will to Survive" or nil end }
dofile("wowmentor/addon-patches/Warlock_Hud/WoWMentor_Hover.lua")
local H = WarlockHudHover
local anchor = frame()
H.Spot(anchor, -50, 40, "demon")
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end
-- (hovering a spot runs its tooltip)
local function hover(f) f.hooks.OnEnter(f); return table.concat(tip.lines, " | ") end
local orig = CreateFrame
local created = {}
CreateFrame = function() local f = orig(); created[#created + 1] = f; return f end
H.Spot(anchor, -50, 40, "demon")
check(#created == 0, "the same icon reuses its hover area")
local a2 = frame()
H.Spot(a2, 0, 30, "demon"); H.Spot(a2, 30, 30, "racial1", 1259718); H.Spot(a2, 60, 30, "deathcoil"); H.Spot(a2, 90, 30, "nosuchkey")
check(#created == 3, "one hover area per known icon, none for an unknown key: " .. #created)
local demon, racial, coil = created[1], created[2], created[3]
check(demon.motion == true and demon.click == false and not demon.mouse, "hover sees the mouse but takes no clicks")
local t = hover(demon)
check(t:find("No demon out") and t:find("Summon your pet") and t:find("Sense Demons won't"), "demon tooltip: " .. t)
t = hover(racial)
check(t:find("^Will to Survive"), "racial shows its real name: " .. t)
t = hover(coil)
check(t:find("Death Coil") and t:find("cooldown"), "Death Coil tooltip with the row legend: " .. t)
coil.hooks.OnLeave(coil)
check(tip.shown == false, "leaving hides the tooltip")
local holder = frame()
H.Attach(holder, "armor")
t = hover(holder)
check(t:find("Demon Armor") and t:find("Pulsing red: missing"), "buff tooltip: " .. t)
InCombatLockdown = function() return true end
local before = #created
H.Spot(frame(), 0, 30, "fear")
check(#created == before, "nothing is created in combat")
if fails > 0 then os.exit(1) end
print("hover ok")
