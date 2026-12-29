#!/bin/zsh
# serve.sh <model> <port> [extra vllm-mlx flags] — run one model server.
#
#  • Tuning flags come from ~/ai-lab/config/serve-opts, for every lane.
#  • vllm-mlx logs the start of each message you send. That line is dropped here
#    so your prompts never reach the log files.
set -eu
MODEL="$1"; PORT="$2"; shift 2
OPTS=()
CONF="$HOME/ai-lab/config/serve-opts"
[[ -f "$CONF" ]] && OPTS=(${=$(grep -v '^[[:space:]]*#' "$CONF" || true)})
export HF_HUB_DISABLE_TELEMETRY=1 DO_NOT_TRACK=1
exec "$HOME/ai-lab/.venv/bin/vllm-mlx" serve "$MODEL" --port "$PORT" --host 127.0.0.1 "${OPTS[@]}" "$@" \
  2> >(grep --line-buffered -v 'last user message preview' >&2)
