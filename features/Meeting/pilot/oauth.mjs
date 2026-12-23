import { createHash, randomBytes, timingSafeEqual } from "node:crypto";
import { createLocalJWKSet, jwtVerify } from "jose";
import { setTimeout as delay } from "node:timers/promises";

const issuer = "https://auth.openai.com";
const accounts = issuer + "/api/accounts";
const resource = "https://api.openai.com/v1";
const permission = "chatgpt.tokens.use.direct";
const registration = "dynamic_agent_client";
export const random = () => randomBytes(32).toString("base64url");
export const digest = value => createHash("sha256").update(value).digest("base64url");

export function same(a, b) {
  if (typeof a !== "string" || typeof b !== "string") return false;
  const left = Buffer.from(a), right = Buffer.from(b);
  return left.length === right.length && timingSafeEqual(left, right);
}

// Only fixed messages and HTTP status codes are allowed into the UI or console.
export class Problem extends Error {}
export function publicError(error) {
  if (error instanceof Problem) return error.message;
  if (error?.name === "TimeoutError") return "The request timed out.";
  if (error?.name === "AbortError") return "Test stopped.";
  return "The check failed. No more requests will be made.";
}

export function validateEndpoints(data) {
  const expected = {
    issuer, authorization_endpoint: accounts + "/authorize", token_endpoint: accounts + "/oauth/token",
    revocation_endpoint: accounts + "/oauth/revoke", jwks_uri: issuer + "/.well-known/jwks.json",
  };
  for (const field of Object.keys(expected)) {
    if (data[field] !== expected[field]) throw new Problem("OpenAI sign-in endpoints changed. Check their configuration.");
  }
  return expected;
}

export async function discover() {
  const result = await request(issuer + "/.well-known/openid-configuration", {});
  return validateEndpoints(await result.json());
}

export function begin(port, host, client, endpoints) {
  const state = random(), nonce = random(), verifier = random();
  const redirect = "http://127.0.0.1:" + port + "/auth/callback";
  const url = new URL(endpoints.authorization_endpoint);
  url.search = new URLSearchParams({
    client_id: client || registration, ext_agent_host_id: host,
    ...(!client && { agent_name_hint: "Toolbox" }),
    response_type: "code", redirect_uri: redirect, resource,
    scope: "openid profile email offline_access resource.invoke " + permission,
    state, nonce, code_challenge_method: "S256", code_challenge: digest(verifier),
  });
  return { url, state, nonce, verifier, redirect, client, endpoints };
}

export function readCallback(attempt, query) {
  if (!attempt || query.getAll("state").length !== 1 || !same(attempt.state, query.get("state"))) {
    throw new Problem("This sign-in attempt is invalid or expired.");
  }
  if (query.has("error")) throw new Problem("Sign-in was declined or unavailable.");
  const id = query.get("client_id") ?? attempt.client;
  const code = query.get("code");
  if (query.getAll("code").length !== 1 || !code || query.getAll("client_id").length > 1 ||
      !id || !/^[A-Za-z0-9_.-]{1,256}$/.test(id) || id === registration ||
      (attempt.client && attempt.client !== id)) {
    throw new Problem("The client registration did not match.");
  }
  return { id, code };
}

const quotaCodes = new Set(["subscription_sharing_usage_limit_exceeded", "subscription_sharing_usage_unavailable"]);
export function refusal(code, status) {
  if (quotaCodes.has(code) || status === 429) {
    return new Problem("Plan usage is limited or unavailable. Review Manage usage.");
  }
  if (status === 401 || status === 403) return new Problem("The account or workspace did not grant access.");
  return new Problem("OpenAI did not complete the request" + (status ? " (HTTP " + status + ")." : "."));
}

async function request(url, options, timeout = 12000) {
  const signals = [AbortSignal.timeout(timeout)];
  if (options.signal) signals.push(options.signal);
  const result = await fetch(url, { ...options, redirect: "error", signal: AbortSignal.any(signals) });
  if (!result.ok) {
    const body = await result.json().catch(() => ({}));
    const error = refusal(body?.error?.code, result.status);
    error.status = result.status;
    throw error;
  }
  return result;
}

export async function verifyClaims(token, keys, id, nonce, knownAccount) {
  const { payload } = await jwtVerify(token, createLocalJWKSet(keys), {
    issuer, audience: id, algorithms: ["RS256"], requiredClaims: ["exp", "sub", "nonce"],
  });
  if (!same(nonce, payload.nonce) || typeof payload.sub !== "string" || !payload.sub ||
      (payload.azp != null && payload.azp !== id) ||
      (Array.isArray(payload.aud) && payload.aud.length > 1 && payload.azp !== id)) {
    throw new Problem("Could not verify the sign-in identity.");
  }
  const account = digest(id + "/" + payload.sub);
  if (knownAccount && !same(account, knownAccount)) throw new Problem("The account changed. Use its own pilot folder.");
  return { account, label: payload.email || payload.name || "Selected ChatGPT account" };
}

export function authorizeToken(tokens) {
  if (!tokens.scope?.split(/\s+/).includes(permission) || !tokens.access_token ||
      tokens.token_type?.toLowerCase() !== "bearer") {
    throw new Problem("Sign-in did not grant access to your ChatGPT plan. No tests were sent.");
  }
}

export async function connect(attempt, callback, known, rememberGrant, signal) {
  const { id, code } = callback;
  const response = await request(attempt.endpoints.token_endpoint, {
    method: "POST", signal, body: new URLSearchParams({
      grant_type: "authorization_code", client_id: id, code, code_verifier: attempt.verifier,
      redirect_uri: attempt.redirect, resource,
    }),
  });
  const tokens = await response.json();
  // The owner can revoke even when validation, permission or discovery fails.
  rememberGrant(id, tokens.refresh_token);
  const keys = await (await request(attempt.endpoints.jwks_uri, { signal })).json();
  const identity = await verifyClaims(tokens.id_token, keys, id, attempt.nonce, known);
  return { ...identity, id, tokens };
}

export async function revoke(id, token, endpoints) {
  if (!token || !id) return false;
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      await request(endpoints.revocation_endpoint, {
        method: "POST", body: new URLSearchParams({ client_id: id, token, token_type_hint: "refresh_token" }),
      }, 5000);
      return true;
    } catch (error) {
      if (attempt > 0 || (error.status && error.status < 500)) return false;
      await delay(350);
    }
  }
  return false;
}

export function visibleModels(body) {
  const list = body?.models?.filter(m => m.visibility === "list" && typeof m.slug === "string" &&
    /^[A-Za-z0-9_.:-]{1,128}$/.test(m.slug)) ?? [];
  if (!list.length) throw new Problem("No eligible models were listed for this account.");
  return list.map(m => ({ id: m.slug, label: m.display_name || m.slug }));
}

export async function catalog(access, signal) {
  const response = await request(resource + "/models", { headers: { Authorization: "Bearer " + access }, signal });
  return visibleModels(await response.json());
}

export async function responses(access, body, signal) {
  return request(resource + "/responses", {
    method: "POST", signal,
    headers: { Authorization: "Bearer " + access, "Content-Type": "application/json", Accept: "text/event-stream" },
    body: JSON.stringify(body),
  }, 25000);
}
