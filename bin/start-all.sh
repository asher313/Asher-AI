#!/bin/zsh
# start-all.sh — Start Asher AI. NOTHING in this stack runs at login (RunAtLoad=false
# on every plist); this script — via Asher AI.app or Terminal — is the only on-switch.
# bootstrap registers the agent (idle), kickstart runs it. Both are idempotent.
#
# Exit 0 means everything was started (it may still be loading; the last lines say).
# Exit 1 means the model is incomplete or a service died while starting.
#
# Asher AI.app passes ASHER_APP_PID, which arms guard.sh: if the app is force
# quit or crashes, the services stop too. Started from Terminal, nothing is
# armed and the stack runs until stop-all.sh.
set -u
source "$HOME/ai-lab/config/model.env"
source "$HOME/ai-lab/bin/_stack.sh"
echo "── Asher AI · start ────────────────────────"
if ! "$HOME/ai-lab/bin/model-ready.sh"; then echo "  cannot start until the model is fully downloaded."; echo "────────────────────────────────────────────"; exit 1; fi

stack_lock
if [[ -n "${ASHER_APP_PID:-}" ]]; then
  print -r -- "$ASHER_APP_PID" > "$APP_PID_FILE"
  launchctl bootstrap "gui/$U" "$LA/com.asher.guard.plist" 2>/dev/null
  # -k: replace a guard still watching an earlier copy of the app.
  launchctl kickstart -k "gui/$U/com.asher.guard" 2>/dev/null \
    || echo "  WARNING   com.asher.guard did not start; a force quit would leave the model loaded"
fi
for s in $SERVICES; do
  launchctl bootstrap "gui/$U" "$LA/com.asher.$s.plist" 2>/dev/null
  if launchctl kickstart "gui/$U/com.asher.$s" 2>/dev/null; then
    echo "  started   com.asher.$s"
  else
    echo "  ERROR     com.asher.$s  (see ~/Library/Logs/ai/$s.err.log)"
  fi
done
stack_unlock

echo "  loading $MODEL_LABEL (~16 GB from SSD, 20–60 s)…"
m=000; g=000; u=000
for i in {1..180}; do
  m=$(curl -s -o /dev/null -w "%{http_code}" -m 1 "http://127.0.0.1:$MODEL_PORT/health" 2>/dev/null)
  g=$(curl -s -o /dev/null -w "%{http_code}" -m 1 http://127.0.0.1:4000/health/liveliness 2>/dev/null)
  u=$(curl -s -o /dev/null -w "%{http_code}" -m 1 http://127.0.0.1:3200 2>/dev/null)
  [[ "$m" == "200" && "$g" == "200" && "$u" != "000" ]] && break
  # A service that has already exited will not answer in three minutes either.
  if (( i > 3 )); then
    for s in model litellm chat-ui; do
      running $s && continue
      # Name the log, don't print it: the model's log holds message previews.
      echo "  ERROR     com.asher.$s stopped while starting. See ~/Library/Logs/ai/$s.err.log"
      echo "────────────────────────────────────────────"
      exit 1
    done
  fi
  sleep 1
done
echo "  model=$m  gateway=$g  ui=$u"
if [[ "$m" == "200" && "$g" == "200" ]]; then echo "  ready ✓  → http://localhost:3200"
else echo "  WARNING: not fully ready yet — run ~/ai-lab/bin/status.sh"; fi
echo "────────────────────────────────────────────"
exit 0
