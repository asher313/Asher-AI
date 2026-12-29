#!/bin/zsh
# stop-all.sh — Stop Asher AI and free the memory. bootout unloads the agent
# (KeepAlive would otherwise respawn a killed PID). Idempotent.
set -u
U=$(id -u)
SERVICES=(chat-ui litellm rag model)
echo "── Asher AI · stop ─────────────────────────"
for s in $SERVICES; do
  launchctl bootout "gui/$U/com.asher.$s" 2>/dev/null \
    && echo "  stopped   com.asher.$s" || echo "  (idle)    com.asher.$s"
done
sleep 2
open_ports=$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk '$9 ~ /:(8200|4000|3200|8800)$/ {print $9}' | sort -u | tr '\n' ' ')
[[ -z "$open_ports" ]] && echo "  all ports closed ✓  (~18 GB freed as the model unloads)" || echo "  still open: $open_ports"
echo "────────────────────────────────────────────"
exit 0
