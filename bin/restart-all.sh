#!/bin/zsh
# restart-all.sh — clean stop, then start. stop-all.sh waits until the jobs are gone.
"$HOME/ai-lab/bin/stop-all.sh"
exec "$HOME/ai-lab/bin/start-all.sh"
