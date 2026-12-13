// Your own rules (#298), as the app keeps them and the extension shares them: sites always
// allowed (the toolbar menu's switch; the app's Always Allow), sites blocked (the app's Block),
// and what Block Ad Manually hides (#296). Pure, for the worker and the tests.

/** Your rules are numbered from here in Chrome's engine, the lists' below it. */
export const OWN_RULES = 1_000_000;

export const emptyRules = () => ({ allow: [], block: [], hide: [] });

/** A hiding rule's name, as a list would write it. */
export const hideId = (rule) => `${rule.site}##${rule.selector}`;

export const covers = (site, hostname) => hostname === site || hostname.endsWith("." + site);

/** Rules as sent, with anything missing filled in. */
export function normalized(rules) {
  return {
    allow: [...new Set(rules?.allow || [])],
    block: [...new Set(rules?.block || [])],
    hide: (rules?.hide || []).filter((r) => r?.site && r?.selector),
  };
}

/**
 * `rules` with one change made: `{op: "add"|"remove", kind: "allow"|"block"|"hide", site,
 * selector?, blockHost?, created?}`. Adding what's there already changes nothing.
 */
export function applyChange(rules, change) {
  const next = normalized(rules);
  const { op, kind, site } = change;
  if (kind === "allow" || kind === "block") {
    const sites = next[kind].filter((s) => s !== site);
    next[kind] = op === "add" ? [...sites, site] : sites;
  } else if (kind === "hide") {
    const id = hideId(change);
    const others = next.hide.filter((r) => hideId(r) !== id);
    if (op === "add") {
      const rule = { site, selector: change.selector, created: change.created ?? Date.now() };
      if (change.blockHost) rule.blockHost = change.blockHost;
      next.hide = [...others, rule];
    } else {
      next.hide = others;
    }
  }
  return next;
}

/**
 * Chrome's rules for yours, numbered from OWN_RULES. Above the lists (1 to 3): a site you block
 * or a picked ad's picture (50), a site always allowed (100), and while ad blocking is paused
 * in the app, everything allowed (200).
 */
export function engineRules(rules, paused = false) {
  const { allow, block, hide } = normalized(rules);
  const out = [];
  let id = OWN_RULES;
  const frames = ["main_frame", "sub_frame"];
  if (paused) out.push({ id: ++id, priority: 200, action: { type: "allowAllRequests" }, condition: { resourceTypes: frames } });
  const blocked = [...new Set([...block, ...hide.map((r) => r.blockHost).filter(Boolean)])];
  if (blocked.length) {
    out.push({ id: ++id, priority: 50, action: { type: "block" }, condition: { requestDomains: blocked } });
  }
  if (allow.length) {
    // Its pages keep everything they ask for, and the site itself is let through everywhere.
    out.push({ id: ++id, priority: 100, action: { type: "allowAllRequests" },
      condition: { requestDomains: allow, resourceTypes: frames } });
    out.push({ id: ++id, priority: 100, action: { type: "allow" }, condition: { requestDomains: allow } });
  }
  return out;
}

/** Which of the extension's lists blocked a request to `host`: `own` when one of your rules did. */
export function listFor(rules, host) {
  const { block, hide } = normalized(rules);
  const own = [...block, ...hide.map((r) => r.blockHost).filter(Boolean)];
  return own.some((site) => covers(site, host)) ? "own" : "lists";
}
