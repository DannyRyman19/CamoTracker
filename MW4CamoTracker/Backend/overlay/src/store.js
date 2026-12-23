// The one link for "get Camo Track": the share cards' QR code and message
// (/go/app), and where a stream overlay's QR scan ends up (/go/<code>). The
// phone that opens it decides which store it lands on.

const APP_STORE = "https://apps.apple.com/app/id6775247927?pt=121683099&mt=8";
const CAMPAIGNS = new Set(["stream-overlay", "share-card"]);
const SITE = "https://camo-track.app/";
/** Until the app is public on Google Play: how to join its closed test. */
const ANDROID_JOIN = "https://camo-track.app/android";

const HEADERS = { "cache-control": "no-store", "x-content-type-options": "nosniff" };

export const appStoreLink = (campaign) => (CAMPAIGNS.has(campaign) ? `${APP_STORE}&ct=${campaign}` : APP_STORE);

/**
 * "ios", "android", "mac" (a Mac, or an iPad, which says it is one) or
 * "other". A link previewer is "other" whatever phone it claims to be, so a
 * shared link previews as the site.
 */
export function platform(userAgent) {
  const ua = String(userAgent ?? "");
  if (/bot\b|crawler|spider|facebookexternalhit|preview/i.test(ua)) return "other";
  // Windows Phone's browser names both Android and iPhone
  if (/Windows/i.test(ua)) return "other";
  if (/iPhone|iPad|iPod/.test(ua)) return "ios";
  if (/Android/i.test(ua)) return "android";
  return /Macintosh/.test(ua) ? "mac" : "other";
}

/**
 * Sends whoever opened the link to their store; a computer goes to the site.
 * `androidLink` is the ANDROID_LINK variable: change it to the Google Play
 * listing once the app is in production.
 */
export function toStore(userAgent, campaign, androidLink) {
  const redirect = (location) => new Response(null, { status: 302, headers: { ...HEADERS, location } });
  const appStore = appStoreLink(campaign);
  switch (platform(userAgent)) {
    case "ios": return redirect(appStore);
    case "android": return redirect(androidLink || ANDROID_JOIN);
    // Only the page can tell an iPad from a Mac: an iPad has a touch screen
    case "mac": return new Response(
      `<!doctype html><html lang="en"><meta charset="utf-8"><title>Camo Track</title>` +
      `<script>location.replace(navigator.maxTouchPoints>1?${JSON.stringify(appStore)}:${JSON.stringify(SITE)})</script>` +
      `<noscript><a href="${SITE}">Camo Track</a></noscript></html>`,
      { headers: { ...HEADERS, "content-type": "text/html; charset=utf-8" } },
    );
    default: return redirect(SITE);
  }
}
