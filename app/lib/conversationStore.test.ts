import assert from "node:assert/strict";
import { promises as fs } from "node:fs";
import os from "node:os";
import path from "node:path";
import { test } from "node:test";
import { deleteConversation, isConversation, listConversations, saveConversation, validId } from "./conversationStore.ts";

const conv = (id: string, updatedAt: number, content = "hi") => ({
  id, title: "t", useCaseId: "general", updatedAt, messages: [{ role: "user", content }],
});
const tmp = () => fs.mkdtemp(path.join(os.tmpdir(), "asher-"));

test("saves, lists newest first, deletes", async () => {
  const dir = path.join(await tmp(), "new");
  assert.deepEqual(await listConversations(dir), []);
  await saveConversation(conv("c-a", 1), dir);
  await saveConversation(conv("c-b", 2), dir);
  assert.deepEqual((await listConversations(dir)).map((c) => c.id), ["c-b", "c-a"]);
  await deleteConversation("c-b", dir);
  assert.deepEqual((await listConversations(dir)).map((c) => c.id), ["c-a"]);
});
test("an old copy from another browser does not overwrite a newer chat", async () => {
  const dir = await tmp();
  await saveConversation(conv("c-a", 5, "new"), dir);
  assert.equal(await saveConversation(conv("c-a", 1, "old"), dir), false);
  assert.equal((await listConversations(dir))[0].messages[0].content, "new");
});
test("chats are readable only by this account, and a damaged file hides nothing", async () => {
  const dir = path.join(await tmp(), "c");
  await saveConversation(conv("c-a", 1), dir);
  await fs.writeFile(path.join(dir, "c-bad.json"), "{");
  assert.equal((await listConversations(dir)).length, 1);
  assert.equal((await fs.stat(path.join(dir, "c-a.json"))).mode & 0o777, 0o600);
  assert.equal((await fs.stat(dir)).mode & 0o777, 0o700);
});
test("an id cannot leave the folder", async () => {
  for (const id of ["../x", "a/b", "", ".", "a.json", null]) assert.equal(validId(id), false);
  await assert.rejects(deleteConversation("../../x"));
  assert.equal(isConversation({ ...conv("../x", 1) }), false);
});
