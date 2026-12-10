import { test } from "node:test";
import assert from "node:assert/strict";
import { isPacked, isTransferCode, newCode, movePage, TRANSFER } from "../src/transfer.js";

test("codes are eight unambiguous characters", () => {
  for (let i = 0; i < 200; i++) {
    const code = newCode();
    assert.equal(isTransferCode(code), true, code);
    assert.doesNotMatch(code, /[01OIL]/);
  }
  assert.equal(isTransferCode("ABCDEFG"), false);
  assert.equal(isTransferCode("abcdefgh"), false);
  assert.equal(isTransferCode("ABCDEFG0"), false);
});

test("only packed progress is taken", () => {
  assert.equal(isPacked("q1YqU7Iy1FFKT8xNVbJSSso3V9JRKkvMKU0tVrKqVkqp_-"), true);
  assert.equal(isPacked(""), false);
  assert.equal(isPacked("abc def"), false);
  assert.equal(isPacked("<script>"), false);
  assert.equal(isPacked("a".repeat(TRANSFER.maxBytes + 1)), false);
});

test("the page links to the app with the progress, or says it expired", () => {
  const page = movePage("abc_DEF-123");
  assert.match(page, /href="mw4camo:\/\/import\?d=abc_DEF-123"/);
  assert.match(page, /Open in Camo Track/);
  const gone = movePage(null);
  assert.match(gone, /expired/);
  assert.doesNotMatch(gone, /mw4camo:/);
});
