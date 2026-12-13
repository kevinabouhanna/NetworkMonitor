// What a page is told to hide (#295), and what was blocked on it by list.
import { test } from "node:test";
import assert from "node:assert/strict";
import { convertLists } from "../../Chrome/lib/convert.js";
import { genericSelectors, siteSelectors, sitesOf, stylesheet } from "../../Chrome/lib/hiding.js";
import { blockedOnPage } from "../../Chrome/lib/count.js";
import { canRunOn, siteOf } from "../../Chrome/lib/site.js";

const hiding = convertLists([{ id: "easylist", text: [
  "##.ad-box", "###sponsor", "##[data-ad-slot]", "~nohide.example##.promo",
  "news.example##.top-banner", "shop.*##.deal", "news.example#@#.ad-box", "@@||quiet.example^$generichide",
  "@@||clean.example^$elemhide", "a.example,~b.a.example##.x",
].join("\n") }]).hiding;

test("a site gets its own rules, and those for every site that need no class or id", () => {
  assert.deepEqual(siteSelectors(hiding, "www.news.example"), [".top-banner", "[data-ad-slot]"]);
  assert.deepEqual(siteSelectors(hiding, "shop.co.uk"), [".deal", "[data-ad-slot]"]);
  assert.deepEqual(siteSelectors(hiding, "shop.co.uk.evil.net"), ["[data-ad-slot]"]);
  assert.deepEqual(siteSelectors(hiding, "a.example"), [".x", "[data-ad-slot]"]);
  assert.deepEqual(siteSelectors(hiding, "b.a.example"), ["[data-ad-slot]"]);
});

test("the rules for every site go only to pages that have their class or id", () => {
  assert.deepEqual(genericSelectors(hiding, "other.example", [".ad-box", "#sponsor", ".nothing"]), [".ad-box", "#sponsor"]);
  assert.deepEqual(genericSelectors(hiding, "news.example", [".ad-box"]), [], "news.example#@#.ad-box");
  assert.deepEqual(genericSelectors(hiding, "nohide.example", [".promo"]), []);
  assert.deepEqual(genericSelectors(hiding, "other.example", [".promo"]), [".promo"]);
});

test("a site's exceptions by address turn hiding off there", () => {
  assert.deepEqual(genericSelectors(hiding, "quiet.example", [".ad-box"]), []);
  assert.deepEqual(siteSelectors(hiding, "quiet.example"), []);
  assert.deepEqual(siteSelectors(hiding, "clean.example"), []);
});

test("each selector is its own rule, so a bad one drops only itself", () => {
  assert.equal(stylesheet([".a", "#b"]), ".a{display:none!important}\n#b{display:none!important}");
  assert.deepEqual(sitesOf("a.b.example.com"), ["a.b.example.com", "b.example.com", "example.com"]);
});

test("what was blocked is counted by list, without exceptions or the person's own rules", () => {
  const ranges = { easylist: [1, 10, 3], easyprivacy: [11, 20, 11] };
  const matched = [1, 3, 4, 11, 12, 1_000_001].map((ruleId) => ({ rule: { ruleId } }));
  assert.deepEqual(blockedOnPage(matched, ranges), { total: 4, easylist: 2, easyprivacy: 2 });
});

test("the switch's site, and the pages it can't act on", () => {
  assert.equal(siteOf("www.example.com"), "example.com");
  assert.equal(siteOf("www.com"), "www.com");
  assert.equal(siteOf("News.Example.com."), "news.example.com");
  assert.ok(canRunOn("https://example.com/a"));
  for (const url of ["chrome://extensions", "https://chromewebstore.google.com/x", "file:///tmp/a.html", "nonsense"]) {
    assert.ok(!canRunOn(url), url);
  }
});
