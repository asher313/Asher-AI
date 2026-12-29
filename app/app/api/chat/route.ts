/**
 * /api/chat — server-side proxy between the browser and LiteLLM.
 *
 *  1. SECRETS — the LiteLLM master key stays server-side only.
 *  2. POLICY  — validates use case + clamps generation params.
 *  3. ROUTING — resolves "auto" via the fast model, server-side.
 *
 * Streaming: LiteLLM answers with SSE; we hand that ReadableStream
 * straight back to the browser — zero re-encoding, zero buffering.
 */

import { NextRequest } from "next/server";
import { getUseCase, ROUTABLE, type UseCase, type GenParams } from "@/lib/usecases";
import { assembleMessages, gatewayErrorMessage, lastUserText, type ChatMessage, type ContextBlock } from "@/lib/messages";
import { loadSkillContents } from "@/lib/skills";
import { buildProjectContext } from "@/lib/projects";
import { fetchPageText, formatResults, webSearch } from "@/lib/webSearch";

const BASE = process.env.LITELLM_BASE_URL ?? "http://127.0.0.1:4000";
const KEY = process.env.LITELLM_MASTER_KEY ?? "";

interface Overrides {
  systemPrompt?: string;
  params?: Partial<GenParams>;
  web?: boolean;       // 🌐 toggle: search the web before answering
  rag?: boolean;       // 📚 toggle: retrieve from the vault index (:8800)
  skillIds?: string[]; // active skills from ~/ai-lab/skills
  projectId?: string;  // active project: instructions + knowledge files
}

const RAG_BASE = process.env.RAG_BASE_URL ?? "http://127.0.0.1:8800";

const clamp = (v: number, lo: number, hi: number) => Math.min(hi, Math.max(lo, v));

/** Ask the tiny fast model to classify the request → pick a use case. */
async function autoRoute(messages: ChatMessage[]): Promise<UseCase> {
  const lastUser = [...messages].reverse().find((m) => m.role === "user");
  const fallback = ROUTABLE.find((u) => u.id === "chat") ?? ROUTABLE[0];
  if (!lastUser || ROUTABLE.length === 0) return fallback;

  const choices = ROUTABLE.map((u) => u.id).join(" | ");
  try {
    const res = await fetch(`${BASE}/v1/chat/completions`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${KEY}` },
      body: JSON.stringify({
        model: "local-fast",
        stream: false,
        max_tokens: 5,
        temperature: 0,
        messages: [
          {
            role: "system",
            content:
              `Classify the user's request into exactly one category: ${choices}. ` +
              `code = writing/debugging/reviewing code. ` +
              `fast = trivial factual or one-line answers. ` +
              `chat = everything else. Reply with only the category word.`,
          },
          { role: "user", content: lastUser.content.slice(0, 2000) },
        ],
      }),
    });
    const data = await res.json();
    const picked = data.choices?.[0]?.message?.content?.trim().toLowerCase() ?? "";
    return ROUTABLE.find((u) => u.id === picked) ?? fallback;
  } catch {
    return fallback; // router down ≠ chat down
  }
}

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
      block: { label, body: `Excerpts from the user's notes. Cite as [n] with the source name.\n\n${excerpts}` },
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

  let useCase = getUseCase(useCaseId);
  if (!useCase) {
    return Response.json({ error: `Unknown use case: ${useCaseId}` }, { status: 400 });
  }
  if (useCase.id === "auto") useCase = await autoRoute(messages);
  if (!useCase.available) {
    return Response.json(
      { error: `"${useCase.label}" isn't installed yet — its backend model isn't being served.` },
      { status: 400 },
    );
  }

  // Merge + clamp generation params (never trust the client blindly)
  const p: GenParams = { ...useCase.params, ...overrides?.params };
  const params = {
    temperature: clamp(p.temperature, 0, 2),
    top_p: clamp(p.topP, 0.05, 1),
    max_tokens: clamp(Math.round(p.maxTokens), 16, 32768),
  };

  // Assemble the system prompt: base + active skills + project context
  let systemPrompt = overrides?.systemPrompt ?? useCase.systemPrompt;
  if (overrides?.projectId) {
    const projectCtx = await buildProjectContext(overrides.projectId);
    if (projectCtx) {
      systemPrompt = (systemPrompt ? systemPrompt + "\n\n" : "") + projectCtx;
    }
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

  // 📚 / 🌐 lookups are independent, so run them together. Each ALWAYS yields a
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
    body: JSON.stringify({
      model: useCase.alias,
      messages: finalMessages,
      ...params,
      stream: true,
    }),
    // Pressing Stop closes the browser request; pass that on so the model stops
    // generating instead of finishing a reply nobody will read.
    signal: req.signal,
  }).catch((e: Error) => e);

  if (upstream instanceof Error) {
    if (req.signal.aborted) return new Response(null, { status: 499 });
    return Response.json(
      { error: "The gateway isn't running. Open the Asher AI app and choose Start." },
      { status: 502 },
    );
  }

  if (!upstream.ok || !upstream.body) {
    const detail = await upstream.text().catch(() => "");
    // Fail closed on purpose — never silently answer from a different model
    // than the one the UI names.
    return Response.json({ error: gatewayErrorMessage(upstream.status, detail, useCase) }, { status: 502 });
  }

  return new Response(upstream.body, {
    headers: {
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      "x-routed-usecase": useCase.id,
      "x-routed-model": useCase.alias,
      "x-cloud": useCase.cloud ? "1" : "0",
      "x-web": web?.used ? "1" : "0",
      "x-rag": rag?.used ? "1" : "0",
    },
  });
}
