#!/bin/zsh
# start-all.sh — Start Asher AI. NOTHING in this stack runs at login (RunAtLoad=false
# on every plist); this script — via Asher AI.app or Terminal — is the only on-switch.
# bootstrap registers the agent (idle), kickstart runs it. Both are idempotent.
set -u
U=$(id -u); LA="$HOME/Library/LaunchAgents"
SERVICES=(model litellm rag chat-ui)
source "$HOME/ai-lab/config/model.env"
echo "── Asher AI · start ────────────────────────"
if ! "$HOME/ai-lab/bin/model-ready.sh"; then echo "  cannot start until the model is fully downloaded."; echo "────────────────────────────────────────────"; exit 1; fi
for s in $SERVICES; do
  launchctl bootstrap "gui/$U" "$LA/com.asher.$s.plist" 2>/dev/null
  if launchctl kickstart "gui/$U/com.asher.$s" 2>/dev/null; then
    echo "  started   com.asher.$s"
  else
    echo "  ERROR     com.asher.$s  (see ~/Library/Logs/ai/$s.err.log)"
  fi
done
echo "  loading $MODEL_LABEL (~16 GB from SSD, 20–60 s)…"
m=000; g=000; u=000
for i in {1..180}; do
  m=$(curl -s -o /dev/null -w "%{http_code}" -m 1 "http://127.0.0.1:$MODEL_PORT/health" 2>/dev/null)
  g=$(curl -s -o /dev/null -w "%{http_code}" -m 1 http://127.0.0.1:4000/health/liveliness 2>/dev/null)
  u=$(curl -s -o /dev/null -w "%{http_code}" -m 1 http://127.0.0.1:3200 2>/dev/null)
  [[ "$m" == "200" && "$g" == "200" && "$u" != "000" ]] && break
  sleep 1
done
echo "  model=$m  gateway=$g  ui=$u"
if [[ "$m" == "200" && "$g" == "200" ]]; then echo "  ready ✓  → http://localhost:3200"
else echo "  WARNING: not fully ready yet — run ~/ai-lab/bin/status.sh"; fi
echo "────────────────────────────────────────────"
exit 0
