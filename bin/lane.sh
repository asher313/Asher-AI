#!/bin/zsh
# lane.sh <coder|unfiltered> <on|off>
#
# On-demand model lanes. Only one may run at a time.
#
# HEAVY lanes (a model too big to sit beside the general model) additionally
# park the general model while they run, and restore it on the way out — this
# is what lets a 36 GB Mac run a 27B specialist at all.
set -u
U=$(id -u); LA="$HOME/Library/LaunchAgents"
LANE="${1:-}"; ACTION="${2:-}"
case "$LANE" in coder) PORT=8201 ;; unfiltered) PORT=8204 ;; *) print -r -- "usage: lane.sh <coder|unfiltered> <on|off>"; exit 1 ;; esac
[[ "$ACTION" == "on" || "$ACTION" == "off" ]] || { print -r -- "usage: lane.sh $LANE <on|off>"; exit 1; }
PLIST="$LA/com.asher.vllm-$LANE.plist"
[[ -f "$PLIST" ]] || { print -r -- "The $LANE lane isn't installed on this Mac."; exit 1; }

HEAVY=0
[[ -f "$HOME/ai-lab/config/heavy-lanes" ]] && grep -qx "$LANE" "$HOME/ai-lab/config/heavy-lanes" && HEAVY=1

up() { curl -s -o /dev/null -m 2 "http://127.0.0.1:$1/v1/models"; }

if [[ "$ACTION" == "on" ]]; then
  # stop any other on-demand lane
  for other in coder unfiltered; do
    [[ "$other" == "$LANE" ]] && continue
    [[ -f "$LA/com.asher.vllm-$other.plist" ]] || continue
    launchctl kill SIGTERM "gui/$U/com.asher.vllm-$other" 2>/dev/null
  done
  if (( HEAVY )); then
    print -r -- "This model is too large to run alongside the everyday model."
    print -r -- "Parking the everyday model to make room…"
    launchctl bootout "gui/$U/com.asher.vllm-general" 2>/dev/null
    sleep 2
  fi
  launchctl bootstrap "gui/$U" "$PLIST" 2>/dev/null
  launchctl kickstart "gui/$U/com.asher.vllm-$LANE" 2>/dev/null
  print -r -- "Starting the $LANE model (~30s to load)…"
  for i in {1..60}; do up "$PORT" && { print -r -- "Ready."; exit 0; }; sleep 1; done
  print -r -- "Still loading — check ~/Library/Logs/ai/vllm-$LANE.err.log"
else
  launchctl kill SIGTERM "gui/$U/com.asher.vllm-$LANE" 2>/dev/null
  print -r -- "Stopped the $LANE model."
  if (( HEAVY )); then
    sleep 2
    print -r -- "Bringing the everyday model back…"
    launchctl bootstrap "gui/$U" "$LA/com.asher.vllm-general.plist" 2>/dev/null
    launchctl kickstart "gui/$U/com.asher.vllm-general" 2>/dev/null
    for i in {1..90}; do curl -s -o /dev/null -m 1 http://127.0.0.1:8200/health && { print -r -- "Ready."; break; }; sleep 1; done
  fi
fi
