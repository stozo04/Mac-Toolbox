import { performance } from "node:perf_hooks";
import { Problem, refusal } from "./oauth.mjs";

function parse(data) {
  try { return JSON.parse(data); }
  catch { throw new Problem("The response was not valid JSON."); }
}

// A successful HTTP status and a content type alone prove neither SSE framing nor completion.
function completedText(response) {
  if (response?.error) throw refusal(response.error.code);
  if (response?.status !== "completed" || response.incomplete_details || !Array.isArray(response.output)) {
    throw new Problem("The response did not contain a completed message.");
  }
  const messages = response.output.filter(item => item?.type === "message");
  if (messages.length !== 1 || messages[0].role !== "assistant" ||
      messages[0].status && messages[0].status !== "completed" ||
      !Array.isArray(messages[0].content) ||
      messages[0].content.some(c => c?.type !== "output_text" || typeof c.text !== "string")) {
    throw new Problem("Unexpected response message.");
  }
  const text = messages[0].content.map(c => c.text).join("");
  if (!text.trim() || text.length > 3000) throw new Problem("Unexpected response length.");
  return text;
}

function marks(text, events) {
  // Compute offsets on final text, so a chunk ending in 'Next.' cannot finish a sentence in 'Next.js'.
  const prefix = text.match(/^\s*(?:F\d+|IDEA)\s*\|\s*/)?.[0];
  const say = prefix ? text.slice(prefix.length) : "";
  const at = match => match ? events.find(e => e.end >= prefix.length + match.index + match[0].length)?.ms ?? null : null;
  return {
    firstMS: events.find(e => text.slice(0, e.end).trim())?.ms ?? null,
    sixWordsMS: at(say.match(/^(?:\S+\s+){5}\S+(?:\s|[.!?]$)/u)),
    sentenceMS: at(say.match(/\S[.?!](?=\s|$)/u)),
  };
}

// Observe text at read time. Coalesced deltas in a single chunk are not independent latency samples.
export async function readStream(response, start, now = () => performance.now()) {
  const stream = response.body?.pipeThrough(new TextDecoderStream("utf-8", { fatal: true }));
  if (!stream) throw new Problem("Empty response body.");
  const rawType = response.headers.get("content-type")?.split(";")[0].trim().toLowerCase();
  const media = ["text/event-stream", "application/json", "text/plain", "application/octet-stream"].includes(rawType)
    ? rawType : rawType ? "other" : "unspecified";
  let buffer = "", text = "", format, reads = 0, last = 0;
  const events = [];
  const finish = (reply, totalMS) => {
    if (!text && reply?.output) text = completedText(reply);
    if (!text.trim() || reply?.error || reply?.incomplete_details || reply?.status !== "completed") {
      throw new Problem("Empty or incomplete response.");
    }
    if (reply.output?.some(i => i?.type === "message") && completedText(reply) !== text) {
      throw new Problem("Response text changed before completion.");
    }
    const delivery = events.length ? "events" : "buffered";
    return {
      text: text.trim(), ...marks(text, events), totalMS,
      transport: { media, delivery, deltas: events.length, textReads: new Set(events.map(e => e.read)).size },
    };
  };
  for await (const bytes of stream) {
    last = Math.round(now() - start);
    reads += 1;
    buffer += bytes;
    if (buffer.length > 1024 * 1024) throw new Problem("Oversize event.");
    if (!format && buffer.trimStart()) {
      const head = buffer.trimStart()[0];
      if (head === "<") throw new Problem("The endpoint returned a web page instead of a response.");
      format = head === "{" ? "json" : "sse";
    }
    if (format !== "sse") continue;
    let sep;
    while ((sep = /\r?\n\r?\n/.exec(buffer))) {
      const data = buffer.slice(0, sep.index).split(/\r?\n/).filter(l => l.startsWith("data:"))
        .map(l => l.slice(5).trimStart()).join("\n");
      buffer = buffer.slice(sep.index + sep[0].length);
      if (!data) continue;
      if (data === "[DONE]") throw new Problem("Stream stopped without a completed response.");
      const event = parse(data);
      if (event?.type === "response.output_text.delta" && typeof event.delta === "string") {
        text += event.delta;
        if (text.length > 3000 || events.length >= 4000) throw new Problem("Unexpectedly long reply.");
        if (event.delta) events.push({ end: text.length, ms: last, read: reads });
      } else if (event?.type === "response.completed") {
        return finish(event.response, last);
      } else if (["error", "response.failed", "response.incomplete"].includes(event?.type)) {
        throw refusal(event.response?.error?.code ?? event.error?.code ?? event.code);
      }
    }
  }
  if (format === "json" && media !== "text/event-stream") {
    const value = parse(buffer);
    if (value?.error) throw refusal(value.error.code);
    if (value?.object !== "response") throw new Problem("Unexpected JSON response type.");
    return finish(value, last);
  }
  throw new Problem("Stream interrupted before completion.");
}
