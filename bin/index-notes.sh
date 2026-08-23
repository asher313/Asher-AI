#!/bin/zsh
# ─────────────────────────────────────────────────────────────────────────────
#  index-notes.sh — make a folder of notes searchable by the AI.
#
#  Usage:
#      ~/ai-lab/bin/index-notes.sh ~/Documents/Notes
#      ~/ai-lab/bin/index-notes.sh ~/Obsidian/MyVault
#
#  After this runs, turn on the 📚 button in the app and ask questions about
#  your own notes. Answers cite the file they came from.
#
#  Works with: .md .markdown .txt .text .org .rst
#  Re-running is safe — a file that hasn't changed lands on the same id and
#  simply overwrites itself.
# ─────────────────────────────────────────────────────────────────────────────
set -u

RAG="${RAG_URL:-http://127.0.0.1:8800}"
FOLDER="${1:-}"

if [[ -z "$FOLDER" ]]; then
  print -r -- "Usage: index-notes.sh <folder>"
  print -r -- ""
  print -r -- "Examples:"
  print -r -- "  index-notes.sh ~/Documents/Notes"
  print -r -- "  index-notes.sh ~/Obsidian/MyVault"
  exit 1
fi

FOLDER="${FOLDER:A}"   # absolute, symlinks resolved
if [[ ! -d "$FOLDER" ]]; then
  print -r -- "Not a folder: $FOLDER"
  exit 1
fi

# The knowledge service must be up — otherwise we'd walk everything for nothing.
if ! curl -s -o /dev/null -m 5 "$RAG/stats"; then
  print -r -- "The knowledge service isn't responding at $RAG."
  print -r -- "Start it with:  ~/ai-lab/bin/start-all.sh"
  exit 1
fi

BEFORE=$(curl -s -m 10 "$RAG/stats" | sed -n 's/.*"chunks":[[:space:]]*\([0-9]*\).*/\1/p')

print -r -- "Indexing: $FOLDER"
print -r -- "This reads your files and stores searchable pieces of them locally."
print -r -- ""

"$HOME/ai-lab/.venv/bin/python" - "$FOLDER" "$RAG" <<'PY'
import json, os, sys, urllib.request, urllib.error

folder, rag = sys.argv[1], sys.argv[2]
EXTS = (".md", ".markdown", ".txt", ".text", ".org", ".rst")
BATCH = 20

batch, chunks, files, skipped, errors = [], 0, 0, 0, 0

def flush():
    global batch, chunks, errors
    if not batch:
        return
    req = urllib.request.Request(
        f"{rag}/ingest",
        data=json.dumps({"docs": batch}).encode(),
        headers={"Content-Type": "application/json"},
    )
    try:
        r = json.load(urllib.request.urlopen(req, timeout=300))
        chunks += r.get("ingested_chunks", 0)
    except Exception as e:
        errors += 1
        print(f"  ! a batch failed to index ({e})")
    batch = []

def walk_error(err):
    # Do NOT swallow this. A permissions error here is exactly how an indexer
    # silently indexes nothing and reports success.
    raise err

try:
    for root, dirs, names in os.walk(folder, onerror=walk_error):
        # skip dotfolders (.git, .obsidian, .trash) and common junk
        dirs[:] = [d for d in dirs if not d.startswith(".") and d not in
                   ("node_modules", "__pycache__", "Library")]
        for name in names:
            if name.startswith(".") or not name.lower().endswith(EXTS):
                continue
            path = os.path.join(root, name)
            try:
                text = open(path, encoding="utf-8").read()
            except (UnicodeDecodeError, PermissionError, OSError):
                skipped += 1
                continue
            if len(text.strip()) < 40:      # nothing worth retrieving
                skipped += 1
                continue
            rel = os.path.relpath(path, folder)
            batch.append({"id": rel, "text": text, "metadata": {"source": rel}})
            files += 1
            if files % 50 == 0:
                print(f"  … {files} files")
            if len(batch) >= BATCH:
                flush()
    flush()
except PermissionError as e:
    print()
    print("  macOS blocked access to this folder.")
    print(f"  {e}")
    print()
    print("  If the folder is in iCloud Drive, Desktop, Documents or Downloads,")
    print("  grant Full Disk Access to Terminal:")
    print("    System Settings → Privacy & Security → Full Disk Access → add Terminal")
    print("  then run this again.")
    sys.exit(2)

print()
if files == 0:
    print(f"  No readable notes found in that folder.")
    print(f"  Looked for: {', '.join(EXTS)}")
    sys.exit(3)

print(f"  Indexed {files} files into {chunks} searchable pieces.")
if skipped:
    print(f"  Skipped {skipped} (empty, binary, or unreadable).")
if errors:
    print(f"  {errors} batch(es) failed — re-run to retry.")
PY

rc=$?
if (( rc != 0 )); then
  exit $rc
fi

AFTER=$(curl -s -m 10 "$RAG/stats" | sed -n 's/.*"chunks":[[:space:]]*\([0-9]*\).*/\1/p')
print -r -- ""
print -r -- "Knowledge base: ${BEFORE:-0} → ${AFTER:-?} pieces total."
print -r -- ""
print -r -- "Now open the app, turn on the 📚 button, and ask about your notes."
print -r -- ""
print -r -- "To keep it current, re-run this after you add or edit notes:"
print -r -- "  ~/ai-lab/bin/index-notes.sh \"$FOLDER\""
