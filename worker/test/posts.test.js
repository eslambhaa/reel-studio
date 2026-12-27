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
  meta = { container: "FINISHED", answer: () => null };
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
      case "POST 100/media": return Response.json({ id: "555" });
      case "GET 555": return Response.json({ status_code: meta.container });
      case "POST 100/media_publish": return Response.json({ id: "777" });
      case "GET 777": return Response.json({ permalink: "https://www.instagram.com/reel/abc/" });
      case "GET 900": return Response.json({ name: "صفحتي", access_token: "PAGETOKEN" });
      case "POST 900/video_reels": return Response.json(call.body.upload_phase === "start" ? { video_id: "888", upload_url: "https://rupload.facebook.com/video-upload/v27.0/888" } : { success: true });
      case "POST video-upload/v27.0/888": case "POST 888": return Response.json({ success: true });
      case "GET 888": return Response.json({ status: { video_status: "ready", uploading_phase: { status: "complete" }, processing_phase: { status: "complete" }, publishing_phase: { status: "not_started" } } });
      case "POST 888/thumbnails": return Response.json({ success: true });
      default: return refusal(100);
    }
  };
  assert.equal((await send("PUT", "/connection", { host: "graph.instagram.com", token: "IGTOKEN", appSecret: "s" })).status, 200);
  assert.equal((await send("PUT", "/facebook", { token: "EAUSER", pageId: "900" })).status, 200);
  calls.length = 0;
});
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
  await env.VIDEOS.put(`${COVER}:meta`, JSON.stringify({ size: 3, piece: 2, type: "image/jpeg" }));
  await env.VIDEOS.put(`${COVER}:0`, new Uint8Array([1, 2])); await env.VIDEOS.put(`${COVER}:1`, new Uint8Array([3]));
  await deliver({ platform: "facebook" });
  await run(-30, -29, -28);
  assert.deepEqual([(await post()).state, sentLast()], ["ready", 0]);
  const upload = calls.find((c) => c.host === "rupload.facebook.com");
  assert.equal(upload.headers.file_url, `https://s/v/${VIDEO}.mp4`);
  assert.equal(upload.headers.Authorization, "OAuth PAGETOKEN");
  await run(0, 1);
  assert.deepEqual([(await post()).state, (await post()).externalId, sentLast()], ["published", "888", 1]);
  assert.equal((await post()).url, "https://www.facebook.com/reel/888");
  assert.equal(calls.filter((c) => c.path === "888/thumbnails").length, 1);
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
  await run(0, 1);
  assert.equal(sentLast(), 0);
  // Cancelled before it ever arrived.
  const other = "11111111-0000-4000-8000-000000000002";
  assert.equal(await cancel(20, other), 200);
  assert.deepEqual(await deliver({ attempt: 20 }, other), [409, "cancelled"]);
  assert.deepEqual(await deliver({ attempt: 21 }, other), [200, "waiting"]);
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
  await send("PUT", `/files/${VIDEO}/0`, "x"); await send("PUT", `/files/${VIDEO}/meta`, { size: 1, piece: 10, type: "video/mp4" });
  await deliver(); await deliver({ platform: "facebook", due: at(60).toISOString() }, other);
  await run(-30, -29, 0, 1);
  assert.ok(env.VIDEOS.map.has(`${VIDEO}:0`), "Facebook still needs it");
  await run(30, 31, 32, 60, 61, 90);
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
  assert.deepEqual(await deliver({ attempt: 11 }), [200, "waiting"]);
});
