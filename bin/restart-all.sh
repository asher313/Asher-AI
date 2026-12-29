#!/bin/zsh
# restart-all.sh — clean stop, settle, start.
set -u
"$HOME/ai-lab/bin/stop-all.sh"
sleep 3
"$HOME/ai-lab/bin/start-all.sh"
exit 0
