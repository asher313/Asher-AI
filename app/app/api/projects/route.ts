import { NextRequest } from "next/server";
import { createProject, listProjects } from "@/lib/projects";

export async function GET() {
  return Response.json({ projects: await listProjects() });
}

export async function POST(req: NextRequest) {
  const { name } = await req.json();
  if (!name?.trim()) return Response.json({ error: "Name required" }, { status: 400 });
  return Response.json({ project: await createProject(name.trim()) });
}
