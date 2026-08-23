"use client";

/**
 * Per-use-case setting overrides, persisted in localStorage.
 * The Settings drawer edits these; /api/chat receives them per request.
 * Factory defaults live in usecases.ts — this file only stores deltas.
 */

import { GenParams, USE_CASES, UseCase, getUseCase } from "./usecases";

export interface UseCaseOverride {
  systemPrompt?: string;
  params?: Partial<GenParams>;
}

export type SettingsMap = Record<string, UseCaseOverride>;

const KEY = "asher-ui-settings-v1";

export function loadSettings(): SettingsMap {
  if (typeof window === "undefined") return {};
  try {
    return JSON.parse(localStorage.getItem(KEY) ?? "{}");
  } catch {
    return {};
  }
}

export function saveSettings(s: SettingsMap) {
  localStorage.setItem(KEY, JSON.stringify(s));
}

/** Factory defaults + user overrides, merged. */
export function effectiveUseCase(id: string, settings: SettingsMap): UseCase {
  const base = getUseCase(id) ?? USE_CASES[0];
  const o = settings[id];
  if (!o) return base;
  return {
    ...base,
    systemPrompt: o.systemPrompt ?? base.systemPrompt,
    params: { ...base.params, ...o.params },
  };
}

export function resetUseCase(id: string, settings: SettingsMap): SettingsMap {
  const next = { ...settings };
  delete next[id];
  saveSettings(next);
  return next;
}
