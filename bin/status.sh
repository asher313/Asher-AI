#!/bin/zsh
# status.sh — full health check. Runbook rule #1: slowness → look at swap and at
# WHO holds the memory before blaming the model.
set -u
U=$(id -u); source "$HOME/ai-lab/config/model.env"
echo "── Asher AI · status ───────────────────────"
for s in model litellm rag chat-ui; do
  pid=$(launchctl print "gui/$U/com.asher.$s" 2>/dev/null | awk '/^\tpid =/{print $3}')
  if [[ -n "$pid" ]]; then echo "● com.asher.$s  running (pid $pid)"
  elif launchctl print "gui/$U/com.asher.$s" >/dev/null 2>&1; then echo "○ com.asher.$s  idle (registered, not running)"
  else echo "○ com.asher.$s  not registered (start-all.sh registers it)"; fi
done
echo "── endpoints ──"
for e in "model:$MODEL_PORT/health" "gateway:4000/health/liveliness" "ui:3200" "knowledge:8800/stats"; do
  name=${e%%:*}; code=$(curl -s -o /dev/null -m 3 -w "%{http_code}" "http://127.0.0.1:${e#*:}")
  printf "%-10s HTTP %s\n" "$name" "$code"
done
echo "── model ──"
echo "$MODEL_LABEL  ($MODEL_REPO)  alias=$MODEL_ALIAS  thinking=$THINKING  tools=$TOOL_PARSER"
echo "── memory ──"
sysctl vm.swapusage | sed 's/vm.swapusage: //'
echo "top compressed/swapped processes (this is what evicts the model):"
top -l1 -o mem -stats pid,mem,cmprs,command 2>/dev/null | sed -n '/^PID/,$p' | head -6 | sed 's/^/  /'
echo "── network exposure ──"
lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1 && $9 ~ /:(8200|4000|3200|8800)$/ {print "  " $1 "  " $9}'
echo "  (everything must show 127.0.0.1 — never *:port)"
