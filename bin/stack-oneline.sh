#!/bin/zsh
set -u
U=$(id -u)
dot() { [[ -f "$HOME/Library/LaunchAgents/com.asher.$1.plist" ]] || return
        launchctl print "gui/$U/com.asher.$1" 2>/dev/null | grep -q 'pid =' && printf "●" || printf "○"; }
out="general $(dot vllm-general)"
[[ -f "$HOME/Library/LaunchAgents/com.asher.vllm-fast.plist" ]] && out="$out | fast $(dot vllm-fast)"
[[ -f "$HOME/Library/LaunchAgents/com.asher.vllm-coder.plist" ]] && out="$out | coder $(dot vllm-coder)"
[[ -f "$HOME/Library/LaunchAgents/com.asher.vllm-unfiltered.plist" ]] && out="$out | unfiltered $(dot vllm-unfiltered)"
printf "%s | gateway %s | app %s | knowledge %s" "$out" "$(dot litellm)" "$(dot chat-ui)" "$(dot rag)"
