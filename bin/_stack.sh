# _stack.sh — shared by start-all, stop-all and guard. Source it; don't run it.
U=$(id -u); LA="$HOME/Library/LaunchAgents"
SERVICES=(model litellm rag chat-ui)
APP_PID_FILE="$HOME/ai-lab/.app.pid"

registered() { launchctl print "gui/$U/com.asher.$1" >/dev/null 2>&1; }
running()    { launchctl print "gui/$U/com.asher.$1" 2>/dev/null | grep -q '^[[:space:]]*pid = '; }

# Starting and stopping must not interleave: closing the app and reopening it
# straight away would otherwise register services that are still being removed.
# The kernel drops the lock when the holder exits, so it cannot go stale.
stack_lock() {
  zmodload zsh/system
  : >> "$HOME/ai-lab/.stack.lock"
  zsystem flock -t 90 -f STACK_LOCK_FD "$HOME/ai-lab/.stack.lock" \
    || { echo "  another start or stop is still in progress"; exit 1; }
}
stack_unlock() { zsystem flock -u $STACK_LOCK_FD; }
