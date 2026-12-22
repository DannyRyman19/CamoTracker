// One link for "get Camo Track" that suits whoever opens it: iPhones, iPads
// and Macs go to the App Store, Android phones to Google Play, and anything
// else to the web tracker. The share cards' and the stream overlay's QR codes
// point here (camo-track.app/get, and /go/<code> for the overlay), so a code
// printed or streamed today keeps working when the Android app goes live.
//
// Until Google approves the app, its Play listing only opens for testers, so
// Android goes to the /android page instead. Set ANDROID_LIVE = "true" in
// wrangler.toml and redeploy on launch day: no app update is needed.
//
//   GET /get              the link for shares and anything else
//   GET /get?c=<campaign> ...tagged with where it came from (letters, digits, -)

import { IOS_STORE_ID } from "./overlay.js";
import { ANDROID_PACKAGE } from "./links.js";

/** "ios", "android" or "other", from a User-Agent header. */
export function platformOf(userAgent) {
  const ua = String(userAgent ?? "");
  // Android first: some Android browsers mention "like iPhone" or "Mac".
  if (/Android/i.test(ua)) return "android";
  // iPadOS Safari reports itself as a Mac; the App Store suits both.
  if (/iPhone|iPad|iPod|Macintosh|Mac OS X/i.test(ua)) return "ios";
  return "other";
}

const CAMPAIGN = /^[A-Za-z0-9-]{1,40}$/;

/** Where a scan or tap lands, for this platform and (optional) campaign. */
export function storeLink(platform, { androidLive = false, origin = "https://camo-track.app", campaign = "" } = {}) {
  const c = CAMPAIGN.test(campaign) ? campaign : "";
  if (platform === "ios") {
    // pt and ct put the visit under the campaign in App Store Connect's analytics.
    return `https://apps.apple.com/app/id${IOS_STORE_ID}` + (c ? `?pt=121683099&mt=8&ct=${c}` : "");
  }
  if (platform === "android") {
    if (!androidLive) return `${origin}/android`;
    return `https://play.google.com/store/apps/details?id=${ANDROID_PACKAGE}` +
      (c ? `&referrer=${encodeURIComponent(`utm_source=${c}`)}` : "");
  }
  return `${origin}/`;
}

/** The redirect itself. `no-store`, and Vary on the User-Agent, so no cache hands an iPhone's answer to an Android. */
export function redirectFor(request, env, url, campaign) {
  const location = storeLink(platformOf(request.headers.get("user-agent")), {
    androidLive: String(env.ANDROID_LIVE ?? "").toLowerCase() === "true",
    origin: env.PUBLIC_ORIGIN || url.origin,
    campaign,
  });
  return new Response(null, { status: 302, headers: { location, "cache-control": "no-store", vary: "User-Agent" } });
}

/** GET /get, or null for any other request. */
export function get(request, env, url) {
  if (request.method !== "GET" || url.pathname !== "/get") return null;
  return redirectFor(request, env, url, url.searchParams.get("c") ?? "");
}
