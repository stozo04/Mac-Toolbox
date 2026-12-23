import test from "node:test";
import assert from "node:assert/strict";
import { generateKeyPair, exportJWK, SignJWT } from "jose";
import {
  begin, validateEndpoints, digest, discover, connect, revoke, catalog, readCallback, verifyClaims, authorizeToken, visibleModels, publicError,
} from "./oauth.mjs";
import { ask, casesFor, payload, readStream, score, smoke } from "./benchmark.mjs";
import { page } from "./page.mjs";
import profile from "./example.json" with { type: "json" };

const endpoints = validateEndpoints({
  issuer: "https://auth.openai.com", authorization_endpoint: "https://auth.openai.com/api/accounts/authorize",
  token_endpoint: "https://auth.openai.com/api/accounts/oauth/token",
  revocation_endpoint: "https://auth.openai.com/api/accounts/oauth/revoke",
  jwks_uri: "https://auth.openai.com/.well-known/jwks.json",
});

test("discovery refuses a changed authority", () => {
  assert.throws(() => validateEndpoints({ ...endpoints, token_endpoint: "https://example.com" }));
});

test("dynamic sign-in uses an opaque host, PKCE, nonce and the exact loopback URI", () => {
  const first = begin(4141, "urn:uuid:test", undefined, endpoints);
  const next = begin(8282, "urn:uuid:test", "oaiapp_example", endpoints);
  const q = first.url.searchParams;
  assert.equal(first.url.origin, "https://auth.openai.com");
  assert.equal(q.get("client_id"), "dynamic_agent_client");
  assert.equal(q.get("agent_name_hint"), "Toolbox");
  assert.equal(q.get("redirect_uri"), "http://127.0.0.1:4141/auth/callback");
  assert.equal(q.get("resource"), "https://api.openai.com/v1");
  assert.equal(q.get("code_challenge"), digest(first.verifier));
  assert.equal(q.get("code_challenge_method"), "S256");
  assert.ok(q.get("scope").split(" ").includes("chatgpt.tokens.use.direct"));
  for (const name of ["state", "nonce", "verifier"]) assert.notEqual(first[name], next[name]);
  assert.equal(next.url.searchParams.has("agent_name_hint"), false);
  assert.equal(next.url.searchParams.get("client_id"), "oaiapp_example");
});

test("declines, mismatched state, duplicate values and registration mix-ups fail closed", () => {
  const attempt = begin(3000, "host", undefined, endpoints);
  const returning = begin(3001, "host", "known", endpoints);
  const q = { state: attempt.state, code: "example" };
  for (const override of [
    {}, { client_id: "dynamic_agent_client" }, { client_id: "issued", error: "access_denied" },
    { state: "bad", client_id: "issued" }, { code: "", client_id: "issued" },
  ]) assert.throws(() => readCallback(attempt, new URLSearchParams({ ...q, ...override })));
  const valid = new URLSearchParams({ ...q, client_id: "issued" });
  assert.equal(readCallback(attempt, valid).id, "issued");
  for (const key of ["state", "code", "client_id"]) {
    const copy = new URLSearchParams(valid);
    copy.append(key, "duplicate");
    assert.throws(() => readCallback(attempt, copy));
  }
  valid.set("state", returning.state);
  assert.throws(() => readCallback(returning, valid));
  valid.delete("client_id");
  assert.equal(readCallback(returning, valid).id, "known");
});

test("a valid ID token must also match issuer, audience, account, nonce and expiration", async () => {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  const keys = { keys: [{ ...await exportJWK(publicKey), alg: "RS256", kid: "test" }] };
  const values = { iss: "https://auth.openai.com", aud: "test-client", sub: "local-example",
    nonce: "nonce", exp: Math.floor(Date.now() / 1000) + 120 };
  const token = extra => new SignJWT({ ...values, ...extra }).setProtectedHeader({ alg: "RS256", kid: "test" }).sign(privateKey);
  const check = (t, account) => verifyClaims(t, keys, "test-client", "nonce", account);
  const { account } = await check(await token());
  assert.notEqual(account, values.sub);
  for (const bad of [{ nonce: "bad" }, { exp: 0 }, { sub: "" }, { iss: "elsewhere" },
    { aud: "wrong" }, { azp: "other" }, { aud: [values.aud, "another"] }]) await assert.rejects(check(await token(bad)));
  await assert.rejects(check(await token({ sub: "different" }), account));
  await assert.rejects(verifyClaims(await token(), { keys: [] }, "test-client", "nonce"));
});

test("sign-in, plan permission, and available models are distinct", () => {
  const tokens = { access_token: "example", token_type: "Bearer", scope: "openid chatgpt.tokens.use.direct" };
  authorizeToken(tokens);
  for (const scope of ["", "openid", "openid chatgpt.tokens.use.directly", "resource.invoke"]) {
    assert.throws(() => authorizeToken({ ...tokens, scope }));
  }
  assert.throws(() => visibleModels({ data: [{ id: "other" }] }));
  assert.deepEqual(visibleModels({ models: [{ slug: "hide", visibility: "hide" },
    { slug: "model", visibility: "list", display_name: "Model" }] }), [{ id: "model", label: "Model" }]);
  assert.doesNotMatch(publicError(new Error("PRIVATE")), /PRIVATE/);
});

test("only the question and approved facts cross the request boundary", () => {
  const tasks = casesFor(profile);
  assert.equal(tasks.length, 8);
  for (const task of [...tasks, smoke]) {
    const data = payload("example", task, profile.notes);
    assert.deepEqual(Object.keys(data).sort(), ["input", "instructions", "model", "store", "stream"]);
    assert.equal(data.input.length, 1);
    assert.equal(data.store, false);
    assert.equal(data.stream, true);
    if (task.kind !== "smoke") {
      const input = JSON.parse(data.input[0].content);
      assert.equal(input.question, task.text);
      assert.equal(Boolean(input.notes), task.kind === "personal" && task.arm !== "baseline");
      assert.deepEqual(Object.keys(input).sort(), input.notes ? ["notes", "question"] : ["question"]);
    }
    assert.doesNotMatch(JSON.stringify(data), /"need"|"ban"|"provenance"|"speechMS"|"ref"/);
  }
  assert.throws(() => casesFor({ ...profile, questions: Array(11).fill(profile.questions[0]) }));
});

test("abstention, lack of grounding and wrong citations stay separate", () => {
  const tasks = casesFor(profile);
  const task = tasks.find(t => t.arm === "profile" && t.id === "impact");
  const unsupported = tasks.find(t => t.id === "unknown");
  const good = "F2 | We cut reporting from 40 minutes to 12 by batching database queries.";
  assert.equal(score(task, good).verdict, "review");
  assert.equal(score(task, good.replace("F2", "F1")).verdict, "mismatch");
  assert.equal(score(task, good.replace("40", "140")).verdict, "mismatch");
  assert.equal(score(task, "F2 | 40 to 12 | fabricated").verdict, "format");
  assert.equal(score({ ...task, arm: "baseline" }, good).verdict, "unverified recall");
  assert.equal(score(unsupported, "UNKNOWN | I would need to verify that detail.").expectedAbstention, true);
  assert.equal(score(unsupported, "UNKNOWN | 25 reports.").expectedAbstention, false);
});

const event = body => "data: " + JSON.stringify(body) + "\r\n\r\n";
const delta = text => event({ type: "response.output_text.delta", delta: text });
const complete = event({ type: "response.completed", response: { status: "completed" } });
function stream(text) {
  const bytes = new TextEncoder().encode(text);
  return new Response(new ReadableStream({ start(c) {
    for (const byte of bytes) c.enqueue(Uint8Array.of(byte));
    c.close();
  } }), { headers: { "Content-Type": "text/event-stream; charset=UTF-8" } });
}

test("network fragments preserve UTF-8, six words, sentence timing and terminal state", async () => {
  let time = 0;
  const r = await readStream(stream(": ping\r\n\r\n" + delta("F1 | ") + delta("I’d like to verify that detail") + delta(".") + complete), 0, () => ++time);
  assert.equal(r.text, "F1 | I’d like to verify that detail.");
  assert.equal(r.transport.deltas, 3);
  assert.equal(r.transport.textReads, 3);
  assert.ok(r.firstMS < r.sixWordsMS && r.sixWordsMS === r.sentenceMS && r.sentenceMS < r.totalMS);
  const marker = await ask("example", "test", smoke, [], undefined, async () => stream(delta("READY") + complete));
  assert.equal(marker.check.ready, true);
});

test("interrupted streams, failed responses and quota errors never grade partial text", async () => {
  for (const terminal of ["", "data: [DONE]\n\n", event({ type: "response.incomplete" }),
    event({ type: "response.failed" }), event({ type: "error" }), "data: invalid\n\n"]) {
    await assert.rejects(readStream(stream(delta("READY") + terminal), 0));
  }
  await assert.rejects(readStream(stream(complete), 0));
  const fail = event({ type: "response.failed", response: { error: { code: "subscription_sharing_usage_limit_exceeded" } } });
  await assert.rejects(readStream(stream(delta("part") + fail), 0), /Manage usage/);
});

test("rendered profile content cannot introduce controls or markup", () => {
  const html = page({ phase: "review", label: "Example", models: [], path: "/example/", profile: { ...profile,
    notes: [{ id: "F1", fact: '<script>alert("x")</script>' }] } });
  assert.doesNotMatch(html, /<script>/);
  assert.match(html, /&lt;script&gt;/);
});
test("public OpenID metadata, code exchange, streamed response and revoke match the request contract", async t => {
  const { publicKey, privateKey } = await generateKeyPair("RS256");
  const attempt = begin(12345, "urn:uuid:offline", undefined, endpoints);
  const jwt = await new SignJWT({ nonce: attempt.nonce })
    .setIssuer(endpoints.issuer).setAudience("issued").setSubject("offline")
    .setExpirationTime("2m").setProtectedHeader({ alg: "RS256", kid: "local" }).sign(privateKey);
  const calls = [];
  t.mock.method(globalThis, "fetch", async (url, init) => {
    calls.push(url);
    assert.equal(init.redirect, "error");
    if (url === endpoints.issuer + "/.well-known/openid-configuration") return Response.json(endpoints);
    if (url === endpoints.jwks_uri) return Response.json({ keys: [{ ...await exportJWK(publicKey), kid: "local" }] });
    if (url === endpoints.token_endpoint) {
      assert.equal(init.method, "POST");
      assert.equal(init.body.get("client_id"), "issued");
      assert.equal(init.body.get("code_verifier"), attempt.verifier);
      assert.equal(init.body.get("redirect_uri"), attempt.redirect);
      assert.equal(init.body.get("resource"), "https://api.openai.com/v1");
      assert.equal(init.body.has("client_secret"), false);
      return Response.json({ access_token: "offline", token_type: "Bearer", id_token: jwt,
        refresh_token: "renewable", scope: "chatgpt.tokens.use.direct" });
    }
    if (url === endpoints.revocation_endpoint) {
      assert.equal(init.body.get("client_id"), "issued");
      assert.equal(init.body.get("token_type_hint"), "refresh_token");
      assert.equal(init.body.get("token"), "renewable");
      return new Response(null, { status: 204 });
    }
    assert.equal(init.headers.Authorization, "Bearer offline");
    if (url === "https://api.openai.com/v1/models") return Response.json({ models: [{ visibility: "list", slug: "demo" }] });
    assert.equal(url, "https://api.openai.com/v1/responses");
    assert.deepEqual(JSON.parse(init.body), payload("demo", smoke, []));
    return stream(delta("READY") + complete);
  });
  assert.deepEqual(await discover(), endpoints);
  let grant;
  const s = await connect(attempt, { code: "offline", id: "issued" }, null, (...args) => { grant = args; });
  authorizeToken(s.tokens);
  assert.equal((await catalog(s.tokens.access_token))[0].id, "demo");
  assert.ok((await ask(s.tokens.access_token, "demo", smoke, [])).check.ready);
  assert.ok(await revoke(...grant, endpoints));
  assert.equal(calls.length, 6);
});

test("incomplete text, source tags and abstentions cannot count as a full sentence", async () => {
  const partial = await readStream(stream(delta("F4 | A short answer without punctuation") + complete), 0);
  assert.equal(partial.sentenceMS, null);
  const abstention = await readStream(stream(delta("UNKNOWN | I would need to verify that detail.") + complete), 0);
  assert.equal(abstention.sixWordsMS, null);
  assert.equal(abstention.sentenceMS, null);
});

function finished(text) {
  return { object: "response", status: "completed", output: [
    { type: "message", role: "assistant", status: "completed", content: [{ type: "output_text", text }] }
  ] };
}

test("event framing determines streaming even when the HTTP media type differs or is missing", async () => {
  const source = delta("REA") + delta("DY") + complete;
  for (const media of ["application/json", "text/plain", null, "Text/Event-Stream; charset=utf-8"]) {
    const reply = new Response(new TextEncoder().encode(source), { headers: media ? { "Content-Type": media } : {} });
    const r = await readStream(reply, 100, () => 115);
    assert.equal(r.text, "READY");
    assert.equal(r.transport.delivery, "events");
    assert.equal(r.transport.textReads, 1);
    assert.equal(r.transport.deltas, 2);
    assert.equal(r.firstMS, 15);
    assert.equal(r.totalMS, 15);
  }
});

test("whole responses can be graded but do not simulate streaming latency", async () => {
  const r = await readStream(Response.json(finished("F1 | I worked on reporting for two years.")), 100, () => 510);
  assert.equal(r.transport.delivery, "buffered");
  assert.equal(r.transport.textReads, 0);
  assert.equal(r.totalMS, 410);
  for (const key of ["firstMS", "sixWordsMS", "sentenceMS"]) assert.equal(r[key], null);
  const only = event({ type: "response.completed", response: finished("READY") });
  assert.equal((await readStream(stream(only), 0)).transport.delivery, "buffered");
});

test("error bodies, incomplete output, HTML and changed text never become usable answers", async () => {
  const ready = finished("READY");
  const message = ready.output[0];
  for (const body of [
    { status: "completed", output: ready.output }, { ...ready, status: "in_progress" },
    { ...ready, incomplete_details: { reason: "limit" } }, { ...ready, error: { code: "unknown" } },
    { ...ready, output: [] }, { ...ready, output: [{ ...message, role: "user" }] },
    { ...ready, output: [{ ...message, status: "incomplete" }] },
    { ...ready, output: [{ ...message, content: [{ type: "refusal", text: "READY" }] }] },
    finished(""), finished("x".repeat(3001)),
  ]) await assert.rejects(readStream(Response.json(body), 0));
  await assert.rejects(readStream(stream(JSON.stringify(ready)), 0));
  await assert.rejects(readStream(new Response("<html>READY</html>"), 0), /web page/);
  await assert.rejects(readStream(new Response(null), 0), /Empty/);
  await assert.rejects(readStream(stream(delta("READY") + event({ type: "response.completed", response: finished("NO") })), 0), /changed/);
  await assert.rejects(readStream(Response.json({error:{ code:"subscription_sharing_usage_limit_exceeded" }}), 0), /Manage usage/);
});

test("partial framework names do not count as completed sentences", async () => {
  let tick = 0;
  const frames = [delta("F1 | I use Next."), delta("js for fast"), delta(" streaming apps."), complete];
  const r = await readStream(new Response(new ReadableStream({ start(c) {
    for (const block of frames) c.enqueue(new TextEncoder().encode(block));
    c.close();
  } })), 0, () => ++tick);
  assert.equal(r.firstMS, 1);
  assert.equal(r.sixWordsMS, 3);
  assert.equal(r.sentenceMS, 3);
  assert.equal(r.totalMS, 4);
});
