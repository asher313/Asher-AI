#!/bin/zsh
# Is Asher AI healthy? One command, plain answers.
U=$(id -u)
print -r -- "── Asher AI status ─────────────────────────"
for svc in vllm-general vllm-fast vllm-coder vllm-unfiltered litellm chat-ui rag; do
  [[ -f "$HOME/Library/LaunchAgents/com.asher.$svc.plist" ]] || continue
  pid=$(launchctl print gui/$U/com.asher.$svc 2>/dev/null | awk '/pid =/{print $3}')
  if [[ -n "$pid" ]]; then print -r -- "● com.asher.$svc  running (pid $pid)"
  elif launchctl print gui/$U/com.asher.$svc >/dev/null 2>&1; then print -r -- "○ com.asher.$svc  stopped"
  else print -r -- "✗ com.asher.$svc  NOT REGISTERED — run ~/ai-lab/bin/restore.sh"; fi
done
print -r -- "── endpoints ──"
for e in "gateway:4000/health/liveliness" "knowledge:8800/stats" "app:3200"; do
  name=${e%%:*}; url="http://127.0.0.1:${e#*:}"
  printf "%-10s HTTP %s\n" "$name" "$(curl -s -o /dev/null -m 3 -w '%{http_code}' "$url")"
done
print -r -- "── memory ──"
sysctl vm.swapusage | sed 's/vm.swapusage: //'
print -r -- "(swap over ~2 GB while chatting = one model too many is loaded)"
print -r -- "── biggest memory users ──"
top -l 1 -o mem -n 6 -stats mem,cmprs,command 2>/dev/null | tail -7
