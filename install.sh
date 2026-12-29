#!/bin/zsh
# ─────────────────────────────────────────────────────────────────────────────
#  Asher AI — installer
#  A private, local chat app for Apple Silicon Macs. Nothing leaves the machine.
#
#  Usage:   ./install.sh              install or update in place
#           ./install.sh --yes        no questions, accept the defaults
#           ./install.sh --check      run the checks only, write nothing
#           ./install.sh --skip-model don't download or rebuild model weights
#           ./install.sh --uninstall  remove the services and the app
#
#  Safe to re-run: every step is idempotent, and your chats, projects, skills,
#  notes index and gateway key are kept. The model is chosen in
#  config/model.env and nowhere else; this script never edits that file.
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
SERVICES=(guard model litellm rag chat-ui)

AUTO_YES=0; DO_UNINSTALL=0; SKIP_MODEL=0; CHECK_ONLY=0

if [[ -t 1 ]]; then
  B=$'\e[1m'; DIM=$'\e[2m'; R=$'\e[0m'; GRN=$'\e[32m'; YLW=$'\e[33m'; RED=$'\e[31m'; CYN=$'\e[36m'
else
  B=""; DIM=""; R=""; GRN=""; YLW=""; RED=""; CYN=""
fi
say()  { print -r -- "$@"; }
step() { print -r -- ""; print -r -- "${B}${CYN}▸ $*${R}"; }
ok()   { print -r -- "  ${GRN}✓${R} $*"; }
warn() { print -r -- "  ${YLW}!${R} $*"; }
die()  { print -r -- ""; print -r -- "  ${RED}✗ $*${R}"; print -r -- ""; exit 1; }

# Is a person at the keyboard? If not we must not invent an answer — an
# unattended run could start a 16 GB download nobody approved.
TTY_OK=0; INTERACTIVE=0
if { : < /dev/tty; } 2>/dev/null; then TTY_OK=1; fi
if [[ -t 0 ]] || (( TTY_OK )); then INTERACTIVE=1; fi
confirm() {
  (( AUTO_YES )) && return 0
  (( INTERACTIVE )) || die "This installer needs to ask a question but no terminal is attached.
    Run ./install.sh directly, or ./install.sh --yes to accept the defaults."
  local reply
  if (( TTY_OK )); then printf "  %s [y/N]: " "$1" > /dev/tty; read -r reply < /dev/tty || reply=""
  else printf "  %s [y/N]: " "$1"; read -r reply || reply=""; fi
  [[ "$reply" == y* || "$reply" == Y* ]]
}
mark()        { print -r -- "$1" >> "$STATE"; }
done_before() { [[ -f "$STATE" ]] && grep -qx "$1" "$STATE"; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --yes|-y)    AUTO_YES=1 ;;
    --skip-model) SKIP_MODEL=1 ;;
    --check)     CHECK_ONLY=1 ;;
    --uninstall) DO_UNINSTALL=1 ;;
    -h|--help)   sed -n '3,15p' "$0"; exit 0 ;;
    *) die "Unknown option: $1" ;;
  esac
  shift
done

cat <<'BANNER'

    ✦  A S H E R   A I
       Your own private AI, running entirely on your Mac.

BANNER

# The launcher earlier versions installed was an AppleScript applet.
is_ours() {
  local id
  id="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist" 2>/dev/null)"
  [[ "$id" == com.asher.desktop || -f "$1/Contents/Resources/Scripts/main.scpt" ]]
}

# Ask a running copy to quit, which also stops its services. Matched by full
# path, so nothing else that happens to be called Asher AI is touched.
quit_app() {
  local pat="^($HOME)?/Applications/Asher AI\\.app/Contents/MacOS/" i
  pkill -TERM -f "$pat" 2>/dev/null || return 0
  for i in {1..60}; do pgrep -f "$pat" >/dev/null || return 0; sleep 1; done
  die "Asher AI is still open. Quit it, then re-run."
}

# ── uninstall ────────────────────────────────────────────────────────────────
if (( DO_UNINSTALL )); then
  step "Uninstalling"
  quit_app
  for s in $SERVICES; do
    launchctl bootout "gui/$(id -u)/com.asher.$s" 2>/dev/null && ok "stopped com.asher.$s"
    rm -f "$LA/com.asher.$s.plist"
  done
  for a in "/Applications/Asher AI.app" "$HOME/Applications/Asher AI.app"; do
    is_ours "$a" && rm -rf "$a"
  done
  ok "Removed the services and the app."
  say ""
  say "  Left in place — delete by hand if you want the space back:"
  say "    $LAB                      your chats, projects, skills, notes index, config"
  say "    ~/.cache/huggingface/hub  downloaded model weights (many GB)"
  say ""
  exit 0
fi

# ── 1. hardware ──────────────────────────────────────────────────────────────
step "Checking this Mac"
[[ "$(uname -m)" == "arm64" ]] || die "Asher AI needs an Apple Silicon Mac: MLX runs on the Apple GPU."
MACOS="$(sw_vers -productVersion)"
(( ${MACOS%%.*} >= 14 )) || die "macOS 14 (Sonoma) or newer is required. This Mac is on $MACOS."
RAM_GB=$(( $(sysctl -n hw.memsize) / 1073741824 ))
DISK_FREE_GB=$(df -g / | awk 'NR==2 {print $4}')
ok "$(sysctl -n machdep.cpu.brand_string 2>/dev/null || echo 'Apple Silicon')"
ok "${RAM_GB} GB unified memory · macOS $MACOS · ${DISK_FREE_GB} GB free"

[[ -f "$REPO_DIR/config/model.env" ]] || die "config/model.env is missing from this copy of the repository.
    That file chooses the model and the installer cannot run without it.
    If you cloned this repo, check that config/model.env was committed."
source "$REPO_DIR/config/model.env"   # MODEL_SOURCE, MODEL_REPO, MODEL_ALIAS, MODEL_LABEL, MODEL_PORT …
MODEL_GB=16
(( RAM_GB >= 32 )) || die "$MODEL_LABEL needs about ${MODEL_GB} GB resident, plus ~10 GB for macOS.
    This Mac has ${RAM_GB} GB and would swap constantly. Choose a smaller model in
    config/model.env first."
(( DISK_FREE_GB >= 40 )) || die "About 40 GB of free disk is needed (weights are downloaded once and
    then copied for serving). This Mac has ${DISK_FREE_GB} GB."

say ""
say "  ${B}Model${R}        $MODEL_LABEL"
say "  ${DIM}source${R}       $MODEL_SOURCE"
say "  ${DIM}served as${R}    $MODEL_ALIAS on 127.0.0.1:$MODEL_PORT"
say "  ${DIM}chosen in${R}    config/model.env — this installer never changes it"
say ""
[[ -d "$VENV" ]] && warn "Asher AI is already installed; this updates it in place."
confirm "Continue?" || { say "  Cancelled. Nothing was changed."; exit 0; }

# Everything above this line only reads. --check stops here, so you can see
# what this Mac is and what the installer found before anything is written.
if (( CHECK_ONLY )); then
  say ""
  ok "Checks passed. Nothing was written. Re-run without --check to install."
  exit 0
fi

# ── 2. prerequisites ─────────────────────────────────────────────────────────
step "Installing prerequisites"
xcode-select -p >/dev/null 2>&1 || {
  xcode-select --install 2>/dev/null || true
  die "Apple Command Line Tools are needed. Accept the dialog that just opened, then re-run."
}
ok "Command Line Tools"
if ! command -v brew >/dev/null 2>&1; then
  confirm "Homebrew is not installed. Install it now?" || die "Homebrew is needed for Node."
  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || die "Homebrew installation failed."
fi
[[ -x /opt/homebrew/bin/brew ]] && eval "$(/opt/homebrew/bin/brew shellenv)"
ok "Homebrew"
command -v node >/dev/null 2>&1 || { say "    installing node…"; brew install node >/dev/null 2>&1; }
NODE_MAJOR="$(node -v 2>/dev/null | sed 's/^v//; s/\..*//')"
[[ -n "$NODE_MAJOR" ]] && (( NODE_MAJOR >= 20 )) || die "Node 20+ is required (found: $(node -v 2>/dev/null || echo none)). Run: brew upgrade node"
ok "Node $(node -v)"
if ! command -v uv >/dev/null 2>&1 && [[ ! -x "$HOME/.local/bin/uv" ]]; then
  say "    installing uv (fast Python package manager)…"
  curl -LsSf https://astral.sh/uv/install.sh | sh >/dev/null 2>&1 || die "uv installation failed."
fi
UV="$(command -v uv || echo "$HOME/.local/bin/uv")"
ok "uv $($UV --version 2>/dev/null | awk '{print $2}')"

# ── 3. workspace ─────────────────────────────────────────────────────────────
step "Creating the workspace"
umask 077   # chats, notes and logs stay readable only by this account
mkdir -p "$LAB"/{bin,apps,config,data,projects,rag,servers/litellm,skills,tests} "$LOGDIR" "$LA"
chmod 700 "$LOGDIR"
ok "$LAB"

# ── 4. python environment ────────────────────────────────────────────────────
step "Building the Python environment (a few minutes the first time)"
[[ -d "$VENV" ]] || "$UV" venv --python "$PY_VERSION" "$VENV" >/dev/null 2>&1 \
  || die "Could not create the Python $PY_VERSION environment."
# requirements.lock pins every version that this stack was verified against,
# including two that are load-bearing: vllm-mlx (never mlx_lm.server — GPU
# thread bug) and mlx-lm 0.31.3 (see bin/make-serving-copy.sh).
if ! done_before "pydeps:$(md5 -q "$REPO_DIR/requirements.lock")"; then
  say "    installing pinned packages…"
  "$UV" pip install --python "$VENV/bin/python" -q -r "$REPO_DIR/requirements.lock" \
    || die "Python package installation failed. Re-run to resume."
  mark "pydeps:$(md5 -q "$REPO_DIR/requirements.lock")"
fi
ok "Python packages installed"

# ── 5. files ─────────────────────────────────────────────────────────────────
step "Installing scripts and configuration"
cp "$REPO_DIR"/bin/*.sh "$REPO_DIR"/bin/*.py "$LAB/bin/"
chmod +x "$LAB"/bin/*.sh
cp "$REPO_DIR/rag/app.py" "$LAB/rag/app.py"
cp "$REPO_DIR/requirements.lock" "$LAB/requirements.lock"
cp "$REPO_DIR/tests/toolcall_reliability.py" "$LAB/tests/"
cp -n "$REPO_DIR"/skills/*.md "$LAB/skills/" 2>/dev/null || true
# config/model.env is yours once installed: keep any local edits.
cp -n "$REPO_DIR/config/model.env" "$LAB/config/model.env" 2>/dev/null || true
if ! cmp -s "$REPO_DIR/config/model.env" "$LAB/config/model.env"; then
  warn "$LAB/config/model.env differs from the repo copy — keeping yours."
fi
ok "Scripts, knowledge service and skills"

# ── 6. the gateway ───────────────────────────────────────────────────────────
step "Configuring the gateway"
ENVF="$LAB/servers/litellm/.env"
if [[ ! -f "$ENVF" ]]; then
  printf '# Generated on this Mac by install.sh on %s. Never leaves this machine.\nLITELLM_MASTER_KEY=sk-local-%s\n' \
    "$(date +%F)" "$(openssl rand -hex 16)" > "$ENVF"
  ok "Generated a private gateway key (0600, never committed)"
else
  ok "Existing gateway key kept"
fi
chmod 600 "$ENVF"
KEY="$(grep '^LITELLM_MASTER_KEY=' "$ENVF" | cut -d= -f2-)"
[[ -n "$KEY" ]] || die "No LITELLM_MASTER_KEY in $ENVF. Delete that file and re-run to generate one."
sed -e "s|__MODEL_ALIAS__|$MODEL_ALIAS|g" -e "s|__MODEL_PORT__|$MODEL_PORT|g" \
    "$REPO_DIR/servers/litellm/config.yaml" > "$LAB/servers/litellm/config.yaml"
ok "Gateway points at $MODEL_ALIAS on :$MODEL_PORT"

# ── 7. the model ─────────────────────────────────────────────────────────────
if (( SKIP_MODEL )); then
  warn "Skipping the model (--skip-model)"
else
  step "Model weights (~16 GB the first time; interrupt and re-run to resume)"
  if "$LAB/bin/model-ready.sh" >/dev/null 2>&1; then
    ok "Serving copy already in place: $MODEL_REPO"
  else
    if [[ ! -d "$HOME/.cache/huggingface/hub/models--${MODEL_SOURCE//\//--}" ]]; then
      say "    ↓ $MODEL_SOURCE"
      "$VENV/bin/hf" download "$MODEL_SOURCE" >/dev/null || die "Download failed. Re-run to resume."
    fi
    say "    building the text-only serving copy…"
    "$LAB/bin/make-serving-copy.sh" || die "Could not build the serving copy. See bin/make-serving-copy.sh."
    "$LAB/bin/model-ready.sh" || die "The serving copy is incomplete."
    mark "model:$MODEL_SOURCE"
  fi
fi

# ── 8. the app ───────────────────────────────────────────────────────────────
step "Building the chat app"
rsync -a --delete --exclude node_modules --exclude .next --exclude '.env.local' \
      "$REPO_DIR/app/" "$LAB/apps/asher-chat-ui/"
printf 'LITELLM_BASE_URL=http://127.0.0.1:4000\nLITELLM_MASTER_KEY=%s\n' "$KEY" > "$LAB/apps/asher-chat-ui/.env.local"
chmod 600 "$LAB/apps/asher-chat-ui/.env.local"
# The UI reads the model's name from here, so a label can never contradict
# what is actually being served.
cat > "$LAB/apps/asher-chat-ui/lib/model.json" <<EOF
{
  "alias": "$MODEL_ALIAS",
  "label": "$MODEL_LABEL",
  "modelName": "$MODEL_LABEL",
  "contextTokens": ${CONTEXT_TOKENS:-32768}
}
EOF
cd "$LAB/apps/asher-chat-ui"
say "    npm ci…"
npm ci --no-fund --no-audit --loglevel=error >/dev/null 2>&1 || die "npm ci failed in $PWD."
npx --yes next telemetry disable >/dev/null 2>&1 || true
say "    building…"
NEXT_TELEMETRY_DISABLED=1 npm run build >/dev/null 2>&1 \
  || die "The app failed to build. Run 'npm run build' in $PWD to see why."
cd "$REPO_DIR"
ok "App built"

# ── 9. services ──────────────────────────────────────────────────────────────
step "Registering background services"
quit_app
# Nothing starts at login: RunAtLoad=false and no KeepAlive on every job.
# Asher AI.app is the only on/off switch, so the model never holds memory
# you didn't ask it to hold.
# bootout is asynchronous. A 16 GB model takes seconds to unload, and
# bootstrapping while the old job is still going away fails — silently, if
# you discard the error — and leaves a service that cannot start. So wait
# for the job to actually be gone, and say so if registering fails.
gone() {
  local i
  for i in {1..60}; do
    launchctl print "gui/$(id -u)/com.asher.$1" >/dev/null 2>&1 || return 0
    sleep 0.5
  done
  return 1
}
REG_FAILED=0
for s in $SERVICES; do
  sed "s|__HOME__|$HOME|g" "$REPO_DIR/launchd/com.asher.$s.plist" > "$LA/com.asher.$s.plist"
  launchctl bootout "gui/$(id -u)/com.asher.$s" 2>/dev/null
  if ! gone "$s"; then
    warn "com.asher.$s is still shutting down after 30s; registering anyway"
  fi
  if ! err=$(launchctl bootstrap "gui/$(id -u)" "$LA/com.asher.$s.plist" 2>&1); then
    warn "could not register com.asher.$s: ${err:-unknown error}"
    REG_FAILED=1
  fi
done
if (( REG_FAILED )); then
  warn "Some services did not register. Run ~/ai-lab/bin/start-all.sh and then status.sh."
else
  ok "Registered, idle until you start them"
fi

# ── 10. the desktop app ──────────────────────────────────────────────────────
step "Building Asher AI.app"
# /Applications is the folder Finder and Launchpad show. An account without
# admin rights cannot write there and gets its own Applications folder instead.
if [[ -w /Applications ]]; then APPDIR=/Applications; else APPDIR="$HOME/Applications"; mkdir -p "$APPDIR"; fi
APP="$APPDIR/Asher AI.app"
if [[ -e "$APP" ]] && ! is_ours "$APP"; then
  die "$APP exists and is not from this installer. Move it away and re-run."
fi
"$REPO_DIR/bin/build-app.sh" "$REPO_DIR" "$APP" || die "The desktop app did not compile. If macOS was just updated, run
    xcode-select --install and try again. Your previous app is untouched."
# One app, not two: remove the copy earlier versions put in ~/Applications.
OLD="$HOME/Applications/Asher AI.app"
if [[ "$OLD" != "$APP" ]] && is_ours "$OLD"; then rm -rf "$OLD"; ok "Removed the old launcher in ~/Applications"; fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP" 2>/dev/null || true
ok "$APP"

# ── 11. verify ───────────────────────────────────────────────────────────────
mark "installed:$(date +%F)"
if (( SKIP_MODEL )); then
  say ""; ok "Installed. Start it from Asher AI.app when the model is in place."; exit 0
fi
step "Starting up and checking (the first model load takes 30–60 seconds)"
"$LAB/bin/start-all.sh" || true
FAILED=0
for probe in "model:$MODEL_PORT/health" "gateway:4000/health/liveliness" "knowledge:8800/stats" "app:3200"; do
  name="${probe%%:*}"; url="http://127.0.0.1:${probe#*:}"
  for i in {1..90}; do curl -s -o /dev/null -m 2 "$url" && break; sleep 2; done
  if curl -s -o /dev/null -m 2 "$url"; then ok "$name"; else warn "$name did not answer — see $LOGDIR"; FAILED=1; fi
done
if (( ! FAILED )); then
  say ""
  say "    ${DIM}asking the model to say hello…${R}"
  REPLY_TEXT="$(curl -s -m 180 http://127.0.0.1:4000/v1/chat/completions \
      -H "Authorization: Bearer $KEY" -H "Content-Type: application/json" \
      -d "{\"model\":\"$MODEL_ALIAS\",\"messages\":[{\"role\":\"user\",\"content\":\"Reply with exactly: Asher AI is online.\"}],\"max_tokens\":24,\"temperature\":0}" \
      | "$VENV/bin/python" -c 'import sys,json;print(json.load(sys.stdin)["choices"][0]["message"]["content"].strip())' 2>/dev/null)"
  if [[ -n "$REPLY_TEXT" ]]; then ok "Model replied: ${B}${REPLY_TEXT}${R}"
  else warn "The model did not answer the test prompt. See $LOGDIR/model.err.log"; FAILED=1; fi
fi

say ""
# The checks started the services without the app. Stop them, so that nothing is
# left running that closing the app would not stop.
"$LAB/bin/stop-all.sh" >/dev/null 2>&1 || warn "Some services are still running: ~/ai-lab/bin/stop-all.sh"
(( FAILED )) && say "  ${YLW}${B}! Installed, but some checks did not pass.${R}  Run ~/ai-lab/bin/status.sh" \
             || say "  ${GRN}${B}✓ Asher AI is installed.${R}"
cat <<EOF

  ${B}Open it${R}      Asher AI in your Applications folder — drag it to the Dock.
               ${DIM}Closing the window stops the services and frees the memory.${R}

  ${B}Your notes${R}   ~/ai-lab/bin/index-notes.sh ~/path/to/notes
               ${DIM}then turn on 📚 in the app${R}

  ${B}Everyday${R}     ~/ai-lab/bin/status.sh · stop-all.sh · start-all.sh

EOF
exit 0
