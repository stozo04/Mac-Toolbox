import { createServer } from "node:http";
import { lstatSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { randomUUID } from "node:crypto";
import { pathToFileURL } from "node:url";
import * as auth from "./oauth.mjs";
import { ask, casesFor, smoke } from "./benchmark.mjs";
import { page } from "./page.mjs";

function privateFile(file, folder = false) {
  const stat = lstatSync(file);
  if (stat.uid !== process.getuid() || (stat.mode & 0o077) ||
      (folder ? !stat.isDirectory() : !stat.isFile() || stat.size > 65536)) {
    throw new auth.Problem("Use an owner-only directory and profile file.");
  }
}

function save(file, data) {
  const temp = file + "." + randomUUID();
  writeFileSync(temp, JSON.stringify(data, null, 2) + "\n", { flag: "wx", mode: 0o600 });
  renameSync(temp, file);
}

function registration(file) {
  try {
    privateFile(file);
    const existing = JSON.parse(readFileSync(file, "utf8"));
    if (typeof existing.host !== "string" || !existing.host.startsWith("urn:uuid:") ||
        Boolean(existing.client) !== Boolean(existing.account)) throw new auth.Problem("Invalid registration.");
    return existing;
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
    const record = { host: "urn:uuid:" + randomUUID() };
    writeFileSync(file, JSON.stringify(record) + "\n", { flag: "wx", mode: 0o600 });
    return record;
  }
}

async function body(req) {
  if (req.headers["content-type"]?.split(";")[0] !== "application/x-www-form-urlencoded") {
    throw new auth.Problem("Invalid request.");
  }
  const parts = [];
  let n = 0;
  for await (const part of req) {
    n += part.length;
    if (n > 1024) throw new auth.Problem("Oversize request.");
    parts.push(part);
  }
  return new URLSearchParams(Buffer.concat(parts).toString("utf8"));
}

export async function serve(directory, profile, services = { ...auth, ask }) {
  privateFile(directory, true);
  const tasks = casesFor(profile);
  const endpoints = await services.discover();
  const regFile = join(directory, "registration.json");
  const reg = registration(regFile);
  const resultFile = join(directory, "result-" + randomUUID() + ".json");
  const result = { signedIn: false, plan: false, entries: [] };
  const state = { path: "/" + auth.random() + "/", phase: "start", profile, count: tasks.length, completed: 0 };
  const controller = new AbortController();
  const signal = controller.signal;
  let port, host, origin, pending, access, grant, task, expiry, closing;

  function finish(title, message) {
    if (closing) return closing;
    clearTimeout(expiry);
    pending = access = undefined;
    state.phase = "revoking";
    controller.abort();
    closing = (async () => {
      if (grant) {
        result.revoked = await services.revoke(grant.id, grant.refresh, endpoints);
        state.revocation = result.revoked ? "Renewable session revoked. Local tokens cleared."
          : "Could not confirm revocation. Disconnect Toolbox in your ChatGPT settings.";
      } else {
        state.revocation = "No active tokens were kept.";
      }
      grant = undefined;
      state.title = title;
      state.message = message;
      state.resultFile = resultFile;
      result.outcome = title;
      result.message = message;
      state.phase = "done";
      try { save(resultFile, result); } catch { state.resultFile = undefined; state.message = "Could not write the local results."; }
      console.log("Local results:", resultFile);
      console.log("Pilot finished. Completed requests:", result.entries.length, "Revocation:", result.revoked ?? "n/a");
      setTimeout(() => server.close(), 45000).unref();
    })();
    return closing;
  }

  async function signIn(attempt, callback) {
    const session = await services.connect(attempt, callback, reg.account, (id, refresh) => {
      grant = { id, refresh };
    }, signal);
    signal.throwIfAborted();
    reg.client = session.id;
    reg.account = session.account;
    result.signedIn = true;
    save(regFile, reg);
    auth.authorizeToken(session.tokens);
    result.plan = true;
    access = session.tokens.access_token;
    state.label = session.label;
    state.models = await services.catalog(access, signal);
    signal.throwIfAborted();
    result.catalog = state.models.map(m => m.id);
    state.recommended = (state.models.find(m => /mini|instant|fast|nano/i.test(m.id) && !/codex/i.test(m.id))
      ?? state.models[0]).id;
    state.phase = reg.welcomed ? "review" : "welcome";
  }

  async function run(model, share) {
    const queue = share ? [smoke, ...tasks] : [smoke];
    Object.assign(state, { phase: "running", model, total: queue.length });
    result.model = model;
    result.comparison = share;
    for (const item of queue) {
      signal.throwIfAborted();
      const started = performance.now();
      let entry;
      try {
        entry = await services.ask(access, model, item, share ? profile.notes : [], signal);
        signal.throwIfAborted();
      } catch (error) {
        result.interrupted = { arm: item.arm, id: item.id, elapsedMS: Math.round(performance.now() - started) };
        throw error;
      }
      result.entries.push(entry);
      save(resultFile, result);
      state.completed = result.entries.length;
      if (item === smoke && !entry.check.ready) throw new auth.Problem("The connection check did not return READY.");
    }
    await finish(share ? "Comparison complete" : "Connection verified",
      share ? "Review the timing and evidence checks in the local report." : "The model streamed a response. No profile was sent.");
  }

  function launch(promise) {
    task = promise.catch(error => {
      if (!signal.aborted) return finish("Test ended", auth.publicError(error));
    });
  }

  async function stop() {
    if (closing) return closing;
    controller.abort();
    if (task) await task;
    return finish("Test stopped", "No further requests will be made.");
  }

  async function handle(req, res) {
    res.setHeader("Cache-Control", "no-store");
    res.setHeader("Referrer-Policy", "same-origin");
    res.setHeader("X-Content-Type-Options", "nosniff");
    res.setHeader("Content-Security-Policy",
      "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; form-action 'self' https://auth.openai.com; base-uri 'none'");
    const fail = (code = 400) => res.writeHead(code).end("This action is unavailable.");
    const go = (where = state.path) => res.writeHead(303, { Location: where }).end();
    if (req.headers.host !== host || !req.url?.startsWith("/") || req.url.startsWith("//")) return fail(403);
    const url = new URL(req.url, origin);
    if (url.origin !== origin) return fail(403);

    if (req.method === "GET" && url.pathname === "/auth/callback") {
      if (state.phase !== "pending" || !pending || url.searchParams.getAll("state").length !== 1 ||
          !auth.same(url.searchParams.get("state"), pending.state)) return fail(403);
      const attempt = pending;
      pending = undefined;
      try {
        const parsed = auth.readCallback(attempt, url.searchParams);
        state.phase = "connecting";
        launch(signIn(attempt, parsed));
      } catch (error) {
        void finish("Sign-in stopped", auth.publicError(error));
      }
      return go();
    }
    if (req.method === "GET" && req.url === state.path) {
      return res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" }).end(page(state));
    }
    if (req.method !== "POST" || req.headers.origin !== origin || !req.url.startsWith(state.path)) return fail(403);
    const action = req.url.slice(state.path.length);
    const form = await body(req);
    if (action === "stop") {
      void stop();
      return go();
    }
    if (signal.aborted) return fail(409);
    if (action === "signin" && ["start", "pending"].includes(state.phase)) {
      pending = auth.begin(port, reg.host, reg.client, endpoints);
      state.phase = "pending";
      return go(pending.url.href);
    }
    if (action === "acknowledge" && state.phase === "welcome") {
      reg.welcomed = true;
      save(regFile, reg);
      state.phase = "review";
      return go();
    }
    if (action === "run" && state.phase === "review" && form.getAll("model").length === 1 &&
        state.models.some(m => m.id === form.get("model"))) {
      launch(run(form.get("model"), form.getAll("share").length === 1 && form.get("share") === "yes"));
      return go();
    }
    return fail(409);
  }

  const server = createServer({ requestTimeout: 10000, headersTimeout: 8000 }, (req, res) => {
    handle(req, res).catch(() => { if (!res.headersSent) res.writeHead(400); res.end(); });
  });
  await new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(0, "127.0.0.1", resolve);
  });
  port = server.address().port;
  host = "127.0.0.1:" + port;
  origin = "http://" + host;
  expiry = setTimeout(stop, 30 * 60 * 1000);
  return {
    url: origin + state.path, resultFile,
    close: async () => { await stop(); server.close(); server.closeAllConnections(); },
  };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  try {
    const [, , directory, file] = process.argv;
    if (!directory || !file) throw new auth.Problem("Pass a private output directory and profile JSON path.");
    process.umask(0o077);
    privateFile(file);
    const pilot = await serve(directory, JSON.parse(readFileSync(file, "utf8")));
    process.on("SIGINT", pilot.close);
    process.on("SIGTERM", pilot.close);
    console.log("Open this private URL on this Mac within 30 minutes.");
    console.log(pilot.url);
  } catch (error) {
    console.error(auth.publicError(error));
    process.exitCode = 1;
  }
}
