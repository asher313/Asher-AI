"""Index a folder of notes into the knowledge service. See index-notes.sh."""

import argparse
import json
import os
import sys
import urllib.error
import urllib.request

EXTS = (".md", ".markdown", ".txt", ".text", ".org", ".rst")
SKIP_DIRS = {"node_modules", "__pycache__", "Library"}
BATCH = 20
MIN_CHARS = 40  # shorter than this is not worth retrieving


def scan(folder):
    """Return (docs, unreadable ids). Raises if any directory can't be listed:
    a swallowed permission error is how an indexer indexes nothing and reports
    success — and here it would also make /prune delete good entries."""

    def fail(err):
        raise err

    docs, unreadable = [], []
    for root, dirs, names in os.walk(folder, onerror=fail):
        dirs[:] = sorted(d for d in dirs if not d.startswith(".") and d not in SKIP_DIRS)
        for name in sorted(names):
            if name.startswith(".") or not name.lower().endswith(EXTS):
                continue
            path = os.path.join(root, name)
            try:
                with open(path, encoding="utf-8") as f:
                    text = f.read()
            except (UnicodeDecodeError, OSError):
                unreadable.append(path)
                continue
            if len(text.strip()) >= MIN_CHARS:
                meta = {"source": os.path.relpath(path, folder), "root": folder}
                docs.append({"id": path, "text": text, "metadata": meta})
    return docs, unreadable


def call(rag, path, body=None):
    req = urllib.request.Request(
        rag + path,
        data=None if body is None else json.dumps(body).encode(),
        headers={"Content-Type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=600) as r:
        return json.load(r)


def main(argv=None):
    ap = argparse.ArgumentParser(prog="index-notes.sh")
    ap.add_argument("folder")
    ap.add_argument("--rebuild", action="store_true", help="forget everything indexed, from every folder, first")
    args = ap.parse_args(argv)
    rag = os.environ.get("RAG_URL", "http://127.0.0.1:8800")
    folder = os.path.realpath(os.path.expanduser(args.folder))

    if not os.path.isdir(folder):
        sys.exit(f"Not a folder: {folder}")
    try:
        before = call(rag, "/stats")
    except (urllib.error.URLError, OSError):
        sys.exit(f"The knowledge service isn't responding at {rag}.\nStart it with: ~/ai-lab/bin/start-all.sh")

    try:
        docs, unreadable = scan(folder)
    except OSError as e:
        sys.exit(
            f"Could not read {e.filename}: {e.strerror}\nNothing was changed.\n"
            "If this folder is in iCloud Drive, Desktop, Documents or Downloads, allow Terminal under\n"
            "System Settings → Privacy & Security → Full Disk Access, then run this again."
        )
    if not docs:
        sys.exit(f"No readable notes found in {folder}. Nothing was changed.\nLooked for: {', '.join(EXTS)}")

    if args.rebuild:
        call(rag, "/reset", {})
    chunks = failed = 0
    for i in range(0, len(docs), BATCH):
        try:
            chunks += call(rag, "/ingest", {"docs": docs[i : i + BATCH]})["ingested_chunks"]
        except (urllib.error.URLError, OSError) as e:
            failed += 1
            print(f"  ! a batch failed to index ({e})")
    print(f"Indexed {len(docs)} notes into {chunks} searchable pieces.")

    # Unreadable files still exist, so their old entries stay.
    keep = [d["id"] for d in docs] + unreadable
    removed = call(rag, "/prune", {"root": folder, "keep": keep})["removed_chunks"]
    if removed:
        print(f"Forgot {removed} pieces from notes that no longer exist.")
    if unreadable:
        print(f"Could not read {len(unreadable)} file(s); their earlier entries were kept.")
    if before.get("legacy_chunks") and not args.rebuild:
        print(
            f"{before['legacy_chunks']} pieces come from an older index and may duplicate these notes.\n"
            "Run once with --rebuild to clear them, then re-index any other folders."
        )
    print(f"Knowledge base: {before['chunks']} → {call(rag, '/stats')['chunks']} pieces.")
    if failed:
        sys.exit(f"{failed} batch(es) failed. Re-run to retry.")


if __name__ == "__main__":
    main()
