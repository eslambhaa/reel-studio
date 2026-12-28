import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import service, { publish } from "../worker.js";
import { D1, KV, refusal } from "./cloudflare.js";

const POST = "11111111-0000-4000-8000-000000000001", REEL = "3F2504E0-4F89-41D3-9A0C-0305E82C3301";
const VIDEO = "a".repeat(32), COVER = "b".repeat(32);
const due = new Date("2026-12-27T12:00:00Z");
const at = (minutes) => new Date(+due + minutes * 60_000);
const texts = { publicReplies: [], opening: "o", openingButton: "b", gate: "g", gateButton: "b", final: "f", finalButton: "b" };
const rule = (mediaIds = []) => ({ id: REEL, on: true, keyword: "إضاءة", link: "https://example.com/a", followersOnly: true, since: "2026-12-01T00:00:00.000Z", mediaIds });

let env, calls, meta, realFetch;
beforeEach(async () => {
  env = { DB: new D1(), VIDEOS: new KV(), SYNC_KEY: "k", TOKEN_KEY: "ab".repeat(32), VERIFY_TOKEN: "v", ADDRESS: "https://s" };
  calls = [];
  meta = { container: "FINISHED", phases: { uploading: "complete", processing: "not_started", publishing: "not_started" }, video: "processing", answer: () => null };
  realFetch = globalThis.fetch;
  globalThis.fetch = async (input, init = {}) => {
    const url = new URL(String(input)), path = url.pathname.replace(/^\/v\d+\.\d+\//, "").replace(/^\//, "");
    const isForm = init.body instanceof FormData;
    const call = { host: url.hostname, path, query: url.searchParams, headers: init.headers || {}, body: init.body && !isForm ? JSON.parse(init.body) : init.body, name: `${init.method || "GET"} ${path}` };
    calls.push(call);
    const custom = await meta.answer(call);
    if (custom) return custom;
    switch (call.name) {
      case "GET me": return Response.json({ user_id: "100", username: "creator" });
      case "POST 100/subscribed_apps": return Response.json({ success: true });
      case "GET 100/media": return Response.json({ data: [] });
      case "POST 100/media": return Response.json({ id: "555" });
      case "GET 555": return Response.json({ status_code: meta.container });
      case "POST 100/media_publish": return Response.json({ id: "777" });
      case "GET 777": return Response.json({ permalink: "https://www.instagram.com/reel/abc/" });
      case "GET 900": return Response.json({ name: "صفحتي", access_token: "PAGETOKEN" });
      case "POST 900/video_reels": return Response.json(call.body.upload_phase === "start" ? { video_id: "888", upload_url: "https://rupload.facebook.com/video-upload/v27.0/888" } : { success: true });
      case "POST video-upload/v27.0/888": case "POST 888": return Response.json({ success: true });
      case "GET 888": return Response.json({ status: { video_status: meta.video, uploading_phase: { status: meta.phases.uploading }, processing_phase: { status: meta.phases.processing }, publishing_phase: { status: meta.phases.publishing } } });
      case "GET debug_token": return Response.json({ data: { is_valid: true, expires_at: 0 } });
      case "POST 888/thumbnails": return Response.json({ success: true });
      default: return refusal(100);
    }
  };
  assert.equal((await send("PUT", "/connection", { host: "graph.instagram.com", token: "IGTOKEN", appSecret: "s" })).status, 200);
  assert.equal((await send("PUT", "/facebook", { token: "EAUSER", pageId: "900" })).status, 200);
  await files();
  calls.length = 0;
});
async function files() {
  for (const [id, type] of [[VIDEO, "video/mp4"], [COVER, "image/jpeg"]]) { await env.VIDEOS.put(`${id}:meta`, JSON.stringify({ size: 3, piece: 2, type })); await env.VIDEOS.put(`${id}:0`, new Uint8Array([1, 2])); await env.VIDEOS.put(`${id}:1`, new Uint8Array([3])); }
}
afterEach(() => { globalThis.fetch = realFetch; });

const send = (method, path, body, headers = { "x-sync-key": "k" }) =>
  service.fetch(new Request(`https://s${path}`, { method, headers, body: body === undefined ? undefined : typeof body === "string" || body instanceof Uint8Array ? body : JSON.stringify(body) }), env, { waitUntil() {} });
const order = (patch = {}) => ({ reel: REEL, platform: "instagram", attempt: 10, due: due.toISOString(), caption: "كابشن", video: VIDEO, cover: COVER, ...patch });
const deliver = async (patch, id = POST) => { const r = await send("PUT", `/posts/${id}`, order(patch)); return [r.status, (await r.json()).state]; };
const cancel = async (attempt = 10, id = POST) => (await send("DELETE", `/posts/${id}?attempt=${attempt}`)).status;
const post = async (id = POST) => (await (await send("GET", "/posts")).json()).posts.find((p) => p.id === id);
const run = async (...minutes) => { for (const m of minutes) await publish(env, at(m)); };
const sentLast = () => calls.filter((c) => c.path === "100/media_publish" || c.body?.upload_phase === "finish").length;

test("needs the key, and refuses an order that makes no sense", async () => {
  for (const [m, p] of [["PUT", `/posts/${POST}`], ["DELETE", `/posts/${POST}?attempt=1`], ["GET", "/posts"], ["PUT", `/files/${VIDEO}/0`], ["DELETE", `/files/${VIDEO}`], ["PUT", "/facebook"]]) {
    assert.equal((await send(m, p, m === "PUT" ? "{}" : undefined, {})).status, 403, `${m} ${p}`);
  }
  for (const patch of [{ platform: "tiktok" }, { due: "soon" }, { attempt: 0 }, { video: "../x" }, { cover: 5 }, { caption: "x".repeat(2201) }, { reel: "x" }]) {
    assert.equal((await deliver(patch))[0], 400, JSON.stringify(patch));
  }
  assert.equal((await send("PUT", "/posts/not-an-id", order())).status, 404);
});

test("publishes on Instagram at its time, once", async () => {
  assert.deepEqual(await deliver(), [200, "waiting"]);
  await run(-60);
  assert.equal(calls.length, 0, "too early: what Instagram prepares ends after a day");
  await run(-30, -29);
  assert.deepEqual([(await post()).state, sentLast()], ["ready", 0]);
  const made = calls.find((c) => c.name === "POST 100/media").body;
  assert.deepEqual(made, { media_type: "REELS", video_url: `https://s/v/${VIDEO}.mp4`, cover_url: `https://s/v/${COVER}.jpg`, caption: "كابشن", share_to_feed: true });
  await run(-1);
  assert.equal(sentLast(), 0);
  await run(0, 1, 2);
  const done = await post();
  assert.deepEqual([done.state, done.externalId, done.url, sentLast()], ["published", "777", "https://www.instagram.com/reel/abc/", 1]);
  assert.ok(done.publishedAt);
});

test("publishes on Facebook at its time, once, with its cover", async () => {
  await deliver({ platform: "facebook" });
  await run(-30, -29, -28);
  assert.deepEqual([(await post()).state, sentLast()], ["ready", 0]);
  const upload = calls.find((c) => c.host === "rupload.facebook.com");
  assert.equal(upload.headers.file_url, `https://s/v/${VIDEO}.mp4`);
  assert.equal(upload.headers.Authorization, "OAuth PAGETOKEN");
  await run(0, 1);
  assert.deepEqual([(await post()).state, sentLast()], ["publishing", 1], "accepted is not public");
  meta.phases.publishing = "complete";
  await run(2);
  assert.deepEqual([(await post()).state, (await post()).externalId, sentLast()], ["published", "888", 1]);
  assert.equal((await post()).url, "https://www.facebook.com/reel/888");
  assert.equal(calls.filter((c) => c.path === "888/thumbnails").length, 1);
});

const comments = () => calls.filter((c) => c.name === "POST 777/comments").map((c) => c.body.message);
const stories = () => calls.filter((c) => c.body?.media_type === "STORIES").length;
/// The story is another container, and another post.
const withStory = (state = () => "FINISHED") => (c) => {
  if (c.name === "POST 100/media" && c.body.media_type === "STORIES") return Response.json({ id: "556" });
  if (c.name === "GET 556") return Response.json({ status_code: state() });
  if (c.name === "POST 777/comments") return Response.json({ id: "9" });
  return null;
};

test("the first comment is written once, after the reel is out", async () => {
  meta.answer = withStory();
  await deliver({ firstComment: "إيه رأيكم؟" });
  await run(-30, -29);
  assert.deepEqual(comments(), []);
  await run(0, 1, 2);
  assert.deepEqual([comments(), (await post()).state, (await post()).error], [["إيه رأيكم؟"], "published", null]);
});

test("a first comment that is refused is said, and the reel stays out", async () => {
  await deliver({ firstComment: "إيه رأيكم؟" });
  await run(-30, -29, 0, 1, 2);
  assert.deepEqual([comments().length, (await post()).state, (await post()).error], [1, "published", "comment"]);
});

test("a run that died after publishing goes on with the rest", async () => {
  meta.answer = withStory();
  await deliver({ firstComment: "إيه رأيكم؟", story: true });
  await run(-30, -29);
  env.DB.sqlite.exec("UPDATE posts SET state = 'published', external_id = '777', published_at = '2026-12-27T12:00:00.000Z'");
  await run(1, 2, 3);
  assert.deepEqual([comments().length, stories(), sentLast()], [1, 1, 1], "the last one is the story");
});

test("the reel goes out as a story too, once, and its video stays until then", async () => {
  let is = "IN_PROGRESS";
  meta.answer = withStory(() => is);
  await deliver({ story: true });
  await run(-30, -29, 0, 1);
  assert.deepEqual([(await post()).state, stories(), sentLast()], ["published", 1, 1]);
  assert.ok(await env.VIDEOS.get(`${VIDEO}:meta`), "Instagram is still fetching it");
  is = "FINISHED";
  await run(2, 3, 4);
  assert.deepEqual([stories(), sentLast(), (await post()).error], [1, 2, null]);
  assert.deepEqual(calls.filter((c) => c.path === "100/media_publish").at(-1).body, { creation_id: "556" });
  assert.equal(await env.VIDEOS.get(`${VIDEO}:meta`), null);
});

test("a story that fails is said, and is not tried for ever", async () => {
  meta.answer = withStory(() => "ERROR");
  await deliver({ story: true });
  await run(-30, -29, 0, 1, 2, 3);
  assert.deepEqual([(await post()).state, (await post()).error, stories(), sentLast()], ["published", "story", 1, 1]);
  assert.equal(await env.VIDEOS.get(`${VIDEO}:meta`), null);
});

/// Out at its time, with what comes after it still waiting.
const outWith = async (patch, sql = "") => {
  await deliver(patch);
  await run(-30, -29);
  env.DB.sqlite.exec(`UPDATE posts SET state = 'published', external_id = '777', published_at = '2026-12-27T12:00:00.000Z'${sql}`);
};
const video = () => env.VIDEOS.get(`${VIDEO}:meta`);

test("what comes after a reel never goes out on another account", async () => {
  meta.answer = withStory();
  await outWith({ firstComment: "إيه رأيكم؟", story: true }, ", account = '99'");
  await run(1, 2, 3);
  assert.deepEqual([comments().length, stories(), sentLast(), (await post()).error, await video()], [0, 0, 0, "comment story", null]);
});

test("a story nobody answered about is looked at, and not called missing", async () => {
  let is = "FINISHED";
  meta.answer = (c) => (c.path === "100/media_publish" ? Promise.reject(new Error("timeout")) : withStory(() => is)(c));
  await outWith({ story: true });
  await run(1, 2);
  assert.deepEqual([sentLast(), (await post()).error], [1, null]);
  is = "PUBLISHED";
  await run(3, 4);
  assert.deepEqual([sentLast(), (await post()).error, await video()], [1, null, null]);
});

test("a story that never went out is said once that is sure", async () => {
  meta.answer = (c) => (c.path === "100/media_publish" ? Promise.reject(new Error("timeout")) : withStory()(c));
  await outWith({ story: true });
  await run(1, 2, 3);
  assert.equal((await post()).error, null);
  await run(9, 10);
  assert.deepEqual([sentLast(), (await post()).error, await video()], [1, "story", null]);
});

test("a first comment nobody answered about is not called missing, and not sent again", async () => {
  meta.answer = (c) => (c.name === "POST 777/comments" ? Promise.reject(new Error("timeout")) : null);
  await outWith({ firstComment: "إيه رأيكم؟" });
  await run(1, 2, 9);
  assert.deepEqual([comments().length, (await post()).error], [1, "comment?"]);
});

test("a run that died in the middle of them is heard of", async () => {
  meta.answer = (c) => (c.name === "GET 556" ? Promise.reject(new Error("timeout")) : withStory()(c));
  await outWith({ firstComment: "إيه رأيكم؟", story: true }, `, commenting = '${+at(1)}', story = 's:${+at(1)}:556'`);
  await run(2);
  assert.equal((await post()).error, null);
  await run(9);
  assert.deepEqual([comments().length, (await post()).error], [0, "comment?"]);
  await run(130);
  assert.deepEqual([sentLast(), (await post()).error, await video()], [0, "comment? story?", null]);
});

test("without an account, or without the reel's number, they end too", async () => {
  await outWith({ firstComment: "إيه رأيكم؟" }, ", external_id = NULL");
  await run(1, 60);
  assert.equal((await post()).error, null);
  await run(130);
  assert.deepEqual([comments().length, (await post()).error], [0, "comment"]);
  await deliver({ story: true }, "11111111-0000-4000-8000-000000000002");
  env.DB.sqlite.exec("UPDATE posts SET state = 'published', published_at = '2026-12-27T12:00:00.000Z' WHERE story IS NOT NULL");
  env.DB.sqlite.exec("DELETE FROM settings WHERE key = 'connection'");
  await run(60 * 30);
  assert.equal((await post("11111111-0000-4000-8000-000000000002")).error, "story");
});

test("a story and a first comment are Instagram's, and a story needs a video", async () => {
  const pictures = { video: undefined, cover: undefined, images: [VIDEO, COVER] };
  for (const patch of [{ story: "yes" }, { firstComment: 5 }, { firstComment: "x".repeat(2201) }, { story: true, platform: "facebook" }, { firstComment: "x", platform: "facebook" }, { ...pictures, story: true }]) {
    assert.equal((await deliver(patch))[0], 400, JSON.stringify(patch));
  }
  assert.equal((await deliver({ ...pictures, firstComment: "x" }))[0], 200);
});

test("two runs at once publish once", async () => {
  await deliver();
  await run(-30, -29);
  await Promise.all([publish(env, at(0)), publish(env, at(0))]);
  assert.equal(sentLast(), 1);
});

test("a lost answer is not sent again, and Instagram's own word settles it", async () => {
  await deliver();
  await run(-30, -29);
  meta.answer = (c) => { if (c.path === "100/media_publish") throw new TypeError("lost"); };
  await run(0, 1, 2);
  assert.deepEqual([(await post()).state, sentLast()], ["unknown", 1]);
  meta.container = "PUBLISHED";
  meta.answer = (c) => (c.name === "GET 100/media" ? Response.json({ data: [{ id: "778", caption: "كابشن", timestamp: at(0).toISOString(), permalink: "https://www.instagram.com/reel/x/" }] }) : null);
  await run(3);
  assert.deepEqual([(await post()).state, (await post()).externalId, sentLast()], ["published", "778", 1]);
});

test("a lost answer that Instagram never acted on becomes a failure, for the user to decide", async () => {
  await deliver();
  await run(-30, -29);
  meta.answer = (c) => { if (c.path === "100/media_publish") throw new TypeError("lost"); };
  await run(0, 1, 7);
  assert.deepEqual([(await post()).state, (await post()).error, sentLast()], ["failed", "not published", 1]);
});

test("a run that died while publishing is never repeated", async () => {
  await deliver();
  await run(-30, -29);
  env.DB.sqlite.exec("UPDATE posts SET state = 'publishing', touched = '2026-12-27T12:00:00.000Z'");
  await run(2);
  assert.equal((await post()).state, "publishing");
  await run(6);
  assert.deepEqual([(await post()).state, sentLast()], ["unknown", 0]);
});

test("a clear refusal is a failure with its reason", async () => {
  await deliver();
  await run(-30, -29);
  meta.answer = (c) => (c.path === "100/media_publish" ? refusal(9007) : null);
  await run(0, 1);
  assert.equal((await post()).state, "unknown", "Instagram itself is asked before it is called a failure");
  await run(7);
  assert.deepEqual([(await post()).state, (await post()).error, sentLast()], ["failed", "9007", 1]);
});

test("preparing is tried three times, then it says so", async () => {
  await deliver();
  meta.container = "ERROR";
  await run(-30, -29, -28, -27, -26, -25, -24, -23);
  assert.deepEqual([(await post()).state, (await post()).error], ["failed", "video"]);
  assert.equal(calls.filter((c) => c.name === "POST 100/media").length, 3);
  await deliver({ attempt: 11 });
  meta.container = "FINISHED"; meta.answer = (c) => (c.name === "POST 100/media" ? refusal(190, 401) : null);
  await run(-20, -19, -18);
  assert.deepEqual([(await post()).state, (await post()).error], ["failed", "expired"]);
});

test("a post more than two hours late never goes out", async () => {
  await deliver();
  await run(121, 122);
  assert.deepEqual([(await post()).state, sentLast()], ["missed", 0]);
  await deliver({ attempt: 11 });
  await run(90, 91, 92);
  assert.equal((await post()).state, "published");
});

test("a cancelled post never goes out, and a late order does not bring it back", async () => {
  await deliver();
  await run(-30, -29);
  assert.equal(await cancel(), 200);
  assert.equal(await cancel(), 200);
  assert.deepEqual(await deliver(), [409, "cancelled"]);
  assert.equal((await post()).state, "cancelled", "said, so the app can tell");
  await run(0, 1);
  assert.equal(sentLast(), 0);
  // Cancelled before it ever arrived.
  const other = "11111111-0000-4000-8000-000000000002";
  assert.equal(await cancel(20, other), 200);
  assert.deepEqual(await deliver({ attempt: 20 }, other), [409, "cancelled"]);
  await files();  // the cancel took them
  assert.deepEqual(await deliver({ attempt: 21 }, other), [200, "waiting"]);
});

test("a post taken back only to be changed keeps its files, and goes out again without them", async () => {
  await files();
  assert.equal((await deliver())[0], 200);
  const res = await send("DELETE", `/posts/${POST}?attempt=10&keep=1`);
  assert.deepEqual([res.status, await res.json()], [200, { ok: true, kept: true }]);
  assert.deepEqual(await deliver({ attempt: 11 }), [200, "waiting"], "the same files, not sent again");
  assert.deepEqual(await (await send("DELETE", `/posts/${POST}?attempt=11`)).json(), { ok: true, kept: false });
  assert.equal((await deliver({ attempt: 12 }))[0], 400);
});

test("what has started cannot be cancelled or replaced", async () => {
  await deliver();
  await run(-30, -29, 0);
  assert.equal(await cancel(), 409);
  assert.deepEqual(await deliver({ attempt: 99 }), [409, "published"]);
  assert.equal(sentLast(), 1);
});

test("the same order twice is one post, and a newer one takes its place", async () => {
  await deliver();
  assert.deepEqual(await deliver(), [200, "waiting"]);
  await run(-30, -29);
  assert.deepEqual(await deliver(), [200, "ready"]);
  assert.deepEqual(await deliver({ attempt: 9, caption: "قديم" }), [409, "ready"]);
  assert.deepEqual(await deliver({ attempt: 11, caption: "جديد" }), [200, "waiting"]);
  await run(-20, -19, 0);
  assert.equal(calls.filter((c) => c.name === "POST 100/media").at(-1).body.caption, "جديد");
  assert.equal(sentLast(), 1);
});

test("the word starts working the moment the reel is out", async () => {
  const rules = async () => JSON.parse(env.DB.sqlite.prepare("SELECT value FROM settings WHERE key = 'rules'").get().value).reels[0].mediaIds;
  await send("PUT", "/rules", { texts, reels: [rule()] });
  await deliver();
  await run(-30, -29, 0);
  assert.deepEqual(await rules(), ["777"]);
  await send("PUT", "/rules", { texts, reels: [rule()] });  // the app has not heard yet
  assert.deepEqual(await rules(), ["777"]);
  await send("PUT", "/rules", { texts, reels: [rule(["777"])] });
  assert.deepEqual(await rules(), ["777"]);
});

test("serves any part of the video", async () => {
  const bytes = Uint8Array.from({ length: 25 }, (_, i) => i), piece = 10;
  await send("DELETE", `/files/${VIDEO}`);
  for (let n = 0; n < 3; n++) assert.equal((await send("PUT", `/files/${VIDEO}/${n}`, bytes.slice(n * piece, (n + 1) * piece))).status, 200);
  const get = (range, method = "GET", path = `/v/${VIDEO}.mp4`) => send(method, path, undefined, range ? { range } : {});
  assert.equal((await get()).status, 404, "not until it is whole");
  await send("PUT", `/files/${VIDEO}/meta`, { size: 25, piece, type: "video/mp4" });
  const whole = await get();
  assert.deepEqual([whole.status, whole.headers.get("content-length"), whole.headers.get("content-type")], [200, "25", "video/mp4"]);
  assert.deepEqual(new Uint8Array(await whole.arrayBuffer()), bytes);
  for (const [range, a, b] of [["bytes=3-5", 3, 6], ["bytes=8-21", 8, 22], ["bytes=-4", 21, 25], ["bytes=20-", 20, 25], ["bytes=0-999", 0, 25]]) {
    const r = await get(range);
    assert.deepEqual([r.status, r.headers.get("content-range")], [206, `bytes ${a}-${b - 1}/25`], range);
    assert.deepEqual(new Uint8Array(await r.arrayBuffer()), bytes.slice(a, b), range);
  }
  assert.equal((await get("bytes=25-")).status, 416);
  assert.equal((await get(null, "HEAD")).headers.get("content-length"), "25");
  assert.equal((await get(null, "GET", `/v/${"c".repeat(32)}.mp4`)).status, 404);
  assert.match(await (await send("GET", "/robots.txt", undefined, {})).text(), /Allow: \//);
  assert.equal((await send("DELETE", `/files/${VIDEO}`)).status, 200);
  assert.equal((await get()).status, 404);
});

test("the video goes once no post needs it", async () => {
  const other = "11111111-0000-4000-8000-000000000002";
  await deliver(); await deliver({ platform: "facebook", due: at(60).toISOString() }, other);
  await run(-30, -29, 0, 1);
  assert.ok(env.VIDEOS.map.has(`${VIDEO}:0`), "Facebook still needs it");
  await run(30, 31, 32, 60, 61);
  meta.phases.publishing = "complete";
  await run(62, 90);
  assert.equal((await post(other)).state, "published");
  assert.equal([...env.VIDEOS.map.keys()].filter((k) => k.startsWith(VIDEO)).length, 0);
});

test("a page's key is locked away, and the status names the page", async () => {
  assert.ok(!env.DB.dump().includes("PAGETOKEN") && !env.DB.dump().includes("EAUSER"));
  assert.equal((await (await send("GET", "/status")).json()).facebook, "صفحتي");
  await send("DELETE", "/facebook");
  assert.equal((await (await send("GET", "/status")).json()).facebook, null);
  await deliver({ platform: "facebook" });
  await run(-30, -29);
  assert.deepEqual([(await post()).state, (await post()).error], ["failed", "not connected"]);
});

test("stays inside the free limits with many posts due together", async () => {
  for (let i = 0; i < 12; i++) await deliver({}, `11111111-0000-4000-8000-0000000000${10 + i}`);
  for (const m of [-30, -29, 0, 1]) {
    env.DB.queries = 0; calls.length = 0;
    await run(m);
    assert.ok(calls.length <= 20 && env.DB.queries <= 20, `${m}: ${calls.length} calls, ${env.DB.queries} queries`);
  }
});

test("an unknown one goes again only after the user looked", async () => {
  await deliver();
  await run(-30, -29);
  env.DB.sqlite.exec("UPDATE posts SET state = 'unknown'");
  assert.equal(await cancel(), 409);
  assert.deepEqual(await deliver({ attempt: 11 }), [409, "unknown"]);
  assert.equal((await send("DELETE", `/posts/${POST}?attempt=10&sure=1`)).status, 200);
  await files();
  assert.deepEqual(await deliver({ attempt: 11 }), [200, "waiting"]);
});

const facebook = (patch) => deliver({ platform: "facebook", ...patch });

test("Facebook still working on it is not a no", async () => {
  await facebook();
  await run(-30, -29);
  meta.answer = (c) => { if (c.body?.upload_phase === "finish") throw new TypeError("lost"); };
  await run(0, 1, 7, 30, 200);
  assert.deepEqual([(await post()).state, sentLast()], ["unknown", 1]);
  meta.phases.publishing = "completed";
  await run(201);
  assert.equal((await post()).state, "published");
});

test("a reel Facebook could not process is never called published", async () => {
  await facebook();
  await run(-30, -29, 0);
  meta.phases.processing = "error";
  await run(1);
  assert.deepEqual([(await post()).state, (await post()).error, sentLast()], ["failed", "video", 1]);
});

for (const code of [-1, 1, 2, 4]) {
  test(`refusal ${code} may be a lie, so Instagram is asked`, async () => {
    await deliver();
    await run(-30, -29);
    meta.answer = (c) => (c.path === "100/media_publish" ? refusal(code) : null);
    await run(0);
    assert.equal((await post()).state, "unknown");
    meta.container = "PUBLISHED";
    await run(1);
    assert.deepEqual([(await post()).state, sentLast()], ["published", 1]);
  });
}

test("the user's own look is checked once more against the platform", async () => {
  await deliver();
  await run(-30, -29);
  meta.answer = (c) => { if (c.path === "100/media_publish") throw new TypeError("lost"); };
  await run(0);
  meta.container = "PUBLISHED";
  assert.equal((await send("DELETE", `/posts/${POST}?attempt=10&sure=1`)).status, 409);
  assert.equal((await post()).state, "published");
});

test("a late cancel for an older order leaves the newer one", async () => {
  await deliver();
  await deliver({ attempt: 11 });
  assert.equal(await cancel(10), 409);
  assert.deepEqual([(await post()).state, (await post()).attempt], ["waiting", 11]);
  assert.equal(await cancel(11), 200);
});

test("an order without its files is refused, and can come again with them", async () => {
  await send("DELETE", `/files/${VIDEO}`);
  const res = await send("PUT", `/posts/${POST}`, order());
  assert.deepEqual([res.status, (await res.json()).error], [400, "no file"]);
  assert.equal(await post(), undefined);
});

test("busy minutes at Meta do not use up the tries", async () => {
  await deliver();
  meta.answer = (c) => (c.name === "POST 100/media" ? refusal(4) : null);
  await run(-30, -29, -28, -27, -26, -25);
  assert.equal((await post()).state, "waiting");
  meta.answer = () => null;
  await run(-24, -23, 0);
  assert.equal((await post()).state, "published");
});

test("a silent Facebook upload is looked at, not started again, and holds nobody up", async () => {
  const id = (n) => `11111111-0000-4000-8000-0000000000${n}`;
  for (const n of [21, 22, 23, 24]) await deliver({ platform: "facebook" }, id(n));
  await deliver({ due: at(5).toISOString() });
  meta.phases.uploading = "in_progress";
  meta.answer = (c) => { if (c.host === "rupload.facebook.com") throw new TypeError("slow"); };
  await run(...Array.from({ length: 40 }, (_, i) => i - 30));
  assert.equal((await post()).state, "published", "Instagram did not wait for them");
  const started = calls.filter((c) => c.body?.upload_phase === "start").length;
  assert.ok(started <= 5 * 3, `${started} uploads started`);
});

test("another Instagram account does not get what was approved for the first", async () => {
  await deliver();
  await send("PUT", "/connection", { host: "graph.instagram.com", token: "IGTOKEN", appSecret: "s" });
  assert.equal((await post()).state, "waiting", "the same account again changes nothing");
  meta.answer = (c) => (c.name === "GET me" ? Response.json({ user_id: "200", username: "other" }) : null);
  await send("PUT", "/connection", { host: "graph.instagram.com", token: "IGTOKEN2", appSecret: "s" });
  assert.deepEqual([(await post()).state, (await post()).error], ["failed", "other account"]);
});

test("a page key that ends in hours is refused", async () => {
  meta.answer = (c) => (c.name === "GET debug_token" ? Response.json({ data: { is_valid: true, expires_at: Math.floor(Date.now() / 1000) + 3600 } }) : null);
  const res = await send("PUT", "/facebook", { token: "EASHORT", pageId: "900" });
  assert.deepEqual([res.status, (await res.json()).error], [400, "short"]);
  meta.answer = (c) => (c.name === "GET debug_token" ? refusal(100) : null);
  assert.equal((await send("PUT", "/facebook", { token: "EAUSER", pageId: "900" })).status, 200, "not being told is not a no");
});

test("the status says when Facebook's key has ended", async () => {
  await facebook();
  meta.answer = (c) => (c.name === "POST 900/video_reels" ? refusal(190, 401) : null);
  await run(-30);
  assert.equal((await (await send("GET", "/status")).json()).facebookExpired, true);
  meta.answer = () => null;
  await send("PUT", "/facebook", { token: "EAUSER", pageId: "900" });
  assert.equal((await (await send("GET", "/status")).json()).facebookExpired, false);
});

test("unfinished files can be dropped, and a full store says so", async () => {
  const half = "d".repeat(32);
  for (let n = 0; n < 3; n++) await send("PUT", `/files/${half}/${n}`, "xx");
  await send("DELETE", `/files/${half}?pieces=3`);
  assert.equal([...env.VIDEOS.map.keys()].filter((k) => k.startsWith(half)).length, 0);
  env.VIDEOS.put = async () => { throw new Error("KV put() limit exceeded for the day."); };
  assert.equal((await send("PUT", `/files/${half}/0`, "xx")).status, 507);
});

test("the list says which store it is from", async () => {
  const which = async () => (await (await send("GET", "/posts")).json()).store;
  const first = await which();
  assert.ok(first.length > 20);
  assert.equal(await which(), first);
  env.DB = new D1();
  assert.notEqual(await which(), first);
});

test("two reels with the same words are told apart after a lost answer", async () => {
  const other = "11111111-0000-4000-8000-000000000002";
  await deliver({}, other);
  await run(-30, -29, 0);
  await files();
  await deliver({ due: at(3).toISOString() });
  await run(1, 2);
  meta.answer = (c) => { if (c.path === "100/media_publish") throw new TypeError("lost"); };
  await run(3);
  meta.container = "PUBLISHED";
  const line = (id, m) => ({ id, caption: "كابشن", timestamp: at(m).toISOString(), permalink: `https://www.instagram.com/reel/${id}/` });
  meta.answer = (c) => (c.name === "GET 100/media" ? Response.json({ data: [line("777", 2.5), line("779", 2.4)] }) : null);
  await run(4);
  assert.equal((await post()).externalId, "779");
});

for (const straight of [true, false]) {
  test(`a reel approved for one account never goes out on another, ${straight ? "switched" : "disconnected first"}`, async () => {
    await deliver();
    const other = "11111111-0000-4000-8000-000000000009";
    await deliver({ platform: "facebook" }, other);
    if (!straight) { await send("DELETE", "/connection"); await send("DELETE", "/facebook"); }
    meta.answer = (c) => (c.name === "GET me" ? Response.json({ user_id: "200", username: "other" }) : c.name === "GET 901" ? Response.json({ name: "تانية", access_token: "P2" }) : null);
    await send("PUT", "/connection", { host: "graph.instagram.com", token: "IGTOKEN2", appSecret: "s" });
    await send("PUT", "/facebook", { token: "EAUSER", pageId: "901" });
    calls.length = 0;
    await run(-30, -29, 0, 1);
    assert.deepEqual([(await post()).error, (await post(other)).error], ["other account", "other account"]);
    assert.equal(calls.length, 0);
  });
}

test("before it says a reel is not there, it looks for it", async () => {
  await deliver();
  await run(-30, -29);
  meta.answer = (c) => { if (c.path === "100/media_publish") throw new TypeError("lost"); };
  await run(0);
  meta.answer = (c) => (c.name === "GET 100/media" ? Response.json({ data: [{ id: "780", caption: "كابشن", timestamp: at(0).toISOString(), permalink: "https://www.instagram.com/reel/y/" }] }) : null);
  await run(7);  // the container still says it is only ready
  assert.deepEqual([(await post()).state, (await post()).externalId], ["published", "780"]);
});

test("an order for another account is not taken, and the app is told whose is connected", async () => {
  const status = await (await send("GET", "/status")).json();
  assert.deepEqual([status.account, status.page], ["100", "900"]);
  const refused = await send("PUT", `/posts/${POST}`, order({ account: "999" }));
  assert.deepEqual([refused.status, (await refused.json()).error], [400, "other account"]);
  assert.equal(await post(), undefined);
  assert.equal((await send("PUT", `/posts/${POST}`, order({ account: "x" }))).status, 400);
  assert.deepEqual(await deliver({ account: "100" }), [200, "waiting"]);
  assert.deepEqual(await deliver({ platform: "facebook", account: "900" }, "11111111-0000-4000-8000-000000000002"), [200, "waiting"]);
});

const SLIDES = ["c", "d", "e"].map((c) => c.repeat(32));
const carousel = async (patch = {}) => {
  for (const id of SLIDES) { await env.VIDEOS.put(`${id}:meta`, JSON.stringify({ size: 3, piece: 2, type: "image/jpeg" })); await env.VIDEOS.put(`${id}:0`, new Uint8Array([1, 2])); await env.VIDEOS.put(`${id}:1`, new Uint8Array([3])); }
  return deliver({ video: null, cover: null, images: SLIDES, ...patch });
};

test("pictures go out together as one post, and then they are gone", async () => {
  let made = 0;
  meta.answer = (c) => (c.name === "POST 100/media" && c.body.is_carousel_item ? Response.json({ id: String(9000 + ++made) }) : null);
  assert.deepEqual(await carousel(), [200, "waiting"]);
  await run(-30, -29, 0);
  assert.equal((await post()).state, "published");
  const bodies = calls.filter((c) => c.name === "POST 100/media").map((c) => c.body);
  assert.deepEqual(bodies.slice(0, 3).map((b) => b.image_url), SLIDES.map((id) => `https://s/v/${id}.jpg`));
  assert.deepEqual([bodies[3].media_type, bodies[3].children, bodies[3].caption], ["CAROUSEL", "9001,9002,9003", "كابشن"]);
  assert.equal(sentLast(), 1);
  assert.equal(await env.VIDEOS.get(`${SLIDES[0]}:meta`), null);
});

test("a carousel with a refused picture never goes out short", async () => {
  meta.answer = (c) => (c.body?.is_carousel_item && c.body.image_url.includes(SLIDES[1]) ? refusal(9004) : null);
  await carousel();
  await run(-30, -29, -28, -27, 0, 1);
  assert.equal((await post()).state, "failed");
  assert.equal(calls.filter((c) => c.body?.media_type === "CAROUSEL").length + sentLast(), 0);
});

test("an order has a video or from two to ten pictures, on Instagram", async () => {
  for (const bad of [{ images: SLIDES.slice(0, 1) }, { images: Array(11).fill(SLIDES[0]) }, { images: ["x", "y"] }, { platform: "facebook" }, { video: VIDEO }]) {
    assert.equal((await carousel(bad))[0], 400, JSON.stringify(bad));
  }
  assert.equal((await deliver({ video: null, cover: null, images: ["f".repeat(32), SLIDES[0]] }))[0], 400, "a file that never came");
  await carousel();
  assert.equal(await cancel(), 200);
  assert.equal(await env.VIDEOS.get(`${SLIDES[2]}:meta`), null, "cancelled, so the pictures go");
});

test("a database from an older service takes new orders", async () => {
  const old = new D1();
  old.sqlite.exec("CREATE TABLE posts (id TEXT PRIMARY KEY, reel TEXT NOT NULL, platform TEXT NOT NULL, attempt INTEGER NOT NULL, due INTEGER NOT NULL, state TEXT NOT NULL, touched TEXT NOT NULL, caption TEXT NOT NULL DEFAULT '', video TEXT, cover TEXT, tries INTEGER NOT NULL DEFAULT 0, container TEXT, external_id TEXT, url TEXT, error TEXT, published_at TEXT, looked INTEGER NOT NULL DEFAULT 0)");
  env = { ...env, DB: old };
  await send("PUT", "/connection", { host: "graph.instagram.com", token: "IGTOKEN", appSecret: "s" });
  assert.deepEqual(await deliver(), [200, "waiting"]);
  assert.equal(await cancel(), 200);
});

test("only one carousel is prepared in a run", async () => {
  meta.answer = (c) => (c.body?.is_carousel_item ? Response.json({ id: "9001" }) : null);
  await carousel();
  await carousel({}); 
  for (const n of [5, 6]) await env.DB.sqlite.prepare("INSERT INTO posts (id, reel, platform, attempt, due, state, touched, images, account) SELECT ?, reel, platform, attempt, due, state, touched, images, account FROM posts WHERE id = ?").run(`1111111${n}-0000-4000-8000-000000000001`, POST);
  await run(-30);
  assert.equal(calls.filter((c) => c.body?.is_carousel_item).length, 3);
  await run(-29);
  assert.equal(calls.filter((c) => c.body?.is_carousel_item).length, 6);
});
