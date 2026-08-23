/**
 * /api/skills — lists skills from ~/ai-lab/skills/*.md
 *
 * A "skill" is a markdown file of instructions loaded into the system
 * prompt on demand. Drop a .md file in ~/ai-lab/skills and it appears
 * in the UI — no code changes. First line = description shown in picker.
 */

import { listSkills } from "@/lib/skills";

export async function GET() {
  return Response.json({ skills: await listSkills() });
}
