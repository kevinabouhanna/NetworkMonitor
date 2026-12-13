// The list converter (#295): each kind of line as Chrome's engine takes it, or left out.
import { test } from "node:test";
import assert from "node:assert/strict";
import { convertLists, networkRule, pageRule, selectorKey } from "../../Chrome/lib/convert.js";

test("an address rule keeps the shared syntax, which Chrome reads as is", () => {
  const r = networkRule("||ads.example.com/banner/*.gif^");
  assert.deepEqual(r.rule, { priority: 1, action: { type: "block" }, condition: { urlFilter: "||ads.example.com/banner/*.gif^" } });
  assert.equal(r.tier, 1);
});

test("options become conditions", () => {
  const r = networkRule("/pagead/show_ads.js$script,image,third-party,domain=a.com|~b.a.com");
  assert.deepEqual(r.rule.condition, {
    urlFilter: "/pagead/show_ads.js", resourceTypes: ["script", "image"], domainType: "thirdParty",
    initiatorDomains: ["a.com"], excludedInitiatorDomains: ["b.a.com"],
  });
  assert.deepEqual(networkRule("/x.js$~script,xhr").rule.condition,
    { urlFilter: "/x.js", resourceTypes: ["xmlhttprequest"], excludedResourceTypes: ["script"] });
});

test("exceptions allow, and win over blocks unless the block is important", () => {
  const allow = networkRule("@@||example.com/ads.js^");
  assert.equal(allow.rule.action.type, "allow");
  assert.equal(allow.tier, 0);
  assert.ok(allow.rule.priority > networkRule("||example.com^").rule.priority);
  assert.ok(networkRule("||x.com^$important").rule.priority > allow.rule.priority);
  const page = networkRule("@@||example.com^$document");
  assert.equal(page.rule.action.type, "allowAllRequests");
  assert.deepEqual(page.rule.condition.resourceTypes, ["main_frame", "sub_frame"]);
});

test("a whole site comes after paths, and plain after one with options", () => {
  assert.equal(networkRule("||tracker.example^").tier, 3);
  assert.equal(networkRule("||tracker.example^$third-party").tier, 2);
  assert.equal(networkRule("||tracker.example/collect").tier, 1);
});

test("what Chrome can't do is left out, rather than run without it", () => {
  for (const line of ["||x.com^$popup", "||x.com^$csp=script-src 'none'", "||x.com^$redirect=noop.js",
    "||x.com^$rewrite=abp-resource:blank-js", "||x.com^$sitekey=abc", "||x.com^$domain=example.*",
    "/ad(?!s)/", "! comment", "[Adblock Plus 2.0]", "example.com##.ad", "@@||x.com^$generichide", "*", "||*"]) {
    assert.equal(networkRule(line), null, line);
  }
});

test("a regular expression is kept as one, a `$` inside it is no option", () => {
  assert.deepEqual(networkRule("/^https?:\\/\\/ads\\.[a-z]+\\/$/$script").rule.condition,
    { regexFilter: "^https?:\\/\\/ads\\.[a-z]+\\/$", resourceTypes: ["script"] });
});

test("international names are written as Chrome needs them", () => {
  assert.deepEqual(networkRule("/ad.js$domain=bücher.example").rule.condition.initiatorDomains, ["xn--bcher-kva.example"]);
});

test("page rules: everywhere, by site, not there, and exceptions by address", () => {
  assert.deepEqual(pageRule("##.ad-box"), { kind: "hide", selector: ".ad-box", sites: [], notOn: [] });
  assert.deepEqual(pageRule("a.com,~b.a.com##div[id^=\"ad\"]"),
    { kind: "hide", selector: "div[id^=\"ad\"]", sites: ["a.com"], notOn: ["b.a.com"] });
  assert.deepEqual(pageRule("a.com#@#.ad-box"), { kind: "unhide", selector: ".ad-box", sites: ["a.com"], notOn: [] });
  assert.deepEqual(pageRule("example.*##.sponsor"), { kind: "hide", selector: ".sponsor", sites: ["example.*"], notOn: [] });
  assert.deepEqual(pageRule("@@||a.com^$generichide"), { kind: "noGeneric", sites: ["a.com"], notOn: [] });
  assert.deepEqual(pageRule("@@||a.com^$elemhide"), { kind: "noHiding", sites: ["a.com"], notOn: [] });
});

test("selectors only an ad blocker's own code understands are left out", () => {
  for (const line of ["##div:-abp-has(.ad)", "a.com##.x:has-text(Sponsored)", "a.com#?#.ad", "a.com#$#abort-on-property-read x",
    "a.com##+js(set-constant, x, 1)", "##.a{color:red}", "a.com##:xpath(//div)"]) {
    assert.equal(pageRule(line), null, line);
  }
  assert.ok(pageRule("##div:has(> .ad)"), "Chrome's own :has() stays");
});

test("a generic selector is filed under the last class or id it needs", () => {
  assert.equal(selectorKey(".ad-box"), ".ad-box");
  assert.equal(selectorKey("#main > .sidebar .promo"), ".promo");
  assert.equal(selectorKey("div.ad[class*=\"x .y\"]"), ".ad");
  assert.equal(selectorKey("a[href*=\"/ads/\"]"), null);
  assert.equal(selectorKey(".a\\:b"), null);
});

test("convertLists numbers rules by list, exceptions first, and keeps the lower tiers out past the limit", () => {
  const out = convertLists([
    { id: "easylist", text: "||a.com^\n/ad/banner\n@@/ad/ok.js\n##.ad\n||a.com^" },
    { id: "easyprivacy", text: "||t.com^\n/collect?\n" },
  ], { limit: 4 });
  assert.equal(out.rules.length, 4);
  assert.equal(out.left, 1);
  assert.deepEqual(out.rules.map((r) => r.condition.urlFilter), ["/ad/ok.js", "/ad/banner", "||a.com^", "/collect?"]);
  assert.deepEqual(out.rules.map((r) => r.id), [1, 2, 3, 4]);
  assert.deepEqual(out.ranges, { easylist: [1, 3, 2], easyprivacy: [4, 4, 4] });
  assert.deepEqual(out.hiding.generic, { ".ad": [".ad"] });
});

test("regular expressions stop at their own limit", () => {
  const out = convertLists([{ id: "easylist", text: "/a+/\n/b+/\n/c+/" }], { regexLimit: 2 });
  assert.equal(out.rules.length, 2);
});
