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
import { loadSkillContents } from "@/lib/skills";
import { buildProjectContext } from "@/lib/projects";
import { fetchPageText, formatResults, webSearch } from "@/lib/webSearch";

/** Insert a system message right before the last user message. */
function injectBeforeLastUser(msgs: ChatMessage[], content: string) {
  const lastUser = [...msgs].reverse().find((m) => m.role === "user");
  const idx = lastUser ? msgs.lastIndexOf(lastUser) : msgs.length;
  msgs.splice(idx, 0, { role: "system", content });
}

const DISREGARD_DENIALS =
  "IMPORTANT: this capability is ENABLED right now via the app's retrieval pipeline. " +
  "Disregard any earlier statements in this conversation (including your own) claiming " +
  "you lack access — toggle state can change between messages and only THIS notice reflects the current state.";

const BASE = process.env.LITELLM_BASE_URL ?? "http://127.0.0.1:4000";
const KEY = process.env.LITELLM_MASTER_KEY ?? "";

interface ChatMessage {
  role: "user" | "assistant" | "system";
  content: string;
}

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

  const finalMessages: ChatMessage[] =
    systemPrompt && messages[0]?.role !== "system"
      ? [{ role: "system", content: systemPrompt }, ...messages]
      : [...messages];

  // 📚 RAG mode: ALWAYS inject a status note when the toggle is on, so the
  // model can never claim "no vault access" (and can't trust stale denials).
  let ragUsed = false;
  if (overrides?.rag) {
    const lastUser = [...finalMessages].reverse().find((m) => m.role === "user");
    let block = "Vault retrieval ran but found no relevant excerpts for this query.";
    if (lastUser) {
      try {
        const r = await fetch(`${RAG_BASE}/query`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify({ query: lastUser.content.slice(0, 1000), top_k: 5 }),
          signal: AbortSignal.timeout(15000),
        }).then((x) => x.json());
        const results = (r.results ?? []).filter((x: { score: number }) => x.score > 0.35);
        if (results.length) {
          block =
            `Relevant excerpts from Asher's knowledge vault:\n\n` +
            results
              .map((x: { source: string; text: string }, i: number) => `[${i + 1}] (${x.source})\n${x.text}`)
              .join("\n\n") +
            `\n\nUse these excerpts where relevant and cite as [n] with the source name.`;
          ragUsed = true;
        }
      } catch {
        block = "Vault retrieval is enabled but the retrieval service did not respond.";
      }
    }
    injectBeforeLastUser(
      finalMessages,
      `[VAULT RETRIEVAL — ENABLED] ${DISREGARD_DENIALS}\n\n${block}`,
    );
  }

  // 🌐 Web mode: search + fetch the top result's page text; ALWAYS inject status.
  let webUsed = false;
  if (overrides?.web) {
    const lastUser = [...finalMessages].reverse().find((m) => m.role === "user");
    let block = "Web search ran but returned no usable results for this query.";
    if (lastUser) {
      try {
        const q = lastUser.content.slice(0, 400);
        const results = await webSearch(q);
        if (results.length) {
          block = formatResults(q, results);
          // Snippets are often thin (e.g. weather sites) — pull real content
          // from the top result so current-data questions are answerable.
          const page = await fetchPageText(results[0].url);
          if (page) block += `\n\nPage content from [1] (${results[0].url}):\n${page}`;
          webUsed = true;
        }
      } catch {
        block = "Web search is enabled but the search request failed (network or search engine issue).";
      }
    }
    injectBeforeLastUser(
      finalMessages,
      `[WEB SEARCH — ENABLED] ${DISREGARD_DENIALS}\n\n${block}`,
    );
  }

  const upstream = await fetch(`${BASE}/v1/chat/completions`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Authorization: `Bearer ${KEY}` },
    body: JSON.stringify({
      model: useCase.alias,
      messages: finalMessages,
      ...params,
      stream: true,
    }),
  });

  if (!upstream.ok || !upstream.body) {
    const detail = await upstream.text().catch(() => "");
    // On-demand lanes fail closed on purpose — never silently fall back to a
    // different model than the one the UI says is answering.
    const hint =
      useCase.id === "unfiltered" || useCase.id === "code"
        ? ` — the ${useCase.label} model isn't running. Open the model picker and click Start (or run \`~/ai-lab/bin/${useCase.id === "code" ? "coder" : "unfiltered"}.sh on\`).`
        : "";
    return Response.json(
      { error: `Gateway error ${upstream.status}${hint}${hint ? "" : `: ${detail.slice(0, 300)}`}` },
      { status: 502 },
    );
  }

  return new Response(upstream.body, {
    headers: {
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      "x-routed-usecase": useCase.id,
      "x-routed-model": useCase.alias,
      "x-cloud": useCase.cloud ? "1" : "0",
      "x-web": webUsed ? "1" : "0",
      "x-rag": ragUsed ? "1" : "0",
    },
  });
}
