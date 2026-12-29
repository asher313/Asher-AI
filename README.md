<div align="center">

# ✦ Asher AI

**Your own private AI, running entirely on your Mac.**

No account. No subscription. No data leaving your machine.

</div>

---

Asher AI is a ChatGPT/Claude-style app that runs open-weight AI models directly on Apple Silicon. You get a chat window, projects with knowledge files, file attachments, optional web search, and the ability to chat with your own notes — all of it local.

One command installs it. The installer looks at your Mac and picks models that will actually run well on it.

```bash
git clone https://github.com/asher313/Asher-AI.git
cd Asher-AI
./install.sh
```

Then open **Asher AI** from your Applications folder and drag it to your Dock.

---

## Will it run on my Mac?

| You need | Why |
|---|---|
| **Apple Silicon** (M1 or newer) | The inference engine (MLX) uses the Apple GPU. Intel Macs can't run it. |
| **16 GB memory minimum** | The AI model has to fit in memory. Below 16 GB it swaps constantly and is unusable. |
| **macOS 14 (Sonoma) or newer** | Required by the runtime. |
| **~15–65 GB free disk** | For the model files. The installer tells you the exact number before downloading. |

Not sure? Just run `./install.sh` — it checks everything first and tells you what it found before changing anything.

---

## What you get, by Mac

The installer detects your memory and picks a tier. Bigger Macs get bigger, smarter models.

| Your Mac | Everyday model | Also included | Download |
|---|---|---|---|
| **16 GB** | Qwen3-4B | unfiltered lane | ~10 GB |
| **24 GB** | Qwen3-14B | fast router, unfiltered lane | ~18 GB |
| **36 GB** | Qwen3-30B-A3B *(MoE)* | fast router, coding lane, unfiltered lane | ~37 GB |
| **64 GB+** | Qwen3.6-35B-A3B *(MoE)* | fast router, 30B coding lane, unfiltered lane | ~64 GB |

> **Why the 30B model is fast:** Qwen3-30B-A3B is a *Mixture-of-Experts* model — 30 billion parameters total, but only ~3 billion are used for any given word. It reads far less memory per token than a normal 30B model, so it runs at roughly 119 words/second on an M4 Max while punching well above its weight.

Force a different tier if you know what you're doing: `./install.sh --tier 24`

---

## The model lanes

Switch between these in the app with one click.

| Lane | What it's for |
|---|---|
| **✦ Auto** | Picks the right model for each message automatically. |
| **◆ General** | The everyday brain. Default for everything. |
| **▸ Fast** | Sub-second answers for quick lookups. |
| **⌘ Coding** | Code generation, debugging, review. Starts on demand. |
| **⚗ NO RED TAPE** | Refusal behaviour removed. Starts on demand. **Read the warning below.** |
| **☁ Claude** | Anthropic's Claude. Off by default — this is the *only* lane that sends data off your Mac, and it asks first. |

### About the unfiltered lane

Asher AI ships with an **abliterated** model — one whose refusal behaviour has been surgically removed from the weights, so it answers things a normal assistant declines.

Be honest with yourself about the trade. Refusal is entangled with *hedging* and *uncertainty*, so removing it doesn't just remove "I can't help with that" — it also removes a lot of "I'm not sure." These models reason slightly worse and **hallucinate more confidently** than the model they were built from. Treat their output as a draft to verify, never as a source.

That's why this lane is built the way it is:
- it is **never** selected automatically — you have to pick it deliberately
- it **never** gets tools (no file access, no shell, no web actions)
- it has **no fallback** — if it's off, you get an error, not a quiet answer from a different model

The everyday model is the better assistant for almost everything. This lane is there for when you specifically want it.

If you want the unfiltered model as your *everyday* model anyway, install with:
```bash
ASHER_UNCENSORED_DEFAULT=1 ./install.sh
```

---

## How it works

```
   Asher AI.app                         ← the button you click
        │
        ▼
   Chat app  (localhost:3200)           ← Next.js, runs on your Mac
        │
        ▼
   Gateway   (localhost:4000)           ← one endpoint, model aliases
        │
        ├── General model    :8200      ← always loaded
        ├── Fast model       :8202      ← always loaded
        ├── Coding model     :8201      ← starts on demand
        ├── Unfiltered model :8204      ← starts on demand
        └── Knowledge search :8800      ← your notes, searchable
```

Everything binds to `127.0.0.1` — nothing on your network, let alone the internet, can reach it.

**The one idea worth understanding:** nothing talks to a model directly. The app asks for a *use case*; the gateway maps that to a *model*. Swapping in a better model later is a one-line config change and the app never notices.

### Memory management

An AI model has to be fully in memory to run. On a 36 GB Mac the everyday model alone is 16 GB, so Asher AI enforces the limits for you:

- Only the general + fast models stay loaded.
- Only **one** on-demand lane runs at a time.
- A **heavy** lane (a model too big to sit beside the everyday one) automatically parks the everyday model while it runs, and brings it back when you're done.

You never have to think about this — the app handles it and tells you what it's doing.

---

## Chat with your own notes

Point it at any folder of notes and it becomes searchable by the AI:

```bash
~/ai-lab/bin/index-notes.sh ~/Documents/Notes
```

Then turn on the **📚** button in the app and ask questions about them. Answers cite the file they came from. Works with `.md`, `.txt`, `.org`, `.rst` — Obsidian vaults, Bear exports, plain folders, anything.

Re-run it whenever your notes change: edited notes are replaced and deleted ones are forgotten. Nothing is uploaded; the index lives on your Mac.

Upgrading from an earlier version? Run it once with `--rebuild` to clear entries the old indexer could not track. That forgets every indexed folder, so re-index any others afterwards.

---

## Everyday commands

```bash
~/ai-lab/bin/status.sh       # is everything healthy?
~/ai-lab/bin/stop-all.sh     # shut down, free the memory
~/ai-lab/bin/start-all.sh    # bring it back
~/ai-lab/bin/lane.sh coder on    # start the coding model
~/ai-lab/bin/index-notes.sh <dir>  # make a folder of notes searchable
~/ai-lab/bin/restore.sh      # fix "not registered" errors
```

The **Asher AI** app does Start / Restart / Stop from a menu if you'd rather click.

---

## Upgrading models

All model choices live in one file: [`config/tiers.sh`](config/tiers.sh). Change a repo id there and re-run `./install.sh` — nothing else changes.

Worth re-checking every couple of months; open-weight models move fast.

---

## Tuning speed

Extra model-server flags live in `~/ai-lab/config/serve-opts`. Measure before and after a change:

```bash
~/ai-lab/.venv/bin/python ~/ai-lab/bin/bench.py
```

---

## Development

```bash
cd app && npm ci && npm run typecheck && npm test && npm run build
pip install -r tests/requirements.txt && pytest tests    # from the repo root
```

The same checks run on every pull request.

---

## Troubleshooting

| Problem | Fix |
|---|---|
| "not registered" / nothing starts | `~/ai-lab/bin/restore.sh`, then allow **Asher AI** items in System Settings → General → Login Items |
| Everything got slow | `~/ai-lab/bin/status.sh` — if swap is over ~2 GB, a model too many is loaded. Stop an on-demand lane. |
| First message takes 30–60s | Normal. The model is loading into memory. Later messages are instant. |
| Install failed partway | Just re-run `./install.sh` — it resumes and keeps finished downloads. |
| Want it gone | `./install.sh --uninstall` |

**[Full troubleshooting guide →](docs/troubleshooting.md)** — every problem hit during the original build, with its fix.

Logs live in `~/Library/Logs/ai/`.

---

## Privacy

- Every service binds `127.0.0.1` only.
- Web search is **off** by default; when on, only your search terms go out.
- The Claude lane is **off** unless you add an API key, and asks before every send.
- The gateway key is generated on *your* Mac at install time and never leaves it.
- Your messages are kept out of the model server's log files.
- Other websites open in your browser cannot call the app.
- No telemetry, no analytics, no account.

---

## Credits

Models by [Qwen](https://huggingface.co/Qwen) (Alibaba) and the abliteration community, converted to MLX by [mlx-community](https://huggingface.co/mlx-community) and others. Built on [MLX](https://github.com/ml-explore/mlx) (Apple), [vllm-mlx](https://github.com/waybarrios/vllm-mlx), [LiteLLM](https://github.com/BerriAI/litellm), [Qdrant](https://qdrant.tech), and [Next.js](https://nextjs.org).

MIT licensed. See [LICENSE](LICENSE).
