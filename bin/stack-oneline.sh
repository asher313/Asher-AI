#!/bin/zsh
# stack-oneline.sh — one-line truth for the control panel: ● = answering, ○ = down.
# Probes the ports (a registered-but-idle agent must NOT show as up).
set -u
source "$HOME/ai-lab/config/model.env"
probe() { [[ "$(curl -s -o /dev/null -w '%{http_code}' -m 1 "$1" 2>/dev/null)" == "200" ]] && printf "●" || printf "○"; }
printf "model %s | gateway %s | ui %s | knowledge %s" \
  "$(probe "http://127.0.0.1:$MODEL_PORT/health")" \
  "$(probe http://127.0.0.1:4000/health/liveliness)" \
  "$(probe http://127.0.0.1:3200)" \
  "$(probe http://127.0.0.1:8800/stats)"
