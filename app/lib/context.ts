"use client";

/**
 * Context-window budget estimation (client-side, ~chars/4 ≈ tokens).
 * Makes the invisible visible: everything that will be sent to the model,
 * measured against the server's context window, BEFORE you hit send.
 */

/**
 * The server's context window, chosen at install time by config/tiers.sh.
 * Smaller Macs get a smaller window so the KV cache never pushes them to swap.
 */
import tier from "./tier.json";
export const CONTEXT_TOKENS: number = tier.contextTokens ?? 32768;

export const estimateTokens = (chars: number) => Math.ceil(chars / 4);

export interface UsageInput {
  historyChars: number;      // all messages in the conversation
  inputChars: number;        // current composer text
  attachmentChars: number;   // extracted text of pending 📎 attachments
  attachmentTruncated: boolean;
  projectChars: number;      // project instructions + knowledge (already capped server-side)
  systemPromptChars: number;
  maxTokens: number;         // reserved for the model's reply
  ragOn: boolean;
  webOn: boolean;
}

export interface Usage {
  usedTokens: number;
  totalTokens: number;
  pct: number;               // 0–100+, input side only
  level: "ok" | "warn" | "over";
  message: string | null;
}

const RAG_RESERVE_CHARS = 7000;  // ~5 chunks + status block
const WEB_RESERVE_CHARS = 6500;  // snippets + top-page text + status block

export function computeUsage(u: UsageInput): Usage {
  const inputChars =
    u.historyChars +
    u.inputChars +
    u.attachmentChars +
    u.projectChars +
    u.systemPromptChars +
    (u.ragOn ? RAG_RESERVE_CHARS : 0) +
    (u.webOn ? WEB_RESERVE_CHARS : 0);

  const usedTokens = estimateTokens(inputChars) + u.maxTokens;
  const pct = Math.round((usedTokens / CONTEXT_TOKENS) * 100);

  let level: Usage["level"] = "ok";
  let message: string | null = null;

  if (u.attachmentTruncated) {
    level = "warn";
    message =
      "Attached document exceeds the attachment limit — only its beginning is included. " +
      "For full-document questions, add it to your knowledge base and use 📚 instead.";
  }
  if (pct >= 100) {
    level = "over";
    message =
      "Too big for the context window — the model cannot see all of this. " +
      "Trim the attachment, start a new chat, or use 📚 retrieval for large documents.";
  } else if (pct >= 80 && !message) {
    level = "warn";
    message = "Context nearly full — long conversations lose their oldest details first.";
  }

  return { usedTokens, totalTokens: CONTEXT_TOKENS, pct: Math.min(pct, 100), level, message };
}
