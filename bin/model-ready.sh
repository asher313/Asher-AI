#!/bin/zsh
# model-ready.sh — exit 0 only if the model in config/model.env is FULLY in the local
# Hugging Face cache (every shard the index lists, no .incomplete blobs). start-all.sh
# gates on this so a half-downloaded model produces one clear line, not a traceback loop.
set -u
source "$HOME/ai-lab/config/model.env"
if [[ -d "$MODEL_REPO" ]]; then
  SNAP="$MODEL_REPO"            # local serving copy (see config/model.env)
else
  HUB="$HOME/.cache/huggingface/hub/models--${MODEL_REPO//\//--}"
  [[ -d "$HUB/snapshots" ]] || { echo "model not downloaded: $MODEL_REPO  → run: ~/ai-lab/.venv/bin/hf download $MODEL_REPO"; exit 1; }
  if ls "$HUB"/blobs/*.incomplete >/dev/null 2>&1; then echo "model download still in progress ($(du -sh "$HUB/blobs" | cut -f1) so far)"; exit 1; fi
  SNAP=$(ls -d "$HUB"/snapshots/*/ | head -1)
fi
"$HOME/ai-lab/.venv/bin/python" - "$SNAP" <<'PY'
import json, os, sys
snap = sys.argv[1]
need = {"config.json", "tokenizer.json"}
idx = os.path.join(snap, "model.safetensors.index.json")
if os.path.exists(idx):
    need |= set(json.load(open(idx))["weight_map"].values())
else:
    need.add("model.safetensors")
missing = [f for f in sorted(need) if not os.path.exists(os.path.join(snap, f))]
if missing:
    print("model incomplete — missing:", ", ".join(missing[:5]), "…" if len(missing) > 5 else ""); sys.exit(1)
size = sum(os.path.getsize(os.path.realpath(os.path.join(snap, f))) for f in need) / 2**30
print(f"model ready: {len(need)} files, {size:.1f} GiB")
PY
