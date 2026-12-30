import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import service, { sweep, sweepPage } from "../worker.js";
import { D1, KV, refusal } from "./cloudflare.js";

const REEL = "3F2504E0-4F89-41D3-9A0C-0305E82C3301", LINK = "https://example.com/guide", SECRET = "app-secret-456";
const texts = { publicReplies: ["بعتلك رسالة"], opening: "أهلا", openingButton: "ابعتلي الملف", gate: "تابع الصفحة", gateButton: "تابعت", final: "اتفضل", finalButton: "افتح الملف" };
const reel = (patch = {}) => ({ id: REEL, on: true, keyword: "إضاءة", link: LINK, followersOnly: true, since: "2026-12-01T00:00:00.000Z", mediaIds: [], pageIds: ["888"], ...patch });
const start = Date.now();
const at = (minutes) => new Date(start + minutes * 60_000);

let env, calls, waiting, answer, comments, realFetch;
beforeEach(async () => {
  env = { DB: new D1(), VIDEOS: new KV(), SYNC_KEY: "k", TOKEN_KEY: "ab".repeat(32), VERIFY_TOKEN: "v", ADDRESS: "https://s" };
  [calls, waiting, answer, comments] = [[], [], () => null, {}];
  realFetch = globalThis.fetch;
  globalThis.fetch = async (input, init = {}) => {
    const url = new URL(String(input)), path = url.pathname.replace(/^\/v\d+\.\d+\//, "").replace(/^\//, "");
    const call = { path, query: url.searchParams, token: init.headers?.Authorization, body: init.body && JSON.parse(init.body), name: `${init.method || "GET"} ${path}` };
    calls.push(call);
    const custom = await answer(call);
    if (custom) return custom;
    if (call.name === "GET me") return Response.json({ user_id: "100", username: "creator" });
    if (path.endsWith("/subscribed_apps")) return Response.json({ success: true });
    if (["GET 900", "GET 901"].includes(call.name)) return Response.json({ name: "صفحتي", access_token: `PAGE${path}` });
    if (call.name.endsWith("/messages")) return Response.json({ message_id: "m" });
    if (call.name === "GET 900/video_reels") return Response.json({ data: [{ id: "888", description: "ريل قديم" }] });
    if (/^GET \d+\/comments$/.test(call.name)) return Response.json({ data: comments[path.split("/")[0]] || [] });
    if (call.name.startsWith("POST") && path.endsWith("/comments")) return Response.json({ id: "r" });
    if (call.name === "GET 888") return Response.json({ post_id: "900_555" });
    if (call.name === "GET 7") return Response.json({ name: "منى" });
    return refusal(100);
  };
  await send("PUT", "/connection", { host: "graph.instagram.com", token: "IG", appSecret: SECRET });
  await send("PUT", "/facebook", { token: "U", pageId: "900" });
  calls.length = 0;
});
afterEach(() => { globalThis.fetch = realFetch; });

const ctx = { waitUntil: (p) => waiting.push(p) };
const send = (method, path, body) => service.fetch(new Request(`https://s${path}`, { method, headers: { "x-sync-key": "k" }, body: body && JSON.stringify(body) }), env, ctx);
const read = async (path) => (await send("GET", path)).json();
const on = async (reels = [reel()], auto) => {
  assert.equal((await send("PUT", "/rules", { texts, reels, auto })).status, 200);
  assert.equal((await send("PUT", "/page-replies", {})).status, 200);
  await event({ entry: [] });  // Facebook has told us something, so the buttons work
};
async function event(body, secret = SECRET) {
  const raw = JSON.stringify({ object: "page", ...body });
  const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  const hex = Buffer.from(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(raw))).toString("hex");
  const res = await service.fetch(new Request("https://s/webhook", { method: "POST", body: raw, headers: { "content-length": String(Buffer.byteLength(raw)), "x-hub-signature-256": `sha256=${hex}` } }), env, ctx);
  await Promise.all(waiting.splice(0));
  return res.status;
}
const wrote = (id, patch = {}) => ({ entry: [{ id: "900", changes: [{ field: "feed", value: { item: "comment", verb: "add", comment_id: id, post_id: "900_555", parent_id: "900_555", video_id: "888", message: "عايز إضاءة", from: { id: "7", name: "منى" }, created_time: Math.floor(at(1) / 1000), ...patch } }] }] });
const tap = (payload) => ({ entry: [{ id: "900", messaging: [{ sender: { id: "7" }, recipient: { id: "900" }, postback: { payload } }] }] });
const messages = () => calls.filter((c) => c.name === "POST 900/messages");
const button = (n = -1) => messages().at(n).body.message.attachment.payload.buttons[0];
const log = async () => (await read("/log?after=0")).rows.map((r) => [r.username, r.result]);
const written = (id, minutes, patch = {}) => ({ id, message: "إضاءة", from: { id: "7", name: "منى" }, created_time: at(minutes).toISOString(), ...patch });

test("the word on Facebook brings a private message, then the follow button, then the file", async () => {
  await on();
  await Promise.all([event(wrote("555_1")), event(wrote("555_1"))]);
  assert.equal(messages().length, 1);
  assert.deepEqual([messages()[0].body.recipient, messages()[0].token, button().title], [{ comment_id: "555_1" }, "Bearer PAGE900", "ابعتلي الملف"]);
  assert.deepEqual(calls.filter((c) => c.name === "POST 555_1/comments").map((c) => c.body), [{ message: "بعتلك رسالة" }]);
  await event(tap(button().payload));
  assert.deepEqual([button().title, JSON.stringify(messages().at(-1).body).includes(LINK)], ["تابعت", false]);
  await event(tap(button().payload));
  assert.equal(button().url, LINK, "Facebook does not say who follows, so their word is taken");
  assert.deepEqual(await log(), [["منى", "sent"], ["منى", "asked_to_follow"], ["منى", "file_sent"]]);
});

test("a file for everyone comes with the first press", async () => {
  await on([reel({ followersOnly: false })]);
  await event(wrote("555_1"));
  await event(tap(button().payload));
  assert.equal(button().url, LINK);
});

test("Instagram cannot skip the follow check with Facebook's button", async () => {
  await on([reel({ mediaIds: ["17900000000000001"] })]);
  await event({ object: "instagram", entry: [{ id: "100", messaging: [{ sender: { id: "7" }, postback: { payload: `F:${REEL}` } }] }] });
  assert.ok(!JSON.stringify(calls).includes(LINK));
});

test("on Facebook only new comments on our reels are answered, and never our own", async () => {
  await on();
  for (const [id, patch] of [
    ["1", { from: { id: "900", name: "صفحتي" } }], ["2", { verb: "edited" }], ["3", { item: "reaction" }], ["4", { video_id: "889", post_id: "900_556" }],
    ["5", { message: "جميل" }], ["6", { created_time: Math.floor(at(-60) / 1000) }], ["7", { from: undefined }],
  ]) await event(wrote(`555_${id}`, patch));
  assert.equal(await event(wrote("555_8"), "wrong"), 403);
  assert.equal(await event({ ...wrote("555_9"), entry: [{ ...wrote("555_9").entry[0], id: "901" }] }), 200);
  assert.equal(messages().length, 0);
  await send("DELETE", "/page-replies");
  await event(wrote("555_10"));
  assert.equal(messages().length, 0, "it was turned off");
});

test("any comment, and an answer without a word, work on Facebook too", async () => {
  await on([reel({ any: true, keyword: "" })]);
  await event(wrote("555_1", { message: "جميل" }));
  await event(wrote("555_2", { message: "تاني" }));
  await event(wrote("555_3", { message: "رد على حد", parent_id: "555_1", from: { id: "8", name: "علي" } }));
  assert.equal(messages().length, 1);
  await on([reel()], { messages: false, comments: true, commentReplies: ["نورتنا"], since: "2026-01-01T00:00:00.000Z" });
  await event(wrote("555_4", { message: "جميل", from: { id: "9", name: "سارة" } }));
  assert.deepEqual(calls.filter((c) => c.name === "POST 555_4/comments").map((c) => c.body.message), ["نورتنا"]);
});

test("a word like the reel's is enough where that was chosen, and not in a private message", async () => {
  await on([reel({ keyword: "موقع" })], { messages: true, comments: false, commentReplies: ["أ"], since: "2026-01-01T00:00:00.000Z" });
  await event(wrote("555_1", { message: "موقغ" }));
  assert.equal(messages().length, 0);
  await on([reel({ keyword: "موقع", like: true })], { messages: true, comments: false, commentReplies: ["أ"], since: "2026-01-01T00:00:00.000Z" });
  await event(wrote("555_2", { message: "موقغ" }));
  assert.equal(messages().length, 1);
  await event({ entry: [{ id: "900", messaging: [{ sender: { id: "7" }, message: { mid: "x", text: "موقغ" } }] }] });
  assert.equal(messages().length, 1);
  assert.deepEqual((await (await send("PUT", "/rules", { texts, reels: [reel({ like: "yes" })] })).json()).bad, [REEL]);
});

test("a word like it brings one message for each person, and none for an answer to somebody else", async () => {
  await on([reel({ keyword: "موقع", like: true })]);
  await event(wrote("555_1", { message: "موقغ", parent_id: "555_9" }));
  assert.equal(messages().length, 0);
  await event(wrote("555_2", { message: "موقع" }));
  await event(wrote("555_3", { message: "موقغ" }));
  assert.equal(messages().length, 1, "they have it");
  await event(wrote("555_4", { message: "موقع" }));
  assert.equal(messages().length, 2, "the word itself is always answered");
  await event(wrote("555_5", { message: "موقغ", from: { id: "8", name: "علي" } }));
  assert.equal(messages().length, 3);
});

// Seen on 2026-12-30: the first comment after the page was connected waited for the look, and nobody said who wrote it.
test("the first comment is answered at once, though only its post is known", async () => {
  await on();
  await event(wrote("555_1", { video_id: undefined }));
  assert.deepEqual(messages().map((m) => m.body.recipient.comment_id), ["555_1"]);
  await event(wrote("555_2", { video_id: undefined, from: { id: "8", name: "علي" } }));
  assert.equal(calls.filter((c) => c.name === "GET 888").length, 1, "asked once");
  await event(wrote("555_3", { video_id: undefined, post_id: "900_999", from: { id: "9", name: "سارة" } }));
  assert.equal(messages().length, 2, "another post of the page");
});

test("comments nobody told us about are found, once", async () => {
  await on();
  comments = { 888: [written("555_1", 1), written("555_2", -60), written("555_3", 1, { from: { id: "900", name: "صفحتي" } })] };
  await sweepPage(env, at(10));
  await sweepPage(env, at(11));
  assert.equal(calls.filter((c) => c.name === "GET 888/comments").length, 1, "every five minutes");
  await sweepPage(env, at(16));
  await event(wrote("555_1"));
  assert.deepEqual(messages().map((m) => m.body.recipient.comment_id), ["555_1"]);
  await event(wrote("555_4", { video_id: undefined, from: { id: "8", name: "علي" } }));
  assert.equal(messages().length, 2, "a reel is known by its post too");
  assert.equal((await read("/status")).pageReplies.problem, null);
});

test("what Facebook does not allow is said", async () => {
  await send("PUT", "/rules", { texts, reels: [reel()] });
  answer = (c) => (c.path.endsWith("/subscribed_apps") ? refusal(200, 403) : null);
  assert.deepEqual(await (await send("PUT", "/page-replies", {})).json(), { ok: false, error: "permission" });
  assert.equal((await read("/status")).pageReplies, null);
  answer = () => null;
  await on();
  assert.equal((await read("/status")).pageReplies.problem, null);
  answer = (c) => (c.name === "GET 888/comments" ? refusal(10, 403) : null);
  await sweepPage(env, at(10));
  assert.equal((await read("/status")).pageReplies.problem, "permission");
  answer = () => null;
  await sweepPage(env, at(16));
  assert.equal((await read("/status")).pageReplies.problem, null);
  answer = (c) => (c.name === "POST 900/messages" ? refusal(10, 403) : null);
  await event(wrote("555_9"));
  assert.equal((await read("/status")).pageReplies.problem, "messages");
  assert.ok((await read("/status")).pageReplies.heard);
});

// Seen on 2026-12-30: asked, Facebook leaves out who wrote a comment. The message goes to the comment, so no name is needed.
test("a comment found without its writer is answered too, once", async () => {
  await on([reel(), reel({ id: REEL.replace("3F", "4F"), any: true, keyword: "", pageIds: ["889"] })], { messages: false, comments: true, commentReplies: ["نورتنا"], since: "2026-01-01T00:00:00.000Z" });
  const nameless = (id, message) => ({ id, message, created_time: at(1).toISOString() });
  comments = { 888: [nameless("555_1", "إضاءة"), nameless("555_2", "جميل")], 889: [nameless("556_3", "أ"), nameless("556_4", "ب")] };
  await sweepPage(env, at(10));
  await sweepPage(env, at(16));
  assert.deepEqual(messages().map((m) => m.body.recipient.comment_id).sort(), ["555_1"], "for any comment there is one message for each person, and nobody says who this is");
  assert.equal(calls.filter((c) => c.name === "POST 555_2/comments").length, 0, "without a word it may be anybody, us too");
  assert.equal((await read("/status")).pageReplies.problem, null, "nothing is missing");
  await event(tap(`R:${REEL}`));
  assert.equal(messages().length, 2, "the button still says who it is");
});

test("a page that moves to another app has not been heard there yet", async () => {
  await send("PUT", "/facebook", { token: "U", pageId: "900", appSecret: "one" });
  await on();
  await event({ entry: [] }, "one");
  assert.ok((await read("/status")).pageReplies.heard);
  await send("PUT", "/facebook", { token: "U", pageId: "900", appSecret: "one" });
  assert.ok((await read("/status")).pageReplies.heard, "the same app");
  await send("PUT", "/facebook", { token: "U", pageId: "900", appSecret: "two" });
  assert.equal((await read("/status")).pageReplies.heard, null);
});

test("another page has to be turned on by itself", async () => {
  await on();
  await send("PUT", "/facebook", { token: "U", pageId: "901" });
  assert.equal((await read("/status")).pageReplies, null);
  await event(wrote("555_1"));
  assert.equal(messages().length, 0);
});

test("a reel that goes out on Facebook has its word at once, and older ones can be chosen", async () => {
  env.DB.sqlite.exec(`INSERT INTO posts (id, reel, platform, attempt, due, state, touched, external_id, published_at) VALUES ('p', '${REEL}', 'facebook', 1, 0, 'published', '', '888', '')`);
  await on([reel({ pageIds: undefined })]);
  await event(wrote("555_1"));
  assert.equal(messages().length, 1);
  assert.deepEqual((await read("/page-media")).media, [{ id: "888", caption: "ريل قديم", permalink: "https://www.facebook.com/reel/888" }]);
  assert.deepEqual((await (await send("PUT", "/rules", { texts, reels: [reel({ pageIds: ["../x"] })] })).json()).bad, [REEL]);
});

test("a busy reel does not stop the others", async () => {
  await on([reel({ pageIds: ["888", "889"] })]);
  comments = { 888: Array.from({ length: 40 }, (_, n) => written(`555_${n}`, 1, { from: { id: `2${n}`, name: `ن${n}` } })), 889: [written("556_900", 1, { from: { id: "77", name: "آخر" } })] };
  for (let i = 0; i < 14; i++) {
    env.DB.queries = 0;
    await sweepPage(env, at(10 + i * 5));
    assert.ok(env.DB.queries <= 45, `${env.DB.queries}`);
  }
  const sent = messages().map((m) => m.body.recipient.comment_id);
  assert.deepEqual([sent.length, new Set(sent).size, sent.slice(0, 6).includes("556_900")], [41, 41, true]);
});

test("a new reel's word is not lost to an automatic answer", async () => {
  await on([reel()], { messages: false, comments: true, commentReplies: ["نورتنا"], since: "2026-01-01T00:00:00.000Z" });
  answer = (c) => (c.name === "GET 888" ? refusal(2, 500) : null);
  await event(wrote("555_1", { video_id: undefined }));
  assert.equal(calls.filter((c) => c.name === "POST 555_1/comments").length, 0, "nobody knows yet which reel it is on");
  answer = () => null;
  comments = { 888: [written("555_1", 1)] };
  await sweepPage(env, at(10));
  assert.equal(messages().length, 1);
});

test("the same comment under another form of its number is one comment", async () => {
  await on();
  await event(wrote("555_1"));
  comments = { 888: [written("888_1", 1)] };
  await sweepPage(env, at(10));
  assert.equal(messages().length, 1);
});

test("nobody gets a button that cannot work", async () => {
  await send("PUT", "/rules", { texts, reels: [reel()] });
  await send("PUT", "/page-replies", {});
  comments = { 888: [written("555_1", 1)] };
  await sweepPage(env, at(10));
  assert.equal(messages().length, 0, "Facebook never told us anything, so it would not tell us about the button");
  await event({ entry: [] });
  await send("DELETE", "/connection");
  await sweepPage(env, at(20));
  assert.equal(messages().length, 0, "without Instagram's app the button's signature cannot be checked");
});

test("a reel that is gone, and another page's reels, are no problem", async () => {
  env.DB.sqlite.exec(`INSERT INTO posts (id, reel, platform, attempt, due, state, touched, external_id, published_at, account) VALUES ('p', '${REEL}', 'facebook', 1, 0, 'published', '', '666', '', '901')`);
  await on([reel({ pageIds: ["888", "887"] })]);
  answer = (c) => (c.path.startsWith("887") ? refusal(100) : null);
  await sweepPage(env, at(10));
  assert.equal((await read("/status")).pageReplies.problem, null);
  assert.ok(!calls.some((c) => c.path.startsWith("666")));
});

test("turning Facebook off does not touch what Instagram hears", async () => {
  await on();
  await send("DELETE", "/page-replies");
  assert.ok(!calls.some((c) => c.name.startsWith("DELETE")));
});

test("the page can be on another app of Meta's than Instagram", async () => {
  await send("PUT", "/facebook", { token: "U", pageId: "900", appSecret: "page-app-secret" });
  await on();  // signed by Instagram's app, which has nothing to say about this page
  assert.equal((await read("/status")).pageReplies.heard, null);
  assert.equal(await event(wrote("555_1")), 403);
  assert.equal(await event(wrote("555_1"), "page-app-secret"), 200);
  assert.equal(messages().length, 1);
  // Its secret opens nothing of Instagram's.
  await send("PUT", "/rules", { texts, reels: [reel({ mediaIds: ["17900000000000001"] })] });
  await event({ object: "instagram", entry: [{ id: "100", changes: [{ field: "comments", value: { id: "c1", text: "إضاءة", media: { id: "17900000000000001" }, from: { id: "5", username: "fan" } } }] }] }, "page-app-secret");
  assert.equal(messages().length, 1);
  assert.ok(!calls.some((c) => c.name === "POST 100/messages") && !env.DB.dump().includes("page-app-secret"));
  // Connected again without typing it, and with Instagram gone.
  await send("PUT", "/facebook", { token: "U2", pageId: "900" });
  await send("DELETE", "/connection");
  assert.equal(await event(wrote("555_2", { from: { id: "8", name: "علي" } }), "page-app-secret"), 200);
  assert.equal(messages().length, 2);
  assert.equal((await read("/status")).pageSigned, true);
});

test("why Meta turned a message down is kept, as numbers only", async () => {
  await on();
  const why = async () => JSON.parse((await env.DB.prepare("SELECT value FROM settings WHERE key = 'lastFailure'").first("value")) ?? "null");
  await event(wrote("555_1"));
  assert.equal(await why(), null);
  answer = ({ name }) => name === "POST 900/messages" && Response.json({ error: { code: 100, error_subcode: 2534025, message: "منى" } }, { status: 400 });
  await event(wrote("555_2"));
  const { at: when, ...rest } = await why();
  assert.ok(Date.now() - Date.parse(when) < 60_000);
  assert.deepEqual(rest, { platform: "facebook", status: 400, code: 100, subcode: 2534025, comment: "555_2" });
  assert.deepEqual((await log()).at(-1), ["منى", "failed"]);
  await sweep(env, at(89 * 24 * 60));
  assert.ok(await why());
  await sweep(env, at(91 * 24 * 60));
  assert.equal(await why(), null, "the privacy page promises 90 days");
});

test("a page with its messages turned off is said, and its comment is answered after they are turned on", async () => {
  await on();
  answer = ({ name }) => name === "POST 900/messages" && refusal(10904);
  comments["888"] = [written("555_1", 1)];
  await sweepPage(env, at(6));
  assert.equal((await read("/status")).pageReplies.problem, "messages");
  assert.deepEqual(await log(), []);
  answer = () => null;
  await sweepPage(env, at(70));
  assert.deepEqual([await log(), (await read("/status")).pageReplies.problem], [[["منى", "sent"]], null]);
});

test("the file's message has the customer's other buttons under it, and nobody else's links", async () => {
  const extra = [{ title: "موقعي", link: "https://example.com/me" }, { title: "قناتي", link: "https://example.com/tv" }];
  const put = (extraButtons) => send("PUT", "/rules", { texts: { ...texts, extraButtons }, reels: [reel({ followersOnly: false })] });
  for (const bad of [[...extra, extra[0]], [{ title: "", link: LINK }], [{ title: "س".repeat(21), link: LINK }], [{ title: "أ", link: "http://example.com" }], "x"]) assert.equal((await put(bad)).status, 400);
  assert.equal((await put(extra)).status, 200);
  await send("PUT", "/page-replies", {});
  await event(wrote("555_1"));
  assert.equal(messages().at(-1).body.message.attachment.payload.buttons.length, 1, "only the file's message has them");
  await event(tap(button().payload));
  assert.deepEqual(messages().at(-1).body.message.attachment.payload.buttons.map((b) => [b.title, b.url]), [["افتح الملف", LINK], ["موقعي", extra[0].link], ["قناتي", extra[1].link]]);
});

const ours = (sql = "") => env.DB.sqlite.exec(`INSERT INTO posts (id, reel, platform, attempt, due, state, touched, external_id, account) VALUES ('p', 'r', 'facebook', 1, 0, 'published', '2026-12-26T00:00:00.000Z', '888', '900')${sql}`);
const remove = async (id = "888") => (await send("DELETE", `/page-media/${id}`)).json();
const deletes = () => calls.filter((c) => c.name.startsWith("DELETE")).map((c) => [c.path, c.token]);

test("a reel of ours is deleted from the page, with the page's own key", async () => {
  ours();
  answer = (c) => (c.name === "DELETE 888" ? Response.json({ success: true }) : null);
  assert.deepEqual(await remove(), { ok: true });
  assert.deepEqual(deletes(), [["888", "Bearer PAGE900"]]);
  // The service no longer answers on it.
  await send("PUT", "/rules", { texts, reels: [{ ...reel(), id: "r".repeat(36), pageIds: [] }] });
  env.DB.sqlite.exec(`UPDATE posts SET reel = '${REEL}'`);
  await on([reel({ pageIds: [] })]);
  assert.deepEqual(JSON.parse(env.DB.sqlite.prepare("SELECT value FROM settings WHERE key = 'rules'").get().value).reels[0].pageIds, []);
});

test("nothing is deleted that this service did not publish on this page", async () => {
  assert.deepEqual(await remove(), { ok: false, error: "not ours" });
  ours();
  assert.equal((await send("DELETE", "/page-media/../900")).status === 200, false);
  await send("PUT", "/facebook", { token: "U", pageId: "901" });
  assert.deepEqual(await remove(), { ok: false, error: "other account" });
  assert.deepEqual(deletes(), []);
});

test("a reel that is already gone is gone, and one that is still there is not called deleted", async () => {
  ours();
  assert.deepEqual(await remove(), { ok: false, error: "refused" });  // still in the page's list
  answer = (c) => (c.name === "GET 900/video_reels" ? Response.json({ data: [] }) : null);
  assert.deepEqual(await remove(), { ok: true });
  answer = (c) => (c.name === "GET 900/video_reels" ? refusal(1) : null);
  assert.deepEqual(await remove(), { ok: false, error: "refused" });  // nobody can say
  // Meta's bad minute, and a page with more reels than are listed.
  answer = (c) => (c.name === "DELETE 888" ? refusal(2, 500) : c.name === "GET 900/video_reels" ? Response.json({ data: [] }) : null);
  assert.deepEqual(await remove(), { ok: false, error: "unreachable" });
  answer = (c) => (c.name === "GET 900/video_reels" ? Response.json({ data: Array.from({ length: 100 }, (_, n) => ({ id: String(n) })), paging: { next: "x", cursors: { after: "a" } } }) : null);
  assert.deepEqual(await remove(), { ok: false, error: "refused" });
  // Whose it is was not written down, so another page's list proves nothing.
  env.DB.sqlite.exec("UPDATE posts SET account = NULL");
  answer = (c) => (c.name === "GET 900/video_reels" ? Response.json({ data: [] }) : null);
  assert.deepEqual(await remove(), { ok: false, error: "refused" });
});

test("says why a reel was not deleted", async () => {
  ours();
  for (const [code, why] of [[190, "expired"], [200, "permission"]]) {
    answer = (c) => (c.name === "DELETE 888" ? refusal(code, 403) : null);
    assert.deepEqual(await remove(), { ok: false, error: why });
  }
  answer = (c) => { if (c.name === "DELETE 888") throw new TypeError("net"); return null; };
  assert.deepEqual(await remove(), { ok: false, error: "unreachable" });
});

test("someone Facebook gives no name for, whose message is turned away, is told under the comment and tried for half a day", async () => {
  await on([reel()], { messages: true, comments: false, commentReplies: [], since: "2026-12-01T00:00:00.000Z" });
  comments["888"] = [{ id: "555_1", message: "إضاءة", created_time: at(1).toISOString() }];
  answer = (c) => (c.name === "POST 900/messages" ? refusal(-1, 400, 2534023) : null);
  for (let minutes = 5; minutes <= 800; minutes += 5) { await sweepPage(env, at(minutes)); if (minutes === 5) comments["888"] = []; }  // fifty newer ones hide it
  assert.equal(messages().length, 5);
  assert.deepEqual(calls.filter((c) => c.name === "POST 555_1/comments").map((c) => c.body.message), ["معلش، الرسالة ما وصلتش. ابعتلنا كلمة إضاءة في رسالة، والملف هيوصلك على طول."]);
  assert.deepEqual(await log(), [["", "failed"]]);
});

test("a comment told without a name is not told again when Facebook names its writer", async () => {
  await on([reel()], { messages: true, comments: false, commentReplies: [], since: "2026-12-01T00:00:00.000Z" });
  comments["888"] = [{ id: "555_1", message: "إضاءة", created_time: at(1).toISOString() }];
  answer = (c) => (c.name === "POST 900/messages" ? refusal(-1, 400, 2534023) : null);
  for (const minutes of [5, 20]) await sweepPage(env, at(minutes));
  await env.DB.prepare("UPDATE claims SET at = ? WHERE comment_id = 'p:1'").bind(at(-120).toISOString()).run();
  await event(wrote("555_1"));
  assert.equal(messages().length, 3);
  assert.equal(calls.filter((c) => c.name === "POST 555_1/comments").length, 1);
});
