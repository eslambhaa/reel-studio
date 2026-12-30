import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { afterEach, beforeEach, test } from "node:test";
import service, { matches, resembles, sweep } from "../worker.js";
import { D1, refusal } from "./cloudflare.js";

const ID = "3F2504E0-4F89-41D3-9A0C-0305E82C3301", ID2 = "3F2504E0-4F89-41D3-9A0C-0305E82C3302";
const TOKEN = "IGSECRETTOKEN123", APP_SECRET = "app-secret-456", LINK = "https://example.com/guide";
const texts = {
  publicReplies: ["بعتلك رسالة"], opening: "أهلا، اضغط عشان الملف يوصلك", openingButton: "ابعتلي الملف",
  gate: "تابع الحساب واضغط تاني", gateButton: "تابعت", final: "اتفضل الملف", finalButton: "افتح الملف",
};
const reel = (patch = {}) => ({ id: ID, on: true, keyword: "إضاءة", link: LINK, followersOnly: true, since: "2026-12-01T00:00:00.000Z", mediaIds: ["17900000000000001"], ...patch });

let env, calls, ig, waiting, realFetch;
beforeEach(() => {
  env = { DB: new D1(), SYNC_KEY: "sync-key", TOKEN_KEY: "ab".repeat(32), VERIFY_TOKEN: "verify" };
  calls = []; waiting = [];
  ig = { follows: false, media: [], comments: {}, answer: () => null };
  realFetch = globalThis.fetch;
  globalThis.fetch = async (input, init = {}) => {
    const url = new URL(String(input)), path = url.pathname.replace(/^\/v\d+\.\d+\//, "").replace(/^\//, "");
    const call = { host: url.hostname, path, query: url.searchParams, body: init.body ? JSON.parse(init.body) : null, method: init.method || "GET", headers: init.headers };
    calls.push(call);
    const custom = await ig.answer(call);
    if (custom) return custom;
    if (path.endsWith("/messages")) return Response.json({ message_id: "mid" });
    if (path.endsWith("/replies")) return Response.json({ id: "r1" });
    if (path.endsWith("/subscribed_apps")) return Response.json({ success: true });
    if (path === "100/media") return Response.json({ data: ig.media });
    if (path.endsWith("/comments")) {
      const all = ig.comments[path.split("/")[0]] || [], from = Number(url.searchParams.get("after") || 0), next = from + 50;
      return Response.json({ data: all.slice(from, next), paging: next < all.length ? { cursors: { after: String(next) }, next: "x" } : {} });
    }
    if (url.searchParams.get("fields")?.includes("is_user_follow_business")) return Response.json({ username: "fan", is_user_follow_business: ig.follows });
    if (path === "100" || path === "me") return Response.json({ id: "100", user_id: "100", username: "creator" });
    return refusal(100);
  };
});
afterEach(() => { globalThis.fetch = realFetch; });

const ctx = { waitUntil: (p) => waiting.push(p) };
const send = (method, path, body, key = "sync-key") =>
  service.fetch(new Request(`https://s${path}`, { method, headers: { "x-sync-key": key }, body: body && JSON.stringify(body) }), env, ctx);
const read = async (...a) => (await send(...a)).json();
const connect = (patch = {}) => send("PUT", "/connection", { host: "graph.instagram.com", userId: "100", token: TOKEN, appSecret: APP_SECRET, appId: "", ...patch });
const ready = async (reels = [reel()], patch) => {
  assert.equal((await connect(patch)).status, 200);
  assert.equal((await send("PUT", "/rules", { texts, reels })).status, 200);
  calls.length = 0;
};
async function event(body, secret = APP_SECRET) {
  const raw = JSON.stringify(body);
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const sig = Buffer.from(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(raw))).toString("hex");
  const res = await service.fetch(new Request("https://s/webhook", { method: "POST", headers: { "x-hub-signature-256": `sha256=${sig}`, "content-length": String(Buffer.byteLength(raw)) }, body: raw }), env, ctx);
  await Promise.all(waiting.splice(0));
  return res.status;
}
const comment = (id, text = "عايز إضاءة", media = "17900000000000001", from = { id: "7", username: "fan" }) =>
  ({ entry: [{ id: "100", changes: [{ field: "comments", value: { id, text, media: { id: media }, from } }] }] });
const tap = (payload = `R:${ID}`) => ({ entry: [{ id: "100", messaging: [{ sender: { id: "7" }, postback: { payload } }] }] });
const messages = () => calls.filter((c) => c.path.endsWith("/messages"));
const results = async () => (await read("GET", "/log?after=0")).rows.map((r) => r.result);
const now = new Date("2026-12-27T12:00:00Z");
const written = (id, minutesAgo, text = "إضاءة", from = { id: "7", username: "fan" }) =>
  ({ id, text, from, timestamp: new Date(now - minutesAgo * 60_000).toISOString() });

test("rejects a wrong sync key, a bad signature, and a webhook before anyone connected", async () => {
  for (const [m, p] of [["GET", "/status"], ["GET", "/log"], ["GET", "/media"], ["PUT", "/rules"], ["PUT", "/connection"], ["DELETE", "/connection"]]) {
    assert.equal((await send(m, p, m === "PUT" ? {} : undefined, "wrong")).status, 403, `${m} ${p}`);
  }
  assert.equal(await event(comment("c1")), 403);
  await ready();
  assert.equal(await event(comment("c1"), "another-secret"), 403);
  assert.equal(messages().length, 0);
  const ask = (token) => service.fetch(new Request(`https://s/webhook?hub.mode=subscribe&hub.verify_token=${token}&hub.challenge=42`), env, ctx);
  assert.equal(await (await ask("verify")).text(), "42");
  assert.equal((await ask("no")).status, 403);
  assert.equal((await service.fetch(new Request("https://s/privacy"), env, ctx)).status, 200);
  assert.equal((await send("GET", "/other")).status, 404);
});

test("answers a matching comment once, publicly and privately", async () => {
  await ready();
  await Promise.all([event(comment("c1")), event(comment("c1"))]);
  assert.equal(messages().length, 1);
  assert.deepEqual(messages()[0].body.recipient, { comment_id: "c1" });
  assert.equal(messages()[0].body.message.attachment.payload.buttons[0].payload, `R:${ID}`);
  assert.ok(!JSON.stringify(messages()[0].body).includes(LINK), "the first message never holds the link");
  assert.deepEqual(calls.filter((c) => c.path === "c1/replies").map((c) => c.body), [{ message: "بعتلك رسالة" }]);
  const { rows } = await read("GET", "/log?after=0");
  assert.deepEqual(rows.map(({ reel, username, text, result }) => ({ reel, username, text, result })), [{ reel: ID, username: "fan", text: "عايز إضاءة", result: "sent" }]);
  assert.deepEqual((await read("GET", `/log?after=${rows[0].id}`)).rows, []);
});

test("an uncertain send is logged as failed and never repeated", async () => {
  await ready();
  ig.answer = (c) => { if (c.path.endsWith("/messages")) throw new TypeError("network"); };
  await event(comment("c1"));
  ig.answer = () => null;
  await event(comment("c1"));
  assert.equal(messages().length, 1);
  assert.equal(calls.filter((c) => c.path === "c1/replies").length, 0, "no public promise without a message");
  assert.deepEqual(await results(), ["failed"]);
});

test("a message Meta turned away is tried again after a while, three times at most", async () => {
  await ready();
  ig.media = [{ id: "17900000000000001", comments_count: 1 }];
  ig.comments["17900000000000001"] = [written("c1", 5)];
  let left = 1;
  ig.answer = (c) => (c.path.endsWith("/messages") && left-- > 0 ? refusal(-1, 400, 2534023) : null);
  const at = (minutes) => sweep(env, new Date(+now + minutes * 60_000));
  await at(0); await at(5);
  assert.equal(messages().length, 1, "not before ten minutes");
  assert.deepEqual(await results(), [], "nothing is said while it is still being tried");
  await at(15);
  assert.deepEqual([messages().length, await results()], [2, ["sent"]]);
  await at(120);
  assert.equal(messages().length, 2);

  ig.comments["17900000000000001"] = [written("c2", 5, "إضاءة", { id: "8", username: "other" })];
  left = 99;
  for (const minutes of [130, 145, 160, 215, 280, 400]) await at(minutes);
  assert.equal(messages().length, 5, "three tries for c2");
  assert.deepEqual(await results(), ["sent", "failed"]);
});

test("a send refused for its limit or its token is tried again later", async () => {
  await ready();
  for (const code of [4, 613, 190]) {
    ig.answer = (c) => (c.path.endsWith("/messages") ? refusal(code) : null);
    await event(comment("c1"));
  }
  assert.deepEqual(await results(), []);
  ig.answer = () => null;
  await event(comment("c1"));
  assert.deepEqual(await results(), ["sent"]);
});

test("keeps the link from people who do not follow, even when the check itself fails", async () => {
  await ready();
  await event(tap());
  ig.answer = (c) => (c.query.get("fields")?.includes("is_user_follow") ? refusal(1, 500) : null);
  await event(tap());
  assert.ok(messages().every((c) => !JSON.stringify(c.body).includes(LINK)));
  ig.answer = () => null; ig.follows = true;
  await event(tap());
  assert.equal(messages().at(-1).body.message.attachment.payload.buttons[0].url, LINK);
  assert.deepEqual(await results(), ["asked_to_follow", "asked_to_follow", "file_sent"]);
  await event(tap("R:../x")); await event(tap(`R:${ID2}`));
  assert.equal(messages().length, 3);
});

test("a reel for everyone skips the follow check, and one turned off still serves who already asked", async () => {
  await ready([reel({ followersOnly: false, on: false })]);
  await event(comment("c1"));
  assert.equal(messages().length, 0);
  await event(tap());
  assert.equal(messages()[0].body.message.attachment.payload.buttons[0].url, LINK);
});

test("ignores its own comments, other words, unknown reels and comments from before the rule", async () => {
  await ready();
  await event(comment("c1", "إضاءة", "17900000000000001", { id: "100", username: "creator" }));
  await event(comment("c2", "إضاءة", "17900000000000001", { id: "999", username: "creator" }));
  await event(comment("c3", "حلو جدا"));
  await event(comment("c4", "إضاءة", "17900000000000002"));
  ig.media = [{ id: "17900000000000001", comments_count: 1 }];
  await send("PUT", "/rules", { texts, reels: [reel({ since: "2026-12-27T11:50:00.000Z" })] });
  ig.comments["17900000000000001"] = [written("c5", 30)];
  await sweep(env, now);
  assert.equal(messages().length, 0);
});

test("matches the word the way people type it", () => {
  for (const text of ["إضاءة", "اضاءه", "عايز الإضاءة", "إضاءة!", "إِضاءة", "ابعت اضاءة لو سمحت"]) assert.ok(matches("إضاءة", text), text);
  for (const text of ["إضاءات", "الضوء", ""]) assert.ok(!matches("إضاءة", text), text);
  assert.ok(matches("Guide", "send GUIDE please"));
  assert.ok(!matches("Guide", "guides"));
  assert.ok(matches("c++", "c++"));
});

test("an empty list of reels stops every reply", async () => {
  await ready();
  assert.deepEqual(await read("PUT", "/rules", { texts, reels: [] }), { ok: true, reels: 0, bad: [] });
  await event(comment("c1"));
  assert.equal(messages().length, 0);
});

test("one bad reel is named and the others still work", async () => {
  await ready();
  const bad = [{ link: "http://example.com" }, { link: "javascript:alert(1)" }, { link: "https://u:p@example.com" }, { keyword: " " }, { keyword: "x".repeat(51) }, { mediaIds: ["../x"] }, { since: "yesterday" }, { followersOnly: "yes" }];
  for (const patch of bad) {
    const res = await send("PUT", "/rules", { texts, reels: [reel(), reel({ id: ID2, ...patch })] });
    assert.deepEqual(await res.json(), { ok: true, reels: 1, bad: [ID2] }, JSON.stringify(patch));
  }
  for (const patch of [{ openingButton: "x".repeat(21) }, { final: "" }, { publicReplies: ["x".repeat(301)] }, { gate: "x".repeat(641) }]) {
    assert.equal((await send("PUT", "/rules", { texts: { ...texts, ...patch }, reels: [] })).status, 400, JSON.stringify(patch));
  }
  assert.equal((await send("PUT", "/rules", {})).status, 400);
  await event(comment("c1"));
  assert.equal(messages().length, 1);
});

test("the sweep finds what the webhook missed, ten at a time, and carries on next minute", async () => {
  await ready();
  ig.media = [{ id: "17900000000000001", comments_count: 64 }, { id: "17900000000000009", comments_count: 3 }];
  ig.comments["17900000000000001"] = [written("new", 1), ...Array.from({ length: 62 }, (_, i) => written(`c${i}`, 10 + i)), written("old", 25 * 60)];
  await event(comment("c0"));
  env.DB.queries = 0; calls.length = 0;
  assert.equal((await sweep(env, now)).length, 10);
  assert.ok(calls.length <= 50 && env.DB.queries <= 50, `${calls.length} calls, ${env.DB.queries} queries`);
  for (let i = 1; i < 7; i++) await sweep(env, new Date(+now + i * 60_000));
  const answered = messages().map((c) => c.body.recipient.comment_id);
  assert.equal(new Set(answered).size, answered.length);
  // c0 came by webhook; "new" waited its three minutes; "old" is past a day.
  assert.deepEqual(answered.sort(), ["new", ...Array.from({ length: 61 }, (_, i) => `c${i + 1}`)].sort());
  await sweep(env, new Date(+now + 14 * 60_000));  // once from the top, to know that nothing is left
  calls.length = 0;
  await sweep(env, new Date(+now + 20 * 60_000));
  assert.deepEqual(calls.map((c) => c.path), ["100/media"], "nothing changed, nothing read");
  calls.length = 0;
  await sweep(env, new Date(+now + 100 * 60_000));
  assert.equal(calls.length - chats(), 3, "once an hour it looks anyway: one deleted and one new leave the same count");
});

test("between checks it asks Instagram nothing", async () => {
  await ready();
  await sweep(env, now);
  calls.length = 0;
  await sweep(env, new Date(+now + 60_000));
  assert.equal(calls.length, 0);
});

test("the token is never stored or returned as plain text", async () => {
  await ready();
  await event(comment("c1"));
  assert.ok(![TOKEN, APP_SECRET].some((s) => env.DB.dump().includes(s)));
  for (const path of ["/status", "/log?after=0", "/media"]) {
    const text = await (await send("GET", path)).text();
    assert.ok(![TOKEN, APP_SECRET].some((s) => text.includes(s)), path);
  }
  assert.ok(calls.every((c) => !c.query.toString().includes(TOKEN)));
});

test("connecting checks the account first, and a refused one changes nothing", async () => {
  await ready();
  ig.answer = () => refusal(190, 401);
  const res = await connect({ token: "OTHERTOKEN" });
  assert.equal(res.status, 400);
  assert.ok(!(await res.text()).includes("OTHERTOKEN"));
  ig.answer = () => null;
  assert.equal((await connect({ host: "evil.example.com" })).status, 400);
  assert.equal((await connect({ host: "graph.facebook.com", userId: "100/../7" })).status, 400);
  assert.equal((await connect({ userId: undefined })).status, 200);
  assert.deepEqual(await read("GET", "/status").then((s) => [s.connected, s.username]), [true, "creator"]);
  assert.equal((await send("DELETE", "/connection")).status, 200);
  assert.equal((await read("GET", "/status")).connected, false);
  assert.equal(await event(comment("c1")), 403);
});

test("a refused token is reported as expired in the status", async () => {
  await ready();
  assert.equal((await read("GET", "/status")).problem, null);
  assert.ok(Date.now() - new Date((await read("GET", "/status")).connectedAt) < 60_000);
  ig.answer = () => refusal(190, 401);
  await sweep(env, now);
  assert.deepEqual(await read("GET", "/status").then((s) => [s.problem, s.lastCheck]), ["expired", null]);
  ig.answer = () => refusal(2, 500);
  await sweep(env, new Date(+now + 5 * 60_000));
  assert.equal((await read("GET", "/status")).problem, "unreachable");
  ig.answer = () => null;
  await sweep(env, new Date(+now + 10 * 60_000));
  assert.deepEqual(await read("GET", "/status").then((s) => [s.problem, s.lastCheck]), [null, new Date(+now + 10 * 60_000).toISOString()]);
});

test("renews a token after a week and keeps the old one when that fails", async () => {
  await ready();
  const later = (days) => new Date(Date.now() + days * 86400_000);
  const renewals = () => calls.filter((c) => /access_token/.test(c.path));
  const used = () => calls.filter((c) => c.path === "100/media").at(-1).headers.Authorization;
  await sweep(env, later(2));
  assert.equal(renewals().length, 0);
  ig.answer = (c) => (/access_token/.test(c.path) ? refusal(1, 500) : null);
  await sweep(env, later(8));
  assert.equal(renewals().length, 1);
  assert.equal(used(), `Bearer ${TOKEN}`);
  ig.answer = (c) => (/access_token/.test(c.path) ? Response.json({ access_token: "NEWTOKEN789" }) : null);
  await sweep(env, later(9.5));
  await sweep(env, later(9.6));
  assert.equal(renewals().length, 2);
  assert.equal(renewals()[1].path, "refresh_access_token");
  assert.equal(used(), "Bearer NEWTOKEN789");
  assert.ok(!env.DB.dump().includes("NEWTOKEN789"));
});

test("a Facebook token is renewed Facebook's way", async () => {
  await ready([reel()], { host: "graph.facebook.com", appId: "555" });
  ig.answer = (c) => (c.path === "debug_token" ? Response.json({ data: { expires_at: 1_900_000_000 } }) : null);
  await sweep(env, new Date(Date.now() + 8 * 86400_000));
  const call = calls.find((c) => /access_token/.test(c.path));
  assert.deepEqual([call.host, call.path, call.query.get("grant_type"), call.query.get("client_id")], ["graph.facebook.com", "oauth/access_token", "fb_exchange_token", "555"]);
});

test("a token that never ends is never exchanged for one that does", async () => {
  await ready([reel()], { host: "graph.facebook.com", appId: "555" });
  const asked = (path) => calls.filter((c) => c.path === path).length, later = (days) => new Date(Date.now() + days * 86400_000);
  ig.answer = (c) => (c.path === "debug_token" ? Response.json({ data: { expires_at: 0 } }) : null);
  await sweep(env, later(8));
  await sweep(env, later(9.5));
  assert.deepEqual([asked("debug_token"), asked("oauth/access_token")], [1, 0]);
  // Meta answers this for the app itself. Not every key may ask about itself.
  assert.match(calls.find((c) => c.path === "debug_token").headers.Authorization, /^Bearer 555\|./);
  ig.answer = () => null;  // nobody can say how long it lasts
  await sweep(env, later(16));
  assert.equal(asked("oauth/access_token"), 0);
});

test("lists the account's posts for choosing an old one", async () => {
  await ready();
  ig.media = [{ id: "17900000000000001", caption: "أول ريل", permalink: "https://www.instagram.com/reel/x/", timestamp: "2026-12-20T10:00:00+0000", comments_count: 2 }];
  assert.deepEqual((await read("GET", "/media")).media, [{ id: "17900000000000001", caption: "أول ريل", permalink: "https://www.instagram.com/reel/x/", at: "2026-12-20T10:00:00.000Z" }]);
});

test("takes exactly what the apps send", async () => {
  const shared = JSON.parse(readFileSync(new URL("../../shared/cases/replies.json", import.meta.url)));
  const put = async (texts, reels) => {
    const res = await send("PUT", "/rules", { texts, reels });
    return res.status === 200 && (await res.json()).bad.length ? 400 : res.status;
  };
  const { texts, reels } = shared.rules;
  assert.equal(await put(texts, reels), 200);
  for (const [name, longest] of Object.entries(shared.texts)) {
    const value = (n) => (name === "publicReplies" ? ["س".repeat(n)] : "س".repeat(n));
    assert.equal(await put({ ...texts, [name]: value(longest) }, []), 200, name);
    assert.equal(await put({ ...texts, [name]: value(longest + 1) }, []), 400, name);
  }
  assert.equal(await put({ ...texts, publicReplies: Array(shared.mostPublicReplies + 1).fill("س") }, []), 400);
  for (const [n, status] of [[shared.longestKeyword, 200], [shared.longestKeyword + 1, 400]]) assert.equal(await put(texts, [{ ...reels[0], keyword: "س".repeat(n) }]), status);
  const start = "https://example.com/";
  for (const [n, status] of [[shared.longestLink, 200], [shared.longestLink + 1, 400]]) assert.equal(await put(texts, [{ ...reels[0], link: start + "a".repeat(n - start.length) }]), status);
  for (const { link } of shared.links) if (link) assert.equal(await put(texts, [{ ...reels[0], link }]), 200, link);
});

const many = (n, from = 10, text) => Array.from({ length: n }, (_, i) => written(`k${i}`, from + i / 60, text));
const M = (n) => String(17900000000000000n + BigInt(n));

test("says whether Instagram's own signals arrive: without them the button does nothing", async () => {
  ig.answer = (c) => (c.path.endsWith("/subscribed_apps") ? refusal(200) : null);
  await ready();
  assert.deepEqual(await read("GET", "/status").then((s) => [s.live, s.lastEvent, s.badSignature]), [false, null, null]);
  await event(comment("c1"), "another-secret");
  assert.ok((await read("GET", "/status")).badSignature);
  await event(comment("c1"));
  assert.ok((await read("GET", "/status")).lastEvent);
  ig.answer = () => null;
  await connect();
  assert.deepEqual(await read("GET", "/status").then((s) => [s.live, s.lastEvent, s.badSignature]), [true, null, null]);
});

test("a missing permission uses no comment up, and is named", async () => {
  await ready();
  ig.media = [{ id: M(1), comments_count: 3 }];
  ig.comments[M(1)] = [written("a", 10), written("b", 11), written("c", 12)];
  ig.answer = (c) => (c.path.endsWith("/messages") ? refusal(10, 403) : null);
  await sweep(env, now);
  assert.equal((await read("GET", "/status")).problem, "permission");
  assert.deepEqual(await results(), []);
  const tried = messages().length;
  await sweep(env, new Date(+now + 5 * 60_000));
  assert.equal(messages().length, tried, "not every five minutes");
  ig.answer = () => null;
  await sweep(env, new Date(+now + 70 * 60_000));
  assert.deepEqual(await results(), ["sent", "sent", "sent"]);
  assert.equal((await read("GET", "/status")).problem, null);
});

test("connecting again tries the refused ones at once", async () => {
  await ready();
  ig.media = [{ id: M(1), comments_count: 1 }]; ig.comments[M(1)] = [written("a", 10)];
  ig.answer = (c) => (c.path.endsWith("/messages") ? refusal(200, 403) : null);
  await sweep(env, now);
  ig.answer = () => null;
  await connect();
  await sweep(env, new Date(+now + 60_000));
  assert.deepEqual(await results(), ["sent"]);
});

test("one reel Instagram refuses does not hold the others", async () => {
  await ready([reel({ mediaIds: [M(1)] }), reel({ id: ID2, mediaIds: [M(2)] })]);
  ig.media = [{ id: M(1), comments_count: 1 }, { id: M(2), comments_count: 1 }];
  ig.comments[M(2)] = [written("b", 10)];
  ig.answer = (c) => (c.path === `${M(1)}/comments` ? refusal(100) : null);
  await sweep(env, now);
  assert.deepEqual(messages().map((c) => c.body.recipient.comment_id), ["b"]);
});

test("busy reels take turns", async () => {
  const ids = [1, 2, 3, 4, 5, 6, 7].map(M);
  await ready([reel({ mediaIds: ids })]);
  ig.media = ids.map((id) => ({ id, comments_count: 1 }));
  for (const id of ids) ig.comments[id] = [written(`busy${id}`, 1, "حلو")];
  ig.comments[M(7)] = [written("last", 10)];
  for (let i = 0; i < 4; i++) {
    for (const id of ids.slice(0, 6)) ig.comments[id][0].timestamp = new Date(+now + i * 300_000 - 60_000).toISOString();
    await sweep(env, new Date(+now + i * 300_000));
  }
  assert.deepEqual(messages().map((c) => c.body.recipient.comment_id), ["last"]);
});

test("a reel that is no longer among the newest is still looked at", async () => {
  await ready([reel({ mediaIds: [M(9)] })]);
  ig.media = [{ id: M(1), comments_count: 5 }];
  ig.comments[M(9)] = [written("old-reel", 10)];
  await sweep(env, now);
  assert.equal(messages().length, 1);
});

test("hundreds of comments are all answered", async () => {
  await ready();
  ig.media = [{ id: M(1), comments_count: 330 }];
  ig.comments[M(1)] = many(330);
  for (let i = 0; i < 60; i++) {
    calls.length = 0;
    await sweep(env, new Date(+now + i * 60_000));
    assert.ok(calls.length <= 45, `${calls.length} calls`);
  }
  const { n } = env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM claims WHERE state = 'sent'").get();
  assert.equal(n, 330);
});

test("a comment without its writer's number is answered by name, and never our own", async () => {
  await ready();
  ig.media = [{ id: M(1), comments_count: 3 }];
  ig.comments[M(1)] = [{ ...written("named", 10), from: undefined, username: "fan" }, { ...written("ours", 11), from: undefined, username: "creator" }, { ...written("nobody", 12), from: undefined }];
  await sweep(env, now);
  assert.deepEqual(messages().map((c) => c.body.recipient.comment_id), ["named"]);
});

test("a run that died after taking a comment is shown as not sure", async () => {
  await ready();
  env.DB.sqlite.prepare("INSERT INTO claims (comment_id, state, at, about) VALUES ('dead', 'sending', ?, ?)")
    .run(new Date(+now - 20 * 60_000).toISOString(), JSON.stringify({ reel: ID, username: "fan", text: "إضاءة" }));
  await sweep(env, now);
  const { rows } = await read("GET", "/log?after=0");
  assert.deepEqual(rows.map((r) => [r.reel, r.username, r.result]), [[ID, "fan", "failed"]]);
});

test("disconnecting during a renewal stays disconnected", async () => {
  await ready();
  ig.answer = async (c) => {
    if (!/access_token/.test(c.path)) return null;
    await send("DELETE", "/connection");
    return Response.json({ access_token: "NEWTOKEN789" });
  };
  await sweep(env, new Date(Date.now() + 8 * 86400_000));
  assert.equal((await read("GET", "/status")).connected, false);
});

test("a person can be forgotten, and everyone is after three months", async () => {
  await ready();
  await event(comment("c1")); await event(comment("c2", "إضاءة", M(1), { id: "8", username: "other" }));
  assert.equal((await send("DELETE", "/person?username=fan")).status, 200);
  assert.deepEqual((await read("GET", "/log?after=0")).rows.map((r) => r.username), ["other"]);
  assert.ok(!env.DB.dump().includes('"fan"'));
  await event(comment("c1"));
  assert.equal(messages().filter((c) => c.body.recipient.comment_id === "c1").length, 1, "still answered once");
  await sweep(env, new Date(Date.now() + 91 * 86400_000));
  assert.deepEqual((await read("GET", "/log?after=0")).rows, []);
});

test("what people wrote goes after three months, connected or not", async () => {
  await ready();
  await event(comment("c1"));
  await send("DELETE", "/connection");
  await sweep(env, new Date(Date.now() + 91 * 86400_000));
  assert.deepEqual((await read("GET", "/log?after=0")).rows, []);
});

test("a message of unknown length is not read", async () => {
  await ready();
  const body = new ReadableStream({ start(c) { c.enqueue(new Uint8Array(10)); c.close(); } });
  const res = await service.fetch(new Request("https://s/webhook", { method: "POST", body, duplex: "half" }), env, ctx);
  assert.equal(res.status, 411);
});

test("a name stuck in a message that never ended goes too, also with nothing connected", async () => {
  const about = JSON.stringify({ reel: "r", username: "fan", text: "t" });
  const put = (id, at) => env.DB.sqlite.prepare("INSERT INTO claims (comment_id, state, at, about) VALUES (?, 'sending', ?, ?)").run(id, at, about);
  const left = () => env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM claims WHERE about IS NOT NULL").get().n;
  await send("GET", "/status");
  put("now", new Date().toISOString());
  assert.equal((await send("DELETE", "/person?username=fan")).status, 200);
  assert.equal(left(), 0);
  await send("DELETE", "/connection");
  put("old", new Date(Date.now() - 86400_000).toISOString());
  await sweep(env, new Date(Date.now() + 86400_000 * 2));
  assert.equal(left(), 0);
});

const auto = (patch = {}) => ({ messages: false, comments: false, commentReplies: ["نورتنا"], since: "2026-12-01T00:00:00.000Z", ...patch });
const withAuto = async (patch, reels = [reel()]) => {
  await ready();
  assert.equal((await send("PUT", "/rules", { texts, reels, auto: auto(patch) })).status, 200);
};
const wrote = (text, mid = "m1", patch = {}) => ({ entry: [{ id: "100", messaging: [{ sender: { id: "7" }, message: { mid, text, ...patch } }] }] });
const under = () => calls.filter((c) => c.path.endsWith("/replies"));

test("the word in a private message brings the file, with the same condition", async () => {
  await withAuto({ messages: true });
  await event(wrote("عايز الإضاءة"));
  assert.ok(!JSON.stringify(messages()).includes(LINK), "not a follower yet");
  ig.follows = true;
  await event(wrote("إضاءة", "m2"));
  assert.ok(JSON.stringify(messages().at(-1).body).includes(LINK));
  assert.deepEqual(await results(), ["asked_to_follow", "file_sent"]);
  // Meta sends a slow one twice, and people write twice.
  await event(wrote("إضاءة", "m2"));
  await event(wrote("إضاءة", "m3"));
  assert.equal(messages().length, 2);
});

test("private messages without the word, from ourselves, or with it turned off, get nothing", async () => {
  await withAuto({ messages: true });
  for (const body of [wrote("سلام"), wrote("إضاءة", "e", { is_echo: true }), wrote("إضاءة", "d", { is_deleted: true })]) await event(body);
  await withAuto({ messages: true }, [reel({ on: false })]);
  await event(wrote("إضاءة", "x"));
  await withAuto({ messages: false });
  await event(wrote("إضاءة", "y"));
  await ready();
  await event(wrote("إضاءة", "z"));
  assert.equal(messages().length, 0);
});

test("other comments get one of the customer's answers, once, and never each other", async () => {
  await withAuto({ comments: true });
  await event(comment("c1", "جميل أوي"));
  await event(comment("c1", "جميل أوي"));
  assert.deepEqual(under().map((c) => c.body.message), ["نورتنا"]);
  await event(comment("own", "نورتنا", "17900000000000001", { id: "100", username: "creator" }));
  const inThread = comment("t", "تسلم");
  inThread.entry[0].changes[0].value.parent_id = "c1";
  await event(inThread);
  assert.equal(under().length, 1);
  assert.deepEqual(await results(), ["answered"]);
  await event(comment("c2"));
  assert.equal(messages().length, 1, "the word still brings the file");
  await withAuto({ comments: false });
  await event(comment("c3", "حلو"));
  assert.equal(under().filter((c) => c.path.startsWith("c3")).length, 0);
});

test("the numbers have a name also when the file is for everyone", async () => {
  await ready([reel({ followersOnly: false })]);
  await event(tap());
  const { rows } = await read("GET", "/log?after=0");
  assert.deepEqual(rows.map((r) => [r.username, r.result]), [["fan", "file_sent"]]);
});

test("the word never brings the file of a reel that is not out", async () => {
  ig.follows = true;
  await withAuto({ messages: true }, [reel(), reel({ id: ID2, link: "https://example.com/next", since: "2026-12-20T00:00:00.000Z", mediaIds: [] })]);
  await event(wrote("إضاءة"));
  assert.ok(JSON.stringify(messages()).includes(LINK) && !JSON.stringify(messages()).includes("next"));
});

test("one file and one request to follow for a person, however fast they write or press", async () => {
  await withAuto({ messages: true });
  for (const n of [1, 2, 3]) await event(wrote("إضاءة", `g${n}`));
  assert.equal(messages().length, 1, "asked to follow once");
  ig.follows = true;
  await Promise.all([event(wrote("إضاءة", "p1")), event(wrote("إضاءة", "p2")), event(tap())]);
  assert.equal(messages().filter((c) => JSON.stringify(c.body).includes(LINK)).length, 1);
});

test("the button answers again: only a double press is one press", async () => {
  await ready();
  const later = (seconds) => env.DB.prepare("UPDATE claims SET at = ?").bind(new Date(Date.now() - seconds * 1000).toISOString()).run();
  ig.follows = true;
  await event(tap()); await event(tap());
  assert.deepEqual(await results(), ["file_sent"]);
  await later(20);
  ig.follows = false;
  await event(tap());
  ig.follows = true;
  await event(tap());
  assert.deepEqual(await results(), ["file_sent", "asked_to_follow", "file_sent"]);
});

test("one public answer for a person on a post", async () => {
  await withAuto({ comments: true });
  for (const n of [1, 2, 3]) await event(comment(`x${n}`, "جميل"));
  assert.equal(under().length, 1);
  await event(comment("y", "جميل", "17900000000000001", { id: "8", username: "other" }));
  assert.equal(under().length, 2);
});

test("a permission that is missing is not hidden by the other answers", async () => {
  await withAuto({ comments: true });
  ig.answer = (c) => (c.path.endsWith("/replies") ? refusal(10, 403) : null);
  await event(comment("n1", "جميل"));
  assert.deepEqual(await results(), []);
  await sweep(env, new Date());
  assert.equal((await read("GET", "/status")).problem, "permission");
});

test("whoever is forgotten leaves nothing behind, not even their number", async () => {
  ig.follows = true;
  await withAuto({ messages: true, comments: true });
  await event(wrote("إضاءة"));
  await event(comment("z", "جميل"));
  await send("DELETE", "/person?username=fan");
  assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM claims WHERE comment_id LIKE '%:7:%'").get().n, 0);
  await ready([{ ...reel(), keyword: "", any: true }]);
  await event(comment("any", "تحفة"));
  const theirs = () => env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM claims WHERE comment_id LIKE 'a:%'").get().n;
  assert.equal(theirs(), 1);
  await send("DELETE", "/person?username=fan");
  assert.equal(theirs(), 0);
  assert.ok(!env.DB.dump().includes('"fan"'));
});

test("the shared examples of a word and of one like it", () => {
  for (const { keyword, text, exact, similar } of JSON.parse(readFileSync(new URL("../../shared/cases/words.json", import.meta.url)))) {
    assert.equal(matches(keyword, text), exact, `${keyword} | ${text}`);
    assert.equal(resembles(keyword, text), similar, `like ${keyword} | ${text}`);
  }
  assert.equal(resembles("", "موقع"), false);
  assert.equal(resembles("موقع", "م".repeat(2200)), false);
});

test("a reel can answer any comment, once for each person", async () => {
  await ready([{ ...reel(), keyword: "", any: true }]);
  await Promise.all([event(comment("a1", "تحفة")), event(comment("a1", "تحفة"))]);
  await event(comment("a2", "كمان مرة"));
  assert.equal(messages().length, 1);
  assert.deepEqual(messages()[0].body.recipient, { comment_id: "a1" });
  await event(comment("a3", "👏", undefined, { id: "8", username: "other" }));
  assert.equal(messages().length, 2);
  const inside = comment("a4", "رد", undefined, { id: "9", username: "third" });
  inside.entry[0].changes[0].value.parent_id = "a1";
  await event(inside);
  await event(comment("a5", "أنا", undefined, { id: "100", username: "creator" }));
  assert.equal(messages().length, 2, "not an answer to somebody else, and not our own");
});

test("a person whose message did not arrive gets it with the next comment", async () => {
  await ready([{ ...reel(), keyword: "", any: true }]);
  ig.answer = (c) => (c.path.endsWith("/messages") ? refusal(613) : null);
  await event(comment("a1", "تحفة"));
  ig.answer = () => null;
  await event(comment("a2", "تاني"));
  assert.deepEqual(await results(), ["sent"]);
});

test("a rule has a word, or answers everyone", async () => {
  await ready([]);
  const bad = async (patch) => (await read("PUT", "/rules", { texts, reels: [{ ...reel(), ...patch }] })).bad.length;
  assert.deepEqual([await bad({ keyword: "" }), await bad({ keyword: "", any: false }), await bad({ any: "yes" }), await bad({ keyword: "", any: true }), await bad({ any: true })], [1, 1, 1, 0, 0]);
});

test("answers on other platforms do not hide that Instagram refuses", async () => {
  await ready();
  ig.answer = (c) => (c.path.endsWith("/messages") ? refusal(10, 403) : null);
  await event(comment("c1"));
  env.DB.sqlite.exec("INSERT INTO claims (comment_id, state, at) VALUES ('y:UCabc|VIDEO1', 'sent', '2099-01-01T00:00:00.000Z'), ('p:123', 'sent', '2099-01-02T00:00:00.000Z')");
  ig.answer = () => null;
  await sweep(env, now);
  assert.equal((await read("GET", "/status")).problem, "permission");
});

// ---- Presses nobody told us about

const at = (minutes) => new Date(+now + minutes * 60_000);
const said = (who, minutes, message, title) => ({ id: `${who}${minutes}`, created_time: at(minutes).toISOString().replace(".000Z", "+0000"), from: who === "us" ? { id: "100", username: "creator" } : { id: "7", username: who },
  message, ...(title ? { attachments: { data: [{ generic_template: { title: "x", cta: [{ title, type: title === texts.finalButton ? "web_url" : "postback" }] } }] } } : {}) });
const chats = () => calls.filter((c) => c.path === "100/conversations").length;
/// `list`: chats, each oldest first. Instagram gives the newest first.
async function opened(...list) {
  await ready();
  ig.media = [{ id: "17900000000000001", comments_count: 1 }];
  ig.comments["17900000000000001"] = [written("c1", 5)];
  ig.answer = (c) => (c.path === "100/conversations" ? Response.json({ data: list.map((m) => ({ id: "t", updated_time: "x", messages: { data: [...m].reverse() } })) }) : null);
  await sweep(env, now);
  assert.deepEqual([messages().length, chats()], [1, 0]);
}

test("a press nobody told us about gets its answer, once", async () => {
  const chat = [said("us", 0, "", texts.openingButton), said("fan", 1, texts.openingButton)];
  await opened(chat);
  ig.follows = true;
  await sweep(env, at(5));
  assert.equal(messages().length, 2);
  assert.deepEqual(messages()[1].body.recipient, { id: "7" });
  assert.ok(JSON.stringify(messages()[1].body).includes(LINK));
  assert.deepEqual(await results(), ["sent", "file_sent"]);
  chat.push(said("us", 5, "", texts.finalButton));
  for (const minutes of [10, 30, 120, 480, 1380]) await sweep(env, at(minutes));
  assert.equal(messages().length, 2);
});

test("a lost press of the second button counts too, and words after a press do not hide it", async () => {
  await opened([said("us", 0, "", texts.openingButton), said("fan", 1, texts.openingButton), said("us", 1.1, "", texts.gateButton), said("fan", 2, texts.gateButton), said("fan", 3, "فين الملف؟")]);
  await sweep(env, at(6));
  assert.deepEqual(await results(), ["sent", "asked_to_follow"], "who does not follow is asked again");
});

test("nobody waiting costs nothing: a few looks after a message, then none", async () => {
  await opened([said("us", 0, "", texts.openingButton)]);
  const looks = [];
  for (let minutes = 5; minutes <= 60 * 48; minutes += 5) { const before = chats(); await sweep(env, at(minutes)); if (chats() > before) looks.push(minutes); }
  assert.deepEqual(looks, [5, 30, 120, 480, 1380]);
  assert.equal(messages().length, 1);
});

test("only a press on our own button, that waited and is not too old, is answered", async () => {
  const button = said("us", 0, "", texts.openingButton);
  for (const chat of [
    [button, said("fan", 1, "شكرا")],
    [button, said("fan", 4, texts.openingButton)],  // the webhook gets its chance first
    [button, said("fan", 1, texts.openingButton), said("us", 2, "اتفضل")],  // the user answered by hand
    [said("us", 0, "", texts.finalButton), said("fan", 1, texts.openingButton)],
    [said("fan", 1, texts.openingButton)],
    [button, said("stranger", 1, texts.openingButton)],  // the service never wrote to them
    [],
  ]) {
    env.DB = new D1();
    await opened(chat);
    await sweep(env, at(5));
    assert.deepEqual([chats(), messages().length], [1, 1], JSON.stringify(chat.map((m) => m.id)));
  }
});

test("a chat list that does not come does not stop the comments, and is no problem to show", async () => {
  await opened([]);
  ig.answer = (c) => (c.path === "100/conversations" ? refusal(10, 403) : null);
  await sweep(env, at(5));
  assert.equal((await read("GET", "/status")).problem, null);
  assert.equal((await read("GET", "/status")).lastCheck, at(5).toISOString());
});
