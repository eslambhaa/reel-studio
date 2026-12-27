// Reel Studio's service. It runs on the customer's own free Cloudflare account, so replies work while their computer is
// off. The app uploads this file as it is: no packages, no build. Limits it lives within: 10 ms of processor time, 50
// outside requests and 50 database queries a run.
const VERSION = 1;
const GRAPH = "v27.0";
const HOSTS = ["graph.instagram.com", "graph.facebook.com"];
const MINUTE = 60_000, DAY = 24 * 60 * MINUTE;
const CHECK_EVERY = 5 * MINUTE;  // the clock ticks every minute; Instagram is asked only this often
const SETTLED = 3 * MINUTE;  // the webhook gets its chance first
const SENDS = 10;  // comments answered in one run: 2 requests and 3 queries each
const PAGES = 4;  // shortcut: the newest 200 comments of a reel. More in one check would need a stored place to go on from
const REELS_READ = 5;

// ---- Storage

const SCHEMA = [
  "CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)",
  "CREATE TABLE IF NOT EXISTS claims (comment_id TEXT PRIMARY KEY, state TEXT NOT NULL, at TEXT NOT NULL)",
  "CREATE TABLE IF NOT EXISTS log (id INTEGER PRIMARY KEY AUTOINCREMENT, reel TEXT NOT NULL, username TEXT NOT NULL, text TEXT NOT NULL, result TEXT NOT NULL, at TEXT NOT NULL)",
];
const prepared = new WeakMap();
async function database(env) {
  if (!prepared.has(env.DB)) {
    const work = env.DB.batch(SCHEMA.map((sql) => env.DB.prepare(sql)));
    prepared.set(env.DB, work);
    work.catch(() => prepared.delete(env.DB));  // tried again next time, not remembered
  }
  await prepared.get(env.DB);
  return env.DB;
}

async function settings(env, ...keys) {
  const db = await database(env);
  const { results } = await db.prepare(`SELECT key, value FROM settings WHERE key IN (${keys.map(() => "?")})`).bind(...keys).all();
  const found = Object.fromEntries(results.map((r) => [r.key, JSON.parse(r.value)]));
  return keys.map((k) => found[k] ?? null);
}
async function setSetting(env, key, value) {
  await (await database(env)).prepare("INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)").bind(key, JSON.stringify(value)).run();
}
const logged = (db, reel, username, text, result) =>
  db.prepare("INSERT INTO log (reel, username, text, result, at) VALUES (?, ?, ?, ?, ?)")
    .bind(reel, String(username).slice(0, 100), String(text).slice(0, 500), result, new Date().toISOString());

// ---- Keys

const utf8 = (s) => new TextEncoder().encode(s);
const base64 = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes)));
const unbase64 = (s) => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const unhex = (s) => Uint8Array.from(s.match(/../g), (h) => parseInt(h, 16));

async function sameSecret(given, expected) {
  if (!given || !expected) return false;
  const [a, b] = await Promise.all([given, expected].map(async (s) => new Uint8Array(await crypto.subtle.digest("SHA-256", utf8(s)))));
  return a.reduce((difference, byte, i) => difference | (byte ^ b[i]), 0) === 0;
}

const lock = (env, use) => crypto.subtle.importKey("raw", unhex(env.TOKEN_KEY), "AES-GCM", false, [use]);

/// The account and its token, readable only with a key that is not in the database.
async function connection(env, stored) {
  const [sealed] = stored ? [stored] : await settings(env, "connection");
  if (!sealed) return null;
  try {
    const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: unbase64(sealed.iv) }, await lock(env, "decrypt"), unbase64(sealed.data));
    return JSON.parse(new TextDecoder().decode(plain));
  } catch { return null; }  // sealed with another key: the same as not connected
}
async function saveConnection(env, value) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const data = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await lock(env, "encrypt"), utf8(JSON.stringify(value)));
  await setSetting(env, "connection", { iv: base64(iv), data: base64(data) });
}

async function validSignature(raw, header, secret) {
  const hex = /^sha256=([0-9a-f]{64})$/.exec(header || "")?.[1];
  if (!hex || !secret) return false;
  const key = await crypto.subtle.importKey("raw", utf8(secret), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  return crypto.subtle.verify("HMAC", key, unhex(hex), raw);
}

// ---- Instagram

/// `code` is Meta's reason. None means the answer never came, so what was sent may have arrived.
class GraphError extends Error {
  constructor(status, code) { super(`Instagram ${status || "did not answer"}${code ? ` (${code})` : ""}`); Object.assign(this, { status, code }); }
  get expired() { return this.code === 190; }
  /// Turned away before anything was done: safe to try again.
  get notSent() { return this.expired || [4, 17, 32, 613].includes(this.code) || (this.code >= 80000 && this.code < 80100); }
}

async function graph(account, method, path, { query = {}, body, versioned = true, auth = true } = {}) {
  const url = new URL(`https://${account.host}/${versioned ? `${GRAPH}/` : ""}${path}`);
  for (const [k, v] of Object.entries(query)) url.searchParams.set(k, v);
  let res, data;
  try {
    res = await fetch(url, {
      method, signal: AbortSignal.timeout(20_000), body: body && JSON.stringify(body),
      headers: { ...(auth ? { Authorization: `Bearer ${account.token}` } : {}), ...(body ? { "Content-Type": "application/json" } : {}) },
    });
    data = await res.json();
  } catch { throw new GraphError(res?.status); }  // the original error can hold the address, and an address can hold a token
  if (!res.ok || data?.error) throw new GraphError(res.status, data?.error?.code);
  return data;
}

const button = (text, one) => ({ attachment: { type: "template", payload: { template_type: "button", text, buttons: [one] } } });
const ask = (text, title, reel) => button(text, { type: "postback", title, payload: `R:${reel.id}` });
const fileMessage = (texts, reel) => button(texts.final, { type: "web_url", title: texts.finalButton, url: reel.link });
const say = (account, recipient, message) => graph(account, "POST", `${account.userId}/messages`, { body: { recipient, message } });

/// Whole words, in any case. Without vowel marks, and with the letters people mix up made one: «اضاءه» is «إضاءة».
const plain = (s) => String(s || "").normalize("NFKC").replace(/[\u064B-\u065F\u0670\u0640]/g, "")
  .replace(/[أإآٱ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي").trim().toLocaleLowerCase("ar");
export function matches(keyword, text) {
  const word = plain(keyword).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return !!word && new RegExp(`(?<![\\p{L}\\p{N}_])(?:ال)?${word}(?![\\p{L}\\p{N}_])`, "u").test(plain(text));
}

// ---- Replies

/// What happened, or null when there is nothing to answer.
async function answer(env, account, rules, comment, mediaId) {
  const id = String(comment.id || "");
  if (!id || id.length > 256 || !comment.from?.id) return null;
  // Our own public reply comes back as a comment. Answering it would never end.
  if (String(comment.from.id) === account.userId || comment.from.username === account.username) return null;
  const reel = rules.reels.find((r) => r.on && r.mediaIds.includes(mediaId) && matches(r.keyword, comment.text)
    && !(comment.timestamp && new Date(comment.timestamp) < new Date(r.since)));
  if (!reel) return null;

  const db = await database(env);
  const claim = await db.prepare("INSERT OR IGNORE INTO claims (comment_id, state, at) VALUES (?, 'sending', ?)").bind(id, new Date().toISOString()).run();
  if (claim.meta.changes !== 1) return null;
  const { texts } = rules;
  let result = "sent";
  try {
    const sent = await say(account, { comment_id: id }, ask(texts.opening, texts.openingButton, reel));
    if (!sent.message_id) throw new GraphError(200);
  } catch (error) {
    if (error.notSent) {
      await db.prepare("DELETE FROM claims WHERE comment_id = ?").bind(id).run();
      throw error;
    }
    result = "failed";  // it may have arrived, so it is never sent again
  }
  if (result === "sent" && texts.publicReplies.length) {
    const message = texts.publicReplies[Math.floor(Math.random() * texts.publicReplies.length)];
    await graph(account, "POST", `${encodeURIComponent(id)}/replies`, { body: { message } }).catch(() => {});  // the message is what counts
  }
  await db.batch([
    db.prepare("UPDATE claims SET state = ? WHERE comment_id = ?").bind(result, id),
    logged(db, reel.id, comment.from.username || "", comment.text || "", result),
  ]);
  return result;
}

/// Someone pressed the button in our message.
async function deliver(env, account, rules, event) {
  const userId = String(event.sender?.id || "");
  const id = /^R:([0-9A-Fa-f-]{36})$/.exec(String(event.postback?.payload || ""))?.[1];
  const reel = id && rules.reels.find((r) => r.id === id);
  if (!reel || !/^\d{1,40}$/.test(userId)) return null;
  let follows = !reel.followersOnly, username = "";
  if (reel.followersOnly) {
    try {
      const person = await graph(account, "GET", userId, { query: { fields: "username,is_user_follow_business" } });
      [follows, username] = [person.is_user_follow_business === true, person.username || ""];
    } catch { /* counted as not following: asked again, and the link stays safe */ }
  }
  let result = follows ? "file_sent" : "asked_to_follow";
  try {
    await say(account, { id: userId }, follows ? fileMessage(rules.texts, reel) : ask(rules.texts.gate, rules.texts.gateButton, reel));
  } catch { result = "failed"; }
  await logged(await database(env), reel.id, username, "", result).run();
  return result;
}

async function webhook(env, body, account, rules) {
  let left = SENDS;  // the sweep finds the rest
  for (const entry of body?.entry || []) {
    for (const { field, value } of entry.changes || []) {
      if (field !== "comments" || !value || left <= 0) continue;
      if (await answer(env, account, rules, { ...value, id: value.id || value.comment_id }, String(value.media?.id || ""))) left--;
    }
    for (const event of entry.messaging || []) {
      if (event.postback && left > 0 && await deliver(env, account, rules, event)) left--;
    }
  }
}

/// Meta does not always tell us about a comment, so this looks for the ones nobody answered.
export async function sweep(env, now = new Date()) {
  const [sealed, rules, saved] = await settings(env, "connection", "rules", "check");
  let account = await connection(env, sealed);
  if (!account || !sealed) return [];
  const state = saved || { tried: null, lastCheck: null, problem: null, more: false, rules: null, counts: {} };
  // A few seconds early is on time: the clock does not tick exactly.
  if (!state.more && state.tried && now - new Date(state.tried) < CHECK_EVERY - 10_000) return [];
  [state.tried, state.more] = [now.toISOString(), false];
  if (state.rules !== (rules?.at ?? null)) [state.rules, state.counts] = [rules?.at ?? null, {}];
  const results = [];
  try {
    account = await renewed(env, account, now);
    const { data: media = [] } = await graph(account, "GET", `${account.userId}/media`, { query: { fields: "id,comments_count", limit: "50" } });
    const wanted = new Set((rules?.reels || []).filter((r) => r.on).flatMap((r) => r.mediaIds));
    const changed = media.filter((m) => wanted.has(String(m.id)) && state.counts[m.id] !== m.comments_count);
    state.more = changed.length > REELS_READ;
    for (const m of changed.slice(0, REELS_READ)) {
      if (await sweepReel(env, account, rules, String(m.id), now, results)) state.counts[m.id] = m.comments_count;
      if (results.length >= SENDS) { state.more = true; break; }
    }
    [state.lastCheck, state.problem] = [now.toISOString(), null];
  } catch (error) {
    if (!(error instanceof GraphError)) throw error;
    state.problem = error.expired ? "expired" : "unreachable";
  }
  await setSetting(env, "check", state);
  return results;
}

/// true: every comment on this reel is dealt with.
async function sweepReel(env, account, rules, mediaId, now, results) {
  let done = true, after = "";
  for (let page = 0; page < PAGES; page++) {
    const { data = [], paging } = await graph(account, "GET", `${mediaId}/comments`,
      { query: { fields: "id,text,timestamp,from{id,username}", limit: "50", ...(after ? { after } : {}) } });
    const recent = data.filter((c) => now - new Date(c.timestamp) < DAY);
    const { results: known } = await (await database(env))
      .prepare("SELECT comment_id FROM claims WHERE comment_id IN (SELECT value FROM json_each(?))").bind(JSON.stringify(recent.map((c) => String(c.id)))).all();
    const seen = new Set(known.map((r) => r.comment_id));
    for (const c of recent) {
      if (seen.has(String(c.id))) continue;
      if (now - new Date(c.timestamp) < SETTLED) { done = false; continue; }
      if (results.length >= SENDS) return false;
      const result = await answer(env, account, rules, c, mediaId);
      if (result) results.push(result);
    }
    after = paging?.next && paging.cursors?.after;
    if (!after || recent.length < data.length) break;  // the rest are older than a day
  }
  return done;
}

/// Long-lived tokens last about 60 days, so a weekly renewal leaves many chances. When it fails the old one goes on.
async function renewed(env, account, now) {
  const age = (at) => now - new Date(at);
  if (age(account.renewedAt) < 7 * DAY || (account.triedAt && age(account.triedAt) < DAY)) return account;
  const next = { ...account, triedAt: now.toISOString() };
  try {
    const { access_token: token } = account.host === HOSTS[0]
      ? await graph(account, "GET", "refresh_access_token", { versioned: false, auth: false, query: { grant_type: "ig_refresh_token", access_token: account.token } })
      : await graph(account, "GET", "oauth/access_token", { auth: false, query: { grant_type: "fb_exchange_token", client_id: account.appId, client_secret: account.appSecret, fb_exchange_token: account.token } });
    if (token) Object.assign(next, { token, renewedAt: now.toISOString() });
  } catch { /* tomorrow again */ }
  await saveConnection(env, next);
  return next;
}

// ---- What the app asks for

const text = (s, longest) => typeof s === "string" && s.trim().length > 0 && [...s].length <= longest;
const LIMITS = { opening: 640, openingButton: 20, gate: 640, gateButton: 20, final: 640, finalButton: 20 };
const goodTexts = (t) => !!t && Object.entries(LIMITS).every(([k, longest]) => text(t[k], longest))
  && Array.isArray(t.publicReplies) && t.publicReplies.length <= 5 && t.publicReplies.every((s) => text(s, 300));

function goodLink(value) {
  if (typeof value !== "string" || value.length > 1000) return false;
  try {
    const url = new URL(value);
    return url.protocol === "https:" && !url.username && !url.password;
  } catch { return false; }
}
const goodReel = (r) => !!r && /^[0-9A-Fa-f-]{36}$/.test(r.id) && typeof r.on === "boolean" && typeof r.followersOnly === "boolean"
  && text(r.keyword, 50) && goodLink(r.link) && !Number.isNaN(Date.parse(r.since))
  && Array.isArray(r.mediaIds) && r.mediaIds.length <= 10 && r.mediaIds.every((m) => /^\d{1,40}$/.test(m));

const json = (data, status = 200) => Response.json(data, { status, headers: { "Cache-Control": "no-store" } });
const refuse = (error, more = {}) => json({ ok: false, error, ...more }, 400);

const routes = {
  async "PUT /rules"(env, body) {
    if (!goodTexts(body?.texts)) return refuse("texts");
    if (!Array.isArray(body.reels) || body.reels.length > 500) return refuse("reels");
    const bad = body.reels.find((r) => !goodReel(r));
    if (bad !== undefined) return refuse("reel", { reel: typeof bad?.id === "string" ? bad.id.slice(0, 36) : null });
    const { texts, reels } = body;
    await setSetting(env, "rules", { at: crypto.randomUUID(), texts, reels });
    return json({ ok: true, reels: reels.length });
  },
  async "PUT /connection"(env, body) {
    const { host, userId, token, appSecret, appId = "" } = body || {};
    const own = host === HOSTS[0];  // an Instagram token knows its own account
    if (!HOSTS.includes(host) || !(own || /^\d{1,40}$/.test(userId)) || !text(token, 2000) || !text(appSecret, 200) || !/^\d{0,40}$/.test(appId)) return refuse("incomplete");
    const at = new Date().toISOString();
    const account = { host, userId, token, appSecret, appId, connectedAt: at, renewedAt: at };
    try {
      const found = await graph(account, "GET", own ? "me" : userId, { query: { fields: own ? "user_id,username" : "username" } });
      if (own) account.userId = String(found.user_id || "");
      account.username = found.username || "";
      if (!/^\d{1,40}$/.test(account.userId)) return refuse("refused");
    } catch (error) { return refuse(error.expired ? "expired" : error.code ? "refused" : "unreachable"); }
    // The sweep covers for the webhook, so a refusal here does not stop the connection.
    const live = await graph(account, "POST", `${account.userId}/subscribed_apps`, { query: { subscribed_fields: "comments,messages,messaging_postbacks" } })
      .then((r) => r.success === true, () => false);
    await saveConnection(env, account);
    await (await database(env)).prepare("DELETE FROM settings WHERE key = 'check'").run();
    return json({ ok: true, username: account.username, live });
  },
  async "DELETE /connection"(env) {
    await (await database(env)).prepare("DELETE FROM settings WHERE key IN ('connection', 'check')").run();
    return json({ ok: true });
  },
  async "GET /status"(env) {
    const [sealed, rules, check] = await settings(env, "connection", "rules", "check");
    const account = sealed && await connection(env, sealed);
    const last = await (await database(env)).prepare("SELECT at FROM log WHERE result = 'file_sent' ORDER BY id DESC LIMIT 1").first("at");
    return json({
      ok: true, version: VERSION, connected: !!account, username: account?.username ?? null, connectedAt: account?.connectedAt ?? null, lastCheck: check?.lastCheck ?? null,
      lastReply: last, problem: check?.problem ?? null, reels: rules?.reels.length ?? 0,
    });
  },
  async "GET /log"(env, _body, url) {
    const after = Math.max(0, Math.trunc(Number(url.searchParams.get("after"))) || 0);
    const { results } = await (await database(env)).prepare("SELECT id, reel, username, text, result, at FROM log WHERE id > ? ORDER BY id LIMIT 200").bind(after).all();
    return json({ ok: true, rows: results });
  },
  async "GET /media"(env) {
    const account = await connection(env);
    if (!account) return refuse("not connected");
    try {
      const { data = [] } = await graph(account, "GET", `${account.userId}/media`, { query: { fields: "id,caption,permalink,timestamp", limit: "50" } });
      return json({ ok: true, media: data.map((m) => ({ id: String(m.id), caption: m.caption || "", permalink: m.permalink || "", at: new Date(m.timestamp).toISOString() })) });
    } catch (error) { return refuse(error.expired ? "expired" : "unreachable"); }
  },
};

const PRIVACY = `<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>سياسة الخصوصية</title>
<h1>سياسة الخصوصية</h1>
<p>الخدمة دي بيشغلها صاحب حساب إنستجرام اللي علّقت عنده، عشان ترد على التعليقات وتبعت الملف المطلوب.</p>
<p>بنحفظ اسم المستخدم ونص التعليق ونتيجة الرد، عشان مانبعتش نفس الرسالة مرتين. مش بنبيع البيانات أو نشاركها مع حد.</p>
<p>لحذف بياناتك، ابعت كلمة «حذف بياناتي» في رسالة خاصة لنفس الحساب.</p></html>`;

const nothing = (status) => new Response(null, { status });

async function receive(req, env, ctx, url) {
  if (req.method === "GET") {
    const ok = url.searchParams.get("hub.mode") === "subscribe" && await sameSecret(url.searchParams.get("hub.verify_token"), env.VERIFY_TOKEN);
    return ok ? new Response(url.searchParams.get("hub.challenge") || "", { headers: { "Content-Type": "text/plain" } }) : nothing(403);
  }
  if (req.method !== "POST") return nothing(405);
  if (Number(req.headers.get("content-length")) > 256 * 1024) return nothing(413);
  const raw = await req.arrayBuffer();
  if (raw.byteLength > 256 * 1024) return nothing(413);
  const [sealed, rules] = await settings(env, "connection", "rules");
  const account = sealed && await connection(env, sealed);
  if (!account || !(await validSignature(raw, req.headers.get("x-hub-signature-256"), account.appSecret))) return nothing(403);
  let body;
  try { body = JSON.parse(new TextDecoder().decode(raw)); } catch { return nothing(400); }
  // Meta sends a slow one again, so it is answered first and worked on after.
  if (rules) ctx.waitUntil(webhook(env, body, account, rules).catch((error) => console.log(`webhook: ${error.message}`)));
  return new Response("ok");
}

export default {
  async scheduled(_event, env, ctx) {
    ctx.waitUntil(sweep(env).catch((error) => console.log(`check: ${error.message}`)));
  },
  async fetch(req, env, ctx) {
    const url = new URL(req.url);
    if (url.pathname === "/webhook") return receive(req, env, ctx, url);
    if (req.method === "GET" && url.pathname === "/privacy") return new Response(PRIVACY, { headers: { "Content-Type": "text/html; charset=utf-8" } });
    const route = routes[`${req.method} ${url.pathname}`];
    if (!route) return nothing(404);
    if (!(await sameSecret(req.headers.get("x-sync-key"), env.SYNC_KEY))) return nothing(403);
    return route(env, req.method === "PUT" ? await req.json().catch(() => null) : null, url);
  },
};
