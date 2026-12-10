// Moving progress from the web tracker (camo-track.app/track) into an app,
// when the two are on different devices. The web packs one game's progress
// (ProgressTransfer: JSON, raw deflate, URL-safe Base64) and posts it here;
// it gets a short code for a QR. The phone opens /move/<code>, whose button
// hands the progress to the app as mw4camo://import?d=… . On the same phone
// the web links straight to the app and never calls this.
//
//   POST /api/transfer        body: the packed progress  -> { code, url, qr (SVG) }
//   GET  /api/transfer/<code> the packed progress, for an app opened by /move/<code>
//   GET  /move/<code>         the page that opens the app with it (or, where the
//                             app is installed, the app itself: a universal link
//                             on iPhone, an App Link on Android, see links.js)
//
// Codes last a day; nothing is tied to a person.

export const TRANSFER = {
  /** The packed progress, in characters: the biggest real save is far under this. */
  maxBytes: 400_000,
  /** How long a code works. */
  ttlMs: 24 * 60 * 60 * 1000,
  maxPerIpPerDay: 30,
  codeLength: 8,
};

// No 0/O, 1/I/L: a code is sometimes read off a screen
const ALPHABET = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";
const CODE = new RegExp(`^[${ALPHABET}]{${TRANSFER.codeLength}}$`);

export const isTransferCode = (value) => typeof value === "string" && CODE.test(value);

/** Only the characters a packed transfer can hold, within the size limit. */
export function isPacked(value) {
  return typeof value === "string" && value.length > 0 && value.length <= TRANSFER.maxBytes && /^[A-Za-z0-9_-]+$/.test(value);
}

export function newCode() {
  const bytes = crypto.getRandomValues(new Uint8Array(TRANSFER.codeLength));
  return [...bytes].map((b) => ALPHABET[b % ALPHABET.length]).join("");
}

const escape = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

/** The page a phone lands on from the QR: open the app with the progress, or get the app first. */
export function movePage(packed) {
  const found = packed != null;
  const link = found ? `mw4camo://import?d=${packed}` : "";
  return `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex">
<meta name="apple-itunes-app" content="app-id=6775247927">
<title>Move your progress · Camo Track</title>
<style>
  :root { color-scheme: dark; }
  body { margin: 0; min-height: 100vh; display: flex; align-items: center; justify-content: center; background: #0B0F0D; color: #EDEFEA;
    font: 16px/1.4 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; padding: 24px; box-sizing: border-box; text-align: center; }
  main { max-width: 380px; display: flex; flex-direction: column; align-items: center; gap: 14px; }
  img.icon { width: 80px; height: 80px; border-radius: 18px; }
  h1 { margin: 0; font-size: 24px; }
  p { margin: 0; color: #8B958D; font-size: 15px; }
  a.open { display: block; width: 100%; padding: 14px; border-radius: 999px; background: #C9457E; color: #fff; font-weight: 700; text-decoration: none; font-size: 17px; }
  .get { display: flex; gap: 10px; align-items: center; justify-content: center; flex-wrap: wrap; margin-top: 6px; }
  .get a { color: #EDEFEA; }
  .pill { padding: 9px 16px; border-radius: 999px; border: 1px solid rgba(139,149,141,.35); text-decoration: none; font-size: 14px; font-weight: 600; }
  .small { font-size: 13px; }
</style>
</head>
<body>
<main>
  <img class="icon" src="/apple-touch-icon.png" alt="Camo Track">
  ${found ? `
  <h1>Move your progress to the app</h1>
  <p>Tap below and Camo Track opens with what you ticked on the web. Counts only go up, so nothing in the app is lost.</p>
  <a class="open" href="${escape(link)}">Open in Camo Track</a>
  <p class="small">Don't have it yet? Get it, then come back here and tap again. This link works for a day.</p>` : `
  <h1>This link has expired</h1>
  <p>Links to move progress work for a day. Make a new one from the tracker on your computer.</p>`}
  <div class="get">
    <a href="https://apps.apple.com/app/id6775247927"><img src="/img/app-store-badge.svg" alt="Download on the App Store" height="44"></a>
    <a class="pill" href="/android">Android test</a>
  </div>
</main>
</body>
</html>`;
}

/** POST /api/transfer and GET /move/<code>. */
export async function transfer(request, env, url, json, hashIp, qrFor) {
  if (url.pathname === "/api/transfer") {
    if (request.method !== "POST") return json(405, { message: "Not allowed." });
    const packed = (await request.text()).trim();
    if (!isPacked(packed)) return json(400, { message: "That isn't progress this can move." });
    const ip = request.headers.get("cf-connecting-ip") ?? "unknown";
    const ipHash = await hashIp(ip, env.IP_SALT ?? "");
    const now = Date.now();
    const recent = await env.DB.prepare("SELECT COUNT(*) AS n FROM transfers WHERE ip_hash = ? AND created_at > ?")
      .bind(ipHash, new Date(now - 86_400_000).toISOString()).first();
    if ((recent?.n ?? 0) >= TRANSFER.maxPerIpPerDay) return json(429, { message: "Too many from this connection. Try again later." });
    // Expired ones go as new ones come
    await env.DB.prepare("DELETE FROM transfers WHERE created_at < ?").bind(new Date(now - TRANSFER.ttlMs).toISOString()).run();
    const code = newCode();
    await env.DB.prepare("INSERT INTO transfers (code, body, ip_hash, created_at) VALUES (?, ?, ?, ?)")
      .bind(code, packed, ipHash, new Date(now).toISOString()).run();
    const link = `${env.PUBLIC_ORIGIN || url.origin}/move/${code}`;
    return json(201, { code, url: link, qr: qrFor(link) });
  }
  const collect = /^\/api\/transfer\/([^/]+)$/.exec(url.pathname);
  if (collect && request.method === "GET") {
    const code = collect[1].toUpperCase();
    const row = isTransferCode(code)
      ? await env.DB.prepare("SELECT body FROM transfers WHERE code = ? AND created_at > ?")
        .bind(code, new Date(Date.now() - TRANSFER.ttlMs).toISOString()).first()
      : null;
    if (!row) return json(404, { message: "That link has expired." });
    return new Response(row.body, { headers: { "content-type": "text/plain; charset=utf-8", "cache-control": "no-store" } });
  }
  const page = /^\/move\/([^/]+)$/.exec(url.pathname);
  if (page && request.method === "GET") {
    const code = page[1].toUpperCase();
    let packed = null;
    if (isTransferCode(code)) {
      const row = await env.DB.prepare("SELECT body FROM transfers WHERE code = ? AND created_at > ?")
        .bind(code, new Date(Date.now() - TRANSFER.ttlMs).toISOString()).first();
      packed = row?.body ?? null;
    }
    return new Response(movePage(packed), {
      status: packed ? 200 : 404,
      headers: {
        "content-type": "text/html; charset=utf-8",
        "cache-control": "no-store",
        "x-content-type-options": "nosniff",
        "referrer-policy": "no-referrer",
      },
    });
  }
  return null;
}
