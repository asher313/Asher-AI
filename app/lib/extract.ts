/**
 * File → text extraction for uploads (chat attachments + project knowledge).
 *
 * Native:   txt, md, code, csv, json, yaml, xml, html (read as UTF-8)
 * PDF:      pdf-parse
 * DOCX:     mammoth
 * Other:    rejected with a clear message (images wait for the vision lane)
 */

export const TEXT_EXTENSIONS = new Set([
  "txt", "md", "markdown", "csv", "tsv", "json", "yaml", "yml", "xml", "html", "htm",
  "py", "js", "ts", "tsx", "jsx", "sh", "zsh", "sql", "rs", "go", "java", "c", "cpp",
  "h", "swift", "rb", "php", "toml", "ini", "cfg", "conf", "log", "env", "tex",
]);

export const MAX_UPLOAD_BYTES = 25 * 1024 * 1024; // 25 MB
export const MAX_EXTRACT_CHARS = 400_000; // hard ceiling on extracted text

export async function extractText(filename: string, buf: Buffer): Promise<string> {
  const ext = filename.split(".").pop()?.toLowerCase() ?? "";

  if (TEXT_EXTENSIONS.has(ext)) {
    return buf.toString("utf8").slice(0, MAX_EXTRACT_CHARS);
  }

  if (ext === "pdf") {
    // pdf-parse v2 API: PDFParse class → getText()
    const { PDFParse } = await import("pdf-parse");
    const parser = new PDFParse({ data: new Uint8Array(buf) });
    try {
      const result = await parser.getText();
      return (result.text ?? "").slice(0, MAX_EXTRACT_CHARS);
    } finally {
      await parser.destroy().catch(() => {});
    }
  }

  if (ext === "docx") {
    const mammoth = await import("mammoth");
    const result = await mammoth.extractRawText({ buffer: buf });
    return (result.value ?? "").slice(0, MAX_EXTRACT_CHARS);
  }

  throw new Error(
    `Unsupported file type ".${ext}". Supported: text/code/markdown/csv/json, PDF, DOCX. ` +
    `(Images arrive with the vision model lane.)`,
  );
}
