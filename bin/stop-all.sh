#!/bin/zsh
# stop-all.sh — Stop Asher AI and free the memory. Idempotent. Touches only the
# four com.asher.* services, by name.
#
# bootout returns before a 16 GB model has finished unloading, so this waits for
# launchd to forget each job. Exit 0 means they are really gone; 1 means not.
set -u
source "$HOME/ai-lab/bin/_stack.sh"
[[ -n "${ASHER_LOCK_HELD:-}" ]] || stack_lock   # guard.sh already holds it
echo "── Asher AI · stop ─────────────────────────"
for s in chat-ui litellm rag model; do
  launchctl bootout "gui/$U/com.asher.$s" 2>/dev/null \
    && echo "  stopping  com.asher.$s" || echo "  (idle)    com.asher.$s"
done
left=()
for i in {1..80}; do
  left=()
  for s in $SERVICES; do registered $s && left+=("com.asher.$s"); done
  (( ${#left} )) || break
  sleep 0.5
done
if (( ${#left} )); then echo "  STILL RUNNING: $left"; else echo "  all stopped ✓  (~18 GB freed)"; fi
echo "────────────────────────────────────────────"
(( ${#left} == 0 ))
