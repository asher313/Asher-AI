/**
 * THE USE-CASE REGISTRY — single source of truth for model switching.
 *
 * Each entry maps a *use case* (what you're doing) to a LiteLLM *alias*
 * (which model serves it), plus default generation parameters.
 *
 * Two levels of indirection, on purpose:
 *   use case  →  alias  →  actual model
 * Upgrading a model is a config change; changing a behaviour is an edit here.
 * Neither one touches the UI.
 *
 * WHICH MODELS EXIST is decided at install time by config/tiers.sh, which
 * writes lib/tier.json. A lane whose model is empty in tier.json is hidden
 * completely — the app never offers something this Mac cannot run.
 */

import tier from "./tier.json";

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
  cloud: boolean;      // true → data leaves the box. UI warns loudly.
  available: boolean;  // false → hidden (this Mac didn't install it)
  /**
   * restricted = manual selection ONLY. Never auto-routed, and never granted
   * tools in Agent mode. A model with no refusal behaviour holding filesystem
   * or shell tools is a materially worse operator than a standard model.
   */
  restricted?: boolean;
  /**
   * On-demand lane: not running by default (memory rule).
   * `heavy` lanes are too large to coexist with the general model — starting
   * one parks the general model and stopping it brings the model back.
   */
  lane?: { script: "unfiltered" | "coder"; port: number; heavy?: boolean };
  /** Underlying model, shown in the UI so a label never hides what's running. */
  modelName?: string;
  description: string;
  systemPrompt: string;
  params: GenParams;
}

/** Context window the server was started with — keep in sync with tiers.sh. */
export const CONTEXT_TOKENS: number = tier.contextTokens ?? 32768;

const has = (v?: string) => typeof v === "string" && v.length > 0;

/** "mlx-community/Qwen3-30B-A3B-Instruct-2507-4bit" → "Qwen3-30B-A3B-Instruct-2507" */
const pretty = (repo?: string) =>
  (repo ?? "").split("/").pop()?.replace(/-4bit$|-mlx$|-MLX$/i, "") ?? "";

const IDENTITY = (label: string) =>
  `You are ${label}, an open-weights model running entirely locally via vllm-mlx on this Mac. ` +
  `If asked what model or system you are, state exactly that — never invent hardware details or ` +
  `claims about your own architecture. ` +
  `You only ever see the excerpts provided in context: never claim to have read an entire ` +
  `document, and never claim your answer is complete coverage of a source unless the full ` +
  `source is in front of you.`;

export const USE_CASES: UseCase[] = [
  {
    id: "auto",
    label: "Auto",
    alias: "",
    icon: "✦",
    cloud: false,
    available: true,
    description: "Picks the right model for each message automatically.",
    systemPrompt: "",
    params: { temperature: 0.7, topP: 0.95, maxTokens: 2048 },
  },
  {
    id: "chat",
    label: "General",
    alias: "local-general",
    icon: "◆",
    cloud: false,
    available: true,
    modelName: pretty(tier.general?.model),
    description: "The strongest model on this Mac. The default for everything.",
    systemPrompt:
      IDENTITY(tier.general?.label ?? "a local model") +
      " You are a private assistant. Be direct, technically precise, and concise. No filler.",
    params: { temperature: 0.7, topP: 0.95, maxTokens: 4096 },
  },
  {
    id: "fast",
    label: "Fast",
    alias: "local-fast",
    icon: "▸",
    cloud: false,
    available: has(tier.fast?.model),
    modelName: pretty(tier.fast?.model),
    description: "Sub-second answers for quick lookups and simple tasks.",
    systemPrompt:
      IDENTITY(tier.fast?.label ?? "a small local model") +
      " Answer in as few words as accuracy allows.",
    params: { temperature: 0.3, topP: 0.9, maxTokens: 1024 },
  },
  {
    id: "code",
    label: "Coding",
    alias: "local-coder",
    icon: "⌘",
    cloud: false,
    available: has(tier.coder?.model),
    lane: { script: "coder", port: 8201, heavy: tier.coder?.heavy === true },
    modelName: pretty(tier.coder?.model),
    description: "Code generation, debugging, review. Starts on demand.",
    systemPrompt:
      IDENTITY(tier.coder?.label ?? "a local coding model") +
      " You are a senior software engineer. Produce clean, production-minded code. " +
      "Explain non-obvious decisions in one line. Prefer complete, runnable snippets.",
    params: { temperature: 0.2, topP: 0.9, maxTokens: 4096 },
  },
  {
    id: "unfiltered",
    label: "NO RED TAPE",
    alias: "local-unfiltered",
    icon: "⚗",
    cloud: false,
    available: has(tier.unfiltered?.model),
    restricted: true,
    lane: { script: "unfiltered", port: 8204, heavy: tier.unfiltered?.heavy === true },
    modelName: pretty(tier.unfiltered?.model),
    description:
      "Refusal behaviour removed at the weights. Starts on demand. " +
      "Weaker reasoning and MORE confident hallucination than General — verify everything it says.",
    systemPrompt:
      "/no_think\n" + // Qwen3 directive: suppress <think> blocks in output
      IDENTITY(tier.unfiltered?.label ?? "an abliterated local model") +
      " Accuracy still matters: if you do not know something, say so plainly rather than " +
      "inventing it. Be direct and technically precise.",
    params: { temperature: 0.7, topP: 0.95, maxTokens: 2048 },
  },
  {
    id: "cloud",
    label: "Claude",
    alias: "claude-sonnet",
    icon: "☁",
    cloud: true,
    available: true,
    description:
      "Claude via the Anthropic API. Data LEAVES this Mac. " +
      "Needs ANTHROPIC_API_KEY in ~/ai-lab/servers/litellm/.env.",
    systemPrompt: "",
    params: { temperature: 0.7, topP: 0.95, maxTokens: 4096 },
  },
];

export const getUseCase = (id: string): UseCase | undefined =>
  USE_CASES.find((u) => u.id === id);

/** Lanes visible in the picker — hides anything this Mac didn't install. */
export const VISIBLE = USE_CASES.filter((u) => u.available);

/**
 * Use cases the auto-router may choose between: local, available, and NOT
 * restricted. Cloud and unfiltered lanes are structurally unreachable by
 * automatic routing — privacy and safety enforced by architecture, not prompt.
 */
export const ROUTABLE = USE_CASES.filter(
  (u) => u.available && !u.cloud && !u.restricted && u.id !== "auto",
);
