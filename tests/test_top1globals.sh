#!/bin/sh
# top1 must write no global but its own: rewriting a game global (SlashCmdList...) taints
# secure macros of other addons (Guidelime's /tm target button -> ADDON_ACTION_FORBIDDEN blamed on Top1)
bad=$(luac5.1 -l -p -o /dev/null wowmentor/addon/Top1/*.lua | grep -o "SETGLOBAL.*; .*" | sed 's/.*; //' | grep -v -x -e Top1 -e Top1DB -e Top1Data -e SLASH_TOP11 | sort -u)
[ -z "$bad" ] && echo "top1 globals ok" || { echo "top1 writes game globals: $bad"; exit 1; }
