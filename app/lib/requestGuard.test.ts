import assert from "node:assert/strict";
import { test } from "node:test";
import { rejectReason } from "./requestGuard.ts";

const h = (o: Record<string, string>) => new Headers(o);
const host = "127.0.0.1:3200";

test("the app's own requests pass", () => {
  assert.equal(rejectReason("POST", h({ host, origin: `http://${host}`, "sec-fetch-site": "same-origin" })), null);
  assert.equal(rejectReason("GET", h({ host: "localhost:3200" })), null);
  assert.equal(rejectReason("POST", h({ host })), null); // curl and scripts
});
test("another website cannot post", () => {
  assert.ok(rejectReason("POST", h({ host, origin: "https://evil.example" })));
  assert.ok(rejectReason("DELETE", h({ host, "sec-fetch-site": "cross-site" })));
  assert.ok(rejectReason("POST", h({ host, origin: "http://localhost:9999" })));
  assert.ok(rejectReason("POST", h({ host, origin: "null" })));
});
test("DNS rebinding is refused, even for reads", () => {
  assert.ok(rejectReason("GET", h({ host: "evil.example:3200" })));
});
test("extra hosts can be allowed", () => {
  assert.equal(rejectReason("GET", h({ host: "mac.tail.ts.net" }), "mac.tail.ts.net"), null);
});
