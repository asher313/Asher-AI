#!/bin/zsh
# make-serving-copy.sh — build the TEXT-ONLY serving copy in ~/ai-lab/models/<name> from the
# Hugging Face cache. Unchanged shards are symlinks; only shards that carry dropped tensors
# are rewritten; config.json is rewritten without the vision block.
#
# WHY (2026-09-05, verified): the underlotus oQ4e checkpoint is in mlx-lm layout (norm weights
# already +1-shifted) and keeps its MTP head + vision tower inside the shards.
#   • mlx-lm 0.31.3 qwen3_5.sanitize(): "any 'mtp.' key" ⇒ assumes raw HF layout ⇒ adds +1 to
#     every norm again ⇒ gibberish.                                → drop the MTP tensors
#   • mlx-vlm 0.6.4 qwen3_5.sanitize(): adds +1 to every norm UNCONDITIONALLY ⇒ gibberish, and
#     vllm-mlx routes any local dir whose config has `vision_config` through mlx-vlm.
#                                                                  → drop vision tensors + config keys
# Result: vllm-mlx takes the mlx-lm text path, which loads this checkpoint correctly.
# Cost: no image input (vision was never part of the v3 requirement).
set -eu
source "$HOME/ai-lab/config/model.env"
SRC="${1:-$MODEL_SOURCE}"; DST="${2:-$MODEL_REPO}"
export HF_HUB_OFFLINE=1
"$HOME/ai-lab/.venv/bin/python" - "$SRC" "$DST" <<'PY'
import glob, json, os, shutil, sys, time
import mlx.core as mx
src, dst = sys.argv[1], os.path.expanduser(sys.argv[2])
snaps = glob.glob(os.path.expanduser(f"~/.cache/huggingface/hub/models--{src.replace('/', '--')}/snapshots/*/"))
if not snaps: sys.exit(f"{src} is not in the local cache — run: hf download {src}")
snap = snaps[0].rstrip("/")
if os.path.isdir(dst): shutil.rmtree(dst)
os.makedirs(dst)
idx = json.load(open(f"{snap}/model.safetensors.index.json")); wm = idx["weight_map"]
def drop(k): return ".mtp." in k or k.startswith(("vision_tower.", "model.visual.", "visual.", "model.vision_tower."))
drop_keys = {k for k in wm if drop(k)}; touched = {wm[k] for k in drop_keys}
SKIP = {"model.safetensors.index.json", "config.json", "preprocessor_config.json", "video_preprocessor_config.json", "processor_config.json"}
for f in sorted(os.listdir(snap)):
    if f in touched or f in SKIP: continue
    os.symlink(os.path.realpath(f"{snap}/{f}"), f"{dst}/{f}")
for shard in sorted(touched):
    t = time.time(); tensors, meta = mx.load(f"{snap}/{shard}", return_metadata=True)
    kept = {k: v for k, v in tensors.items() if k not in drop_keys}
    mx.save_safetensors(f"{dst}/{shard}", kept, metadata=meta or {"format": "mlx"})
    print(f"rewrote {shard}: dropped {len(tensors)-len(kept)} tensors, kept {len(kept)} ({time.time()-t:.1f}s)")
idx["weight_map"] = {k: v for k, v in wm.items() if k not in drop_keys}
idx.setdefault("metadata", {})["asher_ai_note"] = f"text-only serving copy (MTP + vision tensors removed) by make-serving-copy.sh; source {src}"
json.dump(idx, open(f"{dst}/model.safetensors.index.json", "w"), indent=2)
cfg = json.load(open(f"{snap}/config.json"))
for k in ("vision_config", "image_token_id", "video_token_id", "vision_start_token_id", "vision_end_token_id", "position_id_per_seconds", "seconds_per_chunk"):
    cfg.pop(k, None)
cfg["architectures"] = ["Qwen3_5ForCausalLM"]            # text-only: vllm-mlx must take the mlx-lm path
cfg.get("text_config", {})["mtp_num_hidden_layers"] = 0   # no MTP head in this copy
cfg["_asher_ai_note"] = f"text-only serving copy of {src}; see ~/ai-lab/bin/make-serving-copy.sh"
json.dump(cfg, open(f"{dst}/config.json", "w"), indent=2)
size = sum(os.path.getsize(os.path.realpath(f"{dst}/{f}")) for f in os.listdir(dst)) / 2**30
print(f"serving copy: {dst}  ({len(drop_keys)} tensors removed, {size:.1f} GiB, {len(os.listdir(dst))} files)")
PY
