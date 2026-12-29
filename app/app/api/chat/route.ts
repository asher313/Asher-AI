/**
 * /api/chat — server-side proxy between the browser and LiteLLM.
 *
 *  1. SECRETS — the LiteLLM master key stays server-side only.
 *  2. POLICY  — validates the use case + clamps generation params.
 *  3. CONTEXT — skills, project knowledge, 📚 local retrieval, 🌐 web (opt-in).
 *
 * v3: one model, no auto-router, no cloud lane. Streaming: LiteLLM answers with
 * SSE; we hand that ReadableStream straight back to the browser.
 *
 * Message assembly lives in lib/messages.ts: exactly one system message, and
 * retrieved text inside the user turn as data. See its tests.
 */

import { NextRequest } from "next/server";
import { getUseCase, type GenParams } from "@/lib/usecases";
import { assembleMessages, gatewayErrorMessage, lastUserText, type ChatMessage, type ContextBlock } from "@/lib/messages";
import { loadSkillContents } from "@/lib/skills";
import { buildProjectContext } from "@/lib/projects";
import { fetchPageText, formatResults, webSearch } from "@/lib/webSearch";

const BASE = process.env.LITELLM_BASE_URL ?? "http://127.0.0.1:4000";
const KEY = process.env.LITELLM_MASTER_KEY ?? "";
const RAG_BASE = process.env.RAG_BASE_URL ?? "http://127.0.0.1:8800";

interface Overrides {
  systemPrompt?: string;
  params?: Partial<GenParams>;
  web?: boolean;       // 🌐 toggle: search the web before answering (queries leave the box)
  rag?: boolean;       // 📚 toggle: retrieve from the local knowledge index (:8800)
  skillIds?: string[]; // active skills from ~/ai-lab/skills
  projectId?: string;  // active project: instructions + knowledge files
}

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

interface Lookup {
  used: boolean;
  block: ContextBlock;
}

async function searchKnowledge(question: string): Promise<Lookup> {
  const label = "KNOWLEDGE SEARCH";
  try {
    const res = await fetch(`${RAG_BASE}/query`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ query: question.slice(0, 1000), top_k: 5 }),
      signal: AbortSignal.timeout(15000),
    });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const data = (await res.json()) as { results?: { score: number; source: string; text: string }[] };
    const results = (data.results ?? []).filter((r) => r.score > 0.35);
    if (!results.length) {
      return { used: false, block: { label, body: "The search ran but found nothing relevant." } };
    }
    const excerpts = results.map((r, i) => `[${i + 1}] (${r.source})\n${r.text}`).join("\n\n");
    return {
      used: true,
      block: { label, body: `Excerpts from the knowledge vault. Cite as [n] with the source name.\n\n${excerpts}` },
    };
  } catch {
    return { used: false, block: { label, body: "The knowledge service did not respond, so no notes were searched." } };
  }
}

async function searchWeb(question: string): Promise<Lookup> {
  const label = "WEB SEARCH";
  try {
    const q = question.slice(0, 400);
    const results = await webSearch(q);
    if (!results.length) return { used: false, block: { label, body: "The search returned no usable results." } };
    // Snippets are often thin — pull real content from the top result too.
    const page = await fetchPageText(results[0].url);
    const body = formatResults(q, results) + (page ? `\n\nPage content from [1] (${results[0].url}):\n${page}` : "");
    return { used: true, block: { label, body } };
  } catch {
    return { used: false, block: { label, body: "The web search failed, so nothing was looked up." } };
  }
}

export async function POST(req: NextRequest) {
  const { messages, useCaseId, overrides } = (await req.json()) as {
    messages: ChatMessage[];
    useCaseId: string;
    overrides?: Overrides;
  };

  const useCase = getUseCase(useCaseId);
  if (!useCase) {
    return Response.json({ error: `Unknown use case: ${useCaseId}` }, { status: 400 });
  }

  // Merge + clamp generation params (never trust the client blindly)
  const p: GenParams = { ...useCase.params, ...overrides?.params };
  const params = {
    temperature: clamp(p.temperature, 0, 2),
    top_p: clamp(p.topP, 0.05, 1),
    max_tokens: clamp(Math.round(p.maxTokens), 16, 16384),
  };

  // Assemble the system prompt: base + project context + active skills
  let systemPrompt = overrides?.systemPrompt ?? useCase.systemPrompt;
  if (overrides?.projectId) {
    const projectCtx = await buildProjectContext(overrides.projectId);
    if (projectCtx) systemPrompt = (systemPrompt ? systemPrompt + "\n\n" : "") + projectCtx;
  }
  if (overrides?.skillIds?.length) {
    const skillText = await loadSkillContents(overrides.skillIds);
    if (skillText) {
      systemPrompt =
        (systemPrompt ? systemPrompt + "\n\n" : "") +
        "Apply the following skills — they are standing instructions for this conversation:\n\n" +
        skillText;
    }
  }

  // Both lookups are independent, so run them together. Each ALWAYS returns a
  // block while its toggle is on, so the model is told the true state.
  const question = lastUserText(messages);
  const [rag, web] = await Promise.all([
    overrides?.rag ? searchKnowledge(question) : null,
    overrides?.web ? searchWeb(question) : null,
  ]);
  const blocks = [rag?.block, web?.block].filter((b): b is ContextBlock => !!b);
  const finalMessages = assembleMessages(systemPrompt, messages, blocks);

  const upstream = await fetch(`${BASE}/v1/chat/completions`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${KEY}` },
    body: JSON.stringify({ model: useCase.alias, messages: finalMessages, ...params, stream: true }),
    // Pressing Stop closes the browser request; pass that on so the model stops
    // generating instead of finishing a reply nobody will read.
    signal: req.signal,
  }).catch((e: Error) => e);

  if (upstream instanceof Error) {
    if (req.signal.aborted) return new Response(null, { status: 499 });
    return Response.json(
      { error: "The gateway isn't running. Open Asher AI, or choose Restart Services from its menu." },
      { status: 502 },
    );
  }

  if (!upstream.ok || !upstream.body) {
    const detail = await upstream.text().catch(() => "");
    // Fail closed: there is exactly one model. If it isn't up, say so — never
    // silently answer from somewhere else.
    return Response.json({ error: gatewayErrorMessage(upstream.status, detail, useCase) }, { status: 502 });
  }

  return new Response(upstream.body, {
    headers: {
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      "x-routed-usecase": useCase.id,
      "x-routed-model": useCase.alias,
      "x-cloud": "0",
      "x-web": web?.used ? "1" : "0",
      "x-rag": rag?.used ? "1" : "0",
    },
  });
}
