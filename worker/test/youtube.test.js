import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import service, { answerYouTube } from "../worker.js";
import { D1, KV } from "./cloudflare.js";

const REEL = "3F2504E0-4F89-41D3-9A0C-0305E82C3301";
const texts = { publicReplies: [], opening: "o", openingButton: "b", gate: "g", gateButton: "b", final: "اتفضل الملف.", finalButton: "b" };
const reel = (patch = {}) => ({ id: REEL, on: true, keyword: "دليل", link: "https://example.com/a", followersOnly: true, since: "2026-12-01T00:00:00.000Z", mediaIds: [], videoIds: ["VIDEO1"], ...patch });
const keys = { clientId: "client", clientSecret: "SECRET1", refreshToken: "REFRESH1", channelId: "UCme", key: "k1" };
const start = Date.now();
const at = (minutes) => new Date(start + minutes * 60_000);

let env, sent, reads, said, refusal, tokens, realFetch;
beforeEach(async () => {
  env = { DB: new D1(), VIDEOS: new KV(), SYNC_KEY: "k", TOKEN_KEY: "ab".repeat(32), VERIFY_TOKEN: "v", ADDRESS: "https://s" };
  [sent, reads, said, refusal, tokens] = [[], 0, [], null, () => Response.json({ access_token: "ACCESS" })];
  realFetch = globalThis.fetch;
  globalThis.fetch = async (input, init = {}) => {
    const url = new URL(String(input));
    if (url.hostname === "oauth2.googleapis.com") return tokens(init);
    assert.equal(url.hostname, "www.googleapis.com");
    assert.equal(init.headers.Authorization, "Bearer ACCESS");
    if (url.pathname.endsWith("/commentThreads")) {
      reads++;
      assert.equal(url.searchParams.get("allThreadsRelatedToChannelId"), "UCme");
      const comment = (author, text, when) => ({ snippet: { textDisplay: text, authorChannelId: { value: author }, authorDisplayName: `@${author}`, publishedAt: when.toISOString() } });
      return Response.json({ items: said.map((c) => ({
        snippet: { videoId: c.video ?? "VIDEO1", canReply: true, topLevelComment: { id: c.id, ...comment(c.author ?? "P1", c.text ?? "عايز الدليل", c.at ?? at(1)) } },
        ...(c.by ? { replies: { comments: [comment(c.by, "رد", at(1))] } } : {}),
      })) });
    }
    if (refusal) return refusal();
    sent.push(JSON.parse(init.body).snippet);
    return Response.json({ id: "r" });
  };
});
afterEach(() => { globalThis.fetch = realFetch; });

const send = (method, path, body) => service.fetch(new Request(`https://s${path}`, { method, headers: { "x-sync-key": "k" }, body: body && JSON.stringify(body) }), env, { waitUntil() {} });
const on = async (reels = [reel()]) => {
  assert.equal((await send("PUT", "/rules", { texts, reels })).status, 200);
  assert.equal((await send("PUT", "/youtube", keys)).status, 200);
};
const status = async () => (await (await send("GET", "/status")).json()).youtube;
const log = async () => (await (await send("GET", "/log")).json()).rows;
const refused = (reason, code = 403) => () => Response.json({ error: { code, errors: [{ reason }] } }, { status: code });

test("the file goes under the word on YouTube, once for each person", async () => {
  await on();
  said = [
    { id: "old", author: "P0", at: at(-60) }, { id: "c1" }, { id: "c2" }, { id: "none", author: "P2", text: "جميل" }, { id: "own", author: "UCme" },
    { id: "done", author: "P3", by: "UCme" }, { id: "friend", author: "P4", by: "P5" }, { id: "elsewhere", author: "P6", video: "VIDEO2" },
  ];
  await Promise.all([answerYouTube(env, at(2)), answerYouTube(env, at(2))]);
  await answerYouTube(env, at(5));
  assert.deepEqual(sent.map((s) => s.parentId).sort(), ["c1", "friend"]);
  assert.equal(sent[0].textOriginal, "اتفضل الملف.\nhttps://example.com/a");
  assert.deepEqual((await log()).map((r) => [r.reel, r.username, r.result]), [[REEL, "@P1", "file_sent"], [REEL, "@P4", "file_sent"]]);
  assert.deepEqual(await status(), { key: "k1", state: "on" });
  // Whoever another tool answered is not answered by us later.
  said = [{ id: "again", author: "P3", at: at(6) }];
  await answerYouTube(env, at(8));
  assert.equal(sent.length, 2);
});

test("any comment on YouTube, when the reel says so, and nothing for one that is off", async () => {
  said = [{ id: "c1", text: "جميل" }];
  await on([reel({ any: true, on: false })]);
  await answerYouTube(env, at(2));
  assert.deepEqual([sent.length, reads], [0, 0], "nothing to answer, so nothing is asked");
  await on([reel({ any: true })]);
  await answerYouTube(env, at(5));
  assert.equal(sent.length, 1);
});

test("asks YouTube every two minutes, and not without the user's key", async () => {
  await send("PUT", "/rules", { texts, reels: [reel()] });
  await answerYouTube(env, at(1));
  assert.equal(reads, 0);
  await on();
  for (const m of [2, 2.2, 3, 4]) await answerYouTube(env, at(m));
  assert.equal(reads, 2);
});

test("at most 50 a day on YouTube, and the rest the day after", async () => {
  await on();
  said = Array.from({ length: 60 }, (_, n) => ({ id: `c${n}`, author: `P${n}`, at: at(1) }));
  for (let m = 2; m < 60; m += 2) await answerYouTube(env, at(m));
  assert.equal(sent.length, 50);
  const before = reads;
  await answerYouTube(env, at(62));
  assert.equal(reads, before);
  for (let m = 1502; m < 1520; m += 2) await answerYouTube(env, at(m));
  assert.equal(sent.length, 60);
});

test("what did not reach YouTube is sent later, and is never sent twice", async () => {
  await on();
  said = [{ id: "c1" }];
  refusal = () => Promise.reject(new Error("timeout"));
  await answerYouTube(env, at(2));
  assert.deepEqual(await status(), { key: "k1", state: "offline" });
  refusal = refused("quotaExceeded");
  await answerYouTube(env, at(14));
  assert.equal((await status()).state, "quota");
  refusal = null;
  await answerYouTube(env, at(20));
  assert.equal(sent.length, 0, "it rests for an hour");
  await answerYouTube(env, at(80));
  await answerYouTube(env, at(84));
  assert.equal(sent.length, 1);
  said = [{ id: "c9", author: "P9", at: at(85) }];
  refusal = () => Promise.reject(new Error("timeout"));
  await answerYouTube(env, at(88));
  [refusal, said] = [null, [{ ...said[0], by: "UCme" }, { id: "c10", author: "P9", at: at(89) }]];
  await answerYouTube(env, at(100));
  assert.equal(sent.length, 1, "it had arrived after all");
});

test("refusals on YouTube stop the rest, and are not called answers", async () => {
  await on();
  said = Array.from({ length: 10 }, (_, n) => ({ id: `c${n}`, author: `P${n}` }));
  refusal = refused("forbidden");
  await answerYouTube(env, at(2));
  assert.equal((await status()).state, "refused");
  assert.deepEqual((await log()).map((r) => r.result), ["failed", "failed", "failed"]);
  refusal = null;
  await answerYouTube(env, at(4));
  assert.equal(sent.length, 0);
  for (let m = 64; m < 70; m += 2) await answerYouTube(env, at(m));
  assert.equal(sent.length, 7);
});

test("a sign-in that ended is said, and nothing is lost", async () => {
  await on();
  said = [{ id: "c1" }];
  tokens = () => Response.json({ error: "invalid_grant" }, { status: 400 });
  await answerYouTube(env, at(2));
  assert.equal((await status()).state, "expired");
  tokens = () => Response.json({ access_token: "ACCESS" });
  assert.equal((await send("PUT", "/youtube", { ...keys, refreshToken: "REFRESH2", key: "k2" })).status, 200);
  assert.deepEqual(await status(), { key: "k2", state: "on" });
  await answerYouTube(env, at(4));
  assert.equal(sent.length, 1, "from where it stopped");
});

test("the channel's key is kept sealed, is never told, and goes when asked", async () => {
  await on();
  for (const secret of ["SECRET1", "REFRESH1"]) assert.ok(!env.DB.dump().includes(secret), secret);
  assert.ok(!JSON.stringify(await (await send("GET", "/status")).json()).includes("REFRESH1"));
  for (const patch of [{ refreshToken: "" }, { clientSecret: 5 }, { channelId: "a b" }, { key: null }]) assert.equal((await send("PUT", "/youtube", { ...keys, ...patch })).status, 400);
  assert.equal((await service.fetch(new Request("https://s/youtube", { method: "PUT", body: JSON.stringify(keys) }), env, {})).status, 403);
  await send("DELETE", "/youtube");
  assert.equal(await status(), null);
  said = [{ id: "c1" }];
  await answerYouTube(env, at(2));
  assert.equal(reads, 0);
  assert.ok(!env.DB.dump().includes("youtube"));
});

test("whoever is forgotten is forgotten on YouTube too, and a video's number is checked", async () => {
  await on();
  said = [{ id: "c1" }];
  await answerYouTube(env, at(2));
  await send("DELETE", `/person?username=${encodeURIComponent("@P1")}`);
  assert.doesNotMatch(env.DB.dump(), /(?<![A-Za-z0-9+/])P1(?![A-Za-z0-9+/])/);  // the two letters alone: a sealed value can have them by chance
  const answer = await (await send("PUT", "/rules", { texts, reels: [reel({ videoIds: ["../x"] })] })).json();
  assert.deepEqual(answer.bad, [REEL]);
});

test("a video chosen today is not answered for yesterday", async () => {
  await on([]);
  await answerYouTube(env, at(2));
  await on([reel({ since: at(60).toISOString() })]);
  said = [{ id: "before", at: at(30) }, { id: "after", author: "P2", at: at(61) }];
  await answerYouTube(env, at(62));
  assert.deepEqual(sent.map((s) => s.parentId), ["after"]);
});
