/**
 * Loopback binding stops other machines, not other WEBSITES: any page open in
 * your browser can send requests to 127.0.0.1. This rejects
 *   • a Host we don't serve (DNS rebinding), and
 *   • state-changing requests that come from another origin.
 * To reach the app under another name (e.g. Tailscale Serve), list it in
 * ASHER_ALLOWED_HOSTS, comma-separated.
 */
const LOCAL = ["localhost", "127.0.0.1", "[::1]"];

export function rejectReason(
  method: string,
  headers: { get(name: string): string | null },
  extraHosts = "",
): string | null {
  const host = headers.get("host") ?? "";
  const name = host.replace(/:\d+$/, "").toLowerCase();
  const allowed = [...LOCAL, ...extraHosts.toLowerCase().split(",").map((h) => h.trim()).filter(Boolean)];
  if (!allowed.includes(name)) return "Unrecognised host";
  if (method === "GET" || method === "HEAD") return null;

  const site = headers.get("sec-fetch-site");
  if (site && site !== "same-origin" && site !== "none") return "Cross-site request";
  const origin = headers.get("origin");
  if (origin) {
    try {
      if (new URL(origin).host.toLowerCase() !== host.toLowerCase()) return "Cross-site request";
    } catch {
      return "Cross-site request";
    }
  }
  return null;
}
