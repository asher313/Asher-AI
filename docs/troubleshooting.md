# Troubleshooting

Start with one command. It answers most questions:

```bash
~/ai-lab/bin/status.sh
```

Logs live in `~/Library/Logs/ai/`: `model.err.log` (the model), `litellm.err.log` (the gateway), `rag.err.log` (knowledge), `chat-ui.err.log` (the app).

---

## Nothing starts

### "NOT REGISTERED" in status.sh

macOS Background Task Management deregisters background items you have not approved, so `launchctl kickstart` fails because there is no service to start. It can happen mid-session, not only after a reboot.

```bash
~/ai-lab/bin/start-all.sh
```

Then make it stick: **System Settings → General → Login Items & Extensions → Allow in the Background** → enable every **Asher AI** entry.

### Nothing starts after a reboot

Open the **Asher AI** app. It bootstraps everything. The agents are deliberately `RunAtLoad=false` so a reboot does not load 16 GB of model you did not ask for.

### The gateway returns 500

Run `status.sh` first. A deregistered gateway looks exactly like a broken model.

---

## The app says the model isn't running

If `status.sh` shows the model healthy, the request was rejected rather than unreachable. Two common causes:

- **Key mismatch.** The app's `.env.local` and the gateway's `.env` were generated at different times. Re-run `./install.sh`; it regenerates both together.
- **A rejected message array.** The model's chat template requires exactly one system message, first. This is why `app/lib/messages.ts` assembles the array in one place and is unit-tested. If you have edited the route, check that you are not inserting a second system message when a toggle is on.

---

## The desktop app

### It says it could not start

The screen names the service that stopped and its log. **Try again** does a clean stop and start. The same thing from Terminal: `~/ai-lab/bin/restart-all.sh`.

### Is anything still running after I closed it?

```bash
~/ai-lab/bin/status.sh
```

Every service should read `not registered`. If the app was force quit, `~/Library/Logs/ai/guard.out.log` records the clean-up.

### My older chats are not in the app

They are still in the browser you used before. With the app open, visit `http://localhost:3200` once in that browser; they are copied to disk and appear in the app after ⌘R.

---

## Speed

### Everything got slow

```bash
sysctl vm.swapusage
```

Over ~2 GB of swap while chatting means something is competing for memory. An AI model must be entirely resident; when it does not fit, macOS compresses and swaps it and generation speed collapses.

1. Quit what else is large — browsers with many tabs, Docker, VMs, other AI tools. `status.sh` prints the top consumers.
2. Confirm only one model is loaded: `status.sh` shows the resident size.
3. 32 GB is the floor for this model. Below that, use a smaller one in `config/model.env`.

### The first message takes 30–60 seconds

Normal. The model is loading into memory. Everything after that is fast.

### A long conversation got slow

The whole conversation is re-sent every turn, so cost grows with length. Watch the context meter above the composer and start a new chat when it turns amber.

### I changed a serving flag and nothing happened

Expected. In vllm-mlx 0.4.0 the prefix cache, KV-cache quantization and GPU memory ceiling are only applied together with `--continuous-batching`, which `bin/serve-model.sh` does not pass. Measure before and after with:

```bash
~/ai-lab/.venv/bin/python ~/ai-lab/bin/bench.py
```

---

## Knowledge (📚)

### Answers cite notes I deleted

Older versions of the indexer never removed anything. Re-index once with:

```bash
~/ai-lab/bin/index-notes.sh --rebuild ~/Documents/Notes
```

`--rebuild` forgets every indexed folder, so re-index any others afterwards. After this, ordinary re-runs keep themselves in step: edited notes are replaced and deleted ones are forgotten.

### "No notes found" for something I know is there

```bash
curl -s 127.0.0.1:8800/stats
```

`chunks` is what the current indexer tracks; `legacy_chunks` is what it cannot prune. If `chunks` is 0, the index did not write — check `rag.err.log` and re-run the indexer. The indexer reads `.md` `.markdown` `.txt` `.text` `.org` `.rst` only.

### The knowledge service won't start

The first run downloads two ONNX models (embeddings and the reranker) into the venv's cache. With no network that fails. Start it once with a connection, after which it is offline.

---

## Web search (🌐)

Search goes to a local SearXNG instance if one is configured and to the configured engine otherwise. If results are always empty, check that the engine host resolves and that the toggle actually reached the server: the response carries an `x-web` header.

---

## Reinstalling

`./install.sh` is safe to re-run. It:

- never edits `config/model.env`, and warns if your installed copy differs from the repository's
- skips the model download when the weights are already there (`--skip-model` forces the skip)
- replaces the app, the scripts and the launchd agents
- regenerates both halves of the gateway key

`./install.sh --uninstall` removes the agents and the app bundle and leaves your weights, notes index and conversations alone.

**Never run an older release's `install.sh` over a working install.** Earlier versions of this repository shipped a different, multi-model layout and will overwrite single-model scripts with their own.

---

## What ends up in the logs

`model.err.log` contains a 300-character preview of each message you send: vllm-mlx logs it at INFO and the serving command is deliberately left untouched here. The log folder is `chmod 700`. If you want it gone, pipe the server's output in `bin/serve-model.sh` — that file is yours, not this repository's.

Nothing else logs message text. The gateway logs model name and timing, the knowledge service logs query counts, the app logs requests.

---

## When to ask the model instead of the logs

Don't. The model has no knowledge of its own state: whether it searched, which model answered, why it stopped. Every one of those is asserted by the app from a response header or a process check, and shown in the interface. If the interface and the model disagree, the interface is right.
