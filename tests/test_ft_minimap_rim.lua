-- ForeverTools minimap rims (wowmentor/addon-patches/ForeverTools/ExtraSkins.lua): redrawing the addon list
-- button many times must not stack copies on copies (that chain overflowed the C stack: 2,056 errors).
local path = arg[1] or "wowmentor/addon-patches/ForeverTools/ExtraSkins.lua"
local src = io.open(path):read("*a")
local a = src:find("S.minimapRims=S.minimapRims or {}", 1, true)
local b = src:find("\nfunction S:BagBarArt", a, true)
local chunk = src:sub(a, b)
local comp = { regions = {} }
local depth, maxDepth = 0, 0
local function texture(parent)
    local t = { shown = true, hooks = {} }
    function t:GetParent() return parent end
    function t:GetTexCoord() end
    function t:GetAtlas() return nil end
    function t:IsShown() return self.shown end
    function t:SetTexture() end
    function t:SetTexCoord() end
    function t:SetAtlas() end
    function t:SetAllPoints() end
    function t:AddMaskTexture() end
    local function fire(self, m) for _, h in ipairs(self.hooks[m] or {}) do h() end end
    function t:SetShown(v) depth = depth + 1; maxDepth = math.max(maxDepth, depth); self.shown = v; fire(self, "SetShown"); depth = depth - 1 end
    function t:Show() self:SetShown(true) end
    function t:Hide() depth = depth + 1; maxDepth = math.max(maxDepth, depth); self.shown = false; fire(self, "Hide"); depth = depth - 1 end
    return t
end
function comp:CreateTexture() local t = texture(self); self.regions[#self.regions + 1] = t; return t end
function comp:CreateMaskTexture() return texture(self) end
hooksecurefunc = function(t, m, f) t.hooks[m] = t.hooks[m] or {}; table.insert(t.hooks[m], f) end
AddonCompartmentFrame = comp
FT = { name = "ForeverTools", dbReady = true }
local S = { artwork = {} }
function S:Area() return { minimap = true } end
function S:TintArtwork() end
function S:PaintArtwork() end
local env = setmetatable({ S = S, FT = FT }, { __index = _G })
local fn = assert(loadstring(chunk)); setfenv(fn, env); fn()
local art = comp:CreateTexture()
for _ = 1, 300 do   -- the ApplyArtwork loop over the button's textures, once per redraw
    local list = {}; for i, r in ipairs(comp.regions) do list[i] = r end
    for _, r in ipairs(list) do S:MinimapButtonRim(r) end
end
local fails = 0
local function check(c, m) if not c then fails = fails + 1; io.stderr:write("FAIL: " .. m .. "\n") end end
check(#comp.regions == 2, "one copy for the button's picture, not a stack: " .. #comp.regions .. " textures")
art:Hide()
check(maxDepth <= 3, "a hide reaches only its own copy: depth " .. maxDepth)
if fails > 0 then os.exit(1) end
print("minimap rim ok")
