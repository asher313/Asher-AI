#!/bin/zsh
# restart-all.sh — clean stop, wait for the jobs to actually go away, start.
#
# A fixed sleep is not enough: unloading a 16 GB model takes as long as it
# takes, and starting again while the old job is still going away leaves a
# service that never comes up. So poll until launchd no longer knows them.
set -u
U=$(id -u)
"$HOME/ai-lab/bin/stop-all.sh"
for i in {1..60}; do
  still=0
  for s in model litellm rag chat-ui; do
    launchctl print "gui/$U/com.asher.$s" >/dev/null 2>&1 && still=1
  done
  (( still )) || break
  sleep 0.5
done
(( still )) && echo "  ! some services are still shutting down; starting anyway"
"$HOME/ai-lab/bin/start-all.sh"
exit 0
