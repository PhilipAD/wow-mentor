-- Mentor chat tab: lines go to a chat window named "Mentor" (made once, out of combat), fall back to the main window, and /wfui mentortab off.
package.path = "tests/?.lua;" .. package.path
local W = require("wowstub")
W.install()
dofile("wowmentor/addon/WoWFeed/JSON.lua")
WoWFeed_API = { push = function() end, coords = function() return 50, 50 end }
dofile("wowmentor/addon/WoWFeed/UI.lua")
local UI = WoWFeedUI
local fails = 0
local function check(cond, msg) if not cond then fails = fails + 1; io.stderr:write("FAIL: " .. msg .. "\n") end end

local main, mentor = { n = {}, AddMessage = function(self, m) self.n[#self.n + 1] = m end }, nil
main.GetName = function() return "ChatFrame1" end
DEFAULT_CHAT_FRAME = main
ChatFrame1 = main
NUM_CHAT_WINDOWS = 10
local combat, opened, names = false, 0, { [1] = "General" }
InCombatLockdown = function() return combat end
GetChatWindowInfo = function(i) return names[i] end
FCF_OpenNewWindow = function(name)
	opened = opened + 1
	mentor = { n = {}, AddMessage = function(self, m) self.n[#self.n + 1] = m end, GetName = function() return "ChatFrame2" end }
	ChatFrame2 = mentor; names[2] = name
	return mentor
end
ChatFrame_RemoveAllMessageGroups = function() end
ChatFrame_RemoveAllChannels = function() end
FCF_SelectDockFrame = function() end

combat = true
UI.mentorSay("first")
check(opened == 0 and #main.n == 1 and main.n[1]:find("first", 1, true), "in combat nothing is created; the line goes to the main window")
combat = false
UI.mentorSay("second")
check(opened == 1 and mentor and #mentor.n == 1 and mentor.n[1]:find("second", 1, true), "out of combat the Mentor window is made and takes the line")
check(main.n[#main.n]:find("Mentor chat tab", 1, true), "a one time note says where the messages went")
UI.mentorSay("third")
check(opened == 1 and #mentor.n == 2, "the window is reused, not made again")
check(not main.n[#main.n]:find("third", 1, true), "nothing is duplicated into the main window")
if fails > 0 then error(fails .. " failure(s)", 0) end
io.write("mentor tab ok\n")
