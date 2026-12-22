import { test } from "node:test";
import assert from "node:assert/strict";
import { platformOf, storeLink, get } from "../src/get.js";

const IPHONE = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_2 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Mobile/15E148 Safari/604.1";
const IPAD = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.2 Safari/605.1.15";
const PIXEL = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36";
const WINDOWS = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36";

test("tells iPhones, iPads and Androids apart", () => {
  assert.equal(platformOf(IPHONE), "ios");
  assert.equal(platformOf(IPAD), "ios");
  assert.equal(platformOf(PIXEL), "android");
  assert.equal(platformOf(WINDOWS), "other");
  assert.equal(platformOf(undefined), "other");
});

test("Android goes to the /android page until the app is live, then to Play", () => {
  assert.equal(storeLink("android"), "https://camo-track.app/android");
  assert.equal(storeLink("android", { androidLive: true }), "https://play.google.com/store/apps/details?id=app.camotrack.android");
  assert.equal(storeLink("android", { androidLive: true, campaign: "stream-overlay" }),
    "https://play.google.com/store/apps/details?id=app.camotrack.android&referrer=utm_source%3Dstream-overlay");
});

test("iOS goes to the App Store, tagged with the campaign; everything else to the web tracker", () => {
  assert.equal(storeLink("ios"), "https://apps.apple.com/app/id6775247927");
  assert.equal(storeLink("ios", { campaign: "stream-overlay" }), "https://apps.apple.com/app/id6775247927?pt=121683099&mt=8&ct=stream-overlay");
  assert.equal(storeLink("ios", { campaign: "<script>" }), "https://apps.apple.com/app/id6775247927");
  assert.equal(storeLink("other"), "https://camo-track.app/");
});

test("GET /get redirects by device, uncached", () => {
  const ask = (ua, env = {}, path = "/get") => {
    const url = new URL(`https://camo-track.app${path}`);
    return get(new Request(url, { headers: { "user-agent": ua } }), env, url);
  };
  const res = ask(PIXEL, { ANDROID_LIVE: "true" }, "/get?c=share-card");
  assert.equal(res.status, 302);
  assert.equal(res.headers.get("location"), "https://play.google.com/store/apps/details?id=app.camotrack.android&referrer=utm_source%3Dshare-card");
  assert.equal(res.headers.get("cache-control"), "no-store");
  assert.equal(res.headers.get("vary"), "User-Agent");
  assert.equal(ask(PIXEL, { ANDROID_LIVE: "false" }).headers.get("location"), "https://camo-track.app/android");
  assert.equal(ask(IPHONE).headers.get("location"), "https://apps.apple.com/app/id6775247927");
  assert.equal(ask(IPHONE, {}, "/go/abc"), null);
});
