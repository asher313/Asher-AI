# Troubleshooting

Every problem in this file was hit for real during the original build and has a known fix. Check here before debugging anything.

**Start with one command.** It answers most questions:

```bash
~/ai-lab/bin/status.sh
```

Logs live in `~/Library/Logs/ai/`. The useful ones: `vllm-general.err.log` (the model), `litellm.err.log` (the gateway), `chat-ui.err.log` (the app).

---

## The app won't load / everything is broken

### "NOT REGISTERED" in status.sh

**Cause:** macOS Background Task Management deregisters background items you haven't approved. When that happens `launchctl kickstart` fails because there is no service to start. This is the single most common failure and it can happen mid-session, not just after a reboot.

**Fix:**
```bash
~/ai-lab/bin/restore.sh
```
Then make it permanent: **System Settings → General → Login Items & Extensions → Allow in the Background** → enable every **Asher AI** entry.

### The gateway returns 500, or a lane "won't start"

Run `status.sh` **first**. A deregistered gateway looks exactly like a broken model. Same fix as above.

### Nothing starts after a reboot

Open the **Asher AI** app — it bootstraps everything. Same root cause; the Login Items approval prevents it.

---

## Speed

### Everything got slow

```bash
sysctl vm.swapusage
```

**Over ~2 GB of swap while chatting means one model too many is loaded.** An AI model must be entirely in memory; when it doesn't fit, macOS compresses and swaps it, and generation speed collapses.

Fixes, in order:
1. Stop any on-demand lane you left running: `~/ai-lab/bin/lane.sh coder off`
2. Check what else is eating memory — `status.sh` prints the top consumers. Browsers, Docker, VMs and other AI tools are the usual suspects.
3. If it persists, your Mac may be a tier too low for its models. Re-run `./install.sh --tier 24` (or 16) to drop down.

### The first message takes 30–60 seconds

Normal. The model is loading into memory. Everything after that is fast. On-demand lanes do this every time you start them.

### A long conversation got slow

The whole conversation is re-sent every turn, so cost grows with length. Watch the context meter above the composer. Start a new chat when it turns amber.

---

## Answers are wrong

### It claims it can't access the web or your notes, when the toggle is on

Already handled: the app injects an explicit status notice every turn a toggle is on. If you still see this, the model is repeating its own earlier denial from the conversation — start a new chat.

### It answered about a document but got it wrong

Check the context meter. If a document is larger than the context window, the model only ever saw part of it — and models do not know what they weren't shown, so they fill gaps confidently.

For large documents, index them instead of attaching them:
```bash
~/ai-lab/bin/index-notes.sh ~/folder-with-the-document
```
Then use the **📚** button and ask specific questions.

### It stopped mid-sentence

You hit the response length cap. The message carries a ⚠ notice when this happens. Raise **Max response tokens** in **⚙ Tune**, or just say "continue from where you stopped".

### It says it's ChatGPT, or Claude, or made by Apple

Models have no self-knowledge and will guess. The app tells each model what it is via its system prompt, and the footer under every reply shows which model *actually* answered — that footer is the truth, not the model's claim.

### Two answers cite different facts from your notes

Your notes probably contain both. Check the cited source names.

---

## Indexing your notes

### "macOS blocked access to this folder"

Folders in **iCloud Drive, Desktop, Documents or Downloads** are protected. Grant access to your terminal:

**System Settings → Privacy & Security → Full Disk Access** → add **Terminal** (or iTerm), then run the command again.

This is also why the indexer refuses to report success when it can't read anything — a silent "indexed 0 files" is worse than an error.

### "No readable notes found"

It looks for `.md`, `.markdown`, `.txt`, `.text`, `.org`, `.rst`. Files under 40 characters are skipped, as are hidden folders (`.git`, `.obsidian`, `.trash`).

### I renamed some notes and now there are duplicates

Re-indexing overwrites a file at the same path but doesn't remove entries for paths that no longer exist. Renamed and deleted notes leave their old entries behind. Nothing breaks; you may just see a stale citation.

---

## Install problems

### It stopped partway through

Re-run `./install.sh`. It resumes and keeps finished downloads.

### "Command Line Tools are required"

A system dialog opens. Click Install, wait for it to finish, then re-run the installer.

### It needs a terminal

Run `./install.sh` directly rather than piping it. To skip every prompt: `./install.sh --yes`.

### Not enough disk

The installer tells you exactly how much it needs before downloading anything. Models live in `~/.cache/huggingface/hub` — that's what to delete if you need the space back.

---

## Removing it

```bash
./install.sh --uninstall
```

Stops and removes all services and the app. It deliberately leaves your data alone:

- `~/ai-lab` — projects, skills, config, your gateway key
- `~/.cache/huggingface/hub` — the downloaded models (tens of GB)

Delete those yourself if you want the space.

---

## Things that look broken but aren't

| What you see | What it is |
|---|---|
| `register_model … not in cost map` in the gateway log | Local models have no price. Harmless. |
| `ECONNREFUSED 127.0.0.1:4000` at startup | The app started before the gateway. It recovers on its own. |
| The coding lane shows "stopped" | Correct. On-demand lanes only run when you start them. |
| `<think>` tags | Some models emit reasoning blocks. The app strips them at display. |
| Turning on the unfiltered lane stops the everyday model | Intended. It's too large to run alongside — it comes back when you turn the lane off. |
