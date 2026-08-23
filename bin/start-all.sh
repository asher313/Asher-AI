#!/bin/zsh
# Start the always-on services. On-demand lanes stay off (memory rule).
set -u
U=$(id -u); LA="$HOME/Library/LaunchAgents"
print -r -- "── Starting Asher AI ──────────────────────"
for s in vllm-general vllm-fast litellm rag chat-ui; do
  [[ -f "$LA/com.asher.$s.plist" ]] || continue
  if launchctl bootstrap "gui/$U" "$LA/com.asher.$s.plist" 2>/dev/null; then
    print -r -- "  started      com.asher.$s"
  else
    launchctl kickstart "gui/$U/com.asher.$s" 2>/dev/null \
      && print -r -- "  restarted    com.asher.$s" \
      || print -r -- "  ERROR        com.asher.$s"
  fi
done
print -r -- "  waiting for the model to load…"
gen=000; ui=000
for i in {1..150}; do
  gen=$(curl -s -o /dev/null -w "%{http_code}" -m 1 http://127.0.0.1:8200/health 2>/dev/null)
  ui=$(curl -s -o /dev/null -w "%{http_code}" -m 1 http://127.0.0.1:3200 2>/dev/null)
  [[ "$gen" == "200" && "$ui" != "000" ]] && break
  sleep 1
done
[[ "$gen" == "200" ]] && print -r -- "  ready ✓" || print -r -- "  WARNING: model still loading — check ~/Library/Logs/ai/"
exit 0
