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
  await begin(instagram);
  assert.equal((await begin({ place: "instagram" })).url.searchParams.get("config_id"), "22");
  assert.equal((await begin({ place: "facebook", appId: "11" })).status, 200, "its secret is known");
  assert.equal((await begin({ place: "facebook", appId: "12" })).status, 400, "another app has another one");
  assert.deepEqual((await read("/status")).logins, { instagram: "11", facebook: "11" });
  for (const bad of [{ place: "x" }, { ...instagram, appId: "a" }, { ...instagram, configId: "" }, { ...instagram, appSecret: "" }]) assert.equal((await begin(bad)).status, 400);
  assert.equal((await send("PUT", "/login", instagram, "bad")).status, 403);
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
