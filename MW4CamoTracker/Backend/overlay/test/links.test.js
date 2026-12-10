import { test } from "node:test";
import assert from "node:assert/strict";
import { appleAppSiteAssociation, assetLinks } from "../src/links.js";

test("universal links open the app only for /move", () => {
  const details = appleAppSiteAssociation().applinks.details;
  assert.deepEqual(details[0].appIDs, ["44G72CWWEW.com.DannyRyman.MW4CamoTracker"]);
  assert.deepEqual(details[0].components.map((c) => c["/"]), ["/move/*"]);
});

test("asset links keep only real SHA-256 fingerprints", () => {
  const good = Array(32).fill("ab").join(":");
  const [link] = assetLinks(` ${good} , nonsense,`);
  assert.equal(link.target.package_name, "app.camotrack.android");
  assert.deepEqual(link.target.sha256_cert_fingerprints, [good.toUpperCase()]);
  assert.deepEqual(assetLinks("")[0].target.sha256_cert_fingerprints, []);
});
