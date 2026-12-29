import assert from "node:assert/strict";
import { afterEach, beforeEach, test } from "node:test";
import service from "../worker.js";
import { D1, KV, refusal } from "./cloudflare.js";

const SECRET = "app-secret-456";
let env, calls, answer, accounts, pages, realFetch;
beforeEach(() => {
  env = { DB: new D1(), VIDEOS: new KV(), SYNC_KEY: "k", TOKEN_KEY: "ab".repeat(32), VERIFY_TOKEN: "v", ADDRESS: "https://s" };
  [calls, answer, accounts, pages] = [[], () => null, [{ id: "100", username: "creator" }], [{ id: "900", name: "صفحتي" }]];
  realFetch = globalThis.fetch;
  globalThis.fetch = async (input, init = {}) => {
    const url = new URL(String(input)), path = url.pathname.replace(/^\/v\d+\.\d+\//, "").replace(/^\//, "");
    const call = { path, query: Object.fromEntries(url.searchParams), token: init.headers?.Authorization, name: `${init.method || "GET"} ${path}` };
    calls.push(call);
    const custom = answer(call);
    if (custom) return custom;
    if (call.name === "GET oauth/access_token") return Response.json({ access_token: call.query.grant_type === "fb_exchange_token" ? "LONG" : "GIVEN" });
    if (call.name === "GET me/assigned_instagram_accounts") return Response.json({ data: accounts });
    if (call.name === "GET me/accounts") return Response.json({ data: pages });
    if (call.name === "GET debug_token") return Response.json({ data: { expires_at: 0 } });
    if (path.endsWith("/subscribed_apps")) return Response.json({ success: true });
    const account = accounts.find((a) => a.id === path), page = pages.find((p) => p.id === path);
    if (account) return Response.json({ username: account.username });
    if (page) return Response.json({ name: page.name, access_token: `PAGE${path}` });
    return refusal(100);
  };
});
afterEach(() => { globalThis.fetch = realFetch; });

const send = (method, path, body, key = "k") => service.fetch(new Request(`https://s${path}`, { method, headers: { "x-sync-key": key }, body: body && JSON.stringify(body) }), env, { waitUntil() {} });
const read = async (path) => (await send("GET", path)).json();
const back = (query) => service.fetch(new Request(`https://s/connected?${new URLSearchParams(query)}`), env, { waitUntil() {} });
const begin = async (body) => {
  const res = await send("PUT", "/login", body), { url } = await res.json();
  return { status: res.status, url: url && new URL(url), state: url && new URL(url).searchParams.get("state") };
};
const instagram = { place: "instagram", appId: "11", appSecret: SECRET, configId: "22" };
const facebook = { place: "facebook", appId: "11", appSecret: SECRET };

test("Instagram: Meta's page is opened with the customer's own app, and coming back connects the account", async () => {
  const { url, state } = await begin(instagram);
  assert.equal(url.origin + url.pathname, "https://www.facebook.com/dialog/oauth");
  assert.deepEqual(Object.fromEntries(url.searchParams), { client_id: "11", config_id: "22", redirect_uri: "https://s/connected", response_type: "code", state, prompt: "login" });
  assert.equal((await read("/login")).state, "waiting");
  const res = await back({ code: "C", state });
  assert.deepEqual([res.status, res.headers.get("referrer-policy"), res.headers.get("cache-control")], [200, "no-referrer", "no-store"]);
  assert.deepEqual(await read("/login"), { ok: true, place: "instagram", state: "done", name: "creator", error: null, choices: [] });
  assert.equal((await read("/status")).username, "creator");
  assert.equal(calls.find((c) => c.name === "GET oauth/access_token").query.client_secret, SECRET);
});

test("Facebook: every permission is asked for, and the key that stays is the page's own", async () => {
  const { url, state } = await begin(facebook);
  assert.deepEqual(url.searchParams.get("scope").split(","), ["pages_show_list", "pages_read_engagement", "pages_manage_posts", "pages_manage_engagement", "pages_read_user_content", "pages_manage_metadata", "pages_messaging", "read_insights"]);
  await back({ code: "C", state });
  assert.deepEqual([(await read("/login")).state, (await read("/status")).facebook], ["done", "صفحتي"]);
  assert.equal(calls.find((c) => c.name === "GET 900").token, "Bearer LONG");
  assert.equal((await read("/status")).pageSigned, true, "its comments can be on an app without Instagram");
});

test("with more than one the user chooses, and only from those", async () => {
  pages.push({ id: "901", name: "التانية" });
  await back({ code: "C", state: (await begin(facebook)).state });
  const asked = await read("/login");
  assert.deepEqual([asked.state, asked.choices], ["choose", [{ id: "900", name: "صفحتي" }, { id: "901", name: "التانية" }]]);
  assert.equal((await send("PUT", "/login-choice", { id: "777" })).status, 400);
  assert.equal((await send("PUT", "/login-choice", { id: "901" })).status, 200);
  assert.deepEqual([(await read("/login")).state, (await read("/status")).page], ["done", "901"]);
  assert.equal((await send("PUT", "/login-choice", { id: "900" })).status, 400, "the key of the choice is gone");
});

test("only who began can finish: once, with the same word, and in time", async () => {
  assert.equal((await back({ code: "C", state: "x" })).status, 400);
  const { state } = await begin(instagram);
  for (const query of [{ code: "C" }, { code: "C", state: "f".repeat(32) }, { state }]) assert.equal((await back(query)).status, 400);
  assert.equal(calls.length, 0, "nothing is sent to Meta for a stranger");
  const [one, two] = await Promise.all([back({ code: "C", state }), back({ code: "C", state })]);
  assert.deepEqual([one.status, two.status].sort(), [200, 400]);
  assert.equal((await back({ code: "C", state })).status, 400);
  const late = await begin(instagram), real = Date.now;
  Date.now = () => real() + 16 * 60_000;
  try {
    assert.equal((await back({ code: "C", state: late.state })).status, 400);
    assert.equal((await read("/login")).state, "none");
  } finally { Date.now = real; }
});

test("nothing is changed when the user says no, or Meta does", async () => {
  await back({ code: "C", state: (await begin(instagram)).state });
  const no = await back({ error: "access_denied", error_description: "<b>x</b>", state: (await begin(instagram)).state });
  assert.equal((await no.text()).includes("<b>x"), false);
  assert.deepEqual([(await read("/login")).state, (await read("/login")).error], ["failed", "cancelled"]);
  answer = (c) => (c.name === "GET oauth/access_token" ? refusal(1) : null);
  await back({ code: "C", state: (await begin(instagram)).state });
  assert.equal((await read("/login")).error, "refused");
  [answer, accounts] = [() => null, []];
  await back({ code: "C", state: (await begin(instagram)).state });
  assert.equal((await read("/login")).error, "no account");
  assert.equal((await read("/status")).username, "creator", "the connection from before still works");
});

test("the second time needs only the button, and the same app serves both", async () => {
  assert.equal((await begin({ place: "instagram" })).status, 400);
  const first = await begin(instagram);
  assert.deepEqual((await read("/status")).logins, { instagram: null, facebook: null }, "Meta has not taken it yet");
  assert.equal((await begin({ place: "instagram" })).status, 400);
  await back({ code: "C", state: (await begin(instagram)).state });
  assert.notEqual(first.state, null);
  assert.equal((await begin({ place: "instagram" })).url.searchParams.get("config_id"), "22");
  assert.equal((await begin({ place: "facebook", appId: "11" })).status, 200, "its secret is known");
  assert.equal((await begin({ place: "facebook", appId: "12" })).status, 400, "another app has another one");
  for (const bad of [{ place: "x" }, { ...instagram, appId: "a" }, { ...instagram, configId: "" }, { ...instagram, appSecret: "" }]) assert.equal((await begin(bad)).status, 400);
  assert.equal((await send("PUT", "/login", instagram, "bad")).status, 403);
  await back({ code: "C", state: (await begin({ place: "facebook", appId: "11" })).state });
  assert.deepEqual((await read("/status")).logins, { instagram: "11", facebook: "11" });
  assert.equal((await send("DELETE", "/login")).status, 200);
  assert.deepEqual((await read("/status")).logins, { instagram: null, facebook: null });
});

test("one that was connected by hand has its app already", async () => {
  await send("PUT", "/connection", { host: "graph.facebook.com", userId: "100", token: "T", appSecret: SECRET, appId: "11" });
  const status = await read("/status");
  assert.deepEqual([status.logins.instagram, status.app], [null, "11"], "the number of its configuration is still missing");
  assert.equal((await begin({ place: "facebook", appId: "11" })).status, 200);
  assert.equal((await begin({ place: "instagram", appId: "11", configId: "22" })).status, 200);
});

test("no key or secret is stored in the open", async () => {
  pages.push({ id: "901", name: "التانية" });
  await back({ code: "CODE", state: (await begin(facebook)).state });
  for (const secret of [SECRET, "LONG", "GIVEN", "CODE"]) assert.equal(env.DB.dump().includes(secret), false, secret);
});

test("a page on Instagram's app does not take Instagram's signals away", async () => {
  await back({ code: "C", state: (await begin(instagram)).state });
  await back({ code: "C", state: (await begin({ place: "facebook", appId: "11" })).state });
  const event = async (object, secret) => {
    const raw = JSON.stringify({ object, entry: [] });
    const key = await crypto.subtle.importKey("raw", new TextEncoder().encode(secret), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
    const hex = Buffer.from(await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(raw))).toString("hex");
    return (await service.fetch(new Request("https://s/webhook", { method: "POST", body: raw, headers: { "content-length": String(Buffer.byteLength(raw)), "x-hub-signature-256": `sha256=${hex}` } }), env, { waitUntil() {} })).status;
  };
  assert.equal(await event("instagram", SECRET), 200);
  assert.notEqual((await read("/status")).lastEvent, null);
  assert.equal(await event("page", SECRET), 200);
  await back({ code: "C", state: (await begin({ place: "facebook", appId: "12", appSecret: "other" })).state });
  assert.deepEqual([await event("page", SECRET), await event("page", "other")], [403, 200], "on its own app only that one speaks for it");
});

test("changing one's mind ends the visit, even when the code is already being used", async () => {
  for (const stop of ["/login-visit", "/connection"]) {
    const { state } = await begin(instagram);
    assert.equal((await send("DELETE", stop)).status, 200);
    assert.equal((await back({ code: "C", state })).status, 400);
  }
  const { state } = await begin(instagram);
  answer = (c) => { if (c.name === "GET me/assigned_instagram_accounts") env.DB.sqlite.exec("DELETE FROM settings WHERE key = 'login'"); return null; };
  await back({ code: "C", state });
  assert.equal((await read("/status")).connected, false);
});

test("an older visit does not speak over a newer one", async () => {
  const old = await begin(instagram);
  let newer;
  answer = (c) => (c.name === "GET me/assigned_instagram_accounts" && !newer ? (newer = begin(facebook)).then(() => Response.json({ data: accounts })) : null);
  await back({ code: "C", state: old.state });
  answer = () => null;
  const now = await read("/login");
  assert.deepEqual([now.place, now.state], ["facebook", "waiting"]);
  assert.equal((await back({ code: "C", state: (await newer).state })).status, 200);
  assert.equal((await read("/login")).name, "صفحتي");
});

test("an app that Meta turns away does not take the place of one that works", async () => {
  await back({ code: "C", state: (await begin(instagram)).state });
  answer = (c) => (c.name === "GET oauth/access_token" ? refusal(1) : null);
  await back({ code: "C", state: (await begin({ ...instagram, appId: "12", appSecret: "wrong" })).state });
  assert.equal((await read("/status")).logins.instagram, "11");
});

test("a page that answers comments goes on after it is connected again", async () => {
  await back({ code: "C", state: (await begin(facebook)).state });
  await send("PUT", "/page-replies", {});
  calls.length = 0;
  await back({ code: "C", state: (await begin({ ...facebook, appId: "12", appSecret: "other" })).state });
  assert.equal(calls.some((c) => c.name === "POST 900/subscribed_apps"), true, "the new app has to be told too");
});

test("the app's secret is tried when it is pasted, and an empty privacy page is filled", async () => {
  let policy = "", takes = true;
  answer = (c) => (c.path !== "11" ? null : c.token !== `Bearer 11|${SECRET}` ? refusal(190, 401)
    : c.name === "POST 11" ? (takes ? Response.json({ success: true }) : refusal(100)) : Response.json({ id: "11", ...(policy && { privacy_policy_url: policy }) }));
  const paste = async (body) => (await send("PUT", "/login-app", body)).json();
  const sent = () => calls.filter((c) => c.name === "POST 11").map((c) => c.query);
  assert.deepEqual(await paste({ appId: "11", appSecret: "wrong" }), { ok: false, error: "secret" });
  assert.deepEqual(sent(), []);
  assert.deepEqual(await paste({ appId: "11", appSecret: SECRET }), { ok: true, privacy: true });
  assert.deepEqual(sent(), [{ privacy_policy_url: "https://s/privacy" }]);
  policy = "https://mine.example";
  assert.deepEqual([await paste({ appId: "11", appSecret: SECRET }), sent().length], [{ ok: true, privacy: true }, 1], "the customer's own page stays");
  [policy, takes] = ["", false];
  assert.deepEqual(await paste({ appId: "11", appSecret: SECRET }), { ok: true, privacy: false }, "it is copied by hand then");
  for (const bad of [{}, { appId: "a", appSecret: SECRET }, { appId: "11" }]) assert.equal((await paste(bad)).error, "incomplete");
  for (const bad of [() => { throw new TypeError("offline"); }, () => refusal(2, 500), () => refusal(4)]) {
    answer = bad;
    assert.equal((await paste({ appId: "11", appSecret: SECRET })).error, "unreachable", "Meta's bad minute is not a wrong secret");
  }
  assert.equal((await send("PUT", "/login-app", { appId: "11", appSecret: SECRET }, "bad")).status, 403);
  assert.deepEqual((await read("/status")).logins, { instagram: null, facebook: null }, "nothing is kept");
});

test("the signals are asked for again once they are set up at Meta", async () => {
  assert.equal((await (await send("PUT", "/listen")).json()).error, "not connected");
  answer = (c) => (c.path === "100/subscribed_apps" ? refusal(200, 403) : null);
  await back({ code: "C", state: (await begin(instagram)).state });
  assert.equal((await read("/status")).live, false);
  assert.deepEqual(await (await send("PUT", "/listen")).json(), { ok: true, live: false });
  answer = () => null;
  assert.deepEqual(await (await send("PUT", "/listen")).json(), { ok: true, live: true });
  assert.equal((await read("/status")).live, true);
  answer = (c) => (c.path === "100/subscribed_apps" ? refusal(2, 500) : null);
  assert.equal((await (await send("PUT", "/listen")).json()).error, "unreachable");
  assert.equal((await read("/status")).live, true, "nobody said no");
});
