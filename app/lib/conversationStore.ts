/**
 * Conversations on disk, one JSON file each: ~/ai-lab/data/conversations/<id>.json
 *
 * They used to live only in the browser's localStorage. The desktop app has its
 * own storage, so history kept there would not appear in the app, and chats
 * from the app would not appear in the browser. On disk, both see the same list.
 */

import { promises as fs } from "node:fs";
import os from "node:os";
import path from "node:path";

export const CONVERSATIONS_DIR = path.join(os.homedir(), "ai-lab", "data", "conversations");

export interface StoredConversation {
  id: string;
  title: string;
  useCaseId: string;
  projectId?: string;
  messages: { role: string; content: string }[];
  updatedAt: number;
}

/** The id becomes a file name, so it is checked before anything touches the disk. */
export const validId = (id: unknown): id is string =>
  typeof id === "string" && /^[a-z0-9][a-z0-9-]{0,79}$/i.test(id);

export function isConversation(c: unknown): c is StoredConversation {
  if (!c || typeof c !== "object") return false;
  const o = c as Record<string, unknown>;
  return (
    validId(o.id) && typeof o.title === "string" && typeof o.useCaseId === "string" &&
    typeof o.updatedAt === "number" && Array.isArray(o.messages) &&
    o.messages.every((m) => m && typeof m.content === "string" && typeof m.role === "string")
  );
}

const read = async (file: string): Promise<StoredConversation | null> => {
  try {
    const c = JSON.parse(await fs.readFile(file, "utf8"));
    return isConversation(c) ? c : null;
  } catch {
    return null; // one damaged file must not hide the rest
  }
};

export async function listConversations(dir = CONVERSATIONS_DIR): Promise<StoredConversation[]> {
  const names = await fs.readdir(dir).catch((e: NodeJS.ErrnoException) => {
    if (e.code === "ENOENT") return []; // nothing saved yet; any other error is real
    throw e;
  });
  const all = await Promise.all(names.filter((n) => n.endsWith(".json")).map((n) => read(path.join(dir, n))));
  return all.filter((c) => c !== null).sort((a, b) => b.updatedAt - a.updatedAt);
}

/** An older copy never replaces a newer one. Returns whether it was written. */
export async function saveConversation(c: StoredConversation, dir = CONVERSATIONS_DIR): Promise<boolean> {
  const file = path.join(dir, `${c.id}.json`);
  const existing = await read(file);
  if (existing && existing.updatedAt > c.updatedAt) return false;
  await fs.mkdir(dir, { recursive: true, mode: 0o700 });
  // Write then rename: quitting halfway through cannot leave half a file.
  const tmp = `${file}.${process.pid}-${Math.random().toString(36).slice(2)}.tmp`;
  await fs.writeFile(tmp, JSON.stringify(c), { mode: 0o600 });
  await fs.rename(tmp, file);
  return true;
}

export async function deleteConversation(id: string, dir = CONVERSATIONS_DIR): Promise<void> {
  if (!validId(id)) throw new Error("bad conversation id");
  await fs.rm(path.join(dir, `${id}.json`), { force: true });
}
