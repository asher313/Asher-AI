"use client";

import { memo, useEffect, useRef, useState } from "react";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { copyText } from "@/lib/desktop";
import type { Msg } from "@/lib/useLocalChat";

const PLUGINS = [remarkGfm];

/**
 * Qwen3-family "thinking" models emit <think>…</think> blocks. Strip them at
 * render; state keeps the raw text so nothing is silently lost.
 */
const clean = (s: string) =>
  s.replace(/<think>[\s\S]*?<\/think>/g, "").replace(/^\s*<think>[\s\S]*$/, "").trimStart();

function CopyButton({ text }: { text: string }) {
  const [state, setState] = useState<"idle" | "copied" | "failed">("idle");
  const timer = useRef<ReturnType<typeof setTimeout>>(undefined);
  useEffect(() => () => clearTimeout(timer.current), []);

  async function copy() {
    clearTimeout(timer.current);
    try {
      await copyText(text);
      setState("copied");
    } catch {
      setState("failed");
    }
    timer.current = setTimeout(() => setState("idle"), 1800);
  }

  return (
    <>
      <button type="button" className="copy-btn" onClick={copy} aria-label="Copy reply">
        {state === "copied" ? "Copied" : state === "failed" ? "Failed" : "Copy"}
      </button>
      <span role="status" className="sr-only">
        {state === "copied" ? "Copied" : state === "failed" ? "Could not copy" : ""}
      </span>
    </>
  );
}

/** Memoized: while one reply streams, the others must not re-parse Markdown. */
export const AssistantMessage = memo(function AssistantMessage({ m, live }: { m: Msg; live: boolean }) {
  const text = clean(m.content);
  return (
    <div className="bubble assistant-bubble">
      <div className="md">
        {text ? (
          <ReactMarkdown remarkPlugins={PLUGINS}>{text}</ReactMarkdown>
        ) : (
          live && <span className="thinking" role="status">Thinking…</span>
        )}
      </div>
      {!live && (
        <div className="turn-meta">
          {text && <CopyButton text={text} />}
          <span>
            {m.model}
            {typeof m.tps === "number" && <> · {m.tps} tok/s</>}
            {m.cloud ? <span className="cloud-badge"> · CLOUD</span> : <> · local</>}
            {m.web && <span className="web-badge"> · 🌐 web</span>}
            {m.rag && <span className="web-badge"> · 📚 notes</span>}
            {m.stopped && <> · stopped</>}
          </span>
          {m.cutoff && (
            <span className="cutoff-note">
              ⚠ Reached the length limit. Raise “Max response tokens” in Tune, or reply “continue”.
            </span>
          )}
        </div>
      )}
    </div>
  );
});
