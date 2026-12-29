#!/usr/bin/env python3
"""Measure what a chat feels like: time to first token and streaming speed.

    ~/ai-lab/.venv/bin/python ~/ai-lab/bin/bench.py            (port 8200)
    ~/ai-lab/.venv/bin/python ~/ai-lab/bin/bench.py --port 8201

Run it, change config/serve-opts, restart, run it again, and compare. The
follow-up row is the one a prefix cache should improve. Prompts are synthetic.
"""

import argparse
import json
import statistics
import time
import urllib.request

FILLER = "The quick brown fox jumps over the lazy dog near the river bank. "


def ask(base, model, messages, max_tokens):
    body = {"model": model, "messages": messages, "max_tokens": max_tokens, "temperature": 0, "stream": True}
    req = urllib.request.Request(
        f"{base}/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"}
    )
    start, first, last, pieces = time.perf_counter(), None, None, []
    with urllib.request.urlopen(req, timeout=600) as r:
        for line in r:
            if not line.startswith(b"data: ") or line.strip() == b"data: [DONE]":
                continue
            choices = json.loads(line[6:]).get("choices") or [{}]
            delta = choices[0].get("delta") or {}
            text = delta.get("content") or delta.get("reasoning_content")
            if text:
                last = time.perf_counter()
                first = first or last
                pieces.append(text)
    if first is None:
        raise SystemExit("The model returned no text.")
    # Chunks approximate tokens: fine for comparing two runs of the same model.
    speed = (len(pieces) - 1) / (last - first) if last > first else 0.0
    return first - start, speed, "".join(pieces)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--port", type=int, default=8200)
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--max-tokens", type=int, default=200)
    args = ap.parse_args()
    base = f"http://127.0.0.1:{args.port}"
    with urllib.request.urlopen(f"{base}/v1/models", timeout=5) as r:
        model = json.load(r)["data"][0]["id"]

    rows = {"short prompt": [], "long prompt": [], "follow-up": []}
    for run in range(args.runs):
        # A unique opening stops one run's cache from helping the next.
        tag = f"Run {run} {time.time_ns()}. "
        rows["short prompt"].append(ask(base, model, [{"role": "user", "content": tag + "Describe a harbour."}], args.max_tokens)[:2])
        chat = [{"role": "user", "content": tag + FILLER * 400 + "Describe the text above."}]
        ttft, speed, reply = ask(base, model, chat, args.max_tokens)
        rows["long prompt"].append((ttft, speed))
        chat += [{"role": "assistant", "content": reply}, {"role": "user", "content": "Now describe it differently."}]
        rows["follow-up"].append(ask(base, model, chat, args.max_tokens)[:2])

    print(f"{model}, median of {args.runs}")
    print(f"{'':14}{'first token':>13}{'chunks/s':>11}")
    for name, values in rows.items():
        ttft, speed = (statistics.median(v) for v in zip(*values))
        print(f"{name:14}{ttft:>12.2f}s{speed:>11.1f}")


if __name__ == "__main__":
    main()
