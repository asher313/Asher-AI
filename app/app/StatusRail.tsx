"use client";

/**
 * The system's own account of what it is doing.
 *
 * Every state here comes from infrastructure — the request's phase and the
 * health poll — never from the model, which cannot know. The rail reserves
 * its height whether or not there is anything to say, so nothing around it
 * moves when a phase changes.
 */

import type { Phase } from "@/lib/useLocalChat";

const WORDS: Record<Phase, string | null> = {
  idle: null,
  retrieving: "Looking things up",
  waiting: "Thinking",
  streaming: "Writing",
  error: "Something went wrong",
};

export function StatusRail({ phase, offline }: { phase: Phase; offline: boolean }) {
  const label = offline && phase === "idle" ? "Model not running" : WORDS[phase];
  const state = offline && phase === "idle" ? "offline" : phase;

  return (
    <div className="status-rail" data-state={state}>
      <span className="rail-beam" aria-hidden="true" />
      {/* Announced politely: a phase change should not interrupt a screen reader mid-sentence. */}
      <span className="rail-label" role="status" aria-live="polite">
        {label ?? ""}
      </span>
    </div>
  );
}
