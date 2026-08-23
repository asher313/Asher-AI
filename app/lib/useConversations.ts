"use client";

/**
 * Conversation persistence in localStorage.
 * Good enough for a private single-user box; graduate to Postgres
 * (already on the Studio) when you want cross-device history.
 */

import { useCallback, useEffect, useState } from "react";
import type { Msg } from "./useLocalChat";

export interface Conversation {
  id: string;
  title: string;
  useCaseId: string;
  projectId?: string;
  messages: Msg[];
  updatedAt: number;
}

const KEY = "asher-ui-conversations-v1";
const MAX_CONVERSATIONS = 100;

function loadAll(): Conversation[] {
  if (typeof window === "undefined") return [];
  try {
    return JSON.parse(localStorage.getItem(KEY) ?? "[]");
  } catch {
    return [];
  }
}

export function useConversations() {
  const [conversations, setConversations] = useState<Conversation[]>([]);
  const [activeId, setActiveId] = useState<string | null>(null);

  useEffect(() => {
    setConversations(loadAll());
  }, []);

  const persist = useCallback((next: Conversation[]) => {
    const trimmed = next
      .sort((a, b) => b.updatedAt - a.updatedAt)
      .slice(0, MAX_CONVERSATIONS);
    setConversations(trimmed);
    localStorage.setItem(KEY, JSON.stringify(trimmed));
  }, []);

  const upsert = useCallback(
    (id: string, useCaseId: string, messages: Msg[], projectId?: string) => {
      const firstUser = messages.find((m) => m.role === "user");
      const title = (firstUser?.content ?? "New chat").split("\n")[0].slice(0, 48);
      const existing = loadAll();
      const idx = existing.findIndex((c) => c.id === id);
      const conv: Conversation = { id, title, useCaseId, projectId, messages, updatedAt: Date.now() };
      if (idx >= 0) existing[idx] = conv;
      else existing.unshift(conv);
      persist(existing);
    },
    [persist],
  );

  const remove = useCallback(
    (id: string) => {
      persist(loadAll().filter((c) => c.id !== id));
      if (activeId === id) setActiveId(null);
    },
    [persist, activeId],
  );

  return { conversations, activeId, setActiveId, upsert, remove };
}

export const newId = () =>
  `c-${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`;
