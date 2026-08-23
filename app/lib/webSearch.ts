/**
 * Server-side web search (v1) — DuckDuckGo HTML endpoint, no API key.
 *
 * Privacy note: web search inherently sends the query off-box (that's what
 * "search the web" means). The UI's 🌐 toggle is OFF by default and the
 * response gets a "web" badge so usage is always deliberate and visible.
 *
 * Upgrade path (Stage 3, when OrbStack lands for the RAG plane): run
 * SearXNG locally and point `search()` at http://127.0.0.1:8888 instead —
 * same return shape, one function swap.
 */

export interface WebResult {
  title: string;
  url: string;
  snippet: string;
}

const SEARXNG = process.env.SEARXNG_URL ?? "http://127.0.0.1:8888";

/** Primary: self-hosted SearXNG (private metasearch, JSON API). */
async function searxngSearch(query: string, max: number): Promise<WebResult[]> {
  const res = await fetch(
    `${SEARXNG}/search?q=${encodeURIComponent(query)}&format=json`,
    { signal: AbortSignal.timeout(10000) },
  );
  if (!res.ok) throw new Error(`SearXNG HTTP ${res.status}`);
  const data = await res.json();
  return (data.results ?? []).slice(0, max).map(
    (r: { title: string; url: string; content?: string }) => ({
      title: r.title ?? "",
      url: r.url ?? "",
      snippet: r.content ?? "",
    }),
  );
}

export async function webSearch(query: string, max = 5): Promise<WebResult[]> {
  // SearXNG first (aggregates engines, better snippets); DDG scrape as fallback
  try {
    const results = await searxngSearch(query, max);
    if (results.length) return results;
  } catch {
    /* SearXNG down → fall through to DDG */
  }
  return ddgSearch(query, max);
}

async function ddgSearch(query: string, max = 5): Promise<WebResult[]> {
  const res = await fetch(
    `https://html.duckduckgo.com/html/?q=${encodeURIComponent(query)}`,
    {
      headers: { "User-Agent": "Mozilla/5.0 (Macintosh) AsherLocalAI/1.0" },
      signal: AbortSignal.timeout(10000),
    },
  );
  if (!res.ok) throw new Error(`Search failed: HTTP ${res.status}`);
  const html = await res.text();

  const results: WebResult[] = [];
  // Each result: <a class="result__a" href="...uddg=ENCODED_URL...">TITLE</a>
  // Snippet:     <a class="result__snippet" ...>TEXT</a>
  const linkRe = /<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)<\/a>/g;
  const snippetRe = /class="result__snippet"[^>]*>([\s\S]*?)<\/a>/g;

  const strip = (s: string) =>
    s.replace(/<[^>]+>/g, "").replace(/&amp;/g, "&").replace(/&#x27;/g, "'")
      .replace(/&quot;/g, '"').replace(/&lt;/g, "<").replace(/&gt;/g, ">").trim();

  const links = [...html.matchAll(linkRe)];
  const snippets = [...html.matchAll(snippetRe)];

  for (let i = 0; i < links.length && results.length < max; i++) {
    const rawHref = links[i][1];
    // DDG wraps target URLs: //duckduckgo.com/l/?uddg=<encoded>&rut=...
    const uddg = rawHref.match(/uddg=([^&]+)/);
    const url = uddg ? decodeURIComponent(uddg[1]) : rawHref;
    if (!url.startsWith("http")) continue;
    results.push({
      title: strip(links[i][2]),
      url,
      snippet: strip(snippets[i]?.[1] ?? ""),
    });
  }
  return results;
}

/** Fetch a result page and strip it to readable text (readability-lite). */
export async function fetchPageText(url: string, cap = 3000): Promise<string> {
  try {
    const res = await fetch(url, {
      headers: { "User-Agent": "Mozilla/5.0 (Macintosh) AsherLocalAI/1.0" },
      signal: AbortSignal.timeout(8000),
      redirect: "follow",
    });
    if (!res.ok) return "";
    const html = await res.text();
    const text = html
      .replace(/<script[\s\S]*?<\/script>/gi, " ")
      .replace(/<style[\s\S]*?<\/style>/gi, " ")
      .replace(/<[^>]+>/g, " ")
      .replace(/&nbsp;|&amp;|&#x27;|&quot;|&lt;|&gt;/g, " ")
      .replace(/\s+/g, " ")
      .trim();
    return text.slice(0, cap);
  } catch {
    return "";
  }
}

/** Format results as a context block the model can cite. */
export function formatResults(query: string, results: WebResult[]): string {
  const items = results
    .map((r, i) => `[${i + 1}] ${r.title}\nURL: ${r.url}\n${r.snippet}`)
    .join("\n\n");
  return (
    `Web search results for "${query}" (retrieved ${new Date().toISOString().slice(0, 10)}):\n\n` +
    `${items}\n\n` +
    `Instructions: answer using these results where relevant. Cite sources inline as [1], [2], etc. ` +
    `If the results don't answer the question, say so — do not invent facts.`
  );
}
