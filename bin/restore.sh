#!/bin/zsh
# macOS Background Task Management sometimes deregisters user LaunchAgents.
# When that happens `kickstart` fails because there's nothing to start.
# bootstrap re-registers; this script is the fix-everything button.
U=$(id -u); LA="$HOME/Library/LaunchAgents"
for s in vllm-general vllm-fast litellm rag chat-ui; do
  [[ -f "$LA/com.asher.$s.plist" ]] || continue
  launchctl bootstrap "gui/$U" "$LA/com.asher.$s.plist" 2>/dev/null
  launchctl kickstart "gui/$U/com.asher.$s" 2>/dev/null && print -r -- "restored $s"
done
for s in vllm-coder vllm-unfiltered; do
  [[ -f "$LA/com.asher.$s.plist" ]] || continue
  launchctl bootstrap "gui/$U" "$LA/com.asher.$s.plist" 2>/dev/null
  print -r -- "registered $s (on-demand)"
done
print -r -- "Tip: System Settings → General → Login Items → allow 'Asher AI' items in the background."
