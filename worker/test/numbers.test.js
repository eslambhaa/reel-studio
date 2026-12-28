import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import service, { measure } from "../worker.js";
import { D1, KV, refusal } from "./cloudflare.js";

const M = (n) => String(17900000000000000n + BigInt(n));
const at = (day, hour = 12) => new Date(`2026-12-${day}T${hour}:00:00Z`);
let env, calls, ig, realFetch;
beforeEach(async () => {
  env = { DB: new D1(), VIDEOS: new KV(), SYNC_KEY: "k", TOKEN_KEY: "ab".repeat(32), VERIFY_TOKEN: "v", ADDRESS: "https://s" };
  calls = []; realFetch = globalThis.fetch;
  ig = { media: [], views: {}, answer: () => null };
  globalThis.fetch = async (input) => {
    const url = new URL(String(input)), path = url.pathname.replace(/^\/v\d+\.\d+\//, "").replace(/^\//, "");
    const call = { path, query: url.searchParams, host: url.hostname };
    calls.push(call);
    const custom = ig.answer(call);
    if (custom) return custom;
    if (path === "me") return Response.json({ user_id: "100", username: "creator" });
    if (path === "100/subscribed_apps") return Response.json({ success: true });
    if (path === "100") return Response.json({ followers_count: 1500 });
    if (path === "100/media") return Response.json({ data: ig.media });
    if (path === "900") return Response.json({ name: "ص", access_token: "P" });
    if (path === "888") return Response.json({ views: 40, likes: { summary: { total_count: 4 } }, comments: { summary: { total_count: 2 } } });
    if (path.endsWith("/insights")) {
      const views = ig.views[path.split("/")[0]];
      return Response.json({ data: [["views", views], ["reach", 5], ["saved", 1], ["shares", 0]].filter(([name]) => call.query.get("metric").split(",").includes(name)).map(([name, value]) => ({ name, values: [{ value }] })) });
    }
    return refusal(100);
  };
  await send("PUT", "/connection", { host: "graph.instagram.com", token: "T", appSecret: "s" });
  calls.length = 0;
});
afterEach(() => { globalThis.fetch = realFetch; });
const send = (method, path, body) => service.fetch(new Request(`https://s${path}`, { method, headers: { "x-sync-key": "k" }, body: body && JSON.stringify(body) }), env, { waitUntil() {} });
const numbers = async (since = "2026-01-01") => (await send("GET", `/numbers?since=${since}`)).json();
const post = (n, patch = {}) => ({ id: M(n), caption: `ريل ${n}`, permalink: `https://www.instagram.com/reel/${n}/`, timestamp: at(20).toISOString(), like_count: 3, comments_count: 1, ...patch });

test("writes the numbers down every day, and the last of the day stays", async () => {
  ig.media = [post(1)]; ig.views = { [M(1)]: 100 };
  await measure(env, at(27, "08"));
  ig.views[M(1)] = 130;
  await measure(env, at(27, 20));
  ig.views[M(1)] = 150;
  await measure(env, at(28));
  const all = await numbers();
  assert.deepEqual(all.numbers.map((n) => [n.day, n.views]), [["2026-12-27", 130], ["2026-12-28", 150]]);
  assert.deepEqual(all.numbers[0], { day: "2026-12-27", media: M(1), views: 130, reach: 5, saves: 1, shares: 0, likes: 3, comments: 1 });
  assert.deepEqual(all.days, [{ day: "2026-12-27", followers: 1500 }, { day: "2026-12-28", followers: 1500 }]);
  assert.deepEqual(all.media, [{ id: M(1), platform: "instagram", caption: "ريل 1", permalink: "https://www.instagram.com/reel/1/", at: at(20).toISOString() }]);
  assert.deepEqual((await numbers("2026-12-28")).numbers.map((n) => n.day), ["2026-12-28"]);
});

test("asks again only after six hours", async () => {
  ig.media = [post(1)];
  for (let i = 0; i < 8; i++) await measure(env, new Date(+at(27, "08") + i * 60_000));  // with the days before it
  calls.length = 0;
  await measure(env, at(27, 13));
  assert.equal(calls.length, 0);
  await measure(env, at(27, 14));
  assert.ok(calls.length > 0);
});

test("a number that is not given is missing, not zero", async () => {
  ig.media = [post(1), post(2, { like_count: undefined })];
  ig.answer = (c) => (c.path.endsWith("/insights") ? refusal(10, 403) : null);
  await measure(env, at(27));
  const all = await numbers();
  assert.deepEqual(all.numbers.map((n) => [n.views, n.likes, n.comments]), [[null, 3, 1], [null, null, 1]]);
  assert.equal(all.refused, true, "and why is said");
});

test("older apps of Meta without views still give the rest", async () => {
  ig.media = [post(1)]; ig.views = { [M(1)]: 9 };
  ig.answer = (c) => (c.query.get("metric")?.includes("views") ? refusal(100) : null);
  await measure(env, at(27));
  assert.deepEqual((await numbers()).numbers.map((n) => [n.views, n.reach]), [[null, 5]]);
});

test("many posts are measured in turns inside the limits", async () => {
  ig.media = Array.from({ length: 50 }, (_, i) => post(i));
  for (let i = 0; i < 4; i++) {
    calls.length = 0;
    await measure(env, new Date(+at(27) + i * 60_000));
    assert.ok(calls.length <= 40, `${calls.length}`);
  }
  assert.equal((await numbers()).numbers.length, 50);
  for (let i = 4; i < 12; i++) await measure(env, new Date(+at(27) + i * 60_000));  // the days before it
  calls.length = 0;
  await measure(env, new Date(+at(27) + 12 * 60_000));
  assert.equal(calls.length, 0, "done for now");
});

test("a silence is tried again, and is not a day of nothing", async () => {
  ig.answer = () => { throw new TypeError("net"); };
  await measure(env, at(27));
  assert.deepEqual((await numbers()).numbers, []);
  ig.answer = () => null; ig.media = [post(1)];
  await measure(env, new Date(+at(27) + 60 * 60_000));
  assert.equal((await numbers()).numbers.length, 1);
});

test("counts Facebook's reels that this service published", async () => {
  await send("PUT", "/facebook", { token: "U", pageId: "900" });
  env.DB.sqlite.exec(`INSERT INTO posts (id, reel, platform, attempt, due, state, touched, caption, external_id, url, published_at)
    VALUES ('p', 'r', 'facebook', 1, 0, 'published', '2026-12-26T00:00:00.000Z', 'ف', '888', 'https://www.facebook.com/reel/888', '2026-12-26T00:00:00.000Z')`);
  await measure(env, at(27));
  const all = await numbers();
  assert.deepEqual(all.numbers.map((n) => [n.media, n.views, n.likes, n.comments]), [["888", 40, 4, 2]]);
  assert.equal(all.media[0].platform, "facebook");
});

test("counts every reel of the page, and who follows it", async () => {
  let reels = [{ id: "888", description: "قديم", created_time: "2026-11-01T10:00:00+0000" }, { id: "889", created_time: "2026-11-02T10:00:00+0000" }], isRefused = false;
  ig.answer = (c) => {
    if (c.path === "900" && c.query.get("fields") === "followers_count") return isRefused ? refusal(10, 403) : Response.json({ followers_count: 70 });
    if (c.path === "900/video_reels") return isRefused ? refusal(10, 403) : Response.json({ data: reels });
    if (c.path === "889") return Response.json({ views: 7 });
    return null;
  };
  ig.media = [post(1)]; ig.views = { [M(1)]: 100 };
  await send("PUT", "/facebook", { token: "U", pageId: "900" });
  await measure(env, at(27));
  const all = await numbers();
  assert.deepEqual(all.numbers.map((n) => [n.media, n.views]).sort(), [[M(1), 100], ["888", 40], ["889", 7]]);
  assert.deepEqual(all.pageDays, [{ day: "2026-12-27", followers: 70 }]);
  assert.equal(all.page, "900");
  assert.deepEqual(all.media.find((m) => m.id === "888"), { id: "888", platform: "facebook", caption: "قديم", permalink: "https://www.facebook.com/reel/888", at: "2026-11-01T10:00:00.000Z" });
  isRefused = true;
  await measure(env, at(28));
  assert.deepEqual((await numbers("2026-12-28")).numbers.map((n) => n.media), [M(1)], "Instagram goes on without it");
});

test("another page starts its own numbers, and Instagram keeps its", async () => {
  ig.answer = (c) => {
    if (["900", "901"].includes(c.path)) return Response.json(c.query.get("fields") === "followers_count" ? { followers_count: 70 } : { name: "ص", access_token: "P" });
    if (c.path === "900/video_reels") return Response.json({ data: [{ id: "888", created_time: "2026-11-01T10:00:00+0000" }] });
    if (c.path === "901/video_reels") return Response.json({ data: [] });
    return null;
  };
  ig.media = [post(1)]; ig.views = { [M(1)]: 100 };
  await send("PUT", "/facebook", { token: "U", pageId: "900" });
  await measure(env, at(27));
  await send("PUT", "/facebook", { token: "U", pageId: "901" });
  await measure(env, at(28));
  const all = await numbers();
  assert.deepEqual([all.page, all.media.map((m) => m.id), all.pageDays.map((d) => d.day), all.days.length], ["901", [M(1)], ["2026-12-28"], 2]);
});

test("more than a hundred posts are all counted", async () => {
  const all = Array.from({ length: 130 }, (_, i) => post(i));
  ig.answer = (c) => (c.path === "100/media" ? Response.json(c.query.get("after") ? { data: all.slice(100) } : { data: all.slice(0, 100), paging: { next: "x", cursors: { after: "A" } } }) : null);
  for (let i = 0; i < 9; i++) {
    calls.length = 0;
    await measure(env, new Date(+at(27) + i * 60_000));
    assert.ok(calls.length <= 40, `${calls.length}`);
  }
  assert.equal((await numbers()).numbers.length, 130);
});

/// How Meta answers about a whole account, day by day.
const byDay = (name, c, value) => {
  const [since, until] = ["since", "until"].map((k) => Number(c.query.get(k)) * 1000), values = [];
  for (let t = since; t < until; t += 86_400_000) values.push({ value: value(new Date(t).toISOString().slice(0, 10)), end_time: new Date(t + 86_400_000).toISOString() });
  return Response.json({ data: [{ name, values }] });
};
const untilDone = async (time) => {
  for (let i = 0; i < 12; i++) {
    calls.length = 0;
    await measure(env, new Date(+time + i * 60_000));
    assert.ok(calls.length <= 45, `${calls.length}`);
  }
};

test("what Instagram keeps of the past is asked for, so that a chart does not start empty", async () => {
  const asked = [];
  let isLate = true, fails = true;
  ig.answer = (c) => {
    if (c.path !== "100/insights" || c.query.get("metric") === "online_followers") return null;
    if (c.query.get("metric") === "active_follower_count") {
      assert.ok(Number(c.query.get("since")) * 1000 >= Date.parse("2026-07-07"));
      return byDay("active_follower_count", c, () => 1400);
    }
    const since = Number(c.query.get("since")), day = new Date(since * 1000).toISOString().slice(0, 10);
    assert.deepEqual([c.query.get("metric"), c.query.get("period"), c.query.get("metric_type"), Number(c.query.get("until")) - since], ["views", "day", "total_value", 86400]);
    if (day === "2026-12-10" && fails) { fails = false; return refusal(2, 500); }
    asked.push(day);
    return Response.json({ data: day === "2026-12-26" && isLate ? [] : [{ name: "views", total_value: { value: 1000 } }] });
  };
  await untilDone(at(27));
  await untilDone(at(27, 13));
  let all = await numbers();
  assert.deepEqual([all.past.length, all.past.some((d) => d.day === "2026-12-27"), all.past.some((d) => d.day === "2026-12-10")], [88, false, true], "today is not over, an empty answer is not a zero, and a bad minute passes");
  assert.deepEqual(all.past.find((d) => d.day === "2026-12-20"), { platform: "instagram", day: "2026-12-20", views: 1000, followers: null });
  assert.deepEqual([all.days[0], all.days.at(-1)], [{ day: "2026-07-07", followers: 1400 }, { day: "2026-12-27", followers: 1500 }]);
  isLate = false; asked.length = 0;
  await untilDone(at(28));
  assert.deepEqual([asked.sort(), (await numbers()).past.length], [["2026-12-25", "2026-12-26", "2026-12-27"], 90], "only what can still change");
});

test("an account without the newer followers' count still has the last month's", async () => {
  ig.answer = (c) => (c.path !== "100/insights" ? null : c.query.get("metric") === "follower_count" ? byDay("follower_count", c, () => 7) : refusal(100));
  await untilDone(at(27));
  const { past } = await numbers();
  assert.deepEqual([past.length, past[0].followers, past[0].views], [29, 7, null]);
});

test("the page's last two years are asked for once, and then only the end", async () => {
  let windows = [], isRefused = true;
  ig.answer = (c) => {
    if (c.path === "900" && c.query.get("fields") === "followers_count") return Response.json({ followers_count: 70 });
    if (c.path === "900/video_reels") return Response.json({ data: [] });
    if (c.path === "901") return Response.json({ name: "ص", access_token: "P" });
    if (c.path !== "900/insights") return null;
    if (isRefused) return refusal(10, 403);
    windows.push((c.query.get("until") - c.query.get("since")) / 86400);
    return byDay(c.query.get("metric"), c, () => (c.query.get("metric") === "page_follows" ? 60 : 30));
  };
  await send("PUT", "/facebook", { token: "U", pageId: "900" });
  await untilDone(at(26));
  assert.equal((await numbers()).past.filter((d) => d.platform === "facebook").length, 0);
  assert.equal((await numbers()).pageRefused, true);
  isRefused = false;
  await untilDone(at(27));
  let all = await numbers("2024-01-01");
  const page = all.past.filter((d) => d.platform === "facebook");
  assert.ok(page.length >= 700 && page.length <= 730 && windows.every((n) => n <= 90), `${page.length}`);
  assert.equal(all.pageRefused, false);
  assert.deepEqual([page[0].views, all.pageDays.at(-1), all.pageDays.at(-3).followers], [30, { day: "2026-12-27", followers: 70 }, 60]);
  windows = [];
  await untilDone(at(28));
  assert.equal(windows.length, 2);
  await send("PUT", "/facebook", { token: "U", pageId: "901" });
  await untilDone(at(29));
  assert.equal((await numbers("2024-01-01")).past.filter((d) => d.platform === "facebook").length, 0, "another page");
});

test("history that was refused comes once it is allowed", async () => {
  let isRefused = true;
  ig.answer = (c) => (c.path !== "100/insights" || c.query.get("metric") !== "views" ? null : isRefused ? refusal(10, 403) : Response.json({ data: [{ name: "views", total_value: { value: 9 } }] }));
  await untilDone(at(26));
  isRefused = false;
  await untilDone(at(27));
  assert.ok((await numbers()).past.length >= 89);
});

test("one bad answer does not cut the page's history short", async () => {
  let n = 0;
  ig.answer = (c) => {
    if (c.path === "900/video_reels") return Response.json({ data: [] });
    if (c.path !== "900/insights") return null;
    return ++n === 4 ? refusal(2, 502) : byDay(c.query.get("metric"), c, () => 5);
  };
  await send("PUT", "/facebook", { token: "U", pageId: "900" });
  await untilDone(at(26));
  await untilDone(at(27));
  assert.ok((await numbers()).past.filter((d) => d.platform === "facebook").length >= 700);
});

test("comes in pages, and needs the key", async () => {
  await measure(env, at(27));
  const add = env.DB.sqlite.prepare("INSERT INTO numbers (day, media, views) VALUES (?, ?, 1)");
  for (let d = 1; d <= 3; d++) for (let m = 0; m < 900; m++) add.run(`2026-11-0${d}`, String(m));
  const first = await numbers("2026-11-01");
  assert.equal(first.more, true);
  assert.deepEqual([...new Set(first.numbers.map((n) => n.day))], ["2026-11-01", "2026-11-02"], "whole days only");
  assert.equal((await numbers("2026-11-03")).more, false);
  assert.equal((await service.fetch(new Request("https://s/numbers"), env, {})).status, 403);
});

test("one odd post does not take the views of the others", async () => {
  ig.media = [post(1), post(2)]; ig.views = { [M(1)]: 9, [M(2)]: 8 };
  ig.answer = (c) => (c.path === `${M(1)}/insights` && c.query.get("metric").includes("views") ? refusal(100) : null);
  await measure(env, at(27));
  assert.deepEqual((await numbers()).numbers.map((n) => n.views), [null, 8]);
});

test("another account starts its own numbers", async () => {
  ig.media = [post(1)]; ig.views = { [M(1)]: 100 };
  await measure(env, at(26));
  assert.equal((await numbers()).account, "100");
  await send("DELETE", "/connection");
  ig.answer = (c) => (c.path === "me" ? Response.json({ user_id: "200", username: "other" }) : c.path === "200" ? Response.json({ followers_count: 3 }) : c.path === "200/media" ? Response.json({ data: [post(5)] }) : null);
  await send("PUT", "/connection", { host: "graph.instagram.com", token: "T2", appSecret: "s" });
  await measure(env, at(27));
  const all = await numbers();
  assert.deepEqual([all.account, all.days.map((d) => d.followers), all.media.map((m) => m.id)], ["200", [3], [M(5)]]);
});

test("Facebook alone is measured too, and a post nobody is sure about does not stop it", async () => {
  await send("DELETE", "/connection");
  await send("PUT", "/facebook", { token: "U", pageId: "900" });
  env.DB.sqlite.exec(`INSERT INTO posts (id, reel, platform, attempt, due, state, touched, caption, external_id, url, published_at, container) VALUES
    ('p', 'r', 'facebook', 1, 0, 'published', '2026-12-26T00:00:00.000Z', 'ف', '888', 'https://www.facebook.com/reel/888', '2026-12-26T00:00:00.000Z', null),
    ('q', 'r', 'facebook', 1, 0, 'unknown', '${new Date().toISOString()}', 'ف', null, null, null, '999')`);
  const waiting = [];
  await service.scheduled({}, env, { waitUntil: (p) => waiting.push(p) });
  await Promise.all(waiting);
  assert.deepEqual((await numbers()).numbers.map((n) => n.views), [40]);
});

test("when followers are online, asked once a day and given by the hour", async () => {
  ig.media = [post(1)];
  ig.answer = (c) => (c.query.get("metric") === "online_followers"
    ? Response.json({ data: [{ values: [{ value: { 0: 5, 13: 40 }, end_time: "2026-12-26T08:00:00+0000" }, { value: {}, end_time: "2026-12-27T08:00:00+0000" }] }] }) : null);
  await measure(env, at(27, "08"));
  await measure(env, at(27, 15));
  assert.equal(calls.filter((c) => c.query.get("metric") === "online_followers").length, 1);
  const hour = (iso) => Date.parse(iso) / 3600_000;
  assert.deepEqual((await numbers()).online, [[hour("2026-12-25T08:00:00Z"), 5], [hour("2026-12-25T21:00:00Z"), 40]]);
  // An account too small for it, or without the permission, keeps the rest.
  ig.answer = (c) => (c.query.get("metric") === "online_followers" ? refusal(100) : null);
  await measure(env, at(28, "09"));
  const all = await numbers();
  assert.equal(all.numbers.at(-1).day, "2026-12-28");
  assert.equal(all.online.length, 2, "what was known stays");
});
