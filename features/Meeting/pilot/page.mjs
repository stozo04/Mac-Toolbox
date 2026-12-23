const esc = value => String(value).replace(/[&<>"']/g, c =>
  ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

const style = `
* { box-sizing:border-box }
:root { color-scheme:dark; font:15px/1.48 -apple-system,BlinkMacSystemFont,system-ui,sans-serif; color:#f7f7f9;background:#19191b }
body { margin:0; padding:clamp(20px,6vw,72px) 20px }
main { max-width:680px; margin:auto; }
header,footer,.actions,.meter,.split { display:flex; align-items:center; gap:12px; flex-wrap:wrap }
header { gap:14px; margin-bottom:25px }
svg { color:#6bb9ff; width:44px; height:44px; background:#27282d; border:1px solid #3a3b42; border-radius:13px; padding:8px }
h1,h2,p { margin:0 } h1{ letter-spacing:-.9px; font-size:26px; line-height:1.2 }
h2 { font-size:18px; letter-spacing:-.25px }
small,.sub,footer { color:#bcbec8; font-size:13px }
section { border:1px solid #404045; border-radius:18px; background:#2a2a2e; padding:22px; margin:14px 0 }
section>*+*,.line { margin-top:13px } p,li { color:#dcdde2 } .muted { color:#bfc0cb }
a { color:#89c4ff; text-decoration:none } a:hover { text-decoration:underline }
button,select { font:inherit; font-weight:550; color:#f4f4f7; background:#393940; border:1px solid #505055; border-radius:10px; padding:9px 15px; max-width:100%;cursor:pointer }
.primary { color:white; background:#0868d5; border-color:#187cec }
.sign { background:white;color:#161616;border-radius:24px; padding:11px 22px; border:0 }
button:hover { filter:brightness(1.12) } button:focus-visible,select:focus-visible { outline:3px solid #8bc5ff;outline-offset:2px }
summary,label { cursor:pointer } label { display:flex; align-items:baseline; gap:9px }
input[type=checkbox] { width:16px; height:16px; flex-shrink:0; margin:0; accent-color:#3594ff }
ol { padding-left:24px; margin-bottom:2px } li+li { margin-top:8px }
strong { color:#fff } footer,.split { justify-content:space-between } .tag { color:#99dcb1 }
div,p,li,small { overflow-wrap:anywhere } progress { display:block; width:100%;accent-color:#57abff }
hr { border:0;border-top:1px solid #434349;margin:20px 0 }details { font-size:14px }
.actions { margin-top:20px } footer { margin-top:23px }
`;

export function page(s) {
  const { phase, path, profile, count } = s;
  const action = (name, title, button = "") => `<form method="post" action="${path}${name}"><button class="${button}">${title}</button></form>`;
  const disconnect = action("stop", phase === "running" ? "Stop test" : "Disconnect");
  const usage = '<a href="https://chatgpt.com/settings/usage" rel="noreferrer noopener" target="_blank">Manage usage ↗</a>';
  const evidence = `<details><summary>Review ${profile.notes.length} personal facts</summary>
    <p class="sub line">${esc(profile.provenance || "Selected local notes")}</p>
    <ol>${profile.notes.map(n => `<li>${esc(n.fact)}</li>`).join("")}</ol></details>
    <details><summary>Review test questions and speech samples</summary>
    <ol>${[...profile.questions, ...profile.technical, ...(profile.transcripts || [])].map(q =>
      `<li>${q.speechMS != null ? "<strong>Transcript · </strong>" : ""}${esc(q.text)}</li>`).join("")}</ol></details>`;
  let content;
  if (phase === "start" || phase === "pending") {
    content = `<section><h2>Check your ChatGPT connection</h2>
      <p>See how quickly the same interview question gets an accurate answer with and without your approved notes.</p>
      <p>Sign in with the account you want to test. OpenAI will ask for permission to use your plan. You can review the questions before sending anything.</p>
      <div class="actions">${action("signin", "Continue with ChatGPT", "sign")}</div></section>
      <section><h2>What the test can access</h2>
      <p>Sign-in gives Toolbox access to eligible models. It cannot read your past chats or saved memories. This test uses a small set of notes prepared on your Mac.</p>
      <p>Personal facts and sample questions will appear for review after sign-in. A connection check alone sends no personal notes.</p></section>`;
  } else if (phase === "welcome") {
    content = `<section role="dialog" aria-label="ChatGPT plan connected"><h2>You’re using your ChatGPT plan</h2>
      <p>Eligible requests use your plan allowance and may use credits if you’ve enabled them. Check your usage settings before testing. Toolbox never buys credits or switches to API billing.</p>
      <div class="actions">${action("acknowledge", "Got it", "primary")}${usage}${disconnect}</div></section>`;
  } else if (phase === "review") {
    content = `<section><div class="split"><h2>Choose the model</h2>${usage}</div>
      <p class="tag">Using ChatGPT plan · ${esc(s.label)}</p>
      <form method="post" action="${path}run">
        <select name="model" aria-label="Model">${s.models.map(m => `<option value="${esc(m.id)}"${m.id === s.recommended ? " selected" : ""}>${esc(m.label)}</option>`).join("")}</select>
        <p class="line">One connection check sends a request for the word “READY”. The comparison adds ${count} short text requests. Your plan limits and credit settings apply.</p>
        <p class="line">Baseline questions may include personal details. Every personal question in the profile test sends all the facts below. Questions and answers are saved in a private folder on this Mac.</p><hr>${evidence}
        <label class="line"><input type="checkbox" name="share" value="yes">
        <span>I’ve reviewed the facts and questions. Send them to OpenAI for the comparison.</span></label>
        <div class="actions"><button class="primary">Run test</button><small>Leave unchecked for the connection check only.</small></div>
      </form></section>${disconnect}`;
  } else if (phase === "running" || phase === "connecting" || phase === "revoking") {
    const busy = phase === "running";
    content = `<section><h2>${busy ? "Testing responses" : phase === "connecting" ? "Checking plan permission…" : "Disconnecting…"}</h2>
      ${busy ? `<p class="tag">Using ChatGPT plan · ${esc(s.model)}</p>
      <progress value="${s.completed}" max="${s.total}"></progress>
      <div class="split"><span>${s.completed} of ${s.total} complete</span>${usage}</div>` : ""}
      ${phase !== "revoking" ? disconnect : ""}</section>`;
  } else {
    content = `<section><h2>${esc(s.title)}</h2><p>${esc(s.message)}</p>
      ${s.completed ? `<p>${s.completed} completed requests. The result file is private to this Mac.</p>` : ""}
      ${s.resultFile ? `<p class="sub">Results on this Mac<br>${esc(s.resultFile)}</p>` : ""}<p class="sub">${esc(s.revocation)}</p><p>${usage}</p></section>`;
  }
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    ${["running","connecting","revoking"].includes(phase) ? '<meta http-equiv="refresh" content="2">' : ""}
    <title>Meeting pilot · Toolbox</title><style>${style}</style></head><body><main>
    <header><svg viewBox="0 0 30 30" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round">
    <path d="M3 13v4M9 8v14M15 3v24M21 9v12M27 13v4"/></svg>
    <div><small>Toolbox · Meeting</small><h1>Interview pilot</h1></div></header>
    ${content}<footer><span>Local test · No microphone or calendar access</span><a rel="noreferrer noopener" target="_blank" href="https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites">Plan details ↗</a></footer>
    </main></body></html>`;
}
