"use client";

/**
 * useLocalChat — a hand-rolled streaming chat hook.
 *
 * This is the same SSE parsing you wrote in Level 1, packaged as a
 * reusable React hook. Read it once and you understand what libraries
 * like Vercel's AI SDK do under the hood.
 *
 * State model:
 *   messages  — the conversation (what gets re-sent every turn)
 *   status    — idle | streaming | error
 *   phase     — what the system is actually doing right now, for the UI:
 *               retrieving (notes/web) → waiting (no token yet) → streaming
 *   meta      — which model/use case answered the last turn (for the UI)
 */

import { useCallback, useRef, useState } from "react";

export interface Msg {
  role: "user" | "assistant";
  content: string;
  /** metadata about how this assistant message was produced */
  model?: string;
  useCaseId?: string;
  cloud?: boolean;
  web?: boolean;
  rag?: boolean;
  tps?: number;
  /** true when generation stopped because it hit the max-token limit */
  cutoff?: boolean;
  /** true when you pressed Stop; the partial reply is kept */
  stopped?: boolean;
}

/**
 * What the system is doing, asserted by this hook from the request itself.
 * "retrieving" is only claimed when a lookup was actually asked for, and it
 * ends when the response headers arrive, which the server sends after the
 * lookups have finished.
 */
export type Phase = "idle" | "retrieving" | "waiting" | "streaming" | "error";

export function useLocalChat() {
  const [messages, setMessages] = useState<Msg[]>([]);
  const [status, setStatus] = useState<"idle" | "streaming" | "error">("idle");
  /** Asserted from what the request is doing — never guessed, never from the model. */
  const [phase, setPhase] = useState<Phase>("idle");
  const [error, setError] = useState<string | null>(null);
  const abortRef = useRef<AbortController | null>(null);

  const stop = useCallback(() => {
    abortRef.current?.abort(); // send() keeps the partial reply and resets status
  }, []);

  /** Show another conversation. A reply still streaming belongs to the old one. */
  const setMessagesExternal = useCallback((msgs: Msg[]) => {
    const running = abortRef.current;
    abortRef.current = null;
    running?.abort();
    setMessages(msgs);
    setError(null);
    setStatus("idle");
    setPhase("idle");
  }, []);

  const send = useCallback(
    async (
      text: string,
      useCaseId: string,
      overrides?: {
        systemPrompt?: string;
        params?: Record<string, number>;
        web?: boolean;
        rag?: boolean;
        skillIds?: string[];
        projectId?: string;
      },
      onComplete?: (msgs: Msg[]) => void,
    ) => {
      setError(null);
      setStatus("streaming");
      setPhase(overrides?.rag || overrides?.web ? "retrieving" : "waiting");

      const userMsg: Msg = { role: "user", content: text };
      // Snapshot history for the request BEFORE React state updates settle.
      const history = [...messages, userMsg].map(({ role, content }) => ({ role, content }));
      // Optimistically render the user message + an empty assistant bubble.
      setMessages((prev) => [...prev, userMsg, { role: "assistant", content: "" }]);

      const controller = new AbortController();
      abortRef.current = controller;
      const t0 = performance.now();
      let firstTokenAt = 0;
      let tokenCount = 0;
      let full = "";
      let meta: Partial<Msg> = {};

      try {
        const res = await fetch("/api/chat", {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ messages: history, useCaseId, overrides }),
          signal: controller.signal,
        });

        if (!res.ok) {
          const body = await res.json().catch(() => ({ error: `HTTP ${res.status}` }));
          throw new Error(body.error ?? `HTTP ${res.status}`);
        }

        // Which model actually answered? (Set server-side — matters in Auto mode.)
        const routedModel = res.headers.get("x-routed-model") ?? "?";
        const routedUseCase = res.headers.get("x-routed-usecase") ?? useCaseId;
        const cloud = res.headers.get("x-cloud") === "1";
        const web = res.headers.get("x-web") === "1";
        const rag = res.headers.get("x-rag") === "1";

        const reader = res.body!.getReader();
        const decoder = new TextDecoder();
        let buf = "";
        let finishReason: string | null = null;

        const patchLast = (patch: Partial<Msg>) =>
          setMessages((prev) => {
            const next = [...prev];
            next[next.length - 1] = { ...next[next.length - 1], ...patch };
            return next;
          });

        // Headers are sent after the server's lookups finished, so the wait is over.
        setPhase("waiting");

        meta = { model: routedModel, useCaseId: routedUseCase, cloud, web, rag };
        patchLast(meta);

        while (true) {
          const { done, value } = await reader.read();
          if (done) break;
          buf += decoder.decode(value, { stream: true });

          const lines = buf.split("\n");
          buf = lines.pop() ?? "";

          for (const line of lines) {
            if (!line.startsWith("data: ")) continue;
            const payload = line.slice(6).trim();
            if (payload === "[DONE]") continue;
            try {
              const parsed = JSON.parse(payload).choices?.[0];
              if (parsed?.finish_reason) finishReason = parsed.finish_reason;
              const delta = parsed?.delta?.content;
              if (delta) {
                if (!firstTokenAt) {
                  firstTokenAt = performance.now() - t0;
                  setPhase("streaming");
                }
                tokenCount++;
                full += delta;
                patchLast({ content: full });
              }
            } catch {
              /* incomplete JSON across chunk boundary — buffered next round */
            }
          }
        }

        const genSecs = (performance.now() - t0 - firstTokenAt) / 1000;
        const tps = genSecs > 0 ? Math.round(tokenCount / genSecs) : undefined;
        const cutoff = finishReason === "length";
        patchLast({ tps, cutoff });
        setStatus("idle");
        setPhase("idle");
        onComplete?.([
          ...messages,
          userMsg,
          { role: "assistant", content: full, ...meta, tps, cutoff },
        ]);
      } catch (err: unknown) {
        // Save the question either way, plus whatever part of the reply arrived.
        const partial: Msg[] = full ? [{ role: "assistant", content: full, ...meta, stopped: true }] : [];
        const saved = [...messages, userMsg, ...partial];
        // Aborted by opening another chat: that chat is on screen now, so only
        // the saved copy of this one may change.
        if (abortRef.current === controller) {
          setMessages(saved);
          const aborted = (err as Error).name === "AbortError";
          setStatus(aborted ? "idle" : "error");
          setPhase(aborted ? "idle" : "error");
          if (!aborted) setError((err as Error).message);
        }
        onComplete?.(saved);
      }
    },
    [messages],
  );

  return { messages, status, phase, error, send, stop, setMessages: setMessagesExternal };
}
