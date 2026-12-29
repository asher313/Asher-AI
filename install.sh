#!/bin/zsh
# ─────────────────────────────────────────────────────────────────────────────
#  Asher AI — Installation Wizard
#  A private, local ChatGPT/Claude-style app for Apple Silicon Macs.
#  Nothing leaves your machine. No subscription. No account.
#
#  Usage:   ./install.sh            (interactive wizard)
#           ./install.sh --yes      (accept all defaults, no prompts)
#           ./install.sh --tier 24  (force a RAM tier: 16 | 24 | 36 | 64)
#           ./install.sh --uninstall
#
#  Safe to re-run: every step is idempotent and resumable.
# ─────────────────────────────────────────────────────────────────────────────
set -u
set -o pipefail

REPO_DIR="${0:A:h}"
LAB="$HOME/ai-lab"
LOGDIR="$HOME/Library/Logs/ai"
LA="$HOME/Library/LaunchAgents"
STATE="$LAB/.install-state"
VENV="$LAB/.venv"
PY_VERSION="3.12"

AUTO_YES=0
FORCE_TIER=""
DO_UNINSTALL=0
SKIP_MODELS=0

# ── pretty output ────────────────────────────────────────────────────────────
if [[ -t 1 ]]; then
  B=$'\e[1m'; DIM=$'\e[2m'; R=$'\e[0m'
  GRN=$'\e[32m'; YLW=$'\e[33m'; RED=$'\e[31m'; CYN=$'\e[36m'
else
  B=""; DIM=""; R=""; GRN=""; YLW=""; RED=""; CYN=""
fi
say()   { print -r -- "$@"; }
step()  { print -r -- ""; print -r -- "${B}${CYN}▸ $*${R}"; }
ok()    { print -r -- "  ${GRN}✓${R} $*"; }
warn()  { print -r -- "  ${YLW}!${R} $*"; }
die()   { print -r -- ""; print -r -- "  ${RED}✗ $*${R}"; print -r -- ""; exit 1; }
# Is there a human at the keyboard? If not we must NOT invent an answer — an
# unattended run could start a 40 GB download nobody approved.
# Probe the terminal rather than stat it: /dev/tty can exist and still be
# unopenable (sandboxes, CI, `curl | sh`), and a blind read there hangs forever.
INTERACTIVE=0
TTY_OK=0
if { : < /dev/tty; } 2>/dev/null; then TTY_OK=1; fi
if [[ -t 0 ]] || (( TTY_OK )); then INTERACTIVE=1; fi

ask() {  # ask "Question?" "default"  -> echoes answer
  local q="$1" def="${2:-y}" reply
  if (( AUTO_YES )); then print -r -- "$def"; return; fi
  if (( ! INTERACTIVE )); then
    print -r -- "__NOTTY__"; return
  fi
  if (( TTY_OK )); then
    printf "  %s [%s]: " "$q" "$def" > /dev/tty
    read -r reply < /dev/tty || reply=""
  else
    printf "  %s [%s]: " "$q" "$def"
    read -r reply || reply=""
  fi
  print -r -- "${reply:-$def}"
}
# Turn an answer into a decision. Anything that isn't a clear yes is a no.
confirm() { local a; a="$(ask "$1" "${2:-y}")"; [[ "$a" == y* || "$a" == Y* ]] }
mark() { print -r -- "$1" >> "$STATE"; }
done_before() { [[ -f "$STATE" ]] && grep -qx "$1" "$STATE"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|-y)     AUTO_YES=1 ;;
    --tier)       FORCE_TIER="${2:-}"; shift ;;
    --uninstall)  DO_UNINSTALL=1 ;;
    --skip-models) SKIP_MODELS=1 ;;
    -h|--help)    sed -n '2,16p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

# ── banner ───────────────────────────────────────────────────────────────────
cat <<'BANNER'

    ✦  A S H E R   A I
       Your own private AI, running entirely on your Mac.

BANNER

# ─────────────────────────────────────────────────────────────────────────────
#  UNINSTALL
# ─────────────────────────────────────────────────────────────────────────────
if (( DO_UNINSTALL )); then
  step "Uninstalling Asher AI"
  for s in vllm-general vllm-fast vllm-coder vllm-unfiltered litellm chat-ui rag vault-ingest; do
    launchctl bootout "gui/$(id -u)/com.asher.$s" 2>/dev/null && ok "stopped com.asher.$s"
    rm -f "$LA/com.asher.$s.plist"
  done
  rm -rf "$HOME/Applications/Asher AI.app"
  ok "Removed services and the app."
  say ""
  say "  Left in place (delete manually if you want the disk space back):"
  say "    $LAB                      — your projects, skills, config"
  say "    ~/.cache/huggingface/hub  — downloaded models (can be many GB)"
  say ""
  exit 0
fi

# ─────────────────────────────────────────────────────────────────────────────
#  1. HARDWARE CHECK  — decide what this Mac can actually run
# ─────────────────────────────────────────────────────────────────────────────
step "Checking your hardware"

# A single-model setup (config/model.env) uses the same folder, service names and
# ports. Installing over it would replace its scripts and app without asking.
if [[ -f "$LAB/config/model.env" ]]; then
  die "$LAB holds a single-model setup (config/model.env) that this installer
    would overwrite. Move or rename that folder first if you want to replace it."
fi

ARCH="$(uname -m)"
[[ "$ARCH" == "arm64" ]] || die "Asher AI requires an Apple Silicon Mac (M1 or newer).
    This Mac reports '$ARCH'. Intel Macs cannot run the MLX inference engine."

CHIP="$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo 'Apple Silicon')"
RAM_GB=$(( $(sysctl -n hw.memsize) / 1073741824 ))
MACOS="$(sw_vers -productVersion)"
MACOS_MAJOR="${MACOS%%.*}"
DISK_FREE_GB=$(df -g / | awk 'NR==2 {print $4}')

ok "Chip:    $CHIP"
ok "Memory:  ${RAM_GB} GB unified"
ok "macOS:   $MACOS"
ok "Free disk: ${DISK_FREE_GB} GB"

(( MACOS_MAJOR >= 14 )) || die "macOS 14 (Sonoma) or newer is required. This Mac is on $MACOS."

# ── pick a tier ──────────────────────────────────────────────────────────────
# Tiers are about UNIFIED MEMORY: the model must fit in RAM alongside macOS.
# Rule of thumb: a 4-bit model needs roughly (params x 0.55) GB, and you must
# leave ~10 GB for macOS and your apps.
if [[ -n "$FORCE_TIER" ]]; then
  TIER="$FORCE_TIER"
  warn "Tier forced to ${TIER} GB by --tier (auto-detected: ${RAM_GB} GB)"
elif   (( RAM_GB >= 60 )); then TIER=64
elif   (( RAM_GB >= 32 )); then TIER=36
elif   (( RAM_GB >= 22 )); then TIER=24
elif   (( RAM_GB >= 15 )); then TIER=16
else
  die "Asher AI needs at least 16 GB of unified memory. This Mac has ${RAM_GB} GB.
    A local LLM simply cannot fit in less without swapping constantly."
fi

# ── tier table ───────────────────────────────────────────────────────────────
# GENERAL = the everyday brain (always hot)
# FAST    = tiny router/classifier (always hot, must support tool-calling)
# CODER   = on-demand coding lane        ("" = skip on this tier)
# UNCENSORED = on-demand no-guardrails lane ("" = skip on this tier)
source "$REPO_DIR/config/tiers.sh"
apply_tier "$TIER"

if [[ -d "$LAB/.venv" || -f "$LA/com.asher.litellm.plist" ]]; then
  say ""
  warn "Asher AI is already installed on this Mac."
  say  "    Continuing will update it in place: models for this tier are added,"
  say  "    services are re-registered, and the app is rebuilt."
  say  "    Your chats, projects, skills and gateway key are kept."
fi

say ""
say "  ${B}Your configuration — Tier ${TIER} GB${R}"
say "  ${DIM}────────────────────────────────────────────────────────────${R}"
printf "  %-12s %s\n" "General:"  "$GENERAL_LABEL  ${DIM}(${GENERAL_GB} GB, always on)${R}"
printf "  %-12s %s\n" "Fast:"     "${FAST_LABEL:-—}  ${DIM}${FAST_GB:+(${FAST_GB} GB, always on)}${R}"
[[ -n "$CODER_MODEL" ]]      && printf "  %-12s %s\n" "Coding:"     "$CODER_LABEL  ${DIM}(${CODER_GB} GB, on demand)${R}"
[[ -n "$UNCENSORED_MODEL" ]] && printf "  %-12s %s\n" "Unfiltered:" "$UNCENSORED_LABEL  ${DIM}(${UNCENSORED_GB} GB, on demand)${R}"
say "  ${DIM}────────────────────────────────────────────────────────────${R}"
printf "  %-12s ~%s GB download, ~%s GB resident while running\n" "Total:" "$TOTAL_DOWNLOAD_GB" "$RESIDENT_GB"
say ""

NEED_DISK=$(( TOTAL_DOWNLOAD_GB + 15 ))
if (( DISK_FREE_GB < NEED_DISK )); then
  die "Not enough free disk. Need ~${NEED_DISK} GB, you have ${DISK_FREE_GB} GB.
    Free up space and re-run — the installer resumes where it stopped."
fi

if (( ! INTERACTIVE && ! AUTO_YES )); then
  die "This installer needs to ask you a couple of questions, but there's no
    terminal attached. Run it directly:
        ./install.sh
    or, to accept every default without prompting:
        ./install.sh --yes"
fi
confirm "Continue with this configuration? (y/n)" "y" \
  || { say "  Cancelled. Nothing was changed."; exit 0; }

# ─────────────────────────────────────────────────────────────────────────────
#  2. PREREQUISITES
# ─────────────────────────────────────────────────────────────────────────────
step "Installing prerequisites"

if ! xcode-select -p >/dev/null 2>&1; then
  warn "Apple Command Line Tools are required."
  say  "    A system dialog will open. Click Install, wait for it to finish,"
  say  "    then re-run this installer."
  xcode-select --install 2>/dev/null || true
  exit 1
fi
ok "Command Line Tools"

if ! command -v brew >/dev/null 2>&1; then
  confirm "Homebrew is not installed. Install it now? (y/n)" "y" \
    || die "Homebrew is required to install Node and uv."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" \
    || die "Homebrew installation failed."
  eval "$(/opt/homebrew/bin/brew shellenv)"
fi
[[ -x /opt/homebrew/bin/brew ]] && eval "$(/opt/homebrew/bin/brew shellenv)"
ok "Homebrew"

command -v node >/dev/null 2>&1 || { say "    installing node…"; brew install node >/dev/null 2>&1; }
NODE_MAJOR="$(node -v 2>/dev/null | sed 's/^v//; s/\..*//')"
[[ -n "$NODE_MAJOR" ]] && (( NODE_MAJOR >= 20 )) || die "Node 20+ required (found: $(node -v 2>/dev/null || echo none)). Run: brew upgrade node"
ok "Node $(node -v)"

if ! command -v uv >/dev/null 2>&1 && [[ ! -x "$HOME/.local/bin/uv" ]]; then
  say "    installing uv (fast Python package manager)…"
  curl -LsSf https://astral.sh/uv/install.sh | sh >/dev/null 2>&1 || die "uv installation failed."
fi
UV="$(command -v uv || echo "$HOME/.local/bin/uv")"
ok "uv $($UV --version 2>/dev/null | awk '{print $2}')"

# ─────────────────────────────────────────────────────────────────────────────
#  3. FOLDERS
# ─────────────────────────────────────────────────────────────────────────────
step "Creating the workspace"
umask 077   # logs, notes and chats are private to this account
mkdir -p "$LAB"/{bin,app,apps,servers/litellm,rag,skills,projects,data,agents} "$LOGDIR" "$LA"
chmod 700 "$LOGDIR"
ok "$LAB"
ok "$LOGDIR"

# ─────────────────────────────────────────────────────────────────────────────
#  4. PYTHON ENVIRONMENT
# ─────────────────────────────────────────────────────────────────────────────
step "Building the Python environment (this takes a few minutes)"
if [[ ! -d "$VENV" ]]; then
  "$UV" venv --python "$PY_VERSION" "$VENV" >/dev/null 2>&1 || die "Could not create the Python $PY_VERSION environment."
fi
ok "virtualenv: $VENV"

if ! done_before "pydeps"; then
  say "    installing inference + gateway + RAG packages…"
  # NOTE ON PINS — these are load-bearing, learned from real breakage:
  #   transformers >=5,<5.13  : 5.13+ breaks mlx-lm's imports (mlx-lm #1461)
  #   never use mlx_lm.server : GPU-stream threading bug — always `vllm-mlx serve`
  "$UV" pip install --python "$VENV/bin/python" -q \
      "vllm-mlx>=0.4.0" "mlx-lm>=0.31.3" "litellm[proxy]>=1.91.0" \
      "transformers>=5,<5.13" \
      "fastembed>=0.8.0" "qdrant-client>=1.18.0" \
      "fastapi>=0.115" "uvicorn[standard]>=0.30" \
      "huggingface_hub[cli]>=0.34" \
    || die "Python package installation failed. Re-run to resume."
  mark "pydeps"
fi
ok "Python packages installed"

# ─────────────────────────────────────────────────────────────────────────────
#  5. MODELS
# ─────────────────────────────────────────────────────────────────────────────
if (( SKIP_MODELS )); then
  warn "Skipping model downloads (--skip-models)"
else
step "Downloading models (~${TOTAL_DOWNLOAD_GB} GB — the long part; safe to interrupt and resume)"
download_model() {
  local repo="$1" label="$2"
  [[ -z "$repo" ]] && return 0
  if done_before "model:$repo"; then ok "$label ${DIM}(already downloaded)${R}"; return 0; fi
  say "    ↓ $label"
  say "      ${DIM}$repo${R}"
  if "$VENV/bin/hf" download "$repo" >/dev/null 2>&1; then
    mark "model:$repo"; ok "$label"
  else
    die "Download failed for $repo.
    Check your internet connection and re-run — completed downloads are kept."
  fi
}
download_model "$GENERAL_MODEL"    "$GENERAL_LABEL"
download_model "$FAST_MODEL"       "$FAST_LABEL"
download_model "$CODER_MODEL"      "$CODER_LABEL"
download_model "$UNCENSORED_MODEL" "$UNCENSORED_LABEL"
fi

# ─────────────────────────────────────────────────────────────────────────────
#  6. GATEWAY CONFIG + A FRESH LOCAL KEY
# ─────────────────────────────────────────────────────────────────────────────
step "Configuring the model gateway"

ENVF="$LAB/servers/litellm/.env"
if [[ ! -f "$ENVF" ]]; then
  # A brand-new key, generated on THIS machine. It never leaves it.
  KEY="sk-local-$(openssl rand -hex 16)"
  cat > "$ENVF" <<EOF
# Generated by the Asher AI installer on $(date +%F).
# This key is local to this Mac and is never sent anywhere.
LITELLM_MASTER_KEY=$KEY
# Optional: paste an Anthropic key here to enable the cloud lane.
# Leave blank to stay 100% local.
ANTHROPIC_API_KEY=
EOF
  chmod 600 "$ENVF"
  ok "Generated a private gateway key (stored 0600, never committed)"
else
  ok "Existing gateway key kept"
fi
KEY="$(grep '^LITELLM_MASTER_KEY=' "$ENVF" | cut -d= -f2-)"

# config.yaml — one entry per lane this tier actually has
{
  say "model_list:"
  say "  - model_name: local-general"
  say "    litellm_params:"
  say "      model: openai/$GENERAL_MODEL"
  say "      api_base: http://127.0.0.1:8200/v1"
  say "      api_key: \"EMPTY\""
  if [[ -n "$FAST_MODEL" ]]; then
  say "  - model_name: local-fast"
  say "    litellm_params:"
  say "      model: openai/$FAST_MODEL"
  say "      api_base: http://127.0.0.1:8202/v1"
  say "      api_key: \"EMPTY\""
  fi
  if [[ -n "$CODER_MODEL" ]]; then
  say "  - model_name: local-coder"
  say "    litellm_params:"
  say "      model: openai/$CODER_MODEL"
  say "      api_base: http://127.0.0.1:8201/v1"
  say "      api_key: \"EMPTY\""
  fi
  if [[ -n "$UNCENSORED_MODEL" ]]; then
  say "  - model_name: local-unfiltered"
  say "    litellm_params:"
  say "      model: openai/$UNCENSORED_MODEL"
  say "      api_base: http://127.0.0.1:8204/v1"
  say "      api_key: \"EMPTY\""
  fi
  say "  - model_name: claude-sonnet"
  say "    litellm_params:"
  say "      model: anthropic/claude-sonnet-4-5"
  say "      api_key: os.environ/ANTHROPIC_API_KEY"
  say ""
  say "router_settings:"
  say "  routing_strategy: simple-shuffle"
  say "  fallbacks:"
  [[ -n "$FAST_MODEL"  ]] && say "    - local-fast: [\"local-general\"]"
  [[ -n "$CODER_MODEL" ]] && say "    - local-coder: [\"local-general\"]"
  # NOTE: local-unfiltered deliberately has NO fallback. If the lane is off it
  # must fail loudly rather than silently answering from a different model.
  say ""
  say "general_settings:"
  say "  master_key: os.environ/LITELLM_MASTER_KEY"
} > "$LAB/servers/litellm/config.yaml"
ok "Routing table written"

# ─────────────────────────────────────────────────────────────────────────────
#  7. THE APP
# ─────────────────────────────────────────────────────────────────────────────
step "Building the chat app"
rsync -a --exclude node_modules --exclude .next --exclude '.env.local' \
      "$REPO_DIR/app/" "$LAB/apps/asher-chat-ui/"
cat > "$LAB/apps/asher-chat-ui/.env.local" <<EOF
LITELLM_BASE_URL=http://127.0.0.1:4000
LITELLM_MASTER_KEY=$KEY
EOF
chmod 600 "$LAB/apps/asher-chat-ui/.env.local"

# Tell the UI which lanes exist on this machine, so it never offers a model
# that isn't installed.
cat > "$LAB/apps/asher-chat-ui/lib/tier.json" <<EOF
{
  "tier": "$TIER",
  "general": { "model": "$GENERAL_MODEL", "label": "$GENERAL_LABEL" },
  "fast":    { "model": "$FAST_MODEL", "label": "$FAST_LABEL" },
  "coder":   { "model": "$CODER_MODEL", "label": "$CODER_LABEL", "heavy": $( (( ${CODER_HEAVY:-0} )) && echo true || echo false ) },
  "unfiltered": { "model": "$UNCENSORED_MODEL", "label": "$UNCENSORED_LABEL", "heavy": $( (( UNCENSORED_HEAVY )) && echo true || echo false ) },
  "contextTokens": $CONTEXT_TOKENS
}
EOF

cd "$LAB/apps/asher-chat-ui"
say "    npm install…"
npm install --no-fund --no-audit --loglevel=error >/dev/null 2>&1 || die "npm install failed."
npx --yes next telemetry disable >/dev/null 2>&1 || true
say "    building…"
npm run build >/dev/null 2>&1 || die "The app failed to build. Run 'npm run build' in $LAB/apps/asher-chat-ui to see why."
ok "App built"

# RAG service + helper scripts
cp "$REPO_DIR/rag/app.py" "$LAB/rag/app.py"
cp "$REPO_DIR"/bin/*.sh "$REPO_DIR"/bin/*.py "$LAB/bin/" 2>/dev/null || true
chmod +x "$LAB"/bin/*.sh 2>/dev/null || true
mkdir -p "$LAB/config"
# Record which on-demand lanes are "heavy" (too large to run beside the general
# model). bin/lane.sh reads this to know when it must park the general model.
[[ -f "$LAB/config/serve-opts" ]] || cp "$REPO_DIR/config/serve-opts" "$LAB/config/serve-opts"
: > "$LAB/config/heavy-lanes"
(( UNCENSORED_HEAVY )) && [[ -n "$UNCENSORED_MODEL" ]] && print -r -- "unfiltered" >> "$LAB/config/heavy-lanes"
(( ${CODER_HEAVY:-0} )) && [[ -n "$CODER_MODEL" ]] && print -r -- "coder" >> "$LAB/config/heavy-lanes"
[[ -d "$REPO_DIR/skills" ]] && cp -n "$REPO_DIR"/skills/*.md "$LAB/skills/" 2>/dev/null || true
ok "Support services installed"

# ─────────────────────────────────────────────────────────────────────────────
#  8. BACKGROUND SERVICES (launchd)
# ─────────────────────────────────────────────────────────────────────────────
step "Registering background services"

write_plist() {  # write_plist <name> <exec-command> <run-at-load> [workdir]
  local name="$1" cmd="$2" runatload="$3" wd="${4:-$LAB}"
  cat > "$LA/com.asher.$name.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>com.asher.$name</string>
  <key>WorkingDirectory</key><string>$wd</string>
  <key>ProgramArguments</key>
  <array><string>/bin/zsh</string><string>-lc</string><string>$cmd</string></array>
  <key>RunAtLoad</key><$runatload/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/><key>Crashed</key><true/></dict>
  <key>StandardOutPath</key><string>$LOGDIR/$name.out.log</string>
  <key>StandardErrorPath</key><string>$LOGDIR/$name.err.log</string>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF
}

V="$VENV/bin"
# bin/serve.sh wraps every model server; tuning flags live in config/serve-opts.
write_plist vllm-general \
  "exec $LAB/bin/serve.sh $GENERAL_MODEL 8200 $GENERAL_EXTRA_OPTS" true
if [[ -n "$FAST_MODEL" ]]; then
  write_plist vllm-fast \
    "exec $LAB/bin/serve.sh $FAST_MODEL 8202 $FAST_EXTRA_OPTS" true
fi
if [[ -n "$CODER_MODEL" ]]; then
  write_plist vllm-coder \
    "exec $LAB/bin/serve.sh $CODER_MODEL 8201" false
fi
if [[ -n "$UNCENSORED_MODEL" ]]; then
  write_plist vllm-unfiltered \
    "exec $LAB/bin/serve.sh $UNCENSORED_MODEL 8204" false
fi
write_plist litellm \
  "set -a; source $LAB/servers/litellm/.env; set +a; exec $V/litellm --config $LAB/servers/litellm/config.yaml --port 4000 --host 127.0.0.1" true
write_plist rag \
  "exec $V/uvicorn app:app --host 127.0.0.1 --port 8800" true "$LAB/rag"
write_plist chat-ui \
  "exec $(command -v npm) run start" true "$LAB/apps/asher-chat-ui"

for s in vllm-general vllm-fast vllm-coder vllm-unfiltered litellm rag chat-ui; do
  [[ -f "$LA/com.asher.$s.plist" ]] || continue
  launchctl bootout "gui/$(id -u)/com.asher.$s" 2>/dev/null
  launchctl bootstrap "gui/$(id -u)" "$LA/com.asher.$s.plist" 2>/dev/null
done
ok "Services registered (they start automatically when you log in)"

# ─────────────────────────────────────────────────────────────────────────────
#  9. THE LAUNCHER APP
# ─────────────────────────────────────────────────────────────────────────────
step "Creating the Asher AI app"
mkdir -p "$HOME/Applications"
APP="$HOME/Applications/Asher AI.app"
rm -rf "$APP"
if osacompile -o "$APP" "$REPO_DIR/app-launcher/asher-ai-control.applescript" 2>/dev/null; then
  if [[ -f "$REPO_DIR/assets/asher-ai-icon.icns" ]]; then
    cp "$REPO_DIR/assets/asher-ai-icon.icns" "$APP/Contents/Resources/applet.icns"
  fi
  xattr -cr "$APP" 2>/dev/null || true
  codesign --force --deep --sign - "$APP" 2>/dev/null || true
  ok "Created: $APP"
else
  warn "Could not build the launcher app — you can still open http://localhost:3200"
fi

# ─────────────────────────────────────────────────────────────────────────────
#  10. VERIFY
# ─────────────────────────────────────────────────────────────────────────────
step "Starting up and verifying (the first model load takes 30–60 seconds)"

wait_for() {  # wait_for <url> <label> <seconds>
  local url="$1" label="$2" max="$3" i=0
  while (( i < max )); do
    if curl -s -o /dev/null -m 2 "$url"; then ok "$label"; return 0; fi
    sleep 2; (( i += 2 ))
    (( i % 20 == 0 )) && printf "      ${DIM}still waiting for %s (%ss)…${R}\n" "$label" "$i"
  done
  warn "$label did not come up in ${max}s — check $LOGDIR"
  return 1
}

FAILED=0
wait_for "http://127.0.0.1:8200/health" "General model"     180 || FAILED=1
[[ -n "$FAST_MODEL" ]] && { wait_for "http://127.0.0.1:8202/health" "Fast model" 120 || FAILED=1; }
wait_for "http://127.0.0.1:4000/health/liveliness" "Gateway" 60 || FAILED=1
wait_for "http://127.0.0.1:8800/stats" "Knowledge service"   90 || FAILED=1
wait_for "http://127.0.0.1:3200" "Chat app"                  90 || FAILED=1

if (( FAILED == 0 )); then
  say ""
  say "    ${DIM}asking the model to say hello…${R}"
  REPLY_TEXT="$(curl -s -m 120 http://127.0.0.1:4000/v1/chat/completions \
      -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
      -d '{"model":"local-general","messages":[{"role":"user","content":"Reply with exactly: Asher AI is online."}],"max_tokens":24,"temperature":0}' \
      | "$VENV/bin/python" -c 'import sys,json;print(json.load(sys.stdin)["choices"][0]["message"]["content"].strip())' 2>/dev/null)"
  if [[ -n "$REPLY_TEXT" ]]; then
    ok "Model replied: ${B}${REPLY_TEXT}${R}"
  else
    warn "The model did not answer the test prompt. Check $LOGDIR/vllm-general.err.log"
    FAILED=1
  fi
fi

mark "installed:$(date +%F)"

# ─────────────────────────────────────────────────────────────────────────────
#  DONE
# ─────────────────────────────────────────────────────────────────────────────
say ""
if (( FAILED == 0 )); then
  say "  ${GRN}${B}✓ Asher AI is installed and running.${R}"
else
  say "  ${YLW}${B}! Installed, but some checks did not pass.${R}"
  say "    Run ${B}~/ai-lab/bin/status.sh${R} to see what's down, and check $LOGDIR."
fi
cat <<EOF

  ${B}Open it:${R}   the ${B}Asher AI${R} app in your Applications folder
              ${DIM}(or go to http://localhost:3200)${R}
              Drag it to your Dock — that's your button.

  ${B}Chat with your own notes${R}
    ~/ai-lab/bin/index-notes.sh ~/Documents/Notes
              ${DIM}then turn on the 📚 button in the app${R}

  ${B}Everyday commands${R}
    ~/ai-lab/bin/status.sh        is everything healthy?
    ~/ai-lab/bin/stop-all.sh      shut the AI down, free the memory
    ~/ai-lab/bin/start-all.sh     bring it back

  ${B}Good to know${R}
    • It starts automatically when you log in. If macOS asks, allow
      "Asher AI" items in System Settings → General → Login Items.
    • Everything runs on this Mac. No account, no subscription, nothing
      is uploaded. The web-search and cloud options are off by default.
    • Models live in ~/.cache/huggingface/hub (${TOTAL_DOWNLOAD_GB} GB).

EOF
exit 0
