#!/bin/zsh
# guard.sh — if Asher AI.app disappears without shutting down (Force Quit, a
# crash), stop its services so the model does not keep 16 GB. launchd runs this
# as com.asher.guard, outside the app, so it outlives the app. start-all.sh arms it.
set -u
source "$HOME/ai-lab/bin/_stack.sh"
pid=$(cat "$APP_PID_FILE" 2>/dev/null)
[[ "$pid" == <-> ]] || exit 0

# The name check matters: macOS reuses process ids.
app_alive() { [[ "$(ps -o comm= -p "$pid" 2>/dev/null)" == *"Asher AI" ]]; }
while app_alive; do sleep 1; done

# After a normal quit there is nothing left and this is a no-op. If the app was
# reopened meanwhile, start-all.sh holds the lock and replaces this process.
stack_lock
for s in $SERVICES; do
  if registered $s; then
    echo "$(date '+%F %T') Asher AI (pid $pid) went away without stopping its services; stopping them"
    ASHER_LOCK_HELD=1 "$HOME/ai-lab/bin/stop-all.sh"
    break
  fi
done
