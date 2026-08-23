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
}

export function useLocalChat() {
  const [messages, setMessages] = useState<Msg[]>([]);
  const [status, setStatus] = useState<"idle" | "streaming" | "error">("idle");
  const [error, setError] = useState<string | null>(null);
  const abortRef = useRef<AbortController | null>(null);

  const stop = useCallback(() => {
    abortRef.current?.abort();
    setStatus("idle");
  }, []);

  const clear = useCallback(() => {
    setMessages([]);
    setError(null);
    setStatus("idle");
  }, []);

  const setMessagesExternal = useCallback((msgs: Msg[]) => {
    setMessages(msgs);
    setError(null);
    setStatus("idle");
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
        let full = "";
        let finishReason: string | null = null;

        const patchLast = (patch: Partial<Msg>) =>
          setMessages((prev) => {
            const next = [...prev];
            next[next.length - 1] = { ...next[next.length - 1], ...patch };
            return next;
          });

        patchLast({ model: routedModel, useCaseId: routedUseCase, cloud, web, rag });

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
                if (!firstTokenAt) firstTokenAt = performance.now() - t0;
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
        onComplete?.([
          ...messages,
          userMsg,
          { role: "assistant", content: full, model: routedModel, useCaseId: routedUseCase, cloud, web, rag, tps, cutoff },
        ]);
      } catch (err: unknown) {
        if ((err as Error).name === "AbortError") {
          setStatus("idle"); // user hit Stop — keep partial output
        } else {
          setError((err as Error).message);
          setStatus("error");
        }
      }
    },
    [messages],
  );

  return { messages, status, error, send, stop, clear, setMessages: setMessagesExternal };
}
