import { test } from "node:test";
import assert from "node:assert/strict";
import { platform, toStore, appStoreLink } from "../src/store.js";
import worker from "../src/index.js";

const UA = {
  iphone: "Mozilla/5.0 (iPhone; CPU iPhone OS 26_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Mobile/15E148 Safari/604.1",
  ipad: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
  pixel: "Mozilla/5.0 (Linux; Android 16; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Mobile Safari/537.36",
  windows: "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/140.0.0.0 Safari/537.36",
  imessage: "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_11_1) AppleWebKit/601.2.4 (KHTML, like Gecko) Version/9.0.1 Safari/601.2.4 facebookexternalhit/1.1 Facebot Twitterbot/1.0",
  googlebot: "Mozilla/5.0 (Linux; Android 6.0.1; Nexus 5X Build/MMB29P) AppleWebKit/537.36 Chrome/140.0.0.0 Mobile Safari/537.36 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)",
};
const JOIN = "https://camo-track.app/android";
const PLAY = "https://play.google.com/store/apps/details?id=app.camotrack.android";

const open = (path, ua, env = {}, method = "GET") =>
  worker.fetch(new Request(`https://camo-track.app${path}`, { method, headers: ua ? { "user-agent": ua } : {} }), env);

test("each device is told apart; previewers count as neither phone", () => {
  assert.deepEqual(Object.values(UA).map(platform), ["ios", "mac", "android", "other", "other", "other"]);
  assert.equal(platform(null), "other");
});

test("the shared link goes to the right store", async () => {
  const to = async (ua, env) => (await open("/go/app", ua, env)).headers.get("location");
  assert.equal(await to(UA.iphone), appStoreLink("share-card"));
  assert.equal(await to(UA.pixel), JOIN);
  assert.equal(await to(UA.pixel, { ANDROID_LINK: PLAY }), PLAY);
  assert.equal(await to(UA.windows), "https://camo-track.app/");
  assert.equal(await to(UA.imessage), "https://camo-track.app/");
  assert.equal((await open("/go/app", UA.iphone, {}, "HEAD")).status, 302);
  assert.equal((await open("/go/app", UA.iphone, {}, "POST")).status, 404);
});

test("an iPad, which says it is a Mac, is sent on by the page", async () => {
  const page = await open("/go/app", UA.ipad);
  assert.equal(page.status, 200);
  const script = /<script>(.*)<\/script>/.exec(await page.text())[1];
  const lands = (maxTouchPoints) => {
    let url;
    new Function("navigator", "location", script)({ maxTouchPoints }, { replace: (u) => { url = u; } });
    return url;
  };
  assert.equal(lands(5), appStoreLink("share-card"));
  assert.equal(lands(0), "https://camo-track.app/");
});

test("an overlay's scan is counted, then goes to the right store", async () => {
  let counted = 0;
  const env = { DB: { prepare: () => ({ bind: () => ({ run: async () => { counted += 1; } }) }) } };
  const ios = await open("/go/0123456789ab", UA.iphone, env);
  assert.equal(ios.headers.get("location"), appStoreLink("stream-overlay"));
  const android = await open("/go/0123456789ab", UA.pixel, env);
  assert.equal(android.headers.get("location"), JOIN);
  assert.equal(counted, 2);
  assert.equal(toStore(UA.pixel, "stream-overlay").status, 302);
});
