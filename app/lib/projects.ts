/**
 * Projects — Claude-style workspaces on the filesystem.
 *
 * ~/ai-lab/projects/<slug>/
 *   meta.json          { name, createdAt }
 *   instructions.md    project custom instructions (system prompt addition)
 *   files/             knowledge files (extracted text cached as <name>.extracted.txt)
 *
 * Design choice (matches Claude, not ChatGPT): knowledge is loaded FULLY
 * into context each message, capped by KNOWLEDGE_CHAR_BUDGET. When the RAG
 * plane lands (Stage 3), oversized corpora switch to retrieval instead.
 */

import { promises as fs } from "fs";
import os from "os";
import path from "path";

export const PROJECTS_DIR = path.join(os.homedir(), "ai-lab", "projects");

/** ~24k chars ≈ 6k tokens — safe inside the 32k context alongside chat history. */
export const KNOWLEDGE_CHAR_BUDGET = 24000;

export interface ProjectMeta {
  id: string;
  name: string;
  createdAt: number;
  fileCount: number;
  hasInstructions: boolean;
}

export interface ProjectFile {
  name: string;
  size: number;
  chars: number; // extracted text length (0 = extraction failed/binary)
}

const slugify = (name: string) =>
  name.toLowerCase().trim().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 40) ||
  `project-${Date.now().toString(36)}`;

const safe = (id: string) => /^[a-z0-9][a-z0-9-]*$/.test(id);
const dir = (id: string) => path.join(PROJECTS_DIR, id);

export async function listProjects(): Promise<ProjectMeta[]> {
  try {
    const ids = await fs.readdir(PROJECTS_DIR);
    const out: ProjectMeta[] = [];
    for (const id of ids) {
      try {
        const meta = JSON.parse(await fs.readFile(path.join(dir(id), "meta.json"), "utf8"));
        const files = await fs.readdir(path.join(dir(id), "files")).catch(() => []);
        const instructions = await fs
          .readFile(path.join(dir(id), "instructions.md"), "utf8")
          .catch(() => "");
        out.push({
          id,
          name: meta.name ?? id,
          createdAt: meta.createdAt ?? 0,
          fileCount: files.filter((f) => !f.endsWith(".extracted.txt")).length,
          hasInstructions: instructions.trim().length > 0,
        });
      } catch {
        /* skip malformed project dirs */
      }
    }
    return out.sort((a, b) => b.createdAt - a.createdAt);
  } catch {
    return [];
  }
}

export async function createProject(name: string): Promise<ProjectMeta> {
  const id = slugify(name);
  await fs.mkdir(path.join(dir(id), "files"), { recursive: true });
  const metaPath = path.join(dir(id), "meta.json");
  try {
    await fs.access(metaPath);
  } catch {
    await fs.writeFile(metaPath, JSON.stringify({ name, createdAt: Date.now() }, null, 2));
    await fs.writeFile(path.join(dir(id), "instructions.md"), "");
  }
  return { id, name, createdAt: Date.now(), fileCount: 0, hasInstructions: false };
}

export async function getInstructions(id: string): Promise<string> {
  if (!safe(id)) return "";
  return fs.readFile(path.join(dir(id), "instructions.md"), "utf8").catch(() => "");
}

export async function setInstructions(id: string, text: string) {
  if (!safe(id)) throw new Error("bad project id");
  await fs.writeFile(path.join(dir(id), "instructions.md"), text);
}

export async function listFiles(id: string): Promise<ProjectFile[]> {
  if (!safe(id)) return [];
  const filesDir = path.join(dir(id), "files");
  try {
    const names = (await fs.readdir(filesDir)).filter((f) => !f.endsWith(".extracted.txt"));
    return await Promise.all(
      names.map(async (name) => {
        const stat = await fs.stat(path.join(filesDir, name));
        const extracted = await fs
          .readFile(path.join(filesDir, `${name}.extracted.txt`), "utf8")
          .catch(() => "");
        return { name, size: stat.size, chars: extracted.length };
      }),
    );
  } catch {
    return [];
  }
}

export async function saveFile(id: string, name: string, data: Buffer, extractedText: string) {
  if (!safe(id)) throw new Error("bad project id");
  const clean = path.basename(name); // no traversal
  const filesDir = path.join(dir(id), "files");
  await fs.mkdir(filesDir, { recursive: true });
  await fs.writeFile(path.join(filesDir, clean), data);
  await fs.writeFile(path.join(filesDir, `${clean}.extracted.txt`), extractedText);
}

export async function deleteFile(id: string, name: string) {
  if (!safe(id)) throw new Error("bad project id");
  const clean = path.basename(name);
  await fs.rm(path.join(dir(id), "files", clean), { force: true });
  await fs.rm(path.join(dir(id), "files", `${clean}.extracted.txt`), { force: true });
}

export async function deleteProject(id: string) {
  if (!safe(id)) throw new Error("bad project id");
  await fs.rm(dir(id), { recursive: true, force: true });
}

/** Instructions + knowledge, budget-capped, ready to append to the system prompt. */
export async function buildProjectContext(id: string): Promise<string> {
  if (!safe(id)) return "";
  const instructions = await getInstructions(id);
  const files = await listFiles(id);
  let out = "";
  if (instructions.trim()) {
    out += `# Project instructions\n${instructions.trim()}\n\n`;
  }
  if (files.length) {
    out += `# Project knowledge files\n`;
    let budget = KNOWLEDGE_CHAR_BUDGET;
    for (const f of files) {
      if (budget <= 0) {
        out += `\n[Additional files omitted — knowledge budget reached]\n`;
        break;
      }
      const text = await fs
        .readFile(path.join(dir(id), "files", `${f.name}.extracted.txt`), "utf8")
        .catch(() => "");
      if (!text) continue;
      const slice = text.slice(0, budget);
      out += `\n## File: ${f.name}${slice.length < text.length ? " (truncated)" : ""}\n${slice}\n`;
      budget -= slice.length;
    }
  }
  return out.trim();
}
