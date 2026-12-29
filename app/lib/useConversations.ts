"use client";

/**
 * Conversation history. The server keeps it on disk (lib/conversationStore.ts),
 * so the desktop app and a browser tab show the same chats.
 */

import { useCallback, useEffect, useRef, useState } from "react";
import type { Msg } from "./useLocalChat";

export interface Conversation {
  id: string;
  title: string;
  useCaseId: string;
  projectId?: string;
  messages: Msg[];
  updatedAt: number;
}

/** Where chats lived before they moved to disk. Read once, never written or cleared. */
const OLD_KEY = "asher-ui-conversations-v1";
const MOVED_KEY = "asher.conversations.moved";

async function put(c: Conversation): Promise<void> {
  const r = await fetch("/api/conversations", {
    method: "PUT",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(c),
  });
  if (!r.ok) throw new Error(`HTTP ${r.status}`);
}

/**
 * Copy this browser's old chats to disk, once. Only once: afterwards a chat
 * deleted in the app must not come back because a browser still remembers it.
 */
async function moveOldChats(): Promise<void> {
  if (localStorage.getItem(MOVED_KEY)) return;
  const old: Conversation[] = JSON.parse(localStorage.getItem(OLD_KEY) ?? "[]");
  for (const c of old) await put(c);
  localStorage.setItem(MOVED_KEY, new Date().toISOString());
}

export function useConversations(onProblem: (message: string) => void) {
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const [activeId, setActiveId] = useState<string | null>(null);
  const report = useRef(onProblem);
  report.current = onProblem;

  useEffect(() => {
    (async () => {
      await moveOldChats().catch(() =>
        report.current("Some earlier chats could not be copied to disk. They are still in this browser; reload to retry."));
      const r = await fetch("/api/conversations", { cache: "no-store" });
      if (!r.ok) throw new Error(`HTTP ${r.status}`);
      const saved: Conversation[] = (await r.json()).conversations;
      // Keep anything sent while this was loading.
      setConversations((now) => [...now, ...saved.filter((s) => !now.some((c) => c.id === s.id))]);
    })().catch(() => report.current("Your saved chats could not be loaded. Reload to try again."));
  }, []);

  const upsert = useCallback((id: string, useCaseId: string, messages: Msg[], projectId?: string) => {
    const firstUser = messages.find((m) => m.role === "user");
    const title = (firstUser?.content ?? "New chat").split("\n")[0].slice(0, 48);
    const conv: Conversation = { id, title, useCaseId, projectId, messages, updatedAt: Date.now() };
    setConversations((now) => [conv, ...now.filter((c) => c.id !== id)]);
    put(conv).catch(() => report.current("This chat could not be saved to disk."));
  }, []);

  const remove = useCallback((id: string) => {
    setConversations((now) => now.filter((c) => c.id !== id));
    setActiveId((now) => (now === id ? null : now));
    fetch(`/api/conversations?id=${encodeURIComponent(id)}`, { method: "DELETE" })
      .then((r) => { if (!r.ok) throw new Error(); })
      .catch(() => report.current("That chat could not be deleted from disk."));
  }, []);

  return { conversations, activeId, setActiveId, upsert, remove };
}

export const newId = () =>
  `c-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
