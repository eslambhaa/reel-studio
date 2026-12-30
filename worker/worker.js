// Reel Studio's service. It runs on the customer's own free Cloudflare account, so replies work while their computer is
// off. The app uploads this file as it is: no packages, no build. Limits it lives within: 10 ms of processor time and
// 50 outside requests a run.
const VERSION = 22;
const GRAPH = "v27.0";
const HOSTS = ["graph.instagram.com", "graph.facebook.com"];
const MINUTE = 60_000, HOUR = 60 * MINUTE, DAY = 24 * HOUR;
const CHECK_EVERY = 5 * MINUTE;  // the clock ticks every minute; Instagram is asked only this often
const SETTLED = 3 * MINUTE;  // the webhook gets its chance first
const LOOKS = [5 * MINUTE, 30 * MINUTE, 2 * HOUR, 8 * HOUR, 23 * HOUR, 46 * HOUR];  // after a message with a button: was it pressed, and nobody told us?
const SENDS = 10;  // comments answered in one run, 2 requests each
const RETRIES = 4;  // comments tried again in one run
const PAGES = 4;  // of 50 comments, for one reel in one run. The next run goes on from there
const REELS_READ = 5;
const KEEP = 90 * DAY;  // what people wrote, and what they were sent
const POSTS = 3;  // moved on in one run
const LEAD = 30 * MINUTE;  // Instagram takes minutes to get a video ready, and throws away what is a day old
const LATEST = 120 * MINUTE;  // later than this a post is missed: the user decides again
const MEASURE_EVERY = 6 * HOUR;
const MEASURED = 20;  // posts measured in one run, one or two requests each: it may share the run with posts going out
const LOST = 5 * MINUTE;  // after this, a run that went quiet is not coming back
const LOGIN = 15 * MINUTE;  // to say yes on Meta's page and come back
const SLOW = 10 * MINUTE;  // for Facebook to fetch a video, before it is asked from the beginning

// ---- Storage

const SCHEMA = [
  "CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL)",
  "CREATE TABLE IF NOT EXISTS claims (comment_id TEXT PRIMARY KEY, state TEXT NOT NULL, at TEXT NOT NULL, about TEXT)",
  "CREATE INDEX IF NOT EXISTS claims_at ON claims (at)",
  "CREATE TABLE IF NOT EXISTS log (id INTEGER PRIMARY KEY AUTOINCREMENT, reel TEXT NOT NULL, username TEXT NOT NULL, text TEXT NOT NULL, result TEXT NOT NULL, at TEXT NOT NULL)",
  "CREATE INDEX IF NOT EXISTS log_at ON log (at)",
  "CREATE TABLE IF NOT EXISTS posts (id TEXT PRIMARY KEY, reel TEXT NOT NULL, platform TEXT NOT NULL, attempt INTEGER NOT NULL, due INTEGER NOT NULL, state TEXT NOT NULL, touched TEXT NOT NULL, caption TEXT NOT NULL DEFAULT '', video TEXT, cover TEXT, tries INTEGER NOT NULL DEFAULT 0, container TEXT, external_id TEXT, url TEXT, error TEXT, published_at TEXT, looked INTEGER NOT NULL DEFAULT 0, account TEXT, images TEXT, first_comment TEXT, commenting TEXT)",
  "CREATE TABLE IF NOT EXISTS media (id TEXT PRIMARY KEY, platform TEXT NOT NULL, caption TEXT NOT NULL, permalink TEXT NOT NULL, at TEXT NOT NULL)",
  "CREATE TABLE IF NOT EXISTS numbers (day TEXT NOT NULL, media TEXT NOT NULL, views INTEGER, reach INTEGER, saves INTEGER, shares INTEGER, likes INTEGER, comments INTEGER, PRIMARY KEY (day, media))",
  "CREATE TABLE IF NOT EXISTS days (day TEXT PRIMARY KEY, followers INTEGER)",
  "CREATE TABLE IF NOT EXISTS page_days (day TEXT PRIMARY KEY, followers INTEGER)",
  "CREATE TABLE IF NOT EXISTS past_days (platform TEXT NOT NULL, day TEXT NOT NULL, views INTEGER, followers INTEGER, PRIMARY KEY (platform, day))",
];
const prepared = new WeakMap();
async function database(env) {
  if (!prepared.has(env.DB)) {
    const work = env.DB.batch(SCHEMA.map((sql) => env.DB.prepare(sql))).then(async () => {
      // What came after the first version: the table of an older service is still there.
      for (const column of ["account", "images", "first_comment", "commenting"]) {
        try { await env.DB.prepare(`ALTER TABLE posts ADD COLUMN ${column} TEXT`).run(); } catch (error) { if (!/duplicate column/i.test(error.message)) throw error; }
      }
    });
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
const logged = (db, reel, username, text, result, now = new Date()) =>
  db.prepare("INSERT INTO log (reel, username, text, result, at) VALUES (?, ?, ?, ?, ?)")
    .bind(reel, String(username).slice(0, 100), String(text).slice(0, 500), result, now.toISOString());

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

/// An account and its token, readable only with a key that is not in the database.
async function unseal(env, sealed) {
  if (!sealed) return null;
  try {
    const plain = await crypto.subtle.decrypt({ name: "AES-GCM", iv: unbase64(sealed.iv) }, await lock(env, "decrypt"), unbase64(sealed.data));
    return JSON.parse(new TextDecoder().decode(plain));
  } catch { return null; }  // sealed with another key: the same as not connected
}
/// `was`: only while this is still what is stored. The user may have disconnected meanwhile.
async function saveSealed(env, name, value, was) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const data = await crypto.subtle.encrypt({ name: "AES-GCM", iv }, await lock(env, "encrypt"), utf8(JSON.stringify(value)));
  const sealed = { iv: base64(iv), data: base64(data) };
  if (!was) return setSetting(env, name, sealed);
  await (await database(env)).prepare("UPDATE settings SET value = ? WHERE key = ? AND value = ?").bind(JSON.stringify(sealed), name, JSON.stringify(was)).run();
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
  constructor(status, code, subcode) { super(`Instagram ${status || "did not answer"}${code ? ` (${code})` : ""}`); Object.assign(this, { status, code, subcode }); }
  get expired() { return this.code === 190; }
  /// Turned away before anything was done: safe to try again.
  get notSent() { return this.expired || [4, 17, 32, 613].includes(this.code) || (this.code >= 80000 && this.code < 80100); }
  /// The app lacks a permission, or Meta has not approved it yet. The user can put that right.
  /// Meta's own bad minutes. They pass.
  get temporary() { return [-1, 1, 2].includes(this.code) || (this.notSent && !this.expired); }
  /// 10904: the page itself has its messages turned off.
  get forbidden() { return [3, 10, 10904].includes(this.code) || (this.code >= 200 && this.code < 300); }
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
  if (!res.ok || data?.error) throw new GraphError(res.status, data?.error?.code, data?.error?.error_subcode);
  return data;
}

const button = (text, ...buttons) => ({ attachment: { type: "template", payload: { template_type: "button", text, buttons } } });
const ask = (text, title, reel, kind = "R") => button(text, { type: "postback", title, payload: `${kind}:${reel.id}` });
const link = (title, url) => ({ type: "web_url", title, url });
const fileMessage = (texts, reel) => button(texts.final, link(texts.finalButton, reel.link), ...(texts.extraButtons || []).map((b) => link(b.title, b.link)));
async function say(env, account, recipient, message) {
  try { return await graph(account, "POST", `${account.userId}/messages`, { body: { recipient, message } }); } catch (error) {
    console.log(`message: ${account.isPage ? "facebook" : "instagram"} ${error.status ?? "-"} ${error.code ?? "-"}/${error.subcode ?? "-"}`);
    // Numbers only, the last time only: Meta's own words can name the person.
    await setSetting(env, "lastFailure", { at: new Date().toISOString(), platform: account.isPage ? "facebook" : "instagram",
      status: error.status ?? null, code: error.code ?? null, subcode: error.subcode ?? null, comment: recipient.comment_id ?? null }).catch(() => {});
    throw error;
  }
}

/// Whole words, in any case. Without vowel marks, and with the letters people mix up made one: «اضاءه» is «إضاءة».
const plain = (s) => String(s || "").normalize("NFKC").replace(/[\u064B-\u065F\u0670\u0640]/g, "")
  .replace(/[أإآٱ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي").trim().toLocaleLowerCase("ar");
export function matches(keyword, text) {
  const word = plain(keyword).replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  return !!word && new RegExp(`(?<![\\p{L}\\p{N}_])(?:ال)?${word}(?![\\p{L}\\p{N}_])`, "u").test(plain(text));
}

/// The word as people mistype it: letters written twice, one that is wrong, missing or in the other's place, and what is
/// stuck to its front. The first letter has to be right, and a word with a number in it is never guessed. The app shows
/// the same (WordMatch.swift), and shared/cases/words.json holds both to it.
/// EVERYDAY: what people write anyway, one letter away from the words reels ask for. As `once` leaves them.
const EVERYDAY = new Set("خلاص خاص خاصه كويس بديل ليك موقف متوقع توقع وقع hot most stuck sen sent end clause".split(" "));
export function resembles(keyword, text) {
  text = String(text || "").slice(0, 500);
  if (matches(keyword, text)) return true;
  if (/[^\p{L}\p{N}_\s]/u.test(plain(keyword))) return false;  // c++ is not c
  const parts = (s) => plain(s).match(/[\p{L}\p{N}_]+/gu) || [], once = (s) => s.replace(/(\p{L})\1+/gu, "$1");
  const wanted = parts(keyword), found = parts(text), word = once(wanted.join(""));
  if (!word) return false;
  const room = /\p{N}/u.test(word) || word.length < 4 ? 0 : word.length < 8 ? 1 : 2;
  for (let n = Math.max(1, wanted.length - 1); n <= wanted.length + 1; n++) {
    for (let i = 0; i + n <= found.length; i++) {
      const whole = once(found.slice(i, i + n).join(""));
      // One letter stuck to the front, and a mistake too, is another word: «بديل» is not «دليل».
      const forms = [[whole, room], [whole.replace(/^(?:[وفبلك]?ال|لل)/u, ""), room], [whole.replace(/^[وفبلك]/u, ""), 0]];
      if (forms.some(([w, room]) => w[0] === word[0] && !EVERYDAY.has(w) && isNear(word, w, room))) return true;
    }
  }
  return false;
}
function isNear(a, b, room) {
  if (Math.abs(a.length - b.length) > room) return false;
  let [before, last] = [[], Array.from({ length: b.length + 1 }, (_, j) => j)];
  for (let i = 1; i <= a.length; i++) {
    const row = [i];
    for (let j = 1; j <= b.length; j++) {
      row[j] = Math.min(last[j] + 1, row[j - 1] + 1, last[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
      if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) row[j] = Math.min(row[j], before[j - 2] + 1);
    }
    [before, last] = [last, row];
  }
  return last[b.length] <= room;
}

/// The Facebook page, in the shape of an Instagram account: what answers there answers here too.
const page = (account) => ({ ...account, host: HOSTS[1], userId: account.pageId, isPage: true });
/// Facebook has more than one way to write a comment's number, and the end of it is the same in all of them.
const claimOf = (account, id) => (account.isPage ? `p:${id.split("_").pop()}` : id);
/// Facebook calls an answer under a comment a comment.
const under = (account, id, message) => graph(account, "POST", `${encodeURIComponent(id)}/${account.isPage ? "comments" : "replies"}`, { body: { message } });

// ---- Replies

/// How long a comment that was turned away waits, and what the next no makes of it.
const WAITS = { refused: HOUR, again1: 10 * MINUTE, again2: HOUR, again3: 3 * HOUR, again4: 8 * HOUR };
const AGAIN = { new: "again1", refused: "again1", again1: "again2", again2: "again3", again3: "again4" };
const NEVER = 2534025, REPLIED = 10900;  // Meta: this comment cannot have a message, or it has one already
/// Under the comment of someone whose message Meta keeps turning away. In the messages the word works too.
const elsewhere = (word) => `معلش، الرسالة ما وصلتش. ابعتلنا كلمة ${word} في رسالة، والملف هيوصلك على طول.`;
const isDue = (claim, now) => !!WAITS[claim.state] && claim.at < new Date(+now - WAITS[claim.state]).toISOString();
const isWaiting = (state) => /^again/.test(state || "");  // `retry` has it: nobody has to find the comment again

/// What happened, or null when there is nothing to answer.
async function answer(env, account, rules, comment, mediaId, now = new Date()) {
  const id = String(comment.id || "");
  const username = comment.from?.username || comment.username || "";
  if (!id || id.length > 256 || !(comment.from?.id || username || comment.isNameless)) return null;
  // Our own public reply comes back as a comment. Answering it would never end.
  if (String(comment.from?.id) === account.userId || username === account.username) return null;
  // An answer to somebody else is not a comment for us, unless it has the word.
  const isFor = (r) => r.mediaIds.includes(mediaId) && (matches(r.keyword, comment.text)
    // Not in an answer to somebody else, and only when we know who it is: there is one message for each person.
    || (!comment.parent_id && !comment.isNameless && (r.any || (r.like && resembles(r.keyword, comment.text)))));
  const reel = rules.reels.find((r) => r.on && isFor(r) && !(comment.timestamp && new Date(comment.timestamp) < new Date(r.since)));
  if (!reel) return comment.isNameless || rules.reels.some(isFor) ? null : thank(env, account, rules, comment, mediaId, username, now);

  const db = await database(env), at = now.toISOString(), key = claimOf(account, id);
  const about = JSON.stringify({ reel: reel.id, username, text: String(comment.text || "").slice(0, 5000), media: mediaId, from: comment.from?.id, parent: comment.parent_id, isNameless: comment.isNameless, written: comment.timestamp, id });
  let claim = await db.prepare("INSERT OR IGNORE INTO claims (comment_id, state, at, about) VALUES (?, 'sending', ?, ?)").bind(key, at, about).run(), before;
  if (claim.meta.changes !== 1) {
    before = await db.prepare("SELECT state, at FROM claims WHERE comment_id = ?").bind(key).first();
    if (!isDue(before, now)) return null;
    // They wrote the word in a message meanwhile, as the line under their comment says.
    if (isWaiting(before.state) && username && await db.prepare("SELECT 1 AS yes FROM log WHERE at > ? AND username = ? AND result IN ('file_sent', 'asked_to_follow') AND reel IN (SELECT value FROM json_each(?)) LIMIT 1")
      .bind(new Date(+now - DAY).toISOString(), username, JSON.stringify(rules.reels.filter((r) => r.link === reel.link).map((r) => r.id))).first("yes")) {
      await db.prepare("UPDATE claims SET state = 'answered', about = NULL WHERE comment_id = ?").bind(key).run();
      return null;
    }
    claim = await db.prepare("UPDATE claims SET state = 'sending', at = ?, about = ? WHERE comment_id = ? AND state = ? AND at = ?").bind(at, about, key, before.state, before.at).run();
  }
  if (claim.meta.changes !== 1) return null;
  // Whoever writes three comments under such a reel gets one message.
  const person = (reel.any || reel.like) && !comment.isNameless && `a:${comment.from?.id || username}:${reel.id}`;
  if (person && !(await turn(db, person, now, "", username)) && !(reel.like && matches(reel.keyword, comment.text))) {
    await db.prepare("UPDATE claims SET state = 'answered', about = NULL WHERE comment_id = ?").bind(key).run();
    return null;
  }
  const { texts } = rules;
  let result = "sent";
  try {
    const sent = await say(env, account, { comment_id: id }, ask(texts.opening, texts.openingButton, reel));
    if (!sent.message_id) throw new GraphError(200);
  } catch (error) {
    if (person && (error.notSent || error.forbidden)) await giveBack(db, person);
    if (isWaiting(before?.state) && (error.notSent || error.forbidden)) {
      // This was no try: again in ten minutes, or in an hour when it is a permission.
      const due = new Date(+now - WAITS[before.state] + (error.forbidden ? HOUR : 10 * MINUTE)).toISOString();
      await db.prepare("UPDATE claims SET state = ?, at = ? WHERE comment_id = ?").bind(before.state, due, key).run();
      if (error.forbidden) return "refused";
      throw error;
    }
    if (error.notSent) {
      await db.prepare("DELETE FROM claims WHERE comment_id = ?").bind(key).run();
      throw error;
    }
    if (error.forbidden) {
      // Kept for an hour from now: the user may put it right, and it may also be this one person.
      await db.prepare("UPDATE claims SET state = 'refused', about = NULL WHERE comment_id = ?").bind(key).run();
      return "refused";
    }
    // Meta answered, and it was no. A comment can have only one message, so a try too many brings nobody a second one.
    if (error.code === REPLIED) {
      await db.prepare("UPDATE claims SET state = 'answered', about = NULL WHERE comment_id = ?").bind(key).run();
      return null;
    }
    const next = error.code && error.subcode !== NEVER && AGAIN[before?.state ?? "new"];
    // From the second no on, or when there is no other try. The tries go on.
    if (error.code && next !== "again1") await pointTo(db, account, rules, reel, comment, username, now);
    if (next) {
      if (person) await giveBack(db, person);
      await db.prepare("UPDATE claims SET state = ? WHERE comment_id = ?").bind(next, key).run();
      return "later";
    }
    result = "failed";  // five times no, or no answer at all: then it may have arrived, and is never sent again
  }
  if (result === "sent" && texts.publicReplies.length) {
    const message = texts.publicReplies[Math.floor(Math.random() * texts.publicReplies.length)];
    await under(account, id, message).catch(() => {});  // the message is what counts
  }
  await db.batch([
    db.prepare("UPDATE claims SET state = ?, about = NULL WHERE comment_id = ?").bind(result, key),
    logged(db, reel.id, username, comment.text || "", result, now),
  ]);
  return result;
}

/// Once for each person on each reel. Only when it is true: the word has to bring this file in the messages too.
async function pointTo(db, account, rules, reel, comment, username, now) {
  if (!rules.texts.publicReplies.length || !rules.auto?.messages || reelFor(rules, reel.keyword)?.link !== reel.link) return;
  const id = String(comment.id), keys = [`n:${claimOf(account, id)}`, ...(comment.isNameless ? [] : [`n:${comment.from?.id || username}:${reel.id}`])];
  for (const key of keys) if (!(await turn(db, key, now, "", username))) return;
  await under(account, id, elsewhere(reel.keyword.trim())).catch((error) => error.code && giveBack(db, ...keys));  // without a code it may be there
}

/// The comments whose message was turned away, when their time comes. Returns what happened to each.
async function retry(env, account, rules, now, room) {
  const waits = Object.entries(WAITS).filter(([state]) => isWaiting(state)), results = [];
  const { results: due } = await (await database(env)).prepare(`SELECT comment_id, about FROM claims WHERE at > ? AND about IS NOT NULL AND (substr(comment_id, 1, 2) = 'p:') = ?
    AND (${waits.map(() => "(state = ? AND at < ?)").join(" OR ")}) ORDER BY at LIMIT ?`)
    .bind(new Date(+now - DAY).toISOString(), account.isPage ? 1 : 0, ...waits.flatMap(([state, wait]) => [state, new Date(+now - wait).toISOString()]), room).all();
  for (const { comment_id: key, about } of due) {
    const { username, text, media, from, parent, isNameless, written, id = key } = JSON.parse(about);
    const result = await answer(env, account, rules, { id, text, from: { id: from, username }, parent_id: parent, isNameless, timestamp: written }, media, now);
    if (result) results.push(result);
    // Its reel is off or gone. Left as it is, it would take the place of somebody else every time.
    else await (await database(env)).prepare("UPDATE claims SET state = 'answered', about = NULL WHERE comment_id = ? AND substr(state, 1, 5) = 'again'").bind(key).run();
  }
  return results;
}

const NO_REEL = "00000000-0000-0000-0000-000000000000";

/// Takes a turn that nobody else has taken since `since`. One statement, so of two at once only one gets it. The name is
/// kept with it for when the person asks to be forgotten.
async function turn(db, key, now, since, username) {
  return (await db.prepare(`INSERT INTO claims (comment_id, state, at, about) VALUES (?, 'answered', ?, ?)
    ON CONFLICT (comment_id) DO UPDATE SET at = excluded.at, about = excluded.about WHERE claims.at < ?`)
    .bind(key, now.toISOString(), JSON.stringify({ username: username || "" }), since).run()).meta.changes === 1;
}
const giveBack = (db, ...keys) => db.prepare("DELETE FROM claims WHERE comment_id IN (SELECT value FROM json_each(?))").bind(JSON.stringify(keys)).run();

/// A comment without any word gets one of the customer's own answers under it, if they turned that on. One for each
/// person on each post, whatever comes back: everyone sees them.
async function thank(env, account, { auto }, comment, mediaId, username, now) {
  if (!auto?.comments || !auto.commentReplies.length || comment.parent_id || !String(comment.text || "").trim()) return null;
  if (comment.timestamp && new Date(comment.timestamp) < new Date(auto.since)) return null;
  const db = await database(env), id = String(comment.id), key = claimOf(account, id), person = `t:${comment.from?.id || username}:${mediaId}`;
  if (!(await turn(db, key, now, "", username)) || !(await turn(db, person, now, "", username))) return null;
  const message = auto.commentReplies[Math.floor(Math.random() * auto.commentReplies.length)];
  try { await under(account, id, message); } catch (error) {
    if (error.notSent || error.expired) await giveBack(db, key, person);
    // Said in the app: without this permission the word does not work either.
    if (error.forbidden) await db.prepare("UPDATE claims SET state = 'refused', about = NULL WHERE comment_id = ?").bind(key).run();
    return null;
  }
  await logged(db, NO_REEL, username, comment.text, "answered", now).run();
  return "answered";
}

/// The reel that a word in the messages brings.
const reelFor = (rules, text) => rules.reels.filter((r) => r.on && r.mediaIds.length && matches(r.keyword, text)).sort((a, b) => b.since.localeCompare(a.since))[0];

/// Someone wrote the word in a private message: the same as pressing the button. Only for a reel that is out: the file
/// of one still being prepared was approved by nobody.
async function hear(env, account, rules, event) {
  const { mid, text, is_echo: isEcho, is_deleted: isDeleted } = event.message;
  if (!rules.auto?.messages || !mid || isEcho || isDeleted || String(event.sender?.id) === account.userId) return null;
  const reel = reelFor(rules, text);
  if (!reel || !(await turn(await database(env), `m:${String(mid).slice(0, 250)}`, new Date(), "", ""))) return null;
  return give(env, account, rules, reel, String(event.sender?.id || ""), true);
}

/// Someone pressed the button in our message.
async function deliver(env, account, rules, event) {
  const [, kind, id] = /^([RF]):([0-9A-Fa-f-]{36})$/.exec(String(event.postback?.payload || "")) || [];
  const reel = id && rules.reels.find((r) => r.id === id);
  // Facebook tells nobody who follows a page. Who says "I did" is believed there, and only there.
  return reel ? give(env, account, rules, reel, String(event.sender?.id || ""), false, kind === "F" && account.isPage) : null;
}

/// The file, or the request to follow first. Whoever presses always gets an answer; only a double press is one press.
/// `wrote`: they did not press, so both come once an hour: another account's automatic answer would go on forever.
/// `holds`: how long a press after this one is still the same one. `name`: known already, for when Instagram says nothing.
async function give(env, account, rules, reel, userId, wrote = false, saysSo = false, { holds = 0, name = "" } = {}) {
  if (!/^\d{1,40}$/.test(userId)) return null;
  let follows = !reel.followersOnly || saysSo, username = name;
  try {
    // The name also when the file is for everyone: the numbers count people, and someone can ask to be forgotten.
    const person = await graph(account, "GET", userId, { query: { fields: account.isPage ? "name" : "username,is_user_follow_business" } });
    [follows, username] = [follows || person.is_user_follow_business === true, person.username || person.name || name];
  } catch { /* counted as not following: asked again, and the link stays safe */ }
  const db = await database(env), now = new Date(), again = new Date(+now - (wrote ? HOUR : 10_000)).toISOString(), key = `${follows ? "f" : "g"}:${userId}:${reel.id}`;
  if ((follows || wrote) && !(await turn(db, key, new Date(+now + holds), again, username))) return null;
  let result = follows ? "file_sent" : "asked_to_follow";
  try {
    await say(env, account, { id: userId }, follows ? fileMessage(rules.texts, reel) : ask(rules.texts.gate, rules.texts.gateButton, reel, account.isPage ? "F" : "R"));
  } catch (error) {
    result = "failed";
    // It did not arrive, so they may ask again. With `holds` the chat itself says whether it did.
    if (error.notSent || error.forbidden || error.expired || holds) await giveBack(db, key);
  }
  await logged(db, reel.id, username, "", result).run();
  return result;
}

/// The rules as they are for the page: its own posts, and nothing from before it was turned on.
function forPage(rules, { since }) {
  const later = (a) => (Date.parse(a) > since ? a : new Date(since).toISOString());
  return { ...rules, auto: rules.auto && { ...rules.auto, since: later(rules.auto.since) }, reels: rules.reels.map((r) => ({ ...r, mediaIds: r.pageIds || [], since: later(r.since) })) };
}
/// A comment as Instagram would write it.
const fromPage = (c, parent) => ({ id: c.comment_id || c.id, text: c.message, parent_id: parent, from: c.from && { id: c.from.id, username: c.from.name || String(c.from.id) },
  timestamp: new Date(typeof c.created_time === "number" ? c.created_time * 1000 : c.created_time).toISOString() });
/// null: not connected, or not turned on for this page.
async function pageAt(env) {
  const [sealed, replies] = await settings(env, "facebook", "pageReplies");
  const account = await unseal(env, sealed);
  return account && replies?.page === account.pageId ? { account: page(account), replies } : null;
}
/// Whether Facebook lets us write to people, for the app to say.
async function tellPage(env, result) {
  if (result === "refused" || result === "sent") await setSetting(env, "pageBlocked", result === "refused");
}

async function pageWebhook(env, body, { account, replies }, all) {
  const rules = forPage(all, replies), [check] = await settings(env, "pageCheck");
  let left = SENDS;
  for (const entry of body.entry || []) {
    if (String(entry.id) !== account.pageId) continue;
    for (const { field, value: v } of entry.changes || []) {
      if (field !== "feed" || v?.item !== "comment" || v.verb !== "add" || left <= 0) continue;
      const post = String(v.post_id || "").split("_").pop();
      const video = v.video_id || check?.posts?.[post] || (post && await reelOf(env, account, rules, check, post));
      if (!video) continue;
      const result = await answer(env, account, rules, fromPage(v, v.parent_id && v.parent_id !== v.post_id ? v.parent_id : undefined), String(video));
      if (result) { left--; await tellPage(env, result); }
    }
    for (const event of entry.messaging || []) {
      if (left <= 0) continue;
      if (event.postback ? await deliver(env, account, rules, event) : event.message && await hear(env, account, rules, event)) left--;
    }
  }
}

/// Which of our reels a post is, asked once for each. Not left to the look: Facebook may not tell it who wrote the comment.
async function reelOf(env, account, rules, check, post) {
  const state = check?.page === account.pageId ? check : { page: account.pageId, tried: 0, read: {}, posts: {}, problem: null };
  const known = new Set(Object.values(state.posts)), reels = rules.reels.filter((r) => r.on).sort((a, b) => b.since.localeCompare(a.since));
  const unknown = [...new Set(reels.flatMap((r) => r.mediaIds))].filter((id) => !known.has(id)).slice(0, REELS_READ);
  if (!unknown.length) return null;
  await Promise.all(unknown.map(async (id) => {
    const { post_id: found } = await graph(account, "GET", id, { query: { fields: "post_id" } }).catch(() => ({}));
    if (found) state.posts[String(found).split("_").pop()] = id;
  }));
  await setSetting(env, "pageCheck", state);
  return state.posts[post] || null;
}

/// The same look for comments nobody told us about, on the page's reels. null: it is not time, or there is nothing to do.
export async function sweepPage(env, now = new Date()) {
  const [found, [all, saved, heard, connection]] = await Promise.all([pageAt(env), settings(env, "rules", "pageCheck", "pageHeard", "connection")]);
  // Until Facebook has told us something, and without the app's secret that shows it is Facebook, a button would do nothing.
  if (!found || !all || !heard || !(connection || found.account.appSecret)) return null;
  const { account, replies } = found, rules = forPage(all, replies);
  const state = saved?.page === account.pageId ? saved : { page: account.pageId, tried: 0, read: {}, posts: {}, problem: null };
  const wanted = [...new Set(rules.reels.filter((r) => r.on).flatMap((r) => r.mediaIds))];
  if (!wanted.length || now - state.tried < CHECK_EVERY - 10_000) return null;
  state.tried = +now;
  const turn = wanted.sort((a, b) => (state.read[a] || 0) - (state.read[b] || 0)).slice(0, REELS_READ);
  const db = await database(env);
  let problem = null, sends = 4;
  try {
    for (const result of await retry(env, account, rules, now, sends)) { sends--; await tellPage(env, result); }
  } catch (error) {
    if (!(error instanceof GraphError)) throw error;
    problem = error.expired ? "expired" : "unreachable";
    sends = 0;  // the same would happen to the rest
  }
  for (const id of turn) {
    if (sends <= 0) break;  // the others go first the next time
    state.read[id] = +now;
    try {
      // A new comment names the post, and the rules name the video.
      if (!Object.values(state.posts).includes(id)) {
        const { post_id: post } = await graph(account, "GET", id, { query: { fields: "post_id" } }).catch(() => ({}));
        if (post) state.posts[String(post).split("_").pop()] = id;
      }
      const { data = [] } = await graph(account, "GET", `${id}/comments`, { query: { fields: "id,message,from,created_time", filter: "toplevel", order: "reverse_chronological", limit: "50" } });
      const recent = data.filter((c) => now - new Date(c.created_time) < DAY && String(c.from?.id) !== account.userId);
      const { results: known } = await db.prepare("SELECT comment_id, state, at, about IS NOT NULL AS isKept FROM claims WHERE comment_id IN (SELECT value FROM json_each(?))")
        .bind(JSON.stringify(recent.map((c) => claimOf(account, String(c.id))))).all();
      const done = new Set(known.filter((k) => !isDue(k, now) || (isWaiting(k.state) && k.isKept)).map((k) => k.comment_id));
      for (const c of recent) {
        if (sends <= 0) break;
        if (done.has(claimOf(account, String(c.id)))) continue;
        const result = await answer(env, account, rules, { ...fromPage(c), isNameless: !c.from }, id, now);  // asked, Facebook can leave out who wrote it
        if (result) { sends--; await tellPage(env, result); }
      }
    } catch (error) {
      if (!(error instanceof GraphError)) throw error;
      if (error.code === 100) continue;  // this one reel is gone
      problem = error.expired ? "expired" : error.forbidden ? "permission" : problem || "unreachable";
      if (error.expired || error.notSent) break;
    }
  }
  await setSetting(env, "pageCheck", { ...state, problem });
  return true;
}

async function webhook(env, body, account, rules) {
  let left = SENDS;  // the sweep finds the rest
  for (const entry of body?.entry || []) {
    for (const { field, value } of entry.changes || []) {
      if (field !== "comments" || !value || left <= 0) continue;
      if (await answer(env, account, rules, { ...value, id: value.id || value.comment_id }, String(value.media?.id || ""))) left--;
    }
    for (const event of entry.messaging || []) {
      if (left <= 0) continue;
      if (event.postback ? await deliver(env, account, rules, event) : event.message && await hear(env, account, rules, event)) left--;
    }
  }
}

/// Meta does not always tell us that a button was pressed either, and the person waits for a file that never comes. Asked
/// only at LOOKS after a message of ours: with nobody waiting it costs one small read, and it writes nothing itself.
/// The messages it answers are ours by their time in the log: the same account can have another tool.
/// Returns whether that is done, or worth another try at the next check.
/// shortcut: Instagram only, and its newest 25 chats. Facebook, once it is seen how it lists a press.
async function lostPresses(env, account, rules, since, now, room) {
  const db = await database(env), iso = (t) => new Date(t).toISOString();
  const due = await db.prepare(`SELECT 1 AS yes FROM log WHERE result IN ('sent', 'asked_to_follow') AND (${LOOKS.map(() => "(at > ? AND at <= ?)").join(" OR ")}) LIMIT 1`)
    .bind(...LOOKS.flatMap((wait) => [iso(since - wait), iso(+now - wait)])).first("yes");
  if (!due) return true;
  if (room < 1) return false;
  const { data = [] } = await graph(account, "GET", `${account.userId}/conversations`,
    { query: { platform: "instagram", fields: "messages.limit(8){created_time,from,message,attachments}", limit: "25" } });
  const { results: rows } = await db.prepare("SELECT reel, username, result, at FROM log WHERE at > ? AND result IN ('sent', 'asked_to_follow', 'failed')").bind(iso(+now - 2 * DAY)).all();
  const time = (m) => +new Date(m.created_time), isOurs = (m) => String(m.from?.id) === account.userId || m.from?.username === account.username;
  const waiting = data.flatMap((chat) => {
    const all = chat.messages?.data || [], last = all.findIndex(isOurs);  // newest first
    for (const [i, press] of all.slice(0, Math.max(last, 0)).entries()) {
      const own = rows.filter((r) => r.username && r.username === press.from?.username);
      const buttons = all.slice(i).filter((m) => isOurs(m) && (m.attachments?.data || []).some((a) => (a.generic_template?.cta || []).some((b) => b.type === "postback" && b.title === press.message)));
      const near = (m) => own.filter((r) => r.result !== "failed" && Math.abs(new Date(r.at) - time(m)) < 2 * MINUTE).sort((a, b) => Math.abs(new Date(a.at) - time(m)) - Math.abs(new Date(b.at) - time(m)))[0];
      const about = buttons.map(near).find(Boolean), reel = about && rules.reels.find((r) => r.id === about.reel);
      if (!reel) continue;
      const age = now - time(press), tries = own.filter((r) => r.result === "failed" && new Date(r.at) > time(press)).length;
      return age >= SETTLED && age < 23 * HOUR && tries < 3 ? [{ reel, id: String(press.from.id), name: press.from.username }] : [];
    }
    return [];
  });
  // Meta may still tell us, and the file is there already: for an hour that press is this one.
  for (const { reel, id, name } of waiting.slice(0, room)) await give(env, account, rules, reel, id, false, false, { holds: HOUR, name });
  return waiting.length <= room;
}

/// Meta does not always tell us about a comment, so this looks for the ones nobody answered, and then for the presses.
/// null: it asked nothing, so the run is free for something else.
export async function sweep(env, now = new Date(), sends = SENDS) {
  const [sealed, rules, saved, cleaned] = await settings(env, "connection", "rules", "check", "cleaned");
  // Every day, connected or not: the privacy page promises it.
  if (cleaned !== now.toISOString().slice(0, 10)) await clean(env, now);
  let account = await unseal(env, sealed);
  if (!account || !sealed) return null;
  const state = saved || { tried: null, lastCheck: null, problem: null, more: false, rules: null, counts: {}, read: {}, deep: {} };
  // A few seconds early is on time: the clock does not tick exactly.
  if (!state.more && state.tried && now - new Date(state.tried) < CHECK_EVERY - 10_000) return null;
  [state.tried, state.more] = [now.toISOString(), false];
  if (state.rules !== (rules?.at ?? null)) [state.rules, state.counts, state.read, state.deep] = [rules?.at ?? null, {}, {}, {}];
  await tidy(env, now);
  const results = [];
  try {
    account = await renewed(env, account, sealed, now);
    if (rules) results.push(...await retry(env, account, rules, now, Math.min(sends, RETRIES)));
    const { data: media = [] } = await graph(account, "GET", `${account.userId}/media`, { query: { fields: "id,comments_count", limit: "50" } });
    const counts = new Map(media.map((m) => [String(m.id), m.comments_count]));
    const wanted = [...new Set((rules?.reels || []).filter((r) => r.on).flatMap((r) => r.mediaIds))];
    // The one read longest ago first, so a few busy reels cannot keep the others waiting.
    const byTurn = (ids) => ids.sort((a, b) => (state.read[a] || "").localeCompare(state.read[b] || ""));
    const changed = byTurn(wanted.filter((id) => counts.has(id) && (state.deep[id] || state.counts[id] !== counts.get(id))));
    // Older posts have no count here, and a count can hide one comment gone and one new.
    const others = byTurn(wanted.filter((id) => !changed.includes(id) && now - new Date(state.read[id] || 0) >= HOUR));
    const turn = [...changed.slice(0, REELS_READ - 1), ...others].slice(0, REELS_READ);
    let [silent, forbidden] = [0, false];
    for (const id of turn) {
      if (results.length >= sends) { state.more = true; break; }
      state.read[id] = now.toISOString();
      try {
        const { done, deep, full } = await sweepReel(env, account, rules, id, state.deep[id] || "", now, results, sends);
        if (deep) state.deep[id] = deep; else delete state.deep[id];
        if (done) state.counts[id] = counts.get(id); else delete state.counts[id];
        if (full) state.more = true;
      } catch (error) {
        if (!(error instanceof GraphError) || error.notSent) throw error;
        delete state.deep[id];  // the place it stopped at may be what is wrong
        if (error.forbidden) forbidden = true; else if (!error.code || error.status >= 500) silent++;
      }
    }
    const last = await (await database(env)).prepare("SELECT state FROM claims WHERE state NOT IN ('sending', 'answered') AND substr(comment_id, 1, 2) NOT IN ('p:', 'y:') ORDER BY at DESC LIMIT 1").first("state");
    state.lastCheck = now.toISOString();
    state.problem = forbidden || last === "refused" ? "permission" : silent && silent === turn.length ? "unreachable" : null;
  } catch (error) {
    if (!(error instanceof GraphError)) throw error;
    state.problem = error.expired ? "expired" : "unreachable";
  }
  if (rules && state.problem !== "expired") {
    // Whatever goes wrong here, the comments were read and that is kept.
    try { if (await lostPresses(env, account, rules, new Date(state.looked || +now - DAY), now, sends - results.length)) state.looked = now.toISOString(); } catch (error) {
      console.log(`presses: ${error.message}`);
      if (!error.temporary && !error.expired) state.looked = now.toISOString();
    }
  }
  await setSetting(env, "check", state);
  return results;
}

/// `done`: every comment on this reel is dealt with. `deep`: where to go on from. `full`: it stopped for this run's limit.
async function sweepReel(env, account, rules, mediaId, start, now, results, sends) {
  const db = await database(env);
  let after = start, done = !start, refused = 0;
  for (let page = 0; page < PAGES; page++) {
    const here = after;
    const { data = [], paging } = await graph(account, "GET", `${mediaId}/comments`,
      { query: { fields: "id,text,timestamp,username,from{id,username}", limit: "50", ...(after ? { after } : {}) } });
    const recent = data.filter((c) => now - new Date(c.timestamp) < DAY);
    const { results: known } = await db.prepare("SELECT comment_id, state, at, about IS NOT NULL AS isKept FROM claims WHERE comment_id IN (SELECT value FROM json_each(?))")
      .bind(JSON.stringify(recent.map((c) => String(c.id)))).all();
    const seen = new Map(known.map((k) => [k.comment_id, k]));
    for (const c of recent) {
      const before = seen.get(String(c.id));
      if (before && (!WAITS[before.state] || (isWaiting(before.state) && before.isKept))) continue;
      if ((before && !isDue(before, now)) || now - new Date(c.timestamp) < SETTLED) { done = false; continue; }
      if (results.length >= sends) return { done: false, deep: here, full: true };
      const result = await answer(env, account, rules, c, mediaId, now);
      if (result) results.push(result);
      if (result === "refused") {
        done = false;
        if (++refused === 3) return { done, deep: here };  // it is not these people
      }
    }
    after = (paging?.next && paging.cursors?.after) || "";
    if (!after || recent.length < data.length) return { done, deep: "" };  // the rest are older than a day
  }
  return { done: false, deep: after };
}

/// Runs that stopped halfway are written down as not sure.
async function tidy(env, now) {
  const db = await database(env), ago = (ms) => new Date(+now - ms).toISOString();
  await db.batch([
    db.prepare(`INSERT INTO log (reel, username, text, result, at) SELECT json_extract(about, '$.reel'), json_extract(about, '$.username'), substr(json_extract(about, '$.text'), 1, 500), 'failed', at
      FROM claims WHERE state = 'sending' AND at < ? AND about IS NOT NULL`).bind(ago(10 * MINUTE)),
    db.prepare("UPDATE claims SET state = 'failed', about = NULL WHERE state = 'sending' AND at < ?").bind(ago(10 * MINUTE)),
  ]);
}
async function clean(env, now) {
  await tidy(env, now);  // it runs here too, because without a connection nothing else does
  const db = await database(env), old = new Date(+now - KEEP).toISOString();
  await db.batch([db.prepare("DELETE FROM log WHERE at < ?").bind(old), db.prepare("DELETE FROM settings WHERE key = 'lastFailure' AND json_extract(value, '$.at') < ?").bind(old),
    db.prepare("DELETE FROM claims WHERE at < ? AND state != 'sending'").bind(old),
    db.prepare("DELETE FROM claims WHERE at < ? AND substr(comment_id, 1, 2) IN ('f:', 'g:', 'm:')").bind(new Date(+now - 2 * DAY).toISOString()),
    db.prepare("DELETE FROM numbers WHERE day < ?").bind(new Date(+now - 2 * KEEP).toISOString().slice(0, 10))]);
  await setSetting(env, "cleaned", now.toISOString().slice(0, 10));
}

/// Long-lived tokens last about 60 days, so a weekly renewal leaves many chances. When it fails the old one goes on.
async function renewed(env, account, sealed, now) {
  const age = (at) => now - new Date(at);
  if (age(account.renewedAt) < 7 * DAY || (account.triedAt && age(account.triedAt) < DAY)) return account;
  const next = { ...account, triedAt: now.toISOString() };
  try {
    // A system user's key can last forever, and an exchange could give one that ends.
    if (account.host === HOSTS[1] && (await graph({ ...account, token: `${account.appId}|${account.appSecret}` }, "GET", "debug_token", { query: { input_token: account.token } })).data.expires_at === 0) next.renewedAt = now.toISOString();
    else {
      const { access_token: token } = account.host === HOSTS[0]
        ? await graph(account, "GET", "refresh_access_token", { versioned: false, auth: false, query: { grant_type: "ig_refresh_token", access_token: account.token } })
        : await graph(account, "GET", "oauth/access_token", { auth: false, query: { grant_type: "fb_exchange_token", client_id: account.appId, client_secret: account.appSecret, fb_exchange_token: account.token } });
      if (token) Object.assign(next, { token, renewedAt: now.toISOString() });
    }
  } catch { /* tomorrow again */ }
  await saveSealed(env, "connection", next, sealed);
  return next;
}

// ---- YouTube. The same words under the channel's videos, answered in public with the link. YouTube tells nobody about a
// new comment, so it is asked every two minutes: one or two units of the 10,000 that Google gives a day. An answer is 50.

const YOUTUBE_EVERY = 2 * MINUTE, YOUTUBE_A_DAY = 50, YOUTUBE_A_RUN = 5;
class YouTubeError extends Error {}

async function google(url, init) {
  let res, data;
  try { res = await fetch(url, { ...init, signal: AbortSignal.timeout(20_000) }); data = await res.json(); } catch { throw new YouTubeError("offline"); }
  if (res.ok) return data;
  const reason = data.error?.errors?.[0]?.reason || data.error;
  if (res.status >= 500) throw new YouTubeError("offline");
  if (["quotaExceeded", "rateLimitExceeded", "dailyLimitExceeded"].includes(reason) || res.status === 429) throw new YouTubeError("quota");
  if (["invalid_grant", "invalid_client", "insufficientPermissions"].includes(reason) || res.status === 401) throw new YouTubeError("expired");
  throw new YouTubeError("refused");
}

/// null when it is not time, or there is nothing to do.
export async function answerYouTube(env, now = new Date()) {
  const [sealed, rules, saved] = await settings(env, "youtube", "rules", "youtubeState");
  const account = await unseal(env, sealed);
  const videos = new Map((rules?.reels || []).filter((r) => r.on).flatMap((r) => (r.videoIds || []).map((id) => [id, r])));
  if (!account || !videos.size || (saved.looked && now - saved.looked < YOUTUBE_EVERY - 10_000) || now < saved.rest) return null;
  const db = await database(env), state = { ...saved, looked: +now, rest: 0 };
  // Only over the same sign-in: the user may have connected again, or disconnected, meanwhile.
  const save = () => db.prepare("UPDATE settings SET value = ? WHERE key = 'youtubeState' AND json_extract(value, '$.key') = ?").bind(JSON.stringify(state), state.key).run();
  const tried = await db.prepare("SELECT COUNT(*) AS n FROM claims WHERE substr(comment_id, 1, 2) = 'y:' AND state != 'theirs' AND at > ?").bind(new Date(+now - DAY).toISOString()).first("n");
  if (tried >= YOUTUBE_A_DAY) return null;
  let sends = Math.min(YOUTUBE_A_RUN, YOUTUBE_A_DAY - tried);
  try {
    const { access_token: token } = await google("https://oauth2.googleapis.com/token", { method: "POST",
      body: new URLSearchParams({ grant_type: "refresh_token", client_id: account.clientId, client_secret: account.clientSecret, refresh_token: account.refreshToken }) });
    const call = (method, path, query, body) => google(`https://www.googleapis.com/youtube/v3/${path}?${new URLSearchParams(query)}`,
      { method, headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" }, body: body && JSON.stringify(body) });
    // A little further back, because a comment can show up late, and never far: nobody waits for an answer from last week.
    const from = Math.max(state.since, (state.seen || state.since) - 10 * MINUTE, now - 3 * DAY);
    const found = [], when = (thread) => Date.parse(thread.snippet.topLevelComment.snippet.publishedAt);
    let next;
    // shortcut: 300 comments every two minutes, enough until a video is seen by millions
    for (let page = 0; page < 3; page++) {
      const { items = [], nextPageToken } = await call("GET", "commentThreads", { part: "snippet,replies", allThreadsRelatedToChannelId: account.channelId, maxResults: "100", textFormat: "plainText",
        fields: "nextPageToken,items(snippet(videoId,canReply,topLevelComment(id,snippet(textDisplay,authorChannelId,authorDisplayName,publishedAt))),replies(comments(snippet(authorChannelId))))", ...(next ? { pageToken: next } : {}) });
      found.push(...items);
      next = nextPageToken;
      if (!next || items.some((t) => when(t) < from)) break;
    }
    let isDone = true;
    for (const { snippet, replies } of found.sort((a, b) => when(a) - when(b))) {
      const { id, snippet: comment } = snippet.topLevelComment, author = comment.authorChannelId?.value, rule = videos.get(snippet.videoId);
      if (!rule || !author || author === account.channelId || snippet.canReply === false || Date.parse(comment.publishedAt) < Math.max(from, Date.parse(rule.since))) continue;
      if (!rule.any && !(rule.like ? resembles : matches)(rule.keyword, comment.textDisplay)) continue;
      const person = `y:${author}|${snippet.videoId}`, username = String(comment.authorDisplayName || author).slice(0, 100);
      const claim = async (as) => (await db.prepare("INSERT OR IGNORE INTO claims (comment_id, state, at, about) VALUES (?, ?, ?, ?)")
        .bind(person, as, now.toISOString(), JSON.stringify({ reel: rule.id, username, text: String(comment.textDisplay).slice(0, 500) })).run()).meta.changes === 1;
      // By the app, the owner, or another tool.
      if (replies?.comments?.some((r) => r.snippet.authorChannelId?.value === account.channelId)) { await claim("theirs"); continue; }
      if (!sends) { isDone = false; break; }
      if (!(await claim("sending"))) continue;
      sends--;
      const settle = (as, result) => db.batch([db.prepare("UPDATE claims SET state = ?, about = ? WHERE comment_id = ?").bind(as, JSON.stringify({ username }), person), logged(db, rule.id, username, comment.textDisplay, result, now)]);
      try {
        await call("POST", "comments", { part: "snippet" }, { snippet: { parentId: id, textOriginal: `${rules.texts.final}\n${rule.link}` } });
        await settle("sent", "file_sent");
        state.refusals = 0;
      } catch (error) {
        if (error.message !== "refused") {
          // Not sent, or nobody knows. Whether it was shows under the comment the next time.
          await db.prepare("DELETE FROM claims WHERE comment_id = ?").bind(person).run();
          throw error;
        }
        await settle("failed", "failed");
        state.refusals = (state.refusals || 0) + 1;
        if (state.refusals >= 3) throw error;  // it is not these people
      }
    }
    if (isDone) state.seen = +now;
    if (!state.refusals) state.state = "on";
  } catch (error) {
    if (!(error instanceof YouTubeError)) throw error;
    [state.state, state.rest] = [error.message, +now + (error.message === "offline" ? 10 * MINUTE : HOUR)];
  }
  await save();
  return true;
}

// ---- Publishing. The last request, the one that makes a post public, is sent once and never again.
//
// waiting -> preparing -> ready -> publishing -> published. Facebook says yes before a post is public, so there it is
// "confirming" in between. When nobody can say whether a post is out it is "unknown", and only a look at the platform
// settles it. It is never settled by guessing: a wrong "no" makes the user publish a second time.

const fileUrl = (env, id, kind) => `${env.ADDRESS}/v/${id}.${kind}`;
const connected = async (env) => {
  const [instagram, facebook] = await Promise.all((await settings(env, "connection", "facebook")).map((sealed) => unseal(env, sealed)));
  return { instagram, facebook: facebook && page(facebook) };
};

/// `prepare` returns a name to go on with, and maybe something to do once that name is written down. `check` says ready,
/// published, bad, or null for "not yet". `knows`: can "ready" be trusted to mean that it is not public?
const platforms = {
  instagram: {
    knows: true,
    async prepare(env, account, post) {
      if (post.images) {
        // All of them or none: one that is refused stops the whole post.
        const children = await Promise.all(JSON.parse(post.images).map((id) =>
          graph(account, "POST", `${account.userId}/media`, { body: { image_url: fileUrl(env, id, "jpg"), is_carousel_item: true } })));
        if (!children.every((c) => c.id)) throw new GraphError(200);
        return { id: (await graph(account, "POST", `${account.userId}/media`, { body: { media_type: "CAROUSEL", children: children.map((c) => c.id).join(), caption: post.caption } })).id };
      }
      const made = await graph(account, "POST", `${account.userId}/media`, { body: {
        media_type: "REELS", video_url: fileUrl(env, post.video, "mp4"), ...(post.cover ? { cover_url: fileUrl(env, post.cover, "jpg") } : {}),
        caption: post.caption, share_to_feed: true,
      } });
      return { id: made.id };
    },
    async check(account, post) {
      const { status_code: is } = await graph(account, "GET", post.container, { query: { fields: "status_code" } });
      return { FINISHED: "ready", PUBLISHED: "published", ERROR: "bad", EXPIRED: "bad" }[is] || null;
    },
    async publish(account, post) {
      return { id: (await graph(account, "POST", `${account.userId}/media_publish`, { body: { creation_id: post.container } })).id, isPublic: true };
    },
    async url(account, id) { return (await graph(account, "GET", id, { query: { fields: "permalink" } })).permalink; },
    /// After a lost answer: the newest post with the same words that no other order has.
    async find(env, account, post) {
      const { data = [] } = await graph(account, "GET", `${account.userId}/media`, { query: { fields: "id,caption,timestamp,permalink", limit: "10" } });
      const { results } = await (await database(env)).prepare("SELECT external_id FROM posts WHERE external_id IN (SELECT value FROM json_each(?))").bind(JSON.stringify(data.map((m) => String(m.id)))).all();
      const taken = new Set(results.map((r) => r.external_id));
      return data.find((m) => !taken.has(String(m.id)) && (m.caption || "").trim() === post.caption.trim() && new Date(m.timestamp) >= post.due - MINUTE)?.id;
    },
  },
  facebook: {
    knows: false,
    async prepare(env, account, post) {
      const { video_id: id, upload_url: to } = await graph(account, "POST", `${account.pageId}/video_reels`, { body: { upload_phase: "start" } });
      if (!/^\d{1,40}$/.test(id) || !String(to).startsWith("https://rupload.facebook.com/")) throw new GraphError(200, -1);
      return { id, async next() {
        let data;
        try {
          const res = await fetch(to, { method: "POST", headers: { Authorization: `OAuth ${account.token}`, file_url: fileUrl(env, post.video, "mp4") }, signal: AbortSignal.timeout(60_000) });
          data = await res.json();
        } catch { throw new GraphError(); }
        if (!data.success) throw new GraphError(400, data.error?.code ?? -1);
      } };
    },
    async check(account, post) {
      const { status = {} } = await graph(account, "GET", post.container, { query: { fields: "status" } });
      const [uploading, processing, publishing] = ["uploading_phase", "processing_phase", "publishing_phase"].map((k) => status[k]?.status);
      if (/^complete/.test(publishing)) return "published";
      if ([uploading, processing, publishing].includes("error") || ["error", "upload_failed", "expired"].includes(status.video_status)) return "bad";
      return /^complete/.test(uploading) ? "ready" : null;
    },
    async publish(account, post) {
      const done = await graph(account, "POST", `${account.pageId}/video_reels`, { body: { upload_phase: "finish", video_id: post.container, video_state: "PUBLISHED", description: post.caption } });
      if (!done.success) throw new GraphError(200, -1);
      return { id: post.container, isPublic: false };
    },
    async url(_account, id) { return `https://www.facebook.com/reel/${id}`; },
    async find(_env, _account, post) { return post.container; },
    /// The reel is out by now, so a cover that fails is only a missing cover.
    async after(env, account, post) {
      const file = post.cover && await env.VIDEOS.get(`${post.cover}:meta`, "json");
      if (!file) return;
      const pieces = await Promise.all(Array.from({ length: Math.ceil(file.size / file.piece) }, (_, n) => env.VIDEOS.get(`${post.cover}:${n}`, "arrayBuffer")));
      const form = new FormData();
      form.append("is_preferred", "true");
      form.append("source", new Blob(pieces, { type: "image/jpeg" }), "cover.jpg");
      await fetch(`https://${account.host}/${GRAPH}/${post.container}/thumbnails`, { method: "POST", headers: { Authorization: `Bearer ${account.token}` }, body: form, signal: AbortSignal.timeout(20_000) });
    },
  },
};

/// Moves a post on, unless it was cancelled, replaced, or moved by another run meanwhile.
async function move(env, post, state, now, more = {}) {
  const fields = { state, touched: now.toISOString(), ...more };
  const { meta } = await (await database(env))
    .prepare(`UPDATE posts SET ${Object.keys(fields).map((k) => `${k} = ?`).join(", ")} WHERE id = ? AND attempt = ? AND state = ?`)
    .bind(...Object.values(fields), post.id, post.attempt, post.state).run();
  if (meta.changes !== 1) return false;
  Object.assign(post, fields);
  return true;
}

/// Returns how many posts it worked on.
export async function publish(env, now = new Date()) {
  const count = await goOut(env, now);
  return count + await finish(env, now);
}

async function goOut(env, now) {
  const db = await database(env);
  // What is due goes first. The rest take turns, so a few that are stuck cannot keep the others from their time.
  const { results: posts } = await db.prepare(
    `SELECT * FROM posts WHERE (state IN ('waiting', 'preparing', 'ready') AND due <= ?) OR state IN ('publishing', 'confirming') OR (state = 'unknown' AND touched > ?)
     ORDER BY state != 'ready' OR due > ?, looked, due LIMIT ${POSTS}`,
  ).bind(+now + LEAD, new Date(+now - DAY).toISOString(), +now).all();
  if (!posts.length) return 0;
  await db.prepare("UPDATE posts SET looked = ? WHERE id IN (SELECT value FROM json_each(?))").bind(+now, JSON.stringify(posts.map((p) => p.id))).run();
  const accounts = await connected(env);
  let isHeavy = false;  // a carousel takes up to eleven requests to prepare: one a run, and nothing else beside it
  for (const post of posts) {
    if (post.images && post.state === "waiting") { if (isHeavy) continue; isHeavy = true; }
    try { await step(env, accounts[post.platform], platforms[post.platform], post, now); } catch (error) { console.log(`post: ${error.message}`); }
  }
  return isHeavy ? Infinity : posts.length;
}

/// Whose account or page this is.
const idOf = (account) => (account ? String(account.pageId || account.userId) : null);
const early = (post) => ["waiting", "preparing", "ready"].includes(post.state);

async function step(env, account, platform, post, now) {
  const quiet = now - new Date(post.touched);
  if (post.state === "publishing") { if (quiet > LOST) await move(env, post, "unknown", new Date(post.touched)); return; }
  if (early(post) && now - post.due > LATEST) return move(env, post, "missed", now);
  if (!account) { if (early(post)) await move(env, post, "failed", now, { error: "not connected" }); return; }
  // Approved for one account, and another is connected now.
  if (early(post) && post.account && post.account !== idOf(account)) return move(env, post, "failed", now, { error: "other account" });
  try {
    if (post.state === "waiting") {
      const { id, next } = await platform.prepare(env, account, post);
      // The name first: if the rest is slow, it is looked at next time and not started again.
      if (await move(env, post, "preparing", now, { container: String(id), account: idOf(account) })) await next?.();
    } else if (post.state !== "ready") {
      const is = await platform.check(account, post);
      if (post.state === "preparing") {
        if (is === "ready") await move(env, post, "ready", now);
        else if (is === "bad") await again(env, post, now, "video");
        else if (!platform.knows && quiet > SLOW) await again(env, post, now, "video");
      } else if (is === "published") {
        await out(env, account, platform, post, now, await platform.find(env, account, post).catch(() => null));
      } else if (is === "bad") {
        await move(env, post, "failed", now, { error: "video" });
      } else if (post.state === "confirming") {
        if (quiet > DAY) await move(env, post, "unknown", now);
      } else if (is === "ready" && platform.knows && quiet > LOST) {
        // One more look, among the posts themselves: "it is not there" makes the user publish it again.
        const there = await platform.find(env, account, post);
        if (there) return out(env, account, platform, post, now, there);
        await move(env, post, "failed", now, { error: post.error || "not published" });
      }
    }
  } catch (error) {
    if (!(error instanceof GraphError)) throw error;
    // Nothing is public yet, so a silence or a bad minute is simply tried again, until the time has passed.
    if (!early(post) || !error.code || error.temporary) return;
    if (error.expired) await expired(env, post, now);
    else await again(env, post, now, String(error.code));
  }
  if (post.state !== "ready" || now < post.due) return;

  if (!(await move(env, post, "publishing", now))) return;
  let done;
  try {
    done = await platform.publish(account, post);
    if (!done.id) throw new GraphError(200);
  } catch (error) {
    // Meta has been seen to refuse a post and publish it. Only "you may not" is a no by itself; for the rest the
    // platform is asked what it has.
    if (error.expired) return expired(env, post, now);
    const isNo = error.status < 500 && (error.forbidden || (!platform.knows && [9, 24, 25, 100, 352].includes(error.code)));
    return move(env, post, isNo ? "failed" : "unknown", now, { error: error.code ? String(error.code) : null });
  }
  if (done.isPublic) await out(env, account, platform, post, now, done.id);
  else await move(env, post, "confirming", now, { error: null });
}

const again = (env, post, now, error) =>
  post.tries >= 2 ? move(env, post, "failed", now, { error }) : move(env, post, "waiting", now, { tries: post.tries + 1, container: null });

async function expired(env, post, now) {
  await move(env, post, "failed", now, { error: "expired" });
  if (post.platform === "facebook") await setSetting(env, "facebookExpired", true);
}

/// The first comment of an Instagram post that is out. It is not worth the post, so a failure is only said, with a "?" when
/// nobody knows. It is written down before it is sent, so it is never sent twice, and one that was cut off is still heard of.
async function finish(env, now) {
  const db = await database(env);
  const { results: posts } = await db.prepare(`SELECT * FROM posts WHERE platform = 'instagram' AND state = 'published' AND first_comment IS NOT NULL ORDER BY published_at LIMIT ${POSTS}`).all();
  if (!posts.length) return 0;
  const { instagram: account } = await connected(env);
  for (const post of posts) {
    // The reel went out on one account, and another is connected now: nothing of it goes there.
    const isOver = now - new Date(post.published_at) > LATEST || !!(account && post.account && post.account !== idOf(account));
    await firstComment(db, account, post, now, isOver);
  }
  return posts.length;
}
const note = (db, post, what) => db.prepare("UPDATE posts SET error = TRIM(COALESCE(error, '') || ' ' || ?) WHERE id = ?").bind(what, post.id).run();

async function firstComment(db, account, post, now, isOver) {
  const end = async (what) => {
    const { meta } = await db.prepare("UPDATE posts SET first_comment = NULL WHERE id = ? AND first_comment IS NOT NULL").bind(post.id).run();
    if (what && meta.changes === 1) await note(db, post, what);
  };
  if (post.commenting) { if (now - post.commenting > LOST) await end("comment?"); return; }
  if (isOver) return end("comment");
  if (!account || !post.external_id) return;
  if ((await db.prepare("UPDATE posts SET commenting = ? WHERE id = ? AND commenting IS NULL").bind(String(+now), post.id).run()).meta.changes !== 1) return;
  try {
    await graph(account, "POST", `${post.external_id}/comments`, { body: { message: post.first_comment } });
    await end();
  } catch (error) { await end(error.code && !error.temporary ? "comment" : "comment?"); }
}

/// It is public. Written down before anything else that could fail.
async function out(env, account, platform, post, now, id) {
  await move(env, post, "published", now, { external_id: id ? String(id) : null, published_at: now.toISOString(), error: null });
  if (id) {
    const url = await platform.url(account, String(id)).catch(() => null);
    if (url) await (await database(env)).prepare("UPDATE posts SET url = ? WHERE id = ?").bind(url, post.id).run();
    if (["instagram", "facebook"].includes(post.platform)) await answerOn(env, post.reel, post.platform === "instagram" ? "mediaIds" : "pageIds", String(id));
  }
  await platform.after?.(env, account, post).catch(() => {});
  await dropFiles(env, post);
}

/// The reel's word works from its first comment, before the app hears that it is out.
async function answerOn(env, reel, where, id) {
  const db = await database(env);
  for (let i = 0; i < 3; i++) {
    const old = await db.prepare("SELECT value FROM settings WHERE key = 'rules'").first("value");
    const rules = old && JSON.parse(old), rule = rules?.reels.find((r) => r.id === reel);
    if (!rule || rule[where]?.includes(id)) return;
    rule[where] = [...(rule[where] || []), id];
    // Only over what was read: the app may have sent new rules in between.
    const { meta } = await db.prepare("UPDATE settings SET value = ? WHERE key = 'rules' AND value = ?").bind(JSON.stringify({ ...rules, at: crypto.randomUUID() }), old).run();
    if (meta.changes === 1) return;
  }
}

/// Once no other post needs them. A failed one may be sent again, so its files stay until they run out by themselves.
async function dropFiles(env, post) {
  if (post.images) { await Promise.all(JSON.parse(post.images).map((id) => dropFile(env, id))); return; }  // only on one platform
  if (!post.video) return;
  const needed = await (await database(env)).prepare(`SELECT 1 FROM posts WHERE video = ? AND state NOT IN ('published', 'cancelled') LIMIT 1`).bind(post.video).first();
  if (!needed) await Promise.all([post.video, post.cover].map((id) => id && dropFile(env, id)));
}
/// `pieces`: for one that was never finished, which nothing here knows the size of.
async function dropFile(env, id, pieces = 0) {
  const file = await env.VIDEOS.get(`${id}:meta`, "json");
  await env.VIDEOS.delete(`${id}:meta`);
  const count = Math.max(pieces, file ? Math.ceil(file.size / file.piece) : 0);
  await Promise.all(Array.from({ length: count }, (_, n) => env.VIDEOS.delete(`${id}:${n}`)));
}

/// Meta fetches the video from here. The address is a secret of 128 bits, and the file is gone once the post is out.
async function serve(req, env, id) {
  const file = await env.VIDEOS.get(`${id}:meta`, "json");
  if (!file) return nothing(404);
  const { size, piece } = file;
  let [from, to, status] = [0, size - 1, 200];
  const headers = { "Content-Type": file.type, "Accept-Ranges": "bytes", "Cache-Control": "no-store" };
  const range = /^bytes=(\d*)-(\d*)$/.exec(req.headers.get("range") || "");
  if (range && (range[1] || range[2])) {
    if (range[1]) [from, to] = [+range[1], range[2] ? Math.min(+range[2], to) : to];
    else from = Math.max(size - +range[2], 0);
    if (from > to) return new Response(null, { status: 416, headers: { "Content-Range": `bytes */${size}` } });
    status = 206;
    headers["Content-Range"] = `bytes ${from}-${to}/${size}`;
  }
  headers["Content-Length"] = String(to - from + 1);
  if (req.method === "HEAD") return new Response(null, { status, headers });
  const { readable, writable } = new FixedLengthStream(to - from + 1);
  (async () => {
    for (let n = Math.floor(from / piece); n * piece <= to; n++) {
      const start = n * piece, length = Math.min(piece, size - start);
      const [a, b] = [Math.max(from - start, 0), Math.min(to - start + 1, length)];
      // Whole pieces are moved by Cloudflare itself, without spending processor time.
      const isWhole = a === 0 && b === length;
      const body = await env.VIDEOS.get(`${id}:${n}`, isWhole ? "stream" : "arrayBuffer");
      if (!body) throw new Error("a piece is missing");
      if (isWhole) { await body.pipeTo(writable, { preventClose: true }); continue; }
      const writer = writable.getWriter();
      await writer.write(new Uint8Array(body, a, b - a));
      writer.releaseLock();
    }
    await writable.close();
  })().catch((error) => writable.abort(error).catch(() => {}));  // cut short, so Meta sees a bad file and not a short one
  return new Response(readable, { status, headers });
}

// ---- Numbers. Written down here every day, because the user's computer is not on every day.

const whole = (n) => (Number.isFinite(Number(n ?? NaN)) ? Math.round(Number(n)) : null);  // missing is not zero

export async function measure(env, now = new Date()) {
  const [sealed, sealedPage, saved] = await settings(env, "connection", "facebook", "measure");
  const [account, facebook] = await Promise.all([unseal(env, sealed), unseal(env, sealedPage)]);
  if (!account && !facebook) return;
  const state = saved || { next: null, left: [], refused: false, account: null };
  if (account && state.account && state.account !== account.userId) {
    // These are somebody else's numbers now, and a mix of the two would be nobody's.
    await (await database(env)).batch(["DELETE FROM numbers WHERE media IN (SELECT id FROM media WHERE platform = 'instagram')", "DELETE FROM media WHERE platform = 'instagram'", "DELETE FROM days", "DELETE FROM past_days WHERE platform = 'instagram'", "DELETE FROM settings WHERE key = 'online'"].map((sql) => env.DB.prepare(sql)));
    [state.left, state.past, state.next, state.onlineDay, state.hasPast] = [[], [], null, null, false];
  }
  if (account) state.account = account.userId;
  if (facebook && state.page && state.page !== facebook.pageId) {
    await (await database(env)).batch(["DELETE FROM numbers WHERE media IN (SELECT id FROM media WHERE platform = 'facebook')", "DELETE FROM media WHERE platform = 'facebook'", "DELETE FROM page_days", "DELETE FROM past_days WHERE platform = 'facebook'"].map((sql) => env.DB.prepare(sql)));
    [state.left, state.next, state.pastPage, state.hasPagePast] = [[], null, null, false];
  }
  if (facebook) state.page = facebook.pageId;
  const db = await database(env), day = now.toISOString().slice(0, 10);
  if (!state.left.length && !(facebook && state.next && state.pastPage !== day) && !(state.past?.length && now >= (state.pastAfter || 0)) && state.next && now < new Date(state.next)) return;
  const write = (media, n) => {
    const names = Object.keys(n);
    return db.prepare(`INSERT INTO numbers (day, media, ${names}) VALUES (?, ?${", ?".repeat(names.length)}) ON CONFLICT (day, media) DO UPDATE SET ${names.map((k) => `${k} = COALESCE(excluded.${k}, ${k})`)}`)
      .bind(day, media, ...Object.values(n));
  };
  const about = (id, platform, caption, permalink, at) =>
    db.prepare("INSERT OR REPLACE INTO media (id, platform, caption, permalink, at) VALUES (?, ?, ?, ?, ?)").bind(id, platform, String(caption || "").slice(0, 200), permalink || "", at);
  let isFirst = false;
  try {
    if (!state.left.length && !(state.next && now < new Date(state.next))) {
      const todo = [];
      if (account) {
        const [{ followers_count: followers }, data] = await Promise.all([
          graph(account, "GET", account.userId, { query: { fields: "followers_count" } }),
          everyone(account, `${account.userId}/media`, "id,caption,permalink,timestamp,like_count,comments_count"),
        ]);
        await db.batch([
          db.prepare("INSERT INTO days (day, followers) VALUES (?, ?) ON CONFLICT (day) DO UPDATE SET followers = COALESCE(excluded.followers, followers)").bind(day, whole(followers)),
          ...data.flatMap((m) => [about(String(m.id), "instagram", m.caption, m.permalink, new Date(m.timestamp).toISOString()), write(String(m.id), { likes: whole(m.like_count), comments: whole(m.comments_count) })]),
        ]);
        todo.push(...data.map((m) => ["instagram", String(m.id)]));
        if (state.onlineDay !== day) {
          state.onlineDay = day;
          await Promise.all([online(env, account, now), pastFollowers(env, account, now)]);
          // It keeps 90 days, and can be two days late: the last three are asked for again.
          state.past = [...new Set([...(state.past || []), ...Array.from({ length: state.hasPast ? 3 : 89 }, (_, n) => dayOf(+now - (n + 1) * DAY))])];
          state.hasPast = true;
        }
      }
      if (facebook) {
        const { results } = await db.prepare("SELECT external_id AS id, caption, published_at AS at FROM posts WHERE platform = 'facebook' AND state = 'published' AND external_id IS NOT NULL AND error IS NOT 'removed' AND (account IS NULL OR account = ?) ORDER BY published_at DESC LIMIT 20").bind(facebook.pageId).all();
        // A refusal here is only missing numbers, and must not cost Instagram its own.
        const [who, listed] = await Promise.all([
          graph(page(facebook), "GET", facebook.pageId, { query: { fields: "followers_count" } }).catch(() => ({})),
          everyone(page(facebook), `${facebook.pageId}/video_reels`, "id,description,created_time").catch(() => []),
        ]);
        const reels = new Map([...results, ...listed.map((v) => ({ id: String(v.id), caption: v.description, at: new Date(v.created_time).toISOString() }))].map((v) => [v.id, v]));
        const lines = [...reels.values()].map((v) => about(v.id, "facebook", v.caption, `https://www.facebook.com/reel/${v.id}`, v.at));
        if (whole(who.followers_count) !== null) lines.push(db.prepare("INSERT INTO page_days (day, followers) VALUES (?, ?) ON CONFLICT (day) DO UPDATE SET followers = excluded.followers").bind(day, who.followers_count));
        if (lines.length) await db.batch(lines);
        todo.push(...[...reels.keys()].map((id) => ["facebook", id]));
      }
      [state.left, state.refused, state.next, isFirst] = [todo, false, new Date(+now + MEASURE_EVERY).toISOString(), true];
    }
    // In a run of its own, because it can take 16 requests.
    const asksPage = facebook && !isFirst && state.pastPage !== day;
    if (asksPage) {
      state.pastPage = day;
      const came = await pastOfPage(env, page(facebook), now, state.hasPagePast ? 1 : 8);
      [state.hasPagePast, state.pageRefused] = [state.hasPagePast || came === true, came === null];
    }
    const most = isFirst || asksPage ? MEASURED / 2 : MEASURED;  // the first run has asked for the lists too
    const turn = state.left.splice(0, most), found = [];
    for (let i = 0; i < turn.length; i += 5) {
      await Promise.all(turn.slice(i, i + 5).map(async ([platform, id]) => {
        const n = platform === "instagram" ? account && await insights(account, id, state) : facebook && await videoNumbers(page(facebook), id);
        if (n) found.push(write(id, n));
      }));
    }
    // With what room is left in this run.
    const days = account && now >= (state.pastAfter || 0) ? (state.past || []).splice(0, most - turn.length) : [];
    for (let i = 0; i < days.length; i += 5) {
      await Promise.all(days.slice(i, i + 5).map(async (d) => {
        try { const views = await viewsOn(account, d); if (views !== null) found.push(past(db, "instagram", d, "views", views)); } catch (error) {
          if (!(error instanceof GraphError)) throw error;
          // A bad minute, or something the user can put right. Neither is an answer.
          if (!error.code || error.temporary || error.forbidden || error.expired) { state.past.push(d); state.pastAfter = +now + (error.temporary || !error.code ? HOUR / 2 : 12 * HOUR); }
        }
      }));
    }
    if (found.length) await db.batch(found);
  } catch (error) {
    if (!(error instanceof GraphError)) throw error;
    [state.left, state.next] = [[], new Date(+now + HOUR / 2).toISOString()];
  }
  await setSetting(env, "measure", state);
}

/// What a whole account gained on a day, for the days before the service began to count post by post.
const past = (db, platform, day, what, n) => db.prepare(`INSERT INTO past_days (platform, day, ${what}) VALUES (?, ?, ?) ON CONFLICT (platform, day) DO UPDATE SET ${what} = excluded.${what}`).bind(platform, day, n);
const dayOf = (time) => new Date(time).toISOString().slice(0, 10);
const seconds = (time) => String(Math.floor(time / 1000));
/// Pairs of a day and its number. Meta names a day by when it ends.
async function daily(account, id, metric, since, until) {
  const { data = [] } = await graph(account, "GET", `${id}/insights`, { query: { metric, period: "day", since: seconds(since), until: seconds(until) } });
  return (data[0]?.values || []).filter((v) => whole(v.value) !== null && !Number.isNaN(Date.parse(v.end_time))).map((v) => [dayOf(Date.parse(v.end_time) - DAY), whole(v.value)]);
}
async function viewsOn(account, day) {
  const since = Date.parse(day);
  const { data = [] } = await graph(account, "GET", `${account.userId}/insights`, { query: { metric: "views", period: "day", metric_type: "total_value", since: seconds(since), until: seconds(since + DAY) } });
  return whole(data[0]?.total_value?.value);
}
/// How many there were on each day, which Instagram keeps since July 2026. Without it, how many came on each day of the
/// last month. Neither is given below 100 followers.
async function pastFollowers(env, account, now) {
  const db = await database(env), today = Date.parse(dayOf(now)), found = [];
  try {
    for (let since = Date.parse("2026-07-07"); since < today; since += 30 * DAY) {
      // shortcut: a year of it, 12 requests in the same run as the rest
      if (today - since > 365 * DAY) continue;
      const known = await db.prepare("SELECT COUNT(*) AS n FROM days WHERE day >= ? AND day < ? AND followers IS NOT NULL").bind(dayOf(since), dayOf(since + 30 * DAY)).first("n");
      if (known >= 30) continue;
      found.push(...await daily(account, account.userId, "active_follower_count", since, Math.min(since + 30 * DAY, today)));
    }
  } catch (error) { if (!(error instanceof GraphError)) throw error; }
  if (found.length) return db.batch(found.map(([day, n]) => db.prepare("INSERT INTO days (day, followers) VALUES (?, ?) ON CONFLICT (day) DO UPDATE SET followers = COALESCE(followers, excluded.followers)").bind(day, n)));
  try {
    const days = await daily(account, account.userId, "follower_count", today - 29 * DAY, today);
    if (days.length) await db.batch(days.map(([day, n]) => past(db, "instagram", day, "followers", n)));
  } catch (error) { if (!(error instanceof GraphError)) throw error; }
}
/// Meta keeps two years of a page, and gives 90 days at a time. false: not all of it came, for example without read_insights.
async function pastOfPage(env, account, now, windows) {
  const db = await database(env), today = Date.parse(dayOf(now)), lines = [];
  let isWhole = true;
  try {
    for (let n = 0; n < windows; n++) {
      const [since, until] = [today - (n + 1) * 90 * DAY, today - n * 90 * DAY];
      const [views, followers] = await Promise.all(["page_media_view", "page_follows"].map((metric) => daily(account, account.pageId, metric, since, until)));
      lines.push(...views.map(([day, v]) => past(db, "facebook", day, "views", v)),
        ...followers.map(([day, v]) => db.prepare("INSERT INTO page_days (day, followers) VALUES (?, ?) ON CONFLICT (day) DO NOTHING").bind(day, v)));
    }
  } catch (error) { if (!(error instanceof GraphError)) throw error; if (error.forbidden) return null; isWhole = false; }
  for (let i = 0; i < lines.length; i += 500) await db.batch(lines.slice(i, i + 500));
  return isWhole;
}

/// All the posts of an account, the newest 300 at most: each is asked about on its own.
async function everyone(account, path, fields) {
  const all = [];
  let after;
  for (let i = 0; i < 3; i++) {
    const { data = [], paging } = await graph(account, "GET", path, { query: { fields, limit: "100", ...(after ? { after } : {}) } });
    all.push(...data);
    after = paging?.next && paging.cursors?.after;
    if (!after) break;
  }
  return all;
}

/// How many followers were online, hour by hour, for the last month. Small accounts are refused, and then nothing changes.
/// Without a range Instagram gives only the last two days, which are still empty. Its days are Pacific, and end at `end_time`.
async function online(env, account, now) {
  try {
    const { data = [] } = await graph(account, "GET", `${account.userId}/insights`, { query: { metric: "online_followers", period: "lifetime", since: String(Math.floor(+now / 1000) - 29 * 86400), until: String(Math.floor(+now / 1000)) } });
    const hours = (data[0]?.values || []).flatMap(({ value, end_time: end }) => Object.entries(value || {})
      .map(([hour, n]) => [Math.round((Date.parse(end) - DAY) / HOUR) + Number(hour), whole(n)])).filter(([at, n]) => Number.isFinite(at) && n !== null);
    if (hours.length) await setSetting(env, "online", hours);
  } catch (error) { if (!(error instanceof GraphError)) throw error; }
}

/// null when Instagram gives nothing for this post, for example without the permission for numbers.
async function insights(account, id, state) {
  for (const metric of ["views,reach,saved,shares", "reach,saved,shares"]) {
    try {
      const { data = [] } = await graph(account, "GET", `${id}/insights`, { query: { metric } });
      const n = Object.fromEntries(data.map((m) => [m.name, whole(m.values?.[0]?.value ?? m.total_value?.value)]));
      return { views: n.views ?? null, reach: n.reach ?? null, saves: n.saved ?? null, shares: n.shares ?? null };
    } catch (error) {
      if (error.forbidden) state.refused = true;  // said in the app: waiting will not help
      if (error.code !== 100) return null;
    }
  }
  return null;
}
async function videoNumbers(account, id) {
  try {
    const v = await graph(account, "GET", id, { query: { fields: "views,likes.summary(true),comments.summary(true)" } });
    return { views: whole(v.views), likes: whole(v.likes?.summary?.total_count), comments: whole(v.comments?.summary?.total_count) };
  } catch { return null; }
}

// ---- What the app asks for

const text = (s, longest) => typeof s === "string" && s.trim().length > 0 && [...s].length <= longest;
const LIMITS = { opening: 640, openingButton: 20, gate: 640, gateButton: 20, final: 640, finalButton: 20 };
const goodTexts = (t) => !!t && Object.entries(LIMITS).every(([k, longest]) => text(t[k], longest))
  && Array.isArray(t.publicReplies) && t.publicReplies.length <= 5 && t.publicReplies.every((s) => text(s, 300))
  // Meta takes three in one message, and the file's own is the first.
  && (t.extraButtons == null || (Array.isArray(t.extraButtons) && t.extraButtons.length <= 2 && t.extraButtons.every((b) => text(b?.title, 20) && goodLink(b.link))));

const goodAuto = (a) => a == null || (typeof a.messages === "boolean" && typeof a.comments === "boolean" && !Number.isNaN(Date.parse(a.since))
  && Array.isArray(a.commentReplies) && a.commentReplies.length <= 5 && a.commentReplies.every((s) => text(s, 300)));

function goodLink(value) {
  if (typeof value !== "string" || value.length > 1000) return false;
  try {
    const url = new URL(value);
    return url.protocol === "https:" && !url.username && !url.password;
  } catch { return false; }
}
const UUID = /^[0-9A-Fa-f-]{36}$/;
const goodReel = (r) => !!r && UUID.test(r.id) && typeof r.on === "boolean" && typeof r.followersOnly === "boolean"
  && (r.any == null || typeof r.any === "boolean") && (r.like == null || typeof r.like === "boolean") && (text(r.keyword, 50) || (r.any === true && r.keyword === "")) && goodLink(r.link) && !Number.isNaN(Date.parse(r.since))
  && Array.isArray(r.mediaIds) && r.mediaIds.length <= 10 && r.mediaIds.every((m) => /^\d{1,40}$/.test(m))
  && (r.pageIds == null || (Array.isArray(r.pageIds) && r.pageIds.length <= 10 && r.pageIds.every((m) => /^\d{1,40}$/.test(m))))
  && (r.videoIds == null || (Array.isArray(r.videoIds) && r.videoIds.length <= 10 && r.videoIds.every((v) => /^[\w-]{1,40}$/.test(v))));

const json = (data, status = 200) => Response.json(data, { status, headers: { "Cache-Control": "no-store" } });
const refuse = (error) => json({ ok: false, error }, 400);

const FILE = /^[0-9a-f]{32}$/;
const goodPost = (p) => !!p && UUID.test(p.reel) && Object.hasOwn(platforms, p.platform) && Number.isSafeInteger(p.attempt) && p.attempt > 0
  && (p.account == null || /^\d{1,40}$/.test(p.account)) && !Number.isNaN(Date.parse(p.due)) && typeof p.caption === "string" && p.caption.length <= 2200
  && (p.firstComment == null || (p.platform === "instagram" && text(p.firstComment, 2200)))
  && (p.images == null ? FILE.test(p.video) && (p.cover === null || FILE.test(p.cover))
    : p.platform === "instagram" && p.video == null && p.cover == null && Array.isArray(p.images) && p.images.length >= 2 && p.images.length <= 10 && p.images.every((f) => FILE.test(f)));

/// Addresses with a name in them.
const named = [
  [/^PUT \/files\/([0-9a-f]{32})\/(\d{1,3}|meta)$/, async (env, req, [id, part]) => {
    const until = Number(req.headers.get("x-until")) - Date.now() / 1000;
    const expirationTtl = Math.round(Math.min(Math.max(until || 3 * 86400, 3600), 40 * 86400));
    try { await env.VIDEOS.put(`${id}:${part}`, req.body, { expirationTtl }); } catch (error) {
      console.log(`file: ${error.message}`);
      return json({ ok: false, error: "full" }, 507);  // the free space, or the day's writes, are used up
    }
    return json({ ok: true });
  }],
  [/^DELETE \/files\/([0-9a-f]{32})$/, async (env, req, [id]) => {
    const pieces = Math.trunc(Number(new URL(req.url).searchParams.get("pieces"))) || 0;
    await dropFile(env, id, Math.min(Math.max(pieces, 0), 200));
    return json({ ok: true });
  }],
  /// For good. Only a reel that this service put on the page that is connected now.
  [/^DELETE \/page-media\/(\d{1,40})$/, async (env, _req, [id]) => {
    const db = await database(env);
    const ours = await db.prepare("SELECT account FROM posts WHERE platform = 'facebook' AND state = 'published' AND external_id = ?").bind(id).first();
    if (!ours) return refuse("not ours");
    const account = await unseal(env, (await settings(env, "facebook"))[0]);
    if (!account) return refuse("not connected");
    if (ours.account && ours.account !== account.pageId) return refuse("other account");
    try {
      const { success } = await graph(page(account), "DELETE", id);
      if (!success) return refuse("refused");
    } catch (error) {
      if (error.expired || error.forbidden) return refuse(error.expired ? "expired" : "permission");
      if (!error.code || error.temporary) return refuse("unreachable");
      // It may have been deleted there, or by a try whose answer was lost. Only the whole list of the page it was put on says so.
      const left = error.code === 100 && ours.account ? await everyone(page(account), `${account.pageId}/video_reels`, "id").catch(() => null) : null;
      if (!left || left.length >= 300 || left.some((v) => String(v.id) === id)) return refuse("refused");
    }
    // Its number stays, for a try after a lost answer. Nothing counts it or answers on it any more.
    await db.batch([
      db.prepare("UPDATE posts SET error = 'removed' WHERE platform = 'facebook' AND external_id = ?").bind(id),
      db.prepare("DELETE FROM media WHERE id = ?").bind(id), db.prepare("DELETE FROM numbers WHERE media = ?").bind(id),
    ]);
    return json({ ok: true });
  }],
  [/^PUT \/posts\/([0-9A-Fa-f-]{36})$/, async (env, req, [id]) => {
    const p = await req.json().catch(() => null);
    if (!goodPost(p)) return refuse("post");
    const account = idOf((await connected(env))[p.platform]);
    if (p.account != null && p.account !== account) return refuse("other account");
    const db = await database(env), due = Date.parse(p.due);
    const before = await db.prepare("SELECT attempt, state FROM posts WHERE id = ?").bind(id).first();
    if (!before || (p.attempt > before.attempt && !["publishing", "confirming", "published", "unknown"].includes(before.state))) {
      // Another platform may have finished with them, or this may be a new service.
      const files = await Promise.all([p.video, p.cover, ...(p.images || [])].map((f) => !f || env.VIDEOS.get(`${f}:meta`, "json")));
      if (!files.every(Boolean)) return refuse("no file");
    }
    // A newer order takes the place of an older one, but never of one that has started.
    await db.prepare(
      `INSERT INTO posts (id, reel, platform, attempt, due, state, touched, caption, video, cover, account, images, first_comment) VALUES (?, ?, ?, ?, ?, 'waiting', ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (id) DO UPDATE SET reel = excluded.reel, platform = excluded.platform, attempt = excluded.attempt, due = excluded.due, state = 'waiting',
         touched = excluded.touched, caption = excluded.caption, video = excluded.video, cover = excluded.cover, tries = 0, container = NULL, error = NULL, looked = 0, account = excluded.account, images = excluded.images,
         first_comment = excluded.first_comment, commenting = NULL
       WHERE excluded.attempt > posts.attempt AND posts.state NOT IN ('publishing', 'confirming', 'published', 'unknown')`,
    ).bind(id, p.reel, p.platform, p.attempt, due, new Date().toISOString(), p.caption, p.video ?? null, p.cover ?? null, account, p.images ? JSON.stringify(p.images) : null, p.firstComment ?? null).run();
    const now = await db.prepare("SELECT attempt, state FROM posts WHERE id = ?").bind(id).first();
    const taken = now.attempt === p.attempt && now.state !== "cancelled";
    return json({ ok: taken, state: now.state, attempt: now.attempt }, taken ? 200 : 409);
  }],
  [/^DELETE \/posts\/([0-9A-Fa-f-]{36})$/, async (env, req, [id]) => {
    const attempt = Math.trunc(Number(new URL(req.url).searchParams.get("attempt")));
    if (!(attempt > 0)) return refuse("attempt");
    const db = await database(env);
    const sure = new URL(req.url).searchParams.get("sure") === "1";
    if (sure) {
      // The user looked, and the platform is asked once more: what comes next may be a second post.
      const post = await db.prepare("SELECT * FROM posts WHERE id = ? AND state = 'unknown'").bind(id).first();
      const account = post && (await connected(env))[post.platform];
      if (account && await platforms[post.platform].check(account, post).catch(() => null) === "published") {
        const platform = platforms[post.platform];
        await out(env, account, platform, post, new Date(), await platform.find(env, account, post).catch(() => null));
      }
    }
    // Written even when the order never came: it may still be on its way.
    await db.prepare(
      `INSERT INTO posts (id, reel, platform, attempt, due, state, touched) VALUES (?, '', '', ?, 0, 'cancelled', ?)
       ON CONFLICT (id) DO UPDATE SET state = 'cancelled', attempt = excluded.attempt, touched = excluded.touched
       WHERE excluded.attempt >= posts.attempt AND (posts.state IN ('waiting', 'preparing', 'ready', 'failed', 'missed', 'cancelled') OR (posts.state = 'unknown' AND ?))`,
    ).bind(id, attempt, new Date().toISOString(), sure ? 1 : 0).run();
    const now = await db.prepare("SELECT state, attempt, video, cover, images FROM posts WHERE id = ?").bind(id).first();
    if (now.state !== "cancelled") return json({ ok: false, state: now.state, attempt: now.attempt }, 409);
    // Taken back to be changed: the same video will most likely go out. If it does not, it runs out by itself.
    const kept = new URL(req.url).searchParams.get("keep") === "1";
    if (!kept) await dropFiles(env, now);
    return json({ ok: true, kept });
  }],
];

const routes = {
  /// Whole days, oldest first. `more`: ask again from the day after the last one.
  async "GET /numbers"(env, _body, url) {
    const since = url.searchParams.get("since") || "";
    if (!/^\d{4}-\d\d-\d\d$/.test(since)) return refuse("since");
    const db = await database(env), most = 2000;
    let { results: numbers } = await db.prepare("SELECT day, media, views, reach, saves, shares, likes, comments FROM numbers WHERE day >= ? ORDER BY day, media LIMIT ?").bind(since, most + 1).all();
    const more = numbers.length > most;
    if (more) { const cut = numbers.at(-1).day; numbers = numbers.filter((n) => n.day !== cut); }
    const { results: days } = await db.prepare("SELECT day, followers FROM days ORDER BY day DESC LIMIT 400").all();
    const { results: pageDays } = await db.prepare("SELECT day, followers FROM page_days ORDER BY day DESC LIMIT 800").all();
    const { results: past } = await db.prepare("SELECT platform, day, views, followers FROM past_days ORDER BY day DESC LIMIT 1000").all();
    const { results: media } = await db.prepare("SELECT id, platform, caption, permalink, at FROM media ORDER BY at DESC LIMIT 700").all();
    const [state, online] = await settings(env, "measure", "online");
    return json({ ok: true, more, online, account: state?.account ?? null, page: state?.page ?? null, pageRefused: !!state?.pageRefused, refused: !!state?.refused, days: days.reverse(), pageDays: pageDays.reverse(), past: past.reverse(), media, numbers });
  },
  async "GET /posts"(env) {
    const db = await database(env);
    // Its name changes when the database is a new one, and then "not in the list" says nothing about what went out.
    await db.prepare("INSERT OR IGNORE INTO settings (key, value) VALUES ('store', ?)").bind(JSON.stringify(crypto.randomUUID())).run();
    const [store] = await settings(env, "store");
    const { results } = await db.prepare("SELECT id, attempt, state, external_id, url, error, published_at FROM posts ORDER BY touched DESC LIMIT 500").all();
    return json({ ok: true, store, posts: results.map((p) => ({ id: p.id, attempt: p.attempt, state: p.state === "confirming" ? "publishing" : p.state, externalId: p.external_id, url: p.url, error: p.error, publishedAt: p.published_at })) });
  },
  async "PUT /facebook"(env, body) {
    if (!text(body?.token, 2000) || !/^\d{1,40}$/.test(body.pageId) || !(body.appSecret == null || text(body.appSecret, 200))) return refuse("incomplete");
    const { name, error } = await connectPage(env, body);
    return error ? refuse(error) : json({ ok: true, name });
  },
  async "DELETE /facebook"(env) {
    await (await database(env)).prepare("DELETE FROM settings WHERE key IN ('facebook', 'facebookExpired')").run();
    await endVisit(env);
    return json({ ok: true });
  },
  /// Answers under the page's comments. Facebook tells us about them only after the page agrees to it.
  async "PUT /page-replies"(env) {
    const [sealed, old] = await settings(env, "facebook", "pageReplies"), account = await unseal(env, sealed);
    if (!account) return refuse("not connected");
    try {
      const { success } = await graph(page(account), "POST", `${account.pageId}/subscribed_apps`, { query: { subscribed_fields: "feed,messages,messaging_postbacks" } });
      if (!success) return refuse("refused");
    } catch (error) { return refuse(error.expired ? "expired" : error.forbidden ? "permission" : error.code ? "refused" : "unreachable"); }
    if (old?.page !== account.pageId) await (await database(env)).prepare("DELETE FROM settings WHERE key IN ('pageCheck', 'pageHeard', 'pageBlocked')").run();
    // Comments from before the first time are left alone.
    await setSetting(env, "pageReplies", { page: account.pageId, since: old?.page === account.pageId ? old.since : Date.now() });
    return json({ ok: true });
  },
  async "DELETE /page-replies"(env) {
    // The page goes on telling us, and nobody listens. Its subscription is not ours alone: Instagram's can hang on it.
    await (await database(env)).prepare("DELETE FROM settings WHERE key IN ('pageReplies', 'pageCheck', 'pageHeard', 'pageBlocked')").run();
    return json({ ok: true });
  },
  async "GET /page-media"(env) {
    const account = await unseal(env, (await settings(env, "facebook"))[0]);
    if (!account) return refuse("not connected");
    try {
      const data = await everyone(page(account), `${account.pageId}/video_reels`, "id,description,created_time");
      return json({ ok: true, media: data.map((v) => ({ id: String(v.id), caption: v.description || "", permalink: `https://www.facebook.com/reel/${v.id}` })) });
    } catch (error) { return refuse(error.expired ? "expired" : "unreachable"); }
  },
  /// Used from here, and never told to anyone: the status only says which one it is.
  async "PUT /youtube"(env, body) {
    const { clientId, clientSecret, refreshToken, channelId, key } = body || {};
    if (![clientId, clientSecret, refreshToken, key].every((s) => text(s, 2000)) || !/^[\w-]{1,64}$/.test(channelId)) return refuse("incomplete");
    const [old] = await settings(env, "youtubeState");
    // The same channel goes on from where it stopped. Comments from before the first time are left alone.
    const kept = old?.channel === channelId ? { since: old.since, seen: old.seen } : { since: Date.now() };
    await saveSealed(env, "youtube", { clientId, clientSecret, refreshToken, channelId });
    await setSetting(env, "youtubeState", { ...kept, channel: channelId, key, state: "on" });
    return json({ ok: true });
  },
  async "DELETE /youtube"(env) {
    await (await database(env)).prepare("DELETE FROM settings WHERE key IN ('youtube', 'youtubeState')").run();
    return json({ ok: true });
  },
  async "PUT /rules"(env, body) {
    if (!goodTexts(body?.texts) || !goodAuto(body.auto)) return refuse("texts");
    if (!Array.isArray(body.reels) || body.reels.length > 1000) return refuse("reels");
    // One bad line must not stop the others, or keep a reel that was just turned off answering.
    const [reels, bad] = [body.reels.filter(goodReel), body.reels.filter((r) => !goodReel(r))];
    // The app may not have heard yet that a reel is out, and its first comments would find no word.
    const page = idOf(await unseal(env, (await settings(env, "facebook"))[0]));
    const out = (await (await database(env)).prepare("SELECT reel, platform, external_id FROM posts WHERE (platform = 'instagram' OR (platform = 'facebook' AND (account IS NULL OR account = ?))) AND state = 'published' AND external_id IS NOT NULL AND error IS NOT 'removed'").bind(page).all()).results;
    for (const { reel, platform, external_id: id } of out) {
      const rule = reels.find((r) => r.id === reel), where = platform === "instagram" ? "mediaIds" : "pageIds";
      if (rule && !rule[where]?.includes(id)) rule[where] = [...(rule[where] || []), id];
    }
    await setSetting(env, "rules", { at: crypto.randomUUID(), texts: body.texts, auto: body.auto ?? null, reels });
    return json({ ok: true, reels: reels.length, bad: bad.map((r) => String(r?.id ?? "").slice(0, 36)) });
  },
  async "PUT /connection"(env, body) {
    const { host, userId, token, appSecret, appId = "" } = body || {};
    const own = host === HOSTS[0];  // an Instagram token knows its own account
    if (!HOSTS.includes(host) || !(own || /^\d{1,40}$/.test(userId)) || !text(token, 2000) || !text(appSecret, 200) || !/^\d{0,40}$/.test(appId)) return refuse("incomplete");
    const { error, ...done } = await connectInstagram(env, { host, userId, token, appSecret, appId });
    return error ? refuse(error) : json({ ok: true, ...done });
  },
  async "DELETE /connection"(env) {
    await (await database(env)).prepare("DELETE FROM settings WHERE key IN ('connection', 'check', 'heard')").run();
    await endVisit(env);
    return json({ ok: true });
  },
  /// Tried when it is pasted, so that a wrong one is known at once. Nothing is kept. Meta publishes no app without a
  /// privacy page, and this is the only setting it takes from here.
  async "PUT /login-app"(env, body, url) {
    const { appId, appSecret } = body ?? {};
    if (!isNumber(appId) || !text(appSecret, 200)) return refuse("incomplete");
    const app = { host: HOSTS[1], token: `${appId}|${appSecret}` };
    try {
      const { privacy_policy_url: has } = await graph(app, "GET", appId, { query: { fields: "privacy_policy_url" } });
      const privacy = !!has || await graph(app, "POST", appId, { query: { privacy_policy_url: `${url.origin}/privacy` } }).then((r) => r.success === true, () => false);
      return json({ ok: true, privacy });
    } catch (error) { return refuse(!error.code || error.temporary ? "unreachable" : "secret"); }
  },
  /// The signals can be set up at Meta after the account is connected.
  async "PUT /listen"(env) {
    const account = await unseal(env, (await settings(env, "connection"))[0]);
    if (!account) return refuse("not connected");
    const live = await listen(account);
    if (live === null) return refuse("unreachable");
    await setSetting(env, "heard", { ...(await settings(env, "heard"))[0], live });
    return json({ ok: true, live });
  },
  /// Where to send the user: Meta's own page, for the customer's own app, with everything chosen. What was given once is
  /// kept sealed, so the next time only `place` is needed.
  async "PUT /login"(env, body, url) {
    const place = body?.place;
    if (!["instagram", "facebook"].includes(place)) return refuse("place");
    const [mine, other] = place === "instagram" ? ["loginInstagram", "loginFacebook"] : ["loginFacebook", "loginInstagram"];
    const [known, another, connection] = await Promise.all((await settings(env, mine, other, "connection")).map((s) => unseal(env, s)));
    let app = known;
    if (body.appId != null) {
      const appSecret = body.appSecret ?? [known, another, connection].find((a) => a?.appId === body.appId)?.appSecret;
      app = { appId: body.appId, appSecret, ...(place === "instagram" ? { configId: body.configId ?? known?.configId } : {}) };
    }
    if (!isNumber(app?.appId) || !text(app.appSecret, 200) || (place === "instagram" && !isNumber(app.configId))) return refuse("incomplete");
    const [id, state] = [crypto.randomUUID(), crypto.randomUUID().replaceAll("-", "")];
    await endVisit(env);
    await saveSealed(env, "loginKey", { id, app });
    await setSetting(env, "login", { id, place, state, until: Date.now() + LOGIN });
    const query = { client_id: app.appId, redirect_uri: `${url.origin}/connected`, response_type: "code", state };
    // Without the last one, Meta goes on as the Facebook user it knows, and lists only the accounts of their businesses.
    return json({ ok: true, url: place === "instagram"
      ? `https://www.facebook.com/dialog/oauth?${new URLSearchParams({ ...query, config_id: app.configId, prompt: "login" })}`
      : `https://www.facebook.com/${GRAPH}/dialog/oauth?${new URLSearchParams({ ...query, scope: PAGE_SCOPES })}` });
  },
  async "GET /login"(env) {
    const [login] = await settings(env, "login");
    const isOver = !login || Date.now() > login.until;
    if (isOver) await endVisit(env);
    const { place = null, name = null, error = null, choices = [] } = isOver ? {} : login;
    return json({ ok: true, place, state: isOver ? "none" : login.state ? "waiting" : error ? "failed" : choices.length ? "choose" : name === null ? "waiting" : "done", name, error, choices });
  },
  async "PUT /login-choice"(env, body) {
    const [login, sealed] = await settings(env, "login", "loginKey"), key = await unseal(env, sealed);
    if (!key || !login?.choices?.some((c) => c.id === body?.id) || Date.now() > login.until) return refuse("choice");
    if (key.id !== login.id || !key.token) return refuse("choice");
    const { error, ...done } = await finishLogin(env, login, key, body.id);
    return error ? refuse(error) : json({ ok: true, ...done });
  },
  async "DELETE /login-visit"(env) {
    await endVisit(env);
    return json({ ok: true });
  },
  /// The keys of the app itself. Taking an account away leaves them, so that it can come back with the button.
  async "DELETE /login"(env) {
    await (await database(env)).prepare("DELETE FROM settings WHERE key IN ('login', 'loginKey', 'loginInstagram', 'loginFacebook')").run();
    return json({ ok: true });
  },
  async "GET /status"(env) {
    const [sealed, rules, check, heard, sealedPage, facebookExpired, youtube] = await settings(env, "connection", "rules", "check", "heard", "facebook", "facebookExpired", "youtubeState");
    const [pageReplies, pageCheck, pageHeard, pageBlocked] = await settings(env, "pageReplies", "pageCheck", "pageHeard", "pageBlocked");
    const [account, facebook] = await Promise.all([unseal(env, sealed), unseal(env, sealedPage)]);
    const logins = await Promise.all((await settings(env, "loginInstagram", "loginFacebook")).map((s) => unseal(env, s)));
    const last = await (await database(env)).prepare("SELECT at FROM log WHERE result = 'file_sent' ORDER BY id DESC LIMIT 1").first("at");
    return json({
      ok: true, version: VERSION, connected: !!account, username: account?.username ?? null, account: idOf(account), page: idOf(facebook), facebook: facebook?.name ?? null, facebookExpired: !!facebookExpired, connectedAt: account?.connectedAt ?? null, lastCheck: check?.lastCheck ?? null,
      live: heard?.live ?? false, lastEvent: heard?.lastEvent ?? null, badSignature: heard?.badSignature ?? null, lastReply: last, problem: check?.problem ?? null, reels: rules?.reels.length ?? 0,
      pageSigned: !!(account || facebook?.appSecret),
      // Those that need only the button. And the app Instagram is on, which a page can share.
      logins: { instagram: logins[0]?.appId ?? null, facebook: logins[1]?.appId ?? null }, app: logins[0]?.appId ?? (account?.appId || null),
      pageReplies: facebook && pageReplies?.page === facebook.pageId ? { heard: pageHeard, problem: pageBlocked ? "messages" : pageCheck?.page === facebook.pageId ? pageCheck.problem : null } : null,
      youtube: youtube && { key: youtube.key, state: youtube.state },
    });
  },
  async "GET /log"(env, _body, url) {
    const after = Math.max(0, Math.trunc(Number(url.searchParams.get("after"))) || 0);
    const { results } = await (await database(env)).prepare("SELECT id, reel, username, text, result, at FROM log WHERE id > ? ORDER BY id LIMIT 200").bind(after).all();
    return json({ ok: true, rows: results });
  },
  /// Someone asked to be forgotten. Their comments' numbers stay, so they are not answered a second time.
  async "DELETE /person"(env, _body, url) {
    const username = url.searchParams.get("username");
    if (!text(username, 100)) return refuse("username");
    const db = await database(env);
    await db.batch([db.prepare("DELETE FROM log WHERE username = ?").bind(username), 
      // Those with a person's number in them go whole. The rest only lose the name: a comment is not answered twice.
      db.prepare("DELETE FROM claims WHERE json_extract(about, '$.username') = ? AND substr(comment_id, 1, 2) IN ('a:', 'f:', 'g:', 'n:', 't:', 'y:')").bind(username),
      db.prepare("UPDATE claims SET about = NULL, state = CASE WHEN substr(state, 1, 5) = 'again' THEN 'answered' ELSE state END WHERE json_extract(about, '$.username') = ?").bind(username)]);
    return json({ ok: true });
  },
  async "GET /media"(env) {
    const account = await unseal(env, (await settings(env, "connection"))[0]);
    if (!account) return refuse("not connected");
    try {
      const { data = [] } = await graph(account, "GET", `${account.userId}/media`, { query: { fields: "id,caption,permalink,timestamp", limit: "50" } });
      return json({ ok: true, media: data.map((m) => ({ id: String(m.id), caption: m.caption || "", permalink: m.permalink || "", at: new Date(m.timestamp).toISOString() })) });
    } catch (error) { return refuse(error.expired ? "expired" : "unreachable"); }
  },
};

async function connectPage(env, { token: given, pageId, appSecret: secret }) {
  try {
    // The page's own key, made from the user's. It is the only one kept.
    const { name = "", access_token: token } = await graph({ host: HOSTS[1], token: given }, "GET", pageId, { query: { fields: "name,access_token" } });
    if (!token) return { error: "refused" };
    // A key made from one that lasts an hour ends with it, days before the first reel is due.
    const { data } = await graph({ host: HOSTS[1], token: given }, "GET", "debug_token", { query: { input_token: token } }).catch(() => ({}));
    if (data?.expires_at > 0 && data.expires_at * 1000 < Date.now() + 7 * DAY) return { error: "short" };
    // Not typed again for the same page: it is still on the same app.
    const old = await unseal(env, (await settings(env, "facebook"))[0]);
    const appSecret = secret ?? (old?.pageId === pageId ? old.appSecret : undefined);
    await saveSealed(env, "facebook", { token, pageId, name, ...(appSecret ? { appSecret } : {}) });
    await setSetting(env, "facebookExpired", false);
    // It may be on another app now, which was never asked to tell us about the comments.
    const [replies, login, connection] = await Promise.all((await settings(env, "pageReplies", "loginFacebook", "connection")).map((s, i) => (i ? unseal(env, s) : s)));
    const was = (old ? old.appSecret : login?.appSecret) ?? connection?.appSecret;
    if (was !== (appSecret ?? connection?.appSecret)) await (await database(env)).prepare("DELETE FROM settings WHERE key = 'pageHeard'").run();
    if (replies?.page === pageId) await graph(page({ token, pageId }), "POST", `${pageId}/subscribed_apps`, { query: { subscribed_fields: "feed,messages,messaging_postbacks" } }).catch(() => {});
    return { name };
  } catch (error) { return { error: whyNot(error) }; }
}
const isNumber = (n) => typeof n === "string" && /^\d{1,40}$/.test(n);
const whyNot = (error) => (error.expired ? "expired" : error.code ? "refused" : "unreachable");

/// null: nobody answered, which is not a no.
const listen = (account) => graph(account, "POST", `${account.userId}/subscribed_apps`, { query: { subscribed_fields: "comments,messages,messaging_postbacks" } })
  .then((r) => r.success === true, (error) => (!error.code || error.temporary ? null : false));

async function connectInstagram(env, { host, userId, token, appSecret, appId }) {
  const at = new Date().toISOString(), own = host === HOSTS[0];
  const account = { host, userId, token, appSecret, appId, connectedAt: at, renewedAt: at };
  try {
    const found = await graph(account, "GET", own ? "me" : userId, { query: { fields: own ? "user_id,username" : "username" } });
    if (own) account.userId = String(found.user_id || "");
    account.username = found.username || "";
    if (!/^\d{1,40}$/.test(account.userId)) return { error: "refused" };
  } catch (error) { return { error: whyNot(error) }; }
  // Without this nothing tells us who pressed the button. It can be put right at Meta later, so it does not stop the
  // connection, and the status says so.
  const live = await listen(account) === true;
  const before = await unseal(env, (await settings(env, "connection"))[0]);
  await saveSealed(env, "connection", account);
  if (before && before.userId !== account.userId) {
    // They were approved for the other account.
    await (await database(env)).prepare("UPDATE posts SET state = 'failed', error = 'other account', touched = ? WHERE platform = 'instagram' AND state IN ('waiting', 'preparing', 'ready')").bind(at).run();
  }
  await setSetting(env, "heard", { live, lastEvent: null, badSignature: null });
  const db = await database(env);
  await db.batch([db.prepare("DELETE FROM settings WHERE key = 'check'"), db.prepare("UPDATE claims SET at = '' WHERE state = 'refused'")]);
  return { username: account.username, live };
}

// ---- Coming back from Meta's page

const PAGE_SCOPES = "pages_show_list,pages_read_engagement,pages_manage_posts,pages_manage_engagement,pages_read_user_content,pages_manage_metadata,pages_messaging,read_insights";

const endVisit = async (env) => (await database(env)).prepare("DELETE FROM settings WHERE key IN ('login', 'loginKey')").run();
/// What came of a visit, unless the user has ended it or begun another. Returns whether it was still this one.
const tell = async (env, { id, place, until }, news) =>
  (await (await database(env)).prepare("UPDATE settings SET value = ? WHERE key = 'login' AND json_extract(value, '$.id') = ?").bind(JSON.stringify({ id, place, until, ...news }), id).run()).meta.changes > 0;

/// `key`: the app and the key its owner has just been given.
async function finishLogin(env, visit, { app, token }, id) {
  if (!(await tell(env, visit, {}))) return { error: "cancelled" };
  const isInstagram = visit.place === "instagram";
  const done = isInstagram
    ? await connectInstagram(env, { host: HOSTS[1], userId: id, token, appSecret: app.appSecret, appId: app.appId })
    : await connectPage(env, { token, pageId: id, appSecret: app.appSecret });
  // Only an app that Meta took is kept for the next time.
  if (!done.error) await saveSealed(env, isInstagram ? "loginInstagram" : "loginFacebook", app);
  await (await database(env)).prepare("DELETE FROM settings WHERE key = 'loginKey'").run();
  await tell(env, { ...visit, until: Date.now() + LOGIN }, done.error ? { error: done.error } : { name: done.username ?? done.name });
  return done;
}

async function useCode(env, visit, code, redirect) {
  const key = await unseal(env, (await settings(env, "loginKey"))[0]), { place } = visit;
  if (key?.id !== visit.id) return { error: "cancelled" };
  const { app } = key, meta = { host: HOSTS[1] }, who = { client_id: app.appId, client_secret: app.appSecret };
  try {
    let { access_token: token } = await graph(meta, "GET", "oauth/access_token", { auth: false, query: { ...who, redirect_uri: redirect, code } });
    // The page's key lasts only when it is made from one that lasts. A configuration's key says itself how long it does.
    if (place === "facebook") ({ access_token: token } = await graph(meta, "GET", "oauth/access_token", { auth: false, query: { ...who, grant_type: "fb_exchange_token", fb_exchange_token: token } }));
    const [path, fields] = place === "instagram" ? ["me/assigned_instagram_accounts", "id,username"] : ["me/accounts", "id,name"];
    const { data = [] } = await graph({ ...meta, token }, "GET", path, { query: { fields, limit: "100" } });
    const choices = data.map((a) => ({ id: String(a.id), name: a.username || a.name || "" })).filter((a) => /^\d{1,40}$/.test(a.id));
    if (!choices.length) return { error: "no account" };
    if (choices.length === 1) return finishLogin(env, visit, { app, token }, choices[0].id);
    // Said first: whoever has ended the visit must not find its key again.
    if (await tell(env, { ...visit, until: Date.now() + LOGIN }, { choices })) await saveSealed(env, "loginKey", { id: visit.id, app, token });
    return { choices };
  } catch (error) { return { error: whyNot(error) }; }
}

/// Anyone can open this address, so it does nothing without the word that only the user's own browser was given.
async function comeBack(env, url) {
  const [login] = await settings(env, "login"), state = url.searchParams.get("state"), code = url.searchParams.get("code");
  const said = url.searchParams.get("error");
  if (!login?.state || Date.now() > login.until || !(await sameSecret(state, login.state)) || !(said || text(code, 2000))) return told(false, 400);
  // Once: whoever takes the word out goes on.
  const visit = { id: login.id, place: login.place, until: login.until };
  const { meta } = await (await database(env)).prepare("UPDATE settings SET value = ? WHERE key = 'login' AND value = ?").bind(JSON.stringify(visit), JSON.stringify(login)).run();
  if (!meta.changes) return told(false, 400);
  const done = said ? { error: "cancelled" } : await useCode(env, visit, code, `${url.origin}/connected`);
  if (done.error) await tell(env, visit, { error: done.error });
  return told(!done.error, 200);
}

/// Nothing from the address is written in it.
const told = (isGood, status) => new Response(`<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Reel Studio</title>
<style>body{font:18px/1.7 system-ui;display:grid;place-content:center;min-height:90vh;margin:0;text-align:center;color-scheme:light dark}h1{font-size:26px;margin:0}</style>
<h1>${isGood ? "تمام، ارجع للتطبيق" : "الربط ما كملش"}</h1><p>${isGood ? "تقدر تقفل الصفحة دي." : "ارجع للتطبيق ودوس «اربط» تاني."}</p></html>`, {
  status, headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store", "Referrer-Policy": "no-referrer", "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'" },
});

const PRIVACY = `<!doctype html><html lang="ar" dir="rtl"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>سياسة الخصوصية</title>
<h1>سياسة الخصوصية</h1>
<p>الخدمة دي بيشغلها صاحب حساب إنستجرام أو صفحة فيسبوك اللي علّقت عنده، عشان ترد على التعليقات وتبعت الملف المطلوب.</p>
<p>بنحفظ اسم المستخدم ورقم حسابه عند المنصة ونص التعليق ونتيجة الرد، عشان مانبعتش نفس الرسالة مرتين. الرسايل الخاصة بنقراها عشان نعرف طلبت ملف ولا لأ، ومش بنحفظ نصها. البيانات بتتمسح لوحدها بعد 90 يوم، ومش بنبيعها أو نشاركها مع حد.</p>
<p>لو عايز بياناتك تتمسح قبل كده، ابعت رسالة خاصة لصاحب الحساب واطلب ده، وهو يقدر يمسحها.</p></html>`;

const nothing = (status) => new Response(null, { status });

async function receive(req, env, ctx, url) {
  if (req.method === "GET") {
    const ok = url.searchParams.get("hub.mode") === "subscribe" && await sameSecret(url.searchParams.get("hub.verify_token"), env.VERIFY_TOKEN);
    return ok ? new Response(url.searchParams.get("hub.challenge") || "", { headers: { "Content-Type": "text/plain" } }) : nothing(403);
  }
  if (req.method !== "POST") return nothing(405);
  // Anyone can call this address, so nothing is read before its size is known.
  if (!/^\d+$/.test(req.headers.get("content-length") || "")) return nothing(411);
  if (Number(req.headers.get("content-length")) > 256 * 1024) return nothing(413);
  const raw = await req.arrayBuffer();
  if (raw.byteLength > 256 * 1024) return nothing(413);
  const [sealed, rules, heard] = await settings(env, "connection", "rules", "heard");
  const account = await unseal(env, sealed);
  const pages = (await unseal(env, (await settings(env, "facebook"))[0]))?.appSecret;
  const own = pages === account?.appSecret ? undefined : pages;  // on one app, it speaks for both
  if (!account && !own) return nothing(403);
  const signature = req.headers.get("x-hub-signature-256");
  // The page can be on another app of Meta's, and then only that one speaks for it, and for nothing else.
  const isPages = await validSignature(raw, signature, own);
  if (!isPages && !account) return nothing(403);
  const isMeta = isPages || await validSignature(raw, signature, account.appSecret);
  // Written once an hour at most. No good one and only bad ones means the app's secret was copied wrong.
  const what = isMeta ? "lastEvent" : "badSignature";
  if (!isPages && Date.now() - new Date(heard?.[what] || 0) > HOUR) await setSetting(env, "heard", { ...heard, [what]: new Date().toISOString() });
  if (!isMeta) return nothing(403);
  let body;
  try { body = JSON.parse(new TextDecoder().decode(raw)); } catch { return nothing(400); }
  if (body?.object !== "page" && isPages) return new Response("ok");
  if (body?.object === "page") {
    if (own && !isPages) return nothing(403);
    const found = rules && await pageAt(env);
    if (found) {
      const [last] = await settings(env, "pageHeard");
      if (Date.now() - new Date(last || 0) > HOUR) await setSetting(env, "pageHeard", new Date().toISOString());
      ctx.waitUntil(pageWebhook(env, body, found, rules).catch((error) => console.log(`page webhook: ${error.message}`)));
    }
    return new Response("ok");
  }
  // Meta sends a slow one again, so it is answered first and worked on after.
  if (rules) ctx.waitUntil(webhook(env, body, account, rules).catch((error) => console.log(`webhook: ${error.message}`)));
  return new Response("ok");
}

export default {
  async scheduled(_event, env, ctx) {
    // Posts first. The two share one run's limits, so fewer comments are answered when there are posts.
    ctx.waitUntil((async () => {
      const busy = await publish(env).catch((error) => { console.log(`posts: ${error.message}`); return 1; });
      if (busy === Infinity) return;
      const looked = await sweep(env, new Date(), busy ? 4 : SENDS).catch((error) => { console.log(`check: ${error.message}`); return []; });
      if (looked) return;
      const asked = await answerYouTube(env).catch((error) => { console.log(`youtube: ${error.message}`); return null; });
      if (asked) return;
      const onPage = await sweepPage(env).catch((error) => { console.log(`page: ${error.message}`); return null; });
      // Numbers can wait for a minute with nothing else in it.
      if (!onPage) await measure(env).catch((error) => console.log(`numbers: ${error.message}`));
    })());
  },
  async fetch(req, env, ctx) {
    const url = new URL(req.url);
    if (url.pathname === "/webhook") return receive(req, env, ctx, url);
    if (req.method === "GET" && url.pathname === "/connected") return comeBack(env, url);
    if (req.method === "GET" && url.pathname === "/privacy") return new Response(PRIVACY, { headers: { "Content-Type": "text/html; charset=utf-8" } });
    const file = /^\/v\/([0-9a-f]{32})\.(?:mp4|jpg)$/.exec(url.pathname);
    if (file && ["GET", "HEAD"].includes(req.method)) return serve(req, env, file[1]);
    if (url.pathname === "/robots.txt") return new Response("User-agent: *\nAllow: /\n");
    const asked = `${req.method} ${url.pathname}`;
    const route = routes[asked], [pattern, handle] = named.find(([p]) => p.test(asked)) || [];
    if (!route && !pattern) return nothing(404);
    if (!(await sameSecret(req.headers.get("x-sync-key"), env.SYNC_KEY))) return nothing(403);
    if (pattern) return handle(env, req, pattern.exec(asked).slice(1));
    return route(env, req.method === "PUT" ? await req.json().catch(() => null) : null, url);
  },
};
