#!/usr/bin/env python3
"""Validate the Warlock macro set and generate:
  ~/.wowmentor/warlock-kit/macros_pvp.txt   (shared core + PvP macros, ready to paste)
  ~/.wowmentor/warlock-kit/macros_pve.txt   (shared core + PvE macros, ready to paste)
  ~/.wowmentor/warlock-kit/macros_all.txt   (everything)
  ~/.wowmentor/warlock-kit/WarlockKit.lua / .toc  (+ installed copy in Interface/AddOns/WarlockKit)
Run: python3 ~/.wowmentor/warlock-kit/build_kits.py
A macro is valid for WoW if: name <= 16 chars, body <= 255 bytes, plain ASCII. Bracket balance is checked too.
"""
import os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from macros_src import MACROS  # noqa: E402

ADDONS = "/Applications/World of Warcraft/_forever_/Interface/AddOns/WarlockKit"


def validate():
    errs = []
    names = set()
    for m in MACROS:
        n, b = m["name"], m["body"]
        if len(n) > 16: errs.append("name too long: %s (%d)" % (n, len(n)))
        if n in names: errs.append("duplicate name: " + n)
        names.add(n)
        bb = b.encode("utf-8")
        if len(bb) > 255: errs.append("body too long: %s (%d bytes)" % (n, len(bb)))
        if any(c > 127 for c in bb): errs.append("non-ascii: " + n)
        if b.count("[") != b.count("]"): errs.append("bracket mismatch: " + n)
        if not b.startswith("#showtooltip") and not b.startswith("#show"): errs.append("no #showtooltip header: " + n)
        for line in b.split("\n"):
            if line.startswith("/") and not line.startswith("/cast") and not line.startswith("/use") and not line.startswith("/pet") \
                    and not line.startswith("/clearfocus") and not line.startswith("/focus") and not line.startswith("/stopcasting") \
                    and not line.startswith("/stopmacro") and not line.startswith("/startattack"):
                errs.append("unusual command line in %s: %s" % (n, line[:60]))
    return errs


def by_set(s):
    return [m for m in MACROS if s in m["sets"]]


def write_txt(path, sets, title):
    lines = []
    lines.append("%s" % title)
    lines.append("WoW: Forever 1.60.1 (Interface 16001) - level 39+ Warlock (Affliction, talents 30/0/0 at 39; PvP/PvE plan in full_plan.md).")
    lines.append("Each block is one macro: the name line (<=16 chars), then the body exactly as it must be pasted. [N/255] = body bytes.")
    lines.append("Install: in game type /wk and click Install next to a macro (it lands on your cursor: click a bar slot), or paste into /macro.")
    lines.append("Conventions: no modifier = current target, or the hostile mouseover if you hover one; Shift = focus target; Ctrl/Alt = alternate spell/beast.")
    lines.append("")
    for s in sets:
        group = by_set(s)
        lines.append("=" * 78)
        lines.append("%s  (%d macros)" % (s.upper(), len(group)))
        lines.append("=" * 78)
        lines.append("")
        for m in group:
            lines.append("--- %s   [%d/255]  (%s)" % (m["name"], len(m["body"].encode("utf-8")), s))
            lines.append("    " + m["why"])
            lines.append(m["body"])
            lines.append("")
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'


LUA_TEMPLATE = r'''-- WarlockKit: one-click installer for the Warlock PvP+PvE macro kit (WoW Forever 1.60.1, Interface 16001).
-- Nothing is cast, run or automated here: each Install button calls CreateMacro/EditMacro (account macros) and
-- PickupMacro, so the macro lands on your cursor to drop on an action bar. Out of combat only. /wk undo reverts the last one; /wk restore puts back every macro of yours the kit replaced.
-- /wk = window, /wk list = print all, /wk all = create/update every macro, /wk undo, /wk install <Name>
-- Lua 5.1 (no goto, no //).

local ACCOUNT_MAX = (Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_ACCOUNT_MACROS) or 120
local MACROS = {
__TABLE__
}

WarlockKitDB = WarlockKitDB or {}

local function say(msg) print("|cffffcc33WarlockKit|r: " .. msg) end

local function indexOf(name)
	for i = 1, ACCOUNT_MAX do
		local ok, n = pcall(GetMacroInfo, i)
		if ok and n == name then return i end
	end
end

local install

local function confirmReplace(name, m)
	if type(StaticPopupDialogs) == "table" and type(StaticPopup_Show) == "function" then
		if not StaticPopupDialogs["WARLOCKKIT_REPLACE"] then
			StaticPopupDialogs["WARLOCKKIT_REPLACE"] = {
				text = "WarlockKit: replace your existing macro \"%s\" with the kit's version?",
				button1 = OKAY, button2 = CANCEL, timeout = 0, whileDead = true, hideOnEscape = true,
				OnAccept = function(_, data) if data then install(data, true) end end,
			}
		end
		pcall(StaticPopup_Show, "WARLOCKKIT_REPLACE", name, nil, m)
		return
	end
	say("a macro named \"" .. name .. "\" exists with another body. Delete it in /macro and try again.")
end

install = function(m, confirmed, noPickup)
	if InCombatLockdown and InCombatLockdown() then say("macros can't be changed in combat; try again after the fight."); return end
	if type(m) ~= "table" or type(m.name) ~= "string" or type(m.body) ~= "string" then return end
	local len = #m.body
	if len > 255 then say(m.name .. " is too long (" .. len .. "/255)."); return end
	local okI, idx = pcall(indexOf, m.name)
	if not okI then idx = nil end
	local oldIcon, oldBody
	if idx then
		local ok, _, ic, bd = pcall(GetMacroInfo, idx)
		if ok then oldIcon, oldBody = ic, bd end
		if oldBody ~= m.body and not confirmed then confirmReplace(m.name, m); return end
	end
	if MacroFrame and MacroFrame.IsShown and MacroFrame:IsShown() then pcall(HideUIPanel, MacroFrame) end
	local ok, newIndex
	if idx then
		ok, newIndex = pcall(EditMacro, idx, m.name, nil, m.body)
		if ok and type(newIndex) == "number" then
			WarlockKitDB.undo = { name = m.name, created = false, oldIcon = oldIcon, oldBody = oldBody }
			-- the first version of a macro we ever replaced is kept for good: /wk restore puts every one back
			WarlockKitDB.backup = WarlockKitDB.backup or {}
			if oldBody and oldBody ~= m.body and not WarlockKitDB.backup[m.name] then WarlockKitDB.backup[m.name] = { icon = oldIcon, body = oldBody } end
		end
	else
		local okN, acc = pcall(GetNumMacros)
		if okN and type(acc) == "number" and acc >= ACCOUNT_MAX then say("account macros are full (" .. ACCOUNT_MAX .. "); delete one in /macro first."); return end
		ok, newIndex = pcall(CreateMacro, m.name, 134400, m.body, false)
		if ok and type(newIndex) == "number" then WarlockKitDB.undo = { name = m.name, created = true } end
	end
	if not ok or type(newIndex) ~= "number" then say("could not save \"" .. m.name .. "\": " .. tostring(newIndex):sub(1, 90)); return end
	if not noPickup and PickupMacro then pcall(PickupMacro, newIndex) end
	say("\"" .. m.name .. "\" " .. (idx and "updated" or "created") .. (noPickup and "." or " and on your cursor - click an action bar slot to place it."))
end

local function undo()
	if InCombatLockdown and InCombatLockdown() then say("macros can't be changed in combat."); return end
	local u = WarlockKitDB.undo
	if type(u) ~= "table" then say("nothing to undo."); return end
	local idx = indexOf(u.name)
	if not idx then say("macro \"" .. u.name .. "\" is gone already."); WarlockKitDB.undo = nil; return end
	if MacroFrame and MacroFrame.IsShown and MacroFrame:IsShown() then pcall(HideUIPanel, MacroFrame) end
	if u.created then
		pcall(DeleteMacro, idx)
		say("removed \"" .. u.name .. "\".")
	else
		pcall(EditMacro, idx, u.name, u.oldIcon, u.oldBody)
		say("restored your old \"" .. u.name .. "\".")
	end
	WarlockKitDB.undo = nil
end

---------------------------------------------------------------- window
local frame, content
local function build()
	frame = CreateFrame("Frame", "WarlockKitFrame", UIParent, "BasicFrameTemplateWithInset")
	frame:SetSize(660, 540)
	frame:SetPoint("CENTER")
	if UIParent and UIParent.GetCenter then end
	if frame.TitleText then frame.TitleText:SetText("WarlockKit - PvP + PvE macros") end
	frame:SetMovable(true); frame:EnableMouse(true); frame:RegisterForDrag("LeftButton")
	frame:SetScript("OnDragStart", frame.StartMoving); frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
	local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("TOPLEFT", 14, -30); hint:SetPoint("TOPRIGHT", -14, -30)
	hint:SetText("Click Install: the macro lands on your cursor - click an action bar slot. Out of combat. Shift = focus, mouseover = hovered enemy.")
	local sf = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
	sf:SetPoint("TOPLEFT", 10, -48); sf:SetPoint("BOTTOMRIGHT", -32, 46)
	content = CreateFrame("Frame", nil, sf)
	content:SetSize(600, #MACROS * 26 + 8)
	sf:SetScrollChild(content)
	for i, m in ipairs(MACROS) do
		local row = CreateFrame("Frame", nil, content)
		row:SetSize(590, 24)
		row:SetPoint("TOPLEFT", 0, -((i - 1) * 26))
		local btn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
		btn:SetSize(74, 20)
		btn:SetPoint("LEFT", 0, 0)
		btn:SetText("Install")
		btn:SetScript("OnClick", function() install(m) end)
		local nm = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
		nm:SetPoint("LEFT", 82, 0); nm:SetWidth(108); nm:SetJustifyH("LEFT"); nm:SetText(m.name)
		local inf = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		inf:SetPoint("LEFT", 194, 0); inf:SetWidth(392); inf:SetJustifyH("LEFT")
		inf:SetText(string.format("%-6s %3d/255  %s", m.set or "", #m.body, m.why or ""))
	end
	local ub = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
	ub:SetSize(110, 22); ub:SetPoint("BOTTOM", 0, 14); ub:SetText("Undo last"); ub:SetScript("OnClick", undo)
	frame:Hide()
end

SLASH_WARLOCKKIT1 = "/wk"
SLASH_WARLOCKKIT2 = "/warlockkit"
SlashCmdList["WARLOCKKIT"] = function(msg)
	msg = string.lower(msg or "")
	if msg == "" then
		if not frame then build() end
		if frame:IsShown() then frame:Hide() else frame:Show() end
	elseif msg == "undo" then undo()
	elseif msg == "restore" then
		if InCombatLockdown and InCombatLockdown() then say("macros can't be changed in combat."); return end
		local n = 0
		for name, b in pairs(WarlockKitDB.backup or {}) do
			local idx = indexOf(name)
			if idx and pcall(EditMacro, idx, name, b.icon, b.body) then n = n + 1 end
		end
		WarlockKitDB.backup = {}
		say(n .. " macro(s) put back as they were before the kit replaced them.")
	elseif msg == "list" then
		for i, m in ipairs(MACROS) do say(string.format("%2d  %-12s %3d/255  %s", i, m.name, #m.body, m.set or "")) end
	elseif msg == "all" then
		for _, m in ipairs(MACROS) do install(m, true, true) end
		say("all " .. #MACROS .. " macros created/updated. Open /macro and drag them onto your bars (or use /wk for one-click install).")
	elseif msg:match("^install%s+") then
		local want = msg:match("^install%s+(%S+)")
		if want then
			for _, m in ipairs(MACROS) do if string.lower(m.name) == want then install(m); return end end
		end
		say("usage: /wk | /wk list | /wk all | /wk undo | /wk restore | /wk install <Name>")
	else
		say("usage: /wk | /wk list | /wk all | /wk undo | /wk restore | /wk install <Name>")
	end
end
'''

TOC = """## Interface: 16001
## Title: WarlockKit
## Notes: One-click installer for the Warlock PvP + PvE macro kit (CreateMacro/EditMacro + PickupMacro on your click). /wk
## Author: WoW Mentor kit
## Version: 1.0
## SavedVariables: WarlockKitDB

WarlockKit.lua
"""


def main():
    errs = validate()
    if errs:
        for e in errs:
            print("INVALID:", e)
        sys.exit(1)
    os.makedirs(HERE, exist_ok=True)
    write_txt(os.path.join(HERE, "macros_pvp.txt"), ["shared", "pvp"], "WARLOCK PVP MACRO PACKAGE (shared core + PvP-only)")
    write_txt(os.path.join(HERE, "macros_pve.txt"), ["shared", "pve"], "WARLOCK PVE MACRO PACKAGE (shared core + PvE-only)")
    write_txt(os.path.join(HERE, "macros_all.txt"), ["shared", "pvp", "pve"], "WARLOCK MACRO PACKAGE - ALL (shared core + PvP + PvE)")
    # Lua table
    rows = []
    for m in MACROS:
        rows.append('    { name = %s, set = %s, body = %s, why = %s },' % (lua_str(m["name"]), lua_str(m["sets"][0]), lua_str(m["body"]), lua_str(m["why"])))
    lua = LUA_TEMPLATE.replace("__TABLE__", "\n".join(rows))
    os.makedirs(ADDONS, exist_ok=True)
    for d in (HERE, ADDONS):
        with open(os.path.join(d, "WarlockKit.lua"), "w", encoding="utf-8", newline="\n") as f:
            f.write(lua)
        with open(os.path.join(d, "WarlockKit.toc"), "w", encoding="utf-8", newline="\n") as f:
            f.write(TOC)
    print("macros: %d (shared %d, pvp %d, pve %d)" % (len(MACROS), len(by_set("shared")), len(by_set("pvp")), len(by_set("pve"))))
    print("%-13s %-6s %s" % ("name", "bytes", "set"))
    for m in MACROS:
        print("%-13s %3d    %s" % (m["name"], len(m["body"].encode("utf-8")), ",".join(m["sets"])))
    print("wrote macros_pvp.txt, macros_pve.txt, macros_all.txt, WarlockKit.lua/.toc (kit + AddOns)")


if __name__ == "__main__":
    main()
