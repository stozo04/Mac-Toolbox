import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, readdirSync, rmSync, statSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { serve } from "./pilot.mjs";
import profile from "./example.json" with { type: "json" };
import { Problem } from "./oauth.mjs";

function sandbox(t) {
  const dir = mkdtempSync(join(tmpdir(), "toolbox-pilot-test-"));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  return dir;
}

const grant = { access_token: "test-access-value", token_type: "Bearer", scope: "openid chatgpt.tokens.use.direct" };

async function start(t, overrides = {}, directory = sandbox(t)) {
  const events = [];
  const services = {
    discover: async () => ({ authorization_endpoint: "https://auth.openai.com/api/accounts/authorize" }),
    connect: async (attempt, callback, known, keep) => {
      assert.equal(callback.id, "test-id");
      keep(callback.id, "test-refresh-value");
      return { id: callback.id, account: "test-account-digest", label: "Account name", tokens: grant };
    },
    catalog: async () => [{ id: "test-mini", label: "Example" }],
    revoke: async (id, token) => { events.push("revoke"); return id === "test-id" && token === "test-refresh-value"; },
    ask: async (access, model, item, notes) => {
      assert.equal(access, grant.access_token);
      events.push([item.arm, notes.length]);
      return { id: item.id, arm: item.arm, check: { ready: true }, text: "Example reply" };
    },
    ...overrides,
  };
  const server = await serve(directory, profile, services);
  t.after(server.close);
  const { origin } = new URL(server.url);
  const get = async url => fetch(url, { redirect: "manual" });
  const post = async (path, values = {}, source = origin) => fetch(server.url + path, {
    redirect: "manual", method: "POST", headers: { Origin: source }, body: new URLSearchParams(values),
  });
  const html = async () => (await get(server.url)).text();
  const begin = async () => {
    const response = await post("signin");
    assert.equal(response.status, 303);
    const location = new URL(response.headers.get("location"));
    const q = location.searchParams;
    assert.equal(q.get("redirect_uri"), origin + "/auth/callback");
    const callback = new URL(q.get("redirect_uri"));
    callback.search = new URLSearchParams({ state: q.get("state"), code: "test-code", client_id: "test-id" });
    return { callback, q };
  };
  const sign = async () => {
    const { callback } = await begin();
    assert.equal((await get(callback)).status, 303);
    assert.match(await html(), /You’re using your ChatGPT plan/);
    assert.equal((await post("acknowledge")).status, 303);
  };
  return { ...server, events, html, post, get, sign, begin, directory };
}

test("no personal details before sign-in, cross-origin forms, stale state or duplicate callback", async t => {
  const s = await start(t);
  const html = await s.html();
  assert.doesNotMatch(html, /checklists|database queries/);
  assert.equal((await s.post("signin", {}, "https://example.com")).status, 403);
  assert.equal((await s.post("run", { model: "test-mini", share: "yes" })).status, 409);
  const stale = await s.begin();
  const fresh = await s.begin();
  assert.equal((await s.get(stale.callback)).status, 403);
  assert.equal((await s.get(fresh.callback)).status, 303);
  assert.equal((await s.get(fresh.callback)).status, 403);
  assert.equal((await s.post("run", { model: "test-mini" })).status, 409);
  assert.deepEqual(s.events, []);
});

test("an unchecked comparison sends only READY and revokes, with private files", async t => {
  const s = await start(t);
  await s.sign();
  assert.match(await s.html(), /checklists/);
  assert.equal((await s.post("run", { model: "hidden" })).status, 409);
  assert.equal((await s.post("run", { model: "test-mini" })).status, 303);
  assert.match(await s.html(), /Connection verified/);
  assert.deepEqual(s.events, [["smoke", 0], "revoke"]);
  const report = JSON.parse(readFileSync(s.resultFile, "utf8"));
  assert.equal(report.revoked, true);
  assert.equal(report.entries.length, 1);
  for (const item of readdirSync(s.directory)) {
    const path = join(s.directory, item);
    assert.equal(statSync(path).mode & 0o777, 0o600);
    assert.doesNotMatch(readFileSync(path, "utf8"), /test-code|test-refresh-value|test-access-value|Account name|checklists/);
  }
});

test("explicit comparison runs once, reauthorization reuses the issued ID and host", async t => {
  const dir = sandbox(t);
  const s = await start(t, {}, dir);
  const { callback, q } = await s.begin();
  await s.get(callback);
  await s.post("acknowledge");
  const form = { model: "test-mini", share: "yes" };
  const results = await Promise.all([s.post("run", form), s.post("run", form)]);
  assert.deepEqual(results.map(r => r.status).sort(), [303, 409]);
  assert.equal(s.events.filter(e => e[0] === "baseline").length, 3);
  assert.equal(s.events.filter(e => e[0] === "profile").length, 3);
  assert.equal(s.events.at(-1), "revoke");
  await s.close();
  const s2 = await start(t, {}, dir);
  const again = await s2.begin();
  assert.equal(again.q.get("ext_agent_host_id"), q.get("ext_agent_host_id"));
  assert.equal(again.q.get("client_id"), "test-id");
  await s2.get(again.callback);
  assert.match(await s2.html(), /Choose the model/);
});

test("permission denial and sign-in cancellation cannot send inference requests", async t => {
  const s = await start(t, {
    connect: async (a, c, k, keep) => {
      keep("test-id", "test-refresh-value");
      return { id: "test-id", account: "account", tokens: { ...grant, scope: "openid" } };
    },
  });
  await s.get((await s.begin()).callback);
  assert.match(await s.html(), /did not grant/);
  assert.deepEqual(s.events, ["revoke"]);
  const declined = await start(t);
  const { callback } = await declined.begin();
  callback.searchParams.set("error", "access_denied");
  await declined.get(callback);
  assert.match(await declined.html(), /declined/);
  assert.deepEqual(declined.events, []);
});

test("stop cancels a pending request and never sends a backlog", async t => {
  const s = await start(t, {
    ask: async (access, model, item, notes, signal) => new Promise((resolve, reject) => {
      signal.addEventListener("abort", () => reject(signal.reason), { once: true });
    }),
  });
  await s.sign();
  await s.post("run", { model: "test-mini", share: "yes" });
  assert.match(await s.html(), /Testing responses/);
  await s.post("stop");
  assert.match(await s.html(), /Test stopped/);
  const result = JSON.parse(readFileSync(s.resultFile, "utf8"));
  assert.equal(result.interrupted.arm, "smoke");
  assert.equal(result.entries.length, 0);
  assert.deepEqual(s.events, ["revoke"]);
});

test("failed runs show a failed attempt and unconfirmed revocation", async t => {
  const s = await start(t, {
    ask: async () => { throw new Problem("Interrupted stream."); },
    revoke: async () => false,
  });
  await s.sign();
  await s.post("run", { model: "test-mini", share: "yes" });
  const html = await s.html();
  assert.match(html, /Interrupted stream/);
  assert.match(html, /Could not confirm revocation/);
  const result = JSON.parse(readFileSync(s.resultFile, "utf8"));
  assert.equal(result.revoked, false);
  assert.equal(result.interrupted.id, "connection");
});
