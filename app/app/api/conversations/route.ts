import { NextRequest } from "next/server";
import { deleteConversation, isConversation, listConversations, saveConversation, validId } from "@/lib/conversationStore";

export const dynamic = "force-dynamic";

export async function GET() {
  return Response.json({ conversations: await listConversations() }, { headers: { "Cache-Control": "no-store" } });
}

export async function PUT(req: NextRequest) {
  const conversation = await req.json().catch(() => null);
  if (!isConversation(conversation)) return Response.json({ error: "Not a conversation" }, { status: 400 });
  return Response.json({ saved: await saveConversation(conversation) });
}

export async function DELETE(req: NextRequest) {
  const id = req.nextUrl.searchParams.get("id");
  if (!validId(id)) return Response.json({ error: "Bad id" }, { status: 400 });
  await deleteConversation(id);
  return Response.json({ ok: true });
}
