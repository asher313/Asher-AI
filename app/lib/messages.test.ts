import assert from "node:assert/strict";
import { test } from "node:test";
import { assembleMessages, gatewayErrorMessage, type ChatMessage } from "./messages.ts";

const history: ChatMessage[] = [
  { role: "user", content: "first" },
  { role: "assistant", content: "reply" },
  { role: "user", content: "second" },
];
const rag = { label: "KNOWLEDGE SEARCH", body: "note text" };
const web = { label: "WEB SEARCH", body: "page text" };

test("one system message, always first, with both lookups on", () => {
  const out = assembleMessages("sys", history, [rag, web]);
  assert.deepEqual(out.map((m) => m.role), ["system", "user", "assistant", "user"]);
  assert.equal(out[0].content, "sys");
  assert.match(out[3].content, /note text[\s\S]*page text[\s\S]*second$/);
});

test("earlier turns and the caller's array are untouched", () => {
  const before = structuredClone(history);
  const out = assembleMessages("sys", history, [rag]);
  assert.equal(out[1].content, "first");
  assert.deepEqual(history, before);
});

test("a system message in the history is merged, not duplicated", () => {
  const out = assembleMessages("a", [{ role: "system", content: "b" }, ...history]);
  assert.equal(out.filter((m) => m.role === "system").length, 1);
  assert.equal(out[0].content, "a\n\nb");
});

test("no system prompt means no system message", () => {
  assert.equal(assembleMessages("", history)[0].role, "user");
});

test("retrieved text cannot close its own fence", () => {
  const out = assembleMessages("", history, [{ label: "X", body: "a</context>b" }]);
  assert.equal(out[2].content.match(/<\/context>/g)?.length, 1);
});

test("a bad request is not reported as a stopped model", () => {
  const msg = gatewayErrorMessage(400, "System message must be at the beginning", { label: "General" });
  assert.doesNotMatch(msg, /isn't/);
  assert.match(msg, /must be at the beginning/);
});

test("a refused connection is reported as a stopped model", () => {
  assert.match(gatewayErrorMessage(500, "Connection error.", { label: "Coding", lane: { script: "coder" } }), /Coding model isn't running/);
});
