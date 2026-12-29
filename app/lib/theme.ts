"use client";

/**
 * Theme state.
 *
 * The theme is one attribute on <html>, so every token swaps at once and no
 * component needs to know which theme is active. The value is read back from
 * the DOM on mount (layout.tsx sets it before first paint) rather than from
 * localStorage, so there is exactly one source of truth.
 */

import { useCallback, useEffect, useState } from "react";

export interface Theme {
  id: string;
  label: string;
  note: string;
  /** Two swatches for the picker: surface and accent. */
  swatch: [string, string];
}

export const THEMES: Theme[] = [
  { id: "nebula",   label: "Nebula",   note: "Deep indigo, cyan signal",  swatch: ["oklch(0.175 0.024 266)", "oklch(0.800 0.135 197)"] },
  { id: "ember",    label: "Ember",    note: "Warm grey, terracotta",     swatch: ["#262624", "#d97757"] },
  { id: "vapor",    label: "Vapor",    note: "Magenta and violet",        swatch: ["oklch(0.180 0.030 310)", "oklch(0.775 0.165 335)"] },
  { id: "reactor",  label: "Reactor",  note: "Near-black, amber",         swatch: ["oklch(0.155 0.008 90)", "oklch(0.805 0.145 80)"] },
  { id: "daylight", label: "Daylight", note: "Light",                     swatch: ["oklch(0.985 0.003 250)", "oklch(0.560 0.140 232)"] },
];

export const DEFAULT_THEME = "nebula";
const THEME_KEY = "asher.theme";
const EFFECTS_KEY = "asher.effects";

export type Effects = "full" | "plain";

/** The script layout.tsx inlines. Runs before first paint, so no flash. */
export const THEME_BOOT = `(function(){try{
var t=localStorage.getItem(${JSON.stringify(THEME_KEY)});
var e=localStorage.getItem(${JSON.stringify(EFFECTS_KEY)});
var ids=${JSON.stringify(THEMES.map((t) => t.id))};
document.documentElement.dataset.theme=ids.indexOf(t)>-1?t:${JSON.stringify(DEFAULT_THEME)};
document.documentElement.dataset.effects=e==="plain"?"plain":"full";
}catch(_){}})()`;

export function useTheme() {
  const [theme, setThemeState] = useState(DEFAULT_THEME);
  const [effects, setEffectsState] = useState<Effects>("full");

  // Read what the boot script already applied, so state matches the DOM.
  useEffect(() => {
    const d = document.documentElement.dataset;
    if (d.theme) setThemeState(d.theme);
    if (d.effects === "plain") setEffectsState("plain");
  }, []);

  const setTheme = useCallback((id: string) => {
    if (!THEMES.some((t) => t.id === id)) return;
    document.documentElement.dataset.theme = id;
    setThemeState(id);
    try { localStorage.setItem(THEME_KEY, id); } catch { /* private mode */ }
  }, []);

  const setEffects = useCallback((value: Effects) => {
    document.documentElement.dataset.effects = value;
    setEffectsState(value);
    try { localStorage.setItem(EFFECTS_KEY, value); } catch { /* private mode */ }
  }, []);

  return { theme, setTheme, effects, setEffects };
}
