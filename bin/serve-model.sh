#!/bin/zsh
# serve-model.sh — the one command that runs the model. launchd execs this.
# Rule (vault 03 — Inference Engine): ALWAYS `vllm-mlx serve`, never mlx_lm.server.
set -eu
source "$HOME/ai-lab/config/model.env"
export HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 TOKENIZERS_PARALLELISM=false
exec "$HOME/ai-lab/.venv/bin/vllm-mlx" serve "$MODEL_REPO" \
  --served-model-name "$MODEL_ALIAS" --host 127.0.0.1 --port "$MODEL_PORT" --offline \
  --enable-prefix-cache --cache-memory-mb "$CACHE_MEMORY_MB" \
  --kv-cache-quantization --kv-cache-quantization-bits 8 \
  --enable-auto-tool-choice --tool-call-parser "$TOOL_PARSER" --reasoning-parser "$REASONING_PARSER" \
  --default-chat-template-kwargs "{\"enable_thinking\": $THINKING}" \
  --max-tokens "$MAX_TOKENS" --max-request-tokens "$MAX_REQUEST_TOKENS" \
  --gpu-memory-utilization "$GPU_MEMORY_UTILIZATION"
