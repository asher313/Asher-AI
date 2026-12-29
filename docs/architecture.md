# How Asher AI works

This is for anyone who wants to understand, modify, or rebuild the system. It is written to be read top to bottom.

---

## The three ideas everything rests on

**1. A chat is a JSON array and a POST request.**

The entire protocol, top to bottom:

```json
POST http://127.0.0.1:4000/v1/chat/completions
{
  "model": "local-general",
  "messages": [
    {"role": "system",    "content": "You are a local assistant."},
    {"role": "user",      "content": "Hello"},
    {"role": "assistant", "content": "Hi. What do you need?"},
    {"role": "user",      "content": "Explain MoE models"}
  ],
  "stream": true
}
```

The model has **no memory**. You re-send the whole conversation every turn. "Chat history" is a frontend concern — an array in the app's state. That's why building a chat UI is easy: the hard part is just an array.

**2. Streaming is parsing lines of text.**

With `"stream": true` the server replies with Server-Sent Events — plain lines over one long HTTP response:

```
data: {"choices":[{"delta":{"content":"Mix"}}]}
data: {"choices":[{"delta":{"content":"ture of"}}]}
data: [DONE]
```

Read the body chunk by chunk, split on newlines, JSON-parse each `data:` line, append `delta.content` to the bubble. The one subtlety: a JSON object can be split across two network chunks, so keep an incomplete-line buffer.

`docs/learn/minimal-chat.html` is a complete working chat client that does exactly this in ~150 lines with zero dependencies. Open it against a running gateway and read it — you will understand what every chat library on earth does internally.

**3. Switch *use cases*, not models.**

The naive switcher is a dropdown of model names. The better design is a **use-case registry**:

```
Use case     →  alias           →  actual model (the gateway decides)
"Coding"     →  local-coder     →  Qwen2.5-Coder-7B, temp 0.2
"Fast"       →  local-fast      →  Qwen3-4B, temp 0.3
"General"    →  local-general   →  Qwen3-30B-A3B, temp 0.7
```

Two levels of indirection, two payoffs:

- **Upgrade a model** → edit `config/tiers.sh`. The app never notices.
- **Change a behaviour** → edit one entry in `app/lib/usecases.ts`. The models never notice.

---

## Request flow for one message

```
 Browser (app/page.tsx)
   │  POST /api/chat  { messages, useCaseId: "auto", overrides }
   ▼
 Next.js server (app/api/chat/route.ts)          ← the API key lives HERE, never in the browser
   │  1. useCaseId "auto"? → ask the fast model to classify (~200 ms)
   │  2. resolve use case → alias + system prompt + parameters
   │  3. if 📚 on → POST :8800/query       ┐ run together, added
   │  4. if 🌐 on → search + fetch top page ┘ to the user turn
   │  5. POST gateway :4000  { model: alias, stream: true }
   │  6. pipe the SSE stream straight back, unmodified
   │     + headers: x-routed-model, x-routed-usecase, x-cloud, x-web, x-rag
   ▼
 Browser (app/lib/useLocalChat.ts)
   parses SSE → appends deltas → live bubble → tok/s + cutoff footer
```

The stream is piped with `new Response(upstream.body)` — zero re-encoding, zero buffering, so tokens reach the screen with no added latency.

---

## The files that matter

Read them in this order.

| File | What it is |
|---|---|
| `config/tiers.sh` | **Every model choice, in one place.** Per RAM tier. The installer sources this. |
| `app/lib/usecases.ts` | **The registry.** Use case → alias → system prompt + parameters. Reads `tier.json` so lanes the machine didn't install are hidden entirely. |
| `app/api/chat/route.ts` | **The server proxy.** Keeps the key server-side, resolves auto-routing, injects retrieval, pipes the stream. |
| `app/lib/useLocalChat.ts` | **The streaming hook.** SSE parsing, abort, tokens/sec, cutoff detection. |
| `app/page.tsx` | The whole UI in one client component. |
| `bin/lane.sh` | On-demand model lanes, including the heavy-lane swap. |
| `install.sh` | Hardware detection → tier → prerequisites → models → services → verify. |

---

## The auto-router

`autoRoute()` sends the user's last message to the fast model with a constrained prompt: *"Classify into: chat | code | fast. Reply with only the word."*

Design decisions worth noticing:

- `max_tokens: 5, temperature: 0` — classification must be cheap and deterministic.
- The router **can never pick a cloud or unfiltered lane**. `ROUTABLE` filters them out. Privacy and safety are enforced by architecture, not by a prompt asking nicely.
- Any error falls back to general chat. Routing failure must never break chatting.
- The chosen model is reported back in a response header, so the UI can show which model actually answered.

This is LLM-as-router in miniature — the same pattern a full agent system uses.

---

## Memory: the constraint that shapes everything

Apple Silicon has **unified memory** — no separate VRAM. macOS, your apps, and the model all draw from the same pool. And generation speed is **bandwidth-bound**: every token requires reading the entire active model from memory once.

Consequences:

- **Quantization matters.** 4-bit weights are a quarter the bytes of 16-bit, so roughly four times the speed.
- **Mixture-of-Experts is the cheat code.** Qwen3-30B-A3B has 30B parameters but activates ~3B per token, so it reads ~3B worth of weights per token — big-model quality at small-model speed.
- **You cannot run everything at once.** On 36 GB, the general model (16 GB) plus the fast model (2.3 GB) is already 18 GB, and macOS wants ~10 GB.

So the system enforces three rules in code:

1. Only general + fast stay resident.
2. Only one on-demand lane runs at a time (`bin/lane.sh` stops the other first).
3. A **heavy** lane — one too large to coexist with the general model — parks the general model on the way in and restores it on the way out.

Rule 3 is what lets a 36 GB Mac run a 27B specialist at all. Without it, loading a third model pushes the machine into swap and generation speed collapses.

Diagnose any slowness with `sysctl vm.swapusage` first. Swap over ~2 GB during a chat means one model too many is loaded.

---

## Infrastructure truth

The rule that fixed the most bugs: **never ask the model about its own state.**

Models have no self-knowledge. Asked what they are, they guess. Asked whether they searched the web, they guess. Asked why they stopped mid-sentence, they invent a reason.

So every piece of state is asserted by infrastructure and displayed by the UI:

- **Which model answered** → response header, shown in the footer.
- **Whether retrieval ran** → the route knows, and injects an explicit status block every turn a toggle is on, including "ran but found nothing", with an instruction to disregard earlier denials in the conversation.
- **Why generation stopped** → `finish_reason` from the stream → a ⚠ cutoff notice.
- **Whether a lane is running** → the API polls the actual port before answering, never reports a state it hasn't verified.
- **Identity** → baked into the system prompt from `tier.json`.

Anything built on top of this system must preserve that pattern.

---

## Security posture

- Every service binds `127.0.0.1`. Nothing is reachable from the network.
- The gateway key is generated at install time with `openssl rand`, stored `chmod 600`, and never leaves the machine.
- The browser never sees a key — `/api/chat` is a server-side proxy.
- `/api/lanes` can execute a shell script, so it is deliberately narrow: a hard whitelist of lane names, `execFile` with a fixed absolute path and **no shell interpolation**, and exactly two valid actions. Injection attempts return 400.
- The unfiltered lane is `restricted`: never auto-routed, never granted tools, and it has **no fallback** — if it's off you get an error, not a quiet answer from a different model.
- Binding to loopback does not stop a website open in your browser from calling `127.0.0.1`. `app/middleware.ts` rejects cross-site writes and unknown hosts. To serve the app under another name (Tailscale Serve), set `ASHER_ALLOWED_HOSTS` in `.env.local`.
- Notes and web pages are placed in the user turn inside `<context>` tags, never in the system prompt. That lowers the risk of prompt injection; it does not remove it.
- `bin/serve.sh` drops the vllm-mlx log line that quotes each message.
- Inference runs under `launchd` as your user, never in Docker — containers on macOS cannot reach Metal.

---

## Extending it

Good next steps, roughly in order of value:

1. **Agent mode** — a tool loop: model returns `tool_calls` → execute → append a `tool` message → repeat (cap ~8 iterations). Start with two built-in tools (web search, knowledge search), then mount MCP servers. Pin it to the general model; the fast model routes but shouldn't run the loop.
2. **Tracing** — every model call into a local trace viewer, so you can see what actually happened. Do this *before* letting an agent take actions.
3. **Vision** — the message `content` becomes an array of parts with `image_url`. This is the one place the simple string model breaks.
4. **Real persistence** — conversations currently live in `localStorage`. Postgres or SQLite gets you cross-device history.
5. **Remote access** — Tailscale Serve puts the app on your phone with no public exposure.
