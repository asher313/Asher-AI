/** Server-side skill loading from ~/ai-lab/skills/*.md */

import { promises as fs } from "fs";
import os from "os";
import path from "path";

export const SKILLS_DIR = path.join(os.homedir(), "ai-lab", "skills");

export interface SkillMeta {
  id: string;
  name: string;
  description: string;
}

export async function listSkills(): Promise<SkillMeta[]> {
  try {
    const files = (await fs.readdir(SKILLS_DIR)).filter((f) => f.endsWith(".md"));
    return await Promise.all(
      files.map(async (f) => {
        const raw = await fs.readFile(path.join(SKILLS_DIR, f), "utf8");
        const firstLine = raw.split("\n")[0].replace(/^#+\s*/, "").trim();
        return {
          id: f.replace(/\.md$/, ""),
          name: f.replace(/\.md$/, "").replace(/[-_]/g, " "),
          description: firstLine.slice(0, 100),
        };
      }),
    );
  } catch {
    return [];
  }
}

/** Load and concatenate the given skills' instructions (id = filename sans .md). */
export async function loadSkillContents(ids: string[]): Promise<string> {
  const parts: string[] = [];
  for (const id of ids) {
    // Path-traversal guard: ids must be plain filenames
    if (!/^[\w][\w\- ]*$/.test(id)) continue;
    try {
      const raw = await fs.readFile(path.join(SKILLS_DIR, `${id}.md`), "utf8");
      parts.push(`## Skill: ${id}\n${raw.trim()}`);
    } catch {
      /* missing skill = skip silently */
    }
  }
  return parts.join("\n\n");
}
