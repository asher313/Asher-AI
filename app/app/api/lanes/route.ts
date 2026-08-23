/**
 * /api/lanes — start and stop the on-demand model lanes from the UI.
 *
 * Security posture: this endpoint executes a shell script, so it is
 * deliberately narrow —
 *   • hard whitelist of lane names (no user string ever reaches a shell)
 *   • execFile with a fixed absolute path, NO shell interpolation
 *   • only two actions, validated against a literal union
 *   • the server binds 127.0.0.1 only (see package.json start script)
 * Anything beyond start/stop belongs in Terminal, not in a web route.
 *
 * Memory model, enforced here rather than left to discipline:
 *   • only ONE on-demand lane may run at a time
 *   • a HEAVY lane (a model too big to sit beside the general model) parks the
 *     general model while it runs — bin/lane.sh handles the swap, and this
 *     route reports which model is actually answering right now.
 */

import { NextRequest } from "next/server";
import { execFile } from "child_process";
import os from "os";
import path from "path";
import { promisify } from "util";
import tier from "@/lib/tier.json";

const run = promisify(execFile);

/** The ONLY lanes this route may touch. */
const LANES = {
  unfiltered: { port: 8204, heavy: (tier as any).unfiltered?.heavy === true },
  coder: { port: 8201, heavy: (tier as any).coder?.heavy === true },
} as const;

type LaneId = keyof typeof LANES;

const BIN = path.join(os.homedir(), "ai-lab", "bin");
const GENERAL_PORT = 8200;

/** A lane is "up" when its model server answers on its port. */
async function isUp(port: number): Promise<boolean> {
  try {
    const res = await fetch(`http://127.0.0.1:${port}/v1/models`, {
      signal: AbortSignal.timeout(1500),
    });
    return res.ok;
  } catch {
    return false;
  }
}

export async function GET() {
  const entries = await Promise.all(
    (Object.keys(LANES) as LaneId[]).map(
      async (id) => [id, await isUp(LANES[id].port)] as const,
    ),
  );
  // The UI needs to know whether the everyday model is currently parked, so it
  // can say so instead of letting a request fail mysteriously.
  const generalUp = await isUp(GENERAL_PORT);
  return Response.json({ lanes: Object.fromEntries(entries), generalUp });
}

export async function POST(req: NextRequest) {
  const { lane, action } = (await req.json()) as { lane: string; action: string };

  if (!Object.prototype.hasOwnProperty.call(LANES, lane)) {
    return Response.json({ error: `Unknown lane: ${lane}` }, { status: 400 });
  }
  if (action !== "on" && action !== "off") {
    return Response.json({ error: `Invalid action: ${action}` }, { status: 400 });
  }

  const laneId = lane as LaneId;
  const { port, heavy } = LANES[laneId];

  try {
    // lane.sh owns the whole dance: stop the other on-demand lane, park or
    // restore the general model for heavy lanes, start/stop this one.
    // Heavy swaps unload ~16 GB and load ~15 GB, so allow generous time.
    await run("/bin/zsh", [path.join(BIN, "lane.sh"), laneId, action], {
      timeout: heavy ? 240_000 : 60_000,
    });
  } catch (e) {
    return Response.json(
      { error: `Lane command failed: ${(e as Error).message}` },
      { status: 500 },
    );
  }

  // Poll for the REAL state before answering — never report a state that isn't
  // true. Start: weights load, ~5–60s. Stop: SIGTERM shutdown takes seconds.
  const wantUp = action === "on";
  const tries = wantUp ? 90 : 20;
  for (let i = 0; i < tries; i++) {
    if ((await isUp(port)) === wantUp) {
      return Response.json({ ok: true, up: wantUp, generalUp: await isUp(GENERAL_PORT) });
    }
    await new Promise((r) => setTimeout(r, 1000));
  }
  return Response.json({
    ok: true,
    up: await isUp(port),
    generalUp: await isUp(GENERAL_PORT),
    note: wantUp ? "still loading — check again shortly" : "still shutting down",
  });
}
