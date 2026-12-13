// Your own rules, shared with the app (#298).
import assert from "node:assert/strict";
import test from "node:test";
import { applyChange, emptyRules, engineRules, hideId, listFor, normalized, OWN_RULES } from "../../Chrome/lib/rules.js";

test("a change adds once and removes", () => {
  let rules = applyChange(emptyRules(), { op: "add", kind: "allow", site: "example.com" });
  rules = applyChange(rules, { op: "add", kind: "allow", site: "example.com" });
  assert.deepEqual(rules.allow, ["example.com"]);
  rules = applyChange(rules, { op: "add", kind: "block", site: "ads.test" });
  rules = applyChange(rules, { op: "remove", kind: "allow", site: "example.com" });
  assert.deepEqual(rules, { allow: [], block: ["ads.test"], hide: [] });
});

test("a hiding rule is named site##selector, and kept once", () => {
  const change = { op: "add", kind: "hide", site: "news.test", selector: ".promo", blockHost: "cdn.ads.test", created: 5 };
  let rules = applyChange(emptyRules(), change);
  rules = applyChange(rules, { ...change, created: 9 });
  assert.equal(rules.hide.length, 1);
  assert.deepEqual(rules.hide[0], { site: "news.test", selector: ".promo", blockHost: "cdn.ads.test", created: 9 });
  assert.equal(hideId(rules.hide[0]), "news.test##.promo");
  rules = applyChange(rules, { op: "remove", kind: "hide", site: "news.test", selector: ".promo" });
  assert.deepEqual(rules.hide, []);
});

test("rules from the app are filled in", () => {
  assert.deepEqual(normalized(undefined), emptyRules());
  assert.deepEqual(normalized({ allow: ["a.test", "a.test"], hide: [{ site: "b.test" }] }), { allow: ["a.test"], block: [], hide: [] });
});

test("Chrome's rules: blocks under allowed sites, a pause over everything", () => {
  const rules = {
    allow: ["bank.test"], block: ["ads.test"],
    hide: [{ site: "news.test", selector: ".promo", blockHost: "cdn.ads.test" }, { site: "x.test", selector: "#a" }],
  };
  const engine = engineRules(rules);
  assert.ok(engine.every((r) => r.id > OWN_RULES));
  assert.deepEqual(engine.find((r) => r.action.type === "block").condition.requestDomains, ["ads.test", "cdn.ads.test"]);
  const allowPages = engine.find((r) => r.action.type === "allowAllRequests");
  assert.deepEqual(allowPages.condition.requestDomains, ["bank.test"]);
  assert.ok(allowPages.priority > engine.find((r) => r.action.type === "block").priority);
  assert.equal(engine.some((r) => r.priority === 200), false);

  const paused = engineRules(rules, true);
  const pause = paused.find((r) => r.priority === 200);
  assert.equal(pause.action.type, "allowAllRequests");
  assert.equal(pause.condition.requestDomains, undefined);
  assert.equal(new Set(paused.map((r) => r.id)).size, paused.length);
  assert.deepEqual(engineRules(emptyRules()), []);
});

test("what blocked a request: your rules, or the lists", () => {
  const rules = { allow: [], block: ["ads.test"], hide: [{ site: "n.test", selector: ".a", blockHost: "img.cdn.test" }] };
  assert.equal(listFor(rules, "x.ads.test"), "own");
  assert.equal(listFor(rules, "img.cdn.test"), "own");
  assert.equal(listFor(rules, "doubleclick.net"), "lists");
});
