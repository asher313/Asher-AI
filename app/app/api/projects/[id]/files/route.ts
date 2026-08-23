import { NextRequest } from "next/server";
import { deleteFile, listFiles, saveFile } from "@/lib/projects";
import { MAX_UPLOAD_BYTES, extractText } from "@/lib/extract";

type Ctx = { params: Promise<{ id: string }> };

/** Upload a knowledge file (multipart form, field "file"). */
export async function POST(req: NextRequest, ctx: Ctx) {
  const { id } = await ctx.params;
  const form = await req.formData();
  const file = form.get("file") as File | null;
  if (!file) return Response.json({ error: "No file" }, { status: 400 });
  if (file.size > MAX_UPLOAD_BYTES) {
    return Response.json({ error: "File over 25 MB limit" }, { status: 413 });
  }
  const buf = Buffer.from(await file.arrayBuffer());
  try {
    const text = await extractText(file.name, buf);
    await saveFile(id, file.name, buf, text);
    return Response.json({ ok: true, files: await listFiles(id) });
  } catch (e) {
    return Response.json({ error: (e as Error).message }, { status: 422 });
  }
}

/** Delete a knowledge file: DELETE ?name=<filename> */
export async function DELETE(req: NextRequest, ctx: Ctx) {
  const { id } = await ctx.params;
  const name = req.nextUrl.searchParams.get("name");
  if (!name) return Response.json({ error: "name required" }, { status: 400 });
  await deleteFile(id, name);
  return Response.json({ ok: true, files: await listFiles(id) });
}
