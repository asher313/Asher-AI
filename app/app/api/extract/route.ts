/**
 * /api/extract — chat attachments (📎).
 * Takes a file, returns extracted text. The client embeds it in the message,
 * so one-off attachments need no server-side state — exactly like pasting.
 */

import { NextRequest } from "next/server";
import { MAX_UPLOAD_BYTES, extractText } from "@/lib/extract";

const ATTACHMENT_CHAR_CAP = 16000; // keep chat attachments inside the context budget

export async function POST(req: NextRequest) {
  const form = await req.formData();
  const file = form.get("file") as File | null;
  if (!file) return Response.json({ error: "No file" }, { status: 400 });
  if (file.size > MAX_UPLOAD_BYTES) {
    return Response.json({ error: "File over 25 MB limit" }, { status: 413 });
  }
  try {
    const text = await extractText(file.name, Buffer.from(await file.arrayBuffer()));
    const truncated = text.length > ATTACHMENT_CHAR_CAP;
    return Response.json({
      name: file.name,
      text: text.slice(0, ATTACHMENT_CHAR_CAP),
      truncated,
      totalChars: text.length, // full size — lets the UI show how much was cut
    });
  } catch (e) {
    return Response.json({ error: (e as Error).message }, { status: 422 });
  }
}
