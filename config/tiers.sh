#!/bin/zsh
# ─────────────────────────────────────────────────────────────────────────────
#  Asher AI — hardware tiers
#
#  This file is the ONLY place model choices live. To upgrade a model, edit the
#  repo id here and re-run install.sh — nothing else changes.
#
#  Sizing rule: a 4-bit model needs roughly (params × 0.55) GB resident, plus
#  a KV cache that grows with context. Always leave ~10 GB for macOS + apps.
#
#  LANE TYPES
#    always-on : general + fast. Loaded at login, stay resident.
#    on-demand : coder. Starts when you pick it; only ONE on-demand lane at a time.
#    heavy     : an on-demand lane so large it cannot coexist with the general
#                model. Starting it STOPS the general model first, and stopping
#                it brings the general model back. This is how a small Mac can
#                still run a big specialist.
#
#  Verified against Hugging Face on 2026-08-23.
# ─────────────────────────────────────────────────────────────────────────────

apply_tier() {
  local tier="$1"

  # Defaults shared by every tier
  CONTEXT_TOKENS=32768
  GENERAL_EXTRA_OPTS="--tool-call-parser qwen --enable-auto-tool-choice --reasoning-parser qwen3"
  FAST_EXTRA_OPTS="--tool-call-parser qwen --enable-auto-tool-choice"
  UNCENSORED_HEAVY=0

  case "$tier" in

  # ───────────────────────────────────────────────────────────────────────────
  16)
    # 16 GB: one small brain, no specialists. ~11 GB resident leaves 5 GB for macOS.
    GENERAL_MODEL="mlx-community/Qwen3-4B-Instruct-2507-4bit"
    GENERAL_LABEL="Qwen3-4B Instruct"
    GENERAL_GB=2.3

    # The 4B is fast enough to route for itself — no separate fast lane.
    FAST_MODEL=""; FAST_LABEL=""; FAST_GB=""

    CODER_MODEL=""; CODER_LABEL=""; CODER_GB=""

    # Hermes-4-14B is tool-use-tuned at the base, so abliteration costs less
    # agentic ability here than on a general chat model.
    UNCENSORED_MODEL="divinetribe/Hermes-4-14B-abliterated-4bit-mlx"
    UNCENSORED_LABEL="Hermes-4-14B (unfiltered)"
    UNCENSORED_GB=8
    UNCENSORED_HEAVY=1          # 2.3 + 8 is fine, but 8 GB + macOS on 16 GB is not
    CONTEXT_TOKENS=16384        # smaller KV cache to stay off swap
    ;;

  # ───────────────────────────────────────────────────────────────────────────
  24)
    # 24 GB: a real general model + a tiny router. ~10.5 GB resident.
    GENERAL_MODEL="mlx-community/Qwen3-14B-4bit"
    GENERAL_LABEL="Qwen3-14B"
    GENERAL_GB=8

    FAST_MODEL="mlx-community/Qwen3-4B-Instruct-2507-4bit"
    FAST_LABEL="Qwen3-4B Instruct"
    FAST_GB=2.3

    CODER_MODEL=""; CODER_LABEL=""; CODER_GB=""

    UNCENSORED_MODEL="divinetribe/Hermes-4-14B-abliterated-4bit-mlx"
    UNCENSORED_LABEL="Hermes-4-14B (unfiltered)"
    UNCENSORED_GB=8
    UNCENSORED_HEAVY=1
    ;;

  # ───────────────────────────────────────────────────────────────────────────
  36)
    # 36 GB: the reference build. 16 + 2.3 = 18.3 GB always-on, ~17 GB free.
    #
    # Qwen3-30B-A3B is a Mixture-of-Experts model: 30B total parameters but only
    # ~3B active per token, so it reads 3B worth of weights per token. That is
    # why it hits ~119 tok/s while a dense 30B crawls at ~15.
    GENERAL_MODEL="mlx-community/Qwen3-30B-A3B-Instruct-2507-4bit"
    GENERAL_LABEL="Qwen3-30B-A3B (MoE)"
    GENERAL_GB=16

    # Qwen3-4B replaces Gemma3-4B as the router: same speed class, but it can
    # actually emit tool calls, which Gemma3-4B cannot. Agent mode needs that.
    FAST_MODEL="mlx-community/Qwen3-4B-Instruct-2507-4bit"
    FAST_LABEL="Qwen3-4B Instruct"
    FAST_GB=2.3

    CODER_MODEL="mlx-community/Qwen2.5-Coder-7B-Instruct-4bit"
    CODER_LABEL="Qwen2.5-Coder-7B"
    CODER_GB=4.3

    # Best abliterated model available (verified 2026-08-23): a full 27B with
    # the vision tower left unquantized, and by far the most-adopted 2026
    # abliterated MLX conversion. At 15 GB it cannot sit beside the 16 GB
    # general model, so it runs as a HEAVY lane: turning it on parks the
    # general model, turning it off brings it back.
    UNCENSORED_MODEL="orcarouter/Qwen3.8-27B-Uncensored-MLX"
    UNCENSORED_LABEL="Qwen3.8-27B Uncensored"
    UNCENSORED_GB=15
    UNCENSORED_HEAVY=1
    ;;

  # ───────────────────────────────────────────────────────────────────────────
  64)
    # 64 GB+: everything can be resident, and the uncensored lane can be an MoE.
    GENERAL_MODEL="mlx-community/Qwen3.6-35B-A3B-4bit"
    GENERAL_LABEL="Qwen3.6-35B-A3B (MoE)"
    GENERAL_GB=20.4

    FAST_MODEL="mlx-community/Qwen3-4B-Instruct-2507-4bit"
    FAST_LABEL="Qwen3-4B Instruct"
    FAST_GB=2.3

    CODER_MODEL="mlx-community/Qwen3-Coder-30B-A3B-Instruct-4bit"
    CODER_LABEL="Qwen3-Coder-30B-A3B (MoE)"
    CODER_GB=17.2

    # Heretic-pipeline abliteration: automated optimization that keeps the
    # model's output distribution far closer to the original than hand-tuned
    # methods (KL divergence ~0.01 vs ~0.45), at the same refusal rate.
    UNCENSORED_MODEL="Youssofal/Qwen3.6-35B-A3B-Abliterated-Heretic-MLX-4bit"
    UNCENSORED_LABEL="Qwen3.6-35B-A3B Uncensored (Heretic)"
    UNCENSORED_GB=24.6
    UNCENSORED_HEAVY=0          # 64 GB can hold general + this simultaneously
    CONTEXT_TOKENS=65536
    ;;

  *)
    print -r -- "Unknown tier: $tier (expected 16, 24, 36, or 64)" >&2
    return 1
    ;;
  esac

  # ── OPTIONAL: make the uncensored model your everyday default ──────────────
  # Set ASHER_UNCENSORED_DEFAULT=1 before running install.sh to swap the
  # general lane for the abliterated one.
  #
  # Understand the trade first. Removing refusals works by erasing the
  # "refusal direction" from the weights, and that direction is entangled with
  # hedging and uncertainty. The result answers everything — including things
  # it does not know — with the same confidence. It is a worse everyday
  # assistant and a worse tool-caller. Recommended setup is the default below:
  # a strong standard model for daily work, one click away from the unfiltered
  # one when you actually need it.
  if [[ "${ASHER_UNCENSORED_DEFAULT:-0}" == "1" && -n "$UNCENSORED_MODEL" ]]; then
    GENERAL_MODEL="$UNCENSORED_MODEL"
    GENERAL_LABEL="$UNCENSORED_LABEL"
    GENERAL_GB="$UNCENSORED_GB"
    GENERAL_EXTRA_OPTS="--tool-call-parser qwen --enable-auto-tool-choice"
    UNCENSORED_MODEL=""; UNCENSORED_LABEL=""; UNCENSORED_GB=""
    UNCENSORED_HEAVY=0
  fi

  # ── derived totals (used by the installer's disk check + summary) ──────────
  TOTAL_DOWNLOAD_GB=$(( ${GENERAL_GB:-0} + ${FAST_GB:-0} + ${CODER_GB:-0} + ${UNCENSORED_GB:-0} ))
  TOTAL_DOWNLOAD_GB=${TOTAL_DOWNLOAD_GB%.*}
  RESIDENT_GB=$(( ${GENERAL_GB:-0} + ${FAST_GB:-0} ))
  RESIDENT_GB=${RESIDENT_GB%.*}
  return 0
}
