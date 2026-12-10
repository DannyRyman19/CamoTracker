// The files that let camo-track.app links open the apps when they're
// installed: Apple's apple-app-site-association (universal links) and
// Android's assetlinks.json (App Links). Only /move/<code> (progress moved
// from the web tracker, see transfer.js) opens an app; every other page
// stays in the browser.

export const IOS_APP_ID = "44G72CWWEW.com.DannyRyman.MW4CamoTracker";
export const ANDROID_PACKAGE = "app.camotrack.android";

export function appleAppSiteAssociation() {
  return {
    applinks: {
      details: [{ appIDs: [IOS_APP_ID], components: [{ "/": "/move/*", comment: "Progress moved from the web tracker" }] }],
    },
  };
}

/**
 * `certs`: the SHA-256 fingerprints of the keys the Android app is signed
 * with (Play's app signing key, and the upload key for builds installed
 * directly), comma separated, from the ANDROID_CERT_SHA256 variable.
 */
export function assetLinks(certs) {
  const fingerprints = String(certs ?? "").split(",").map((s) => s.trim().toUpperCase()).filter((s) => /^([0-9A-F]{2}:){31}[0-9A-F]{2}$/.test(s));
  return [{
    relation: ["delegate_permission/common.handle_all_urls"],
    target: { namespace: "android_app", package_name: ANDROID_PACKAGE, sha256_cert_fingerprints: fingerprints },
  }];
}

export function links(request, env, url) {
  if (request.method !== "GET") return null;
  const headers = { "content-type": "application/json", "cache-control": "public, max-age=3600" };
  if (url.pathname === "/.well-known/apple-app-site-association") {
    return new Response(JSON.stringify(appleAppSiteAssociation()), { headers });
  }
  if (url.pathname === "/.well-known/assetlinks.json") {
    return new Response(JSON.stringify(assetLinks(env.ANDROID_CERT_SHA256)), { headers });
  }
  return null;
}
