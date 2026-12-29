/**
 * /api/health — infrastructure truth for the UI: is each local service answering?
 * Loopback probes only; nothing here can reach outside the Mac.
 */
const PROBES = {
  model: "http://127.0.0.1:8200/health",
  gateway: "http://127.0.0.1:4000/health/liveliness",
  knowledge: "http://127.0.0.1:8800/stats",
} as const;

async function up(url: string): Promise<boolean> {
  try {
    const r = await fetch(url, { signal: AbortSignal.timeout(1500), cache: "no-store" });
    return r.ok;
  } catch {
    return false;
  }
}

export const dynamic = "force-dynamic";

export async function GET() {
  const entries = await Promise.all(
    (Object.keys(PROBES) as (keyof typeof PROBES)[]).map(async (k) => [k, await up(PROBES[k])] as const),
  );
  return Response.json(Object.fromEntries(entries), { headers: { "Cache-Control": "no-store" } });
}
