import { NextRequest } from "next/server";
import { deleteProject, getInstructions, listFiles, setInstructions } from "@/lib/projects";

type Ctx = { params: Promise<{ id: string }> };

export async function GET(_req: NextRequest, ctx: Ctx) {
  const { id } = await ctx.params;
  return Response.json({
    instructions: await getInstructions(id),
    files: await listFiles(id),
  });
}

export async function PATCH(req: NextRequest, ctx: Ctx) {
  const { id } = await ctx.params;
  const { instructions } = await req.json();
  await setInstructions(id, instructions ?? "");
  return Response.json({ ok: true });
}

export async function DELETE(_req: NextRequest, ctx: Ctx) {
  const { id } = await ctx.params;
  await deleteProject(id);
  return Response.json({ ok: true });
}
