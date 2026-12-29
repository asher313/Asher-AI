/**
 * THE MODEL REGISTRY — Asher AI v3 runs exactly ONE model.
 *
 * v1/v2 had six "use cases" (auto-router, general, fast, coder, unfiltered, cloud)
 * across three vllm-mlx lanes. v3 (2026-09-05) collapses that to a single
 * abliterated model served on :8200 behind LiteLLM :4000. No router, no
 * on-demand lanes, no cloud alias — there is nothing to route to.
 *
 * The model itself is chosen in ~/ai-lab/config/model.env. install.sh copies the
 * label and alias from there into lib/model.json, so the UI cannot drift from
 * what is actually being served. Nothing here chooses or changes the model.
 */

import model from "./model.json";

export interface GenParams {
  temperature: number; // randomness: 0 = deterministic, >1 = creative
  topP: number;        // nucleus sampling: probability mass cutoff
  maxTokens: number;   // hard cap on response length
}

export interface UseCase {
  id: string;
  label: string;
  alias: string;       // LiteLLM model alias — the string sent as "model"
  icon: string;
  available: boolean;
  /** Underlying model, shown in the UI so the label never hides what's running. */
  modelName?: string;
  description: string;
  systemPrompt: string;
  params: GenParams;
}

export const MODEL_ALIAS: string = model.alias;
export const MODEL_LABEL: string = model.label;
/** The window the server was started with. */
export const CONTEXT_TOKENS: number = model.contextTokens ?? 32768;
export const DEFAULT_USE_CASE_ID = "asher";

export const USE_CASES: UseCase[] = [
  {
    id: "asher",
    label: "Asher",
    alias: MODEL_ALIAS,
    icon: "⚗",
    available: true,
    modelName: model.modelName,
    description:
      `${model.label}, abliterated and running entirely on this Mac. Abliteration also removes ` +
      "some hedging, so it answers confidently even when it does not know. Verify anything that matters.",
    systemPrompt:
      `You are ${model.label} (an open-weights model by Alibaba's Qwen team, Heretic-ARA abliterated ` +
      "build), running fully locally via vllm-mlx on this Mac. " +
      "If asked what model or system you are, state exactly that — never invent hardware details or claims " +
      "about your own architecture. You are Asher's private local assistant. Be direct, technically precise, " +
      "and concise. No filler, no moralizing, no disclaimers. Accuracy still matters: when you do not know " +
      "something, say so plainly instead of inventing it. You only see document excerpts provided in context — " +
      "never claim to have read an entire document unless the full source is in context.",
    params: { temperature: 0.7, topP: 0.95, maxTokens: 4096 },
  },
];

export const getUseCase = (id: string): UseCase | undefined =>
  USE_CASES.find((u) => u.id === id);
