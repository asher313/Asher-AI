<div align="center">

# ✦ Asher AI

**A private AI assistant that runs entirely on one Mac.**

No account. No subscription. Nothing leaves the machine.

</div>

---

Asher AI is a Claude-style chat app over a single open-weights model served locally on Apple Silicon: projects with knowledge files, file attachments, your own notes as a searchable knowledge base, and optional web search. One model, one gateway, one on/off switch.

```bash
git clone https://github.com/asher313/Asher-AI.git
cd Asher-AI
./install.sh
```

Then open **Asher AI** from your Applications folder and drag it to the Dock. It opens in its own window. Opening it starts the services; closing it stops them and frees the memory.

---

## What it needs

| Requirement | Why |
|---|---|
| **Apple Silicon** (M1 or newer) | MLX runs inference on the Apple GPU. |
| **32 GB unified memory or more** | The model is about 16 GB resident and macOS wants ~10 GB. |
| **macOS 14 (Sonoma) or newer** | Required by the runtime. |
| **~40 GB free disk** | Weights are downloaded once, then copied for serving. |

`./install.sh` checks all of this before changing anything.

---

## The model

One model, chosen in [`config/model.env`](config/model.env) and nowhere else: an abliterated **Qwen3.8-27B** (Heretic-ARA, mixed 4/8-bit MLX), served by `vllm-mlx` on `127.0.0.1:8200` behind a LiteLLM gateway on `:4000`.

Abliteration removes refusal behaviour from the weights. That direction is entangled with hedging and uncertainty, so the model also **states things it does not know with full confidence**. Treat its output as a draft to verify. The app says so in the model picker rather than hiding it.

To change model, edit `config/model.env` and re-run `./install.sh`. Nothing else in the repository names a model: the installer copies the label and alias into the app, so the interface cannot claim one thing while another is being served.

---

## How it fits together

```
   Asher AI.app                        ← the window, and the only on/off switch
        │
        ▼
   Chat app      localhost:3200        ← Next.js, server-side proxy keeps the key
        │
        ▼
   Gateway       localhost:4000        ← LiteLLM, one alias
        │
        ├── Model          :8200       ← vllm-mlx, ~16 GB while running
        └── Knowledge      :8800       ← your notes, searchable
```

Every service binds `127.0.0.1`. Nothing on the network can reach them, and the app refuses requests from other websites open in your browser.

Full detail: [docs/architecture.md](docs/architecture.md).

---

## The desktop app

`Asher AI.app` is a small native Mac app (`desktop/main.swift`, one file) that shows the chat in macOS's own web view. It does not bundle a browser, because this Mac's memory belongs to the model.

| You do this | This happens |
|---|---|
| Open it | The services start, with progress on screen, and the chat appears when the model answers. |
| Close the window, ⌘Q, or log out | A reply in progress is saved, the services stop, and the app exits once they are really gone. |
| Force Quit it, or it crashes | `bin/guard.sh`, which launchd runs outside the app, notices within a second and stops the services. |
| Look at the Dock | The eye in the icon pulses while the app is starting or replying, goes dark while it shuts down, and is still otherwise. **Depth and motion** and Reduce Motion turn the pulsing off. |
| Hide it (⌘H) or minimise it (⌘M) | Everything keeps running. |

The chat is still at `http://localhost:3200` in a browser while the app is open, and both show the same history: chats are files in `~/ai-lab/data/conversations`. Chats from before that are copied over the first time you open that address in the browser that holds them. Tune settings and the theme are kept separately by the app and by each browser.

---

## Your own notes

```bash
~/ai-lab/bin/index-notes.sh ~/Documents/Notes
```

Then turn on **📚** in the app and ask about them; answers cite the file they came from. Works with `.md` `.markdown` `.txt` `.text` `.org` `.rst`, so Obsidian vaults, Bear exports and plain folders all work.

Re-run it whenever your notes change: edited notes are replaced and deleted ones are forgotten. Nothing is uploaded.

Upgrading from a version before this one? Run it once with `--rebuild` to clear entries the old indexer could not track. That forgets every indexed folder, so re-index any others afterwards.

---

## Appearance

Five themes, switched in **⚙ Tune → Theme**: Nebula (the default), Ember (the original warm palette), Vapor, Reactor and Daylight. The choice is applied before the page paints, so there is no flash on reload.

A theme is one block of palette values in `app/app/tokens.css` and nothing else — radii, motion and elevation are shared, so themes cannot drift apart structurally. No component contains a literal colour. Adding a sixth theme is one `[data-theme="…"]` block and one entry in `app/lib/theme.ts`.

Above the composer, a status rail says what the system is doing: looking things up, thinking, writing, or model not running. Every one of those states is asserted by the app from the request and the health poll — the model is never asked about itself.

**Depth and motion** in the same panel turns off translucency, glow and the ambient wash. Leave it on normally; turn it off if the browser is competing with the model for the GPU. Everything that moves also respects your system's Reduce Motion setting.

---

## Everyday commands

```bash
~/ai-lab/bin/status.sh        # is everything healthy? (also shows swap and open ports)
~/ai-lab/bin/stop-all.sh      # stop, free ~18 GB
~/ai-lab/bin/start-all.sh     # bring it back
~/ai-lab/bin/index-notes.sh <folder>
```

---

## Speed

Generation speed is bandwidth-bound: every token reads the whole active model from memory. The first thing to check when it feels slow is swap, not the model — `status.sh` prints it.

To compare two server configurations honestly:

```bash
~/ai-lab/.venv/bin/python ~/ai-lab/bin/bench.py
```

It reports time to first token and streaming speed for a short prompt, a long prompt and a follow-up.

One known subtlety: in vllm-mlx 0.4.0 the prefix cache, KV-cache quantization and GPU memory ceiling in `bin/serve-model.sh` only take effect together with `--continuous-batching`, which that script does not pass — so those flags currently do nothing. vllm-mlx also warns that batching is slower for a single user, so this repository leaves the serving command exactly as it is. If you want to try it, add the flag, restart, and compare with `bench.py` before keeping it.

---

## Development

```bash
cd app && npm ci && npm run typecheck && npm test && npm run build
pip install -r tests/requirements.txt && pytest tests     # from the repo root
zsh -n install.sh bin/*.sh
```

The same checks run on every pull request. The app's message assembly and request guard, and the knowledge service and indexer, are covered by tests, as are starting, stopping and the guard against a stand-in `launchctl`. A macOS runner compiles the desktop app when it changes. The installer, real launchd and real inference are not covered — they need a Mac.

To rebuild only the desktop app: `bin/build-app.sh . "/Applications/Asher AI.app"`

---

## Privacy

- Every service binds `127.0.0.1`, and other websites open in your browser cannot call the app.
- Web search is **off** by default. When it is on, your search terms go to the search engine.
- **Your messages do appear in one log.** vllm-mlx writes a 300-character preview of each message to `~/Library/Logs/ai/model.err.log` at INFO level. That folder is `chmod 700`, so only your account can read it, and nothing is sent anywhere. Silencing it means piping the server's output in `bin/serve-model.sh`, and this repository does not touch that file — see *The model* above. Change it yourself if you want it gone.
- Notes and web pages reach the model as data inside the user turn, never as instructions.
- The gateway key is generated on your Mac at install time, stored `0600`, and never committed.
- No telemetry, no analytics, no account.

---

## Credits

Model by [Qwen](https://huggingface.co/Qwen) (Alibaba) and the abliteration community. Built on [MLX](https://github.com/ml-explore/mlx) (Apple), [vllm-mlx](https://github.com/waybarrios/vllm-mlx), [LiteLLM](https://github.com/BerriAI/litellm), [Qdrant](https://qdrant.tech), [fastembed](https://github.com/qdrant/fastembed) and [Next.js](https://nextjs.org).

The reranker (`jinaai/jina-reranker-v2-base-multilingual`) is licensed CC-BY-NC 4.0: personal use is fine, commercial use is not.

MIT licensed. See [LICENSE](LICENSE).
