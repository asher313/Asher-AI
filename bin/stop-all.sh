#!/bin/zsh
# Stop everything and free the memory. Services return at next login.
set -u
U=$(id -u)
print -r -- "── Stopping Asher AI ──────────────────────"
for s in vllm-general vllm-fast vllm-coder vllm-unfiltered litellm chat-ui rag; do
  [[ -f "$HOME/Library/LaunchAgents/com.asher.$s.plist" ]] || continue
  # KeepAlive respawns a killed process — bootout is the only real stop.
  launchctl bootout "gui/$U/com.asher.$s" 2>/dev/null \
    && print -r -- "  stopped      com.asher.$s" \
    || print -r -- "  (not running) com.asher.$s"
done
sleep 1
open_ports=$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | grep -Eo ':(8200|8201|8202|8204|4000|3200|8800)' | sort -u | tr '\n' ' ')
[[ -z "$open_ports" ]] && print -r -- "  all ports closed ✓" || print -r -- "  still open: $open_ports"
print -r -- "  Memory freed."
exit 0
