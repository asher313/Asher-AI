# How Asher AI works

For anyone who wants to understand, modify or rebuild the system. Written to be read top to bottom.

---

## The ideas everything rests on

**1. A chat is a JSON array and a POST request.**

The entire protocol:

```json
POST http://127.0.0.1:4000/v1/chat/completions
{
  "model": "asher",
  "messages": [
    {"role": "system",    "content": "You are Asher…"},
    {"role": "user",      "content": "Hello"},
    {"role": "assistant", "content": "Hi. What do you need?"},
    {"role": "user",      "content": "Explain MoE models"}
  ],
  "stream": true
}
```

The model has **no memory**. You re-send the whole conversation every turn. Chat history is a frontend concern — an array in the app's state.

**2. Streaming is parsing lines of text.**

With `"stream": true` the server replies with Server-Sent Events:

```
data: {"choices":[{"delta":{"content":"Mix"}}]}
data: {"choices":[{"delta":{"content":"ture of"}}]}
data: [DONE]
```

Read the body chunk by chunk, split on newlines, JSON-parse each `data:` line, append `delta.content`. The one subtlety: a JSON object can be split across two network chunks, so keep an incomplete-line buffer.

`docs/learn/minimal-chat.html` is a complete working client that does exactly this in ~150 lines with no dependencies. Open it against a running gateway and read it.

**3. One model, many use cases.**

Asher AI serves exactly one model. What changes between use cases is the *framing*: system prompt, temperature, token budget. That registry lives in `app/lib/usecases.ts`, and the model it names comes from `app/lib/model.json`, which the installer generates from `config/model.env`.

So there is one place to change a model (`config/model.env`) and one place to change behaviour (`usecases.ts`), and the interface can never claim a model that is not the one being served.

---

## Request flow for one message

```
 Browser (app/app/page.tsx)
   │  POST /api/chat  { messages, useCaseId, rag, web, projectId }
   ▼
 Next.js server (app/app/api/chat/route.ts)        ← the API key lives HERE, never in the browser
   │  1. middleware rejects cross-site and unknown-host requests
   │  2. resolve the use case → system prompt + parameters
   │  3. if 📚 on → POST :8800/query      ┐ run concurrently, fenced
   │  4. if 🌐 on → search + fetch page   ┘ into the last user turn
   │  5. assembleMessages() → exactly ONE system message, always first
   │  6. POST gateway :4000 { model: alias, stream: true, signal }
   │  7. pipe the SSE stream back unmodified
   │     + headers: x-routed-model, x-rag, x-web
   ▼
 Browser (app/lib/useLocalChat.ts)
   parses SSE → appends deltas → live bubble → tok/s + cutoff footer
```

The stream is piped with `new Response(upstream.body)` — no re-encoding, no buffering. Aborting in the browser aborts the upstream request too, so stopping a reply actually frees the GPU.

---

## The files that matter

| File | What it is |
|---|---|
| `desktop/main.swift` | The desktop app: window, start-up screen, shutdown. Runs the scripts in `bin/`, never its own copy of them. |
| `bin/guard.sh` | Stops the services if the app is force quit or crashes. |
| `app/lib/conversationStore.ts` | Chat history on disk, shared by the app and the browser. |
| `config/model.env` | **The model, in one place.** The installer reads it and never writes it. |
| `app/lib/model.json` | Generated from `config/model.env` at install. The UI's only source for the model's name. |
| `app/lib/usecases.ts` | Use case → system prompt + parameters. |
| `app/lib/messages.ts` | Pure message assembly: one system message, retrieval fenced in the user turn. Unit-tested. |
| `app/lib/requestGuard.ts` | Host and cross-site checks. Unit-tested. |
| `app/app/api/chat/route.ts` | The server proxy: key, retrieval, streaming, abort. |
| `app/lib/useLocalChat.ts` | The streaming hook: SSE parsing, abort, tokens/sec, cutoff detection. |
| `bin/serve-model.sh` | The serving command. **Model territory — treat as fixed.** |
| `bin/make-serving-copy.sh` | Materializes the weights for serving. Model territory. |
| `rag/app.py` | The knowledge service: embedded Qdrant, embeddings, reranking. |
| `bin/index_notes.py` | The indexer. Replaces edited notes, forgets deleted ones. |
| `install.sh` | Hardware checks → venv → model → app → launchd → verify. |

---

## Starting and stopping

Closing the app has to free 16 GB every time, so each way it could appear to and not do so is handled:

- **Nothing respawns.** The launchd jobs have `RunAtLoad=false` and no `KeepAlive`.
- **`bootout` returns early.** `stop-all.sh` waits until launchd no longer knows the jobs and exits 1 if any remain; the app then says so instead of quitting quietly.
- **Close and reopen.** Starting and stopping take one kernel file lock, so a start waits for a stop to finish.
- **Force Quit and crashes.** An app cannot clean up after `SIGKILL`. `start-all.sh` records the app's pid and arms `com.asher.guard`, a separate launchd job that waits for that pid to go.
- **A service that dies while loading.** `start-all.sh` checks the job is still running, so a failure shows in seconds, not after the three-minute limit.

Started from Terminal, the guard is not armed and the stack runs until `stop-all.sh`.

---

## Memory: the constraint that shapes everything

Apple Silicon has **unified memory** — no separate VRAM. macOS, your apps and the model all draw from the same pool. Generation speed is **bandwidth-bound**: every token reads the entire active model from memory once.

Consequences:

- **Quantization matters.** 4-bit weights are a quarter the bytes of 16-bit, so roughly four times the speed.
- **Mixture-of-Experts is the cheat code.** The served model has far more parameters than it activates per token, so it reads a fraction of its size per token — large-model quality at small-model speed.
- **One model at a time.** On 36 GB, the model is ~16 GB resident and macOS wants ~10 GB. There is no room for a second.

Diagnose any slowness with `sysctl vm.swapusage` first. Swap over ~2 GB during a chat means something else is competing for memory.

### A note on the serving flags

`bin/serve-model.sh` passes `--enable-prefix-cache`, `--cache-memory-mb`, `--kv-cache-quantization` and `--gpu-memory-utilization`. In vllm-mlx 0.4.0 those values are only read into the scheduler config when `--continuous-batching` is also passed, which this script does not pass. **So those four flags currently have no effect, and the memory ceiling they imply is not enforced.**

This repository leaves the command exactly as it is, deliberately: vllm-mlx's own help notes that batching is slower for a single user, and this is a single-user system. If you want to find out, add the flag and compare with `bin/bench.py` rather than assuming.

---

## Infrastructure truth

The rule that fixed the most bugs: **never ask the model about its own state.**

Models have no self-knowledge. Asked what they are, they guess. Asked whether they searched the web, they guess. Asked why they stopped mid-sentence, they invent a reason.

So every piece of state is asserted by infrastructure and displayed by the UI:

- **Which model answered** → response header, shown in the footer.
- **Whether retrieval ran** → the route knows, and states it explicitly in the turn, including "ran but found nothing".
- **Why generation stopped** → `finish_reason` from the stream → a ⚠ cutoff notice.
- **Whether the stack is up** → `status.sh` and `/api/health` poll the actual ports.
- **The model's name** → `model.json`, generated from `config/model.env`.

Anything built on top of this system should preserve that pattern.

---

## Security posture

- Every service binds `127.0.0.1`.
- The gateway key is generated at install time with `openssl rand`, stored `chmod 600`, and never leaves the machine.
- The browser never sees a key: `/api/chat` is a server-side proxy.
- **Loopback is not origin isolation.** A website open in your browser can still POST to `127.0.0.1`. `app/middleware.ts` rejects cross-site state-changing requests and unknown `Host` headers. To serve the app under another name (Tailscale Serve), set `ASHER_ALLOWED_HOSTS` in `.env.local`.
- Notes and web pages go into the user turn inside `<context>` tags, never into the system prompt, and a closing tag inside retrieved text is stripped. That lowers the risk of prompt injection; it does not remove it.
- **Your messages do appear in one log.** vllm-mlx writes a 300-character preview of each message to `~/Library/Logs/ai/model.err.log` at INFO level. That folder is `chmod 700`, so only your account can read it, and nothing is sent anywhere. Silencing it means piping the server's output in `bin/serve-model.sh`, and this repository does not touch that file — see *The model* above. Change it yourself if you want it gone.
- Inference runs under `launchd` as your user, never in Docker — containers on macOS cannot reach Metal.
- The app shells out to nothing. There is no endpoint that runs a script.

---

## What the model is, and what that costs

The served model is abliterated: the refusal direction has been removed from the weights. That direction is entangled with hedging and calibration, so the model also expresses unfounded claims with the same confidence as founded ones. The system does not try to patch this with prompting — it says so in the interface and leaves verification to you.

Nothing in this repository changes the model, its quantization, its chat template or its serving command. `config/model.env` is the only switch, and the installer copies it rather than editing it.

---

## Extending it

Roughly in order of value:

1. **Agent mode** — a tool loop: model returns `tool_calls` → execute → append a `tool` message → repeat with a hard iteration cap. Start with the two tools that already exist (knowledge search, web search).
2. **Tracing** — every model call into a local viewer, before letting a loop take actions.
3. **Vision** — message `content` becomes an array of parts. This is the one place the simple string model breaks, and the current model is text only.
4. **Real persistence** — conversations are one JSON file each, all read at once. SQLite would add search and scale past a few thousand.
5. **Remote access** — Tailscale Serve puts the app on your phone with no public exposure. Set `ASHER_ALLOWED_HOSTS` when you do.
