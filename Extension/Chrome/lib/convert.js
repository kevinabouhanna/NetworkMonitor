// Turns ad-blocking lists (EasyList, EasyPrivacy, in the syntax most ad blockers share) into what
// Chrome runs (#295): rules for its own engine (`declarativeNetRequest`), which blocks requests
// without the extension reading them, and an index of what to hide in pages. Pure: no `chrome`
// here, so Node's test runner reads it as the extension does. The app's own parser
// (Sources/FirewallPolicy/PageRules.swift) makes the same choices for Enhanced ad blocking.

/** Rules Chrome takes per extension at run time, less room kept for the person's own. */
export const LIST_RULE_LIMIT = 29000;
/** Of those, written as regular expressions: Chrome takes 1,000 in all. */
export const REGEX_RULE_LIMIT = 900;

// An option's resource type, as Chrome names it. `document` and `popup` aren't requests a
// page makes, and `elemhide`, `generichide` are about hiding: see `networkRule`.
const TYPES = {
  script: "script", image: "image", stylesheet: "stylesheet", css: "stylesheet",
  object: "object", xmlhttprequest: "xmlhttprequest", xhr: "xmlhttprequest",
  subdocument: "sub_frame", frame: "sub_frame", ping: "ping", beacon: "ping",
  media: "media", font: "font", websocket: "websocket", other: "other",
};

// Options that change nothing Chrome's engine does, or only how a list is read.
const IGNORED = new Set(["important"]);

/**
 * One list's line as a rule for Chrome's engine, with its tier (the order rules are kept in
 * when there are more than Chrome takes), or null for anything else: a comment, a page rule,
 * or a rule with an option Chrome can't do (`$popup`, `$csp=`, `$redirect=`, `$sitekey=`…),
 * which is left out rather than run without it.
 *
 * Tiers: 0 an exception, 1 a rule about a path, 2 a rule about a whole site with options
 * (`$third-party`, `$domain=`), 3 a whole site. The app's filter already blocks a whole site
 * by its name, so those come last.
 */
export function networkRule(line) {
  line = line.trim();
  if (!line || line.startsWith("!") || line.startsWith("[")) return null;
  if (/#[@?$%]?#|#@[$%]#/.test(line)) return null;
  const allow = line.startsWith("@@");
  let body = allow ? line.slice(2) : line;

  // Options follow the last `$`, unless that `$` is inside a regular expression.
  let options = [];
  const dollar = body.lastIndexOf("$");
  if (dollar > 0 && !(body.startsWith("/") && body.lastIndexOf("/") > dollar)) {
    options = body.slice(dollar + 1).split(",").map((o) => o.trim()).filter(Boolean);
    body = body.slice(0, dollar);
  }
  if (!body) return null;

  const condition = {};
  const types = [], notTypes = [];
  let important = false, wholePage = false;
  for (const raw of options) {
    const negated = raw.startsWith("~");
    const [name, value] = (negated ? raw.slice(1) : raw).split(/=(.*)/s);
    const key = name.toLowerCase();
    if (key in TYPES) {
      (negated ? notTypes : types).push(TYPES[key]);
    } else if (key === "third-party" || key === "3p") {
      condition.domainType = negated ? "firstParty" : "thirdParty";
    } else if (key === "first-party" || key === "1p") {
      condition.domainType = negated ? "thirdParty" : "firstParty";
    } else if (key === "domain" || key === "from") {
      if (negated || !value) return null;
      const on = [], off = [];
      for (let d of value.split("|")) {
        const not = d.startsWith("~");
        d = domain(not ? d.slice(1) : d);
        if (!d) return null;
        (not ? off : on).push(d);
      }
      if (on.length) condition.initiatorDomains = on;
      if (off.length) condition.excludedInitiatorDomains = off;
    } else if (key === "match-case") {
      condition.isUrlFilterCaseSensitive = true;
    } else if (key === "important") {
      important = true;
    } else if (allow && (key === "document" || key === "doc")) {
      wholePage = true;
    } else if (allow && ["elemhide", "ehide", "generichide", "ghide", "genericblock"].includes(key)) {
      // About hiding (see `pageRule`), or a kind of exception Chrome has no way to say.
      return null;
    } else if (!IGNORED.has(key)) {
      return null;
    }
  }

  // The address: `/…/` a regular expression, otherwise the shared syntax Chrome reads as is.
  if (body.length > 2 && body.startsWith("/") && body.endsWith("/")) {
    const pattern = body.slice(1, -1);
    // Lookarounds and back-references aren't in Chrome's engine (RE2).
    if (/\(\?[=!<]|\\[1-9]/.test(pattern)) return null;
    condition.regexFilter = pattern;
  } else {
    if (/[^\x20-\x7e]/.test(body)) return null;
    let filter = body;
    if (filter.startsWith("||*")) filter = filter.slice(2);
    if (filter === "*" || filter === "") return null;
    condition.urlFilter = filter;
  }

  if (types.length) condition.resourceTypes = [...new Set(types)];
  if (notTypes.length) condition.excludedResourceTypes = [...new Set(notTypes)];
  if (wholePage) {
    condition.resourceTypes = ["main_frame", "sub_frame"];
    delete condition.excludedResourceTypes;
  }

  const rule = {
    priority: important ? 3 : allow ? 2 : 1,
    action: { type: wholePage ? "allowAllRequests" : allow ? "allow" : "block" },
    condition,
  };
  let tier = 1;
  if (allow) tier = 0;
  else if (condition.urlFilter && /^\|\|[^/^*|]+\^?$/.test(condition.urlFilter)) {
    tier = Object.keys(condition).length > 1 ? 2 : 3;
  }
  return { rule, tier };
}

/** A domain as Chrome's conditions take it, lower case and ASCII, or null. */
function domain(text) {
  text = text.trim().toLowerCase();
  if (!text || /[^a-z0-9.\-\u0080-￿]/.test(text) || text.endsWith(".*")) return null;
  if (/[^\x00-\x7f]/.test(text)) {
    try { text = new URL(`http://${text}/`).hostname; } catch { return null; }
  }
  return text;
}

// Selectors only an ad blocker's own code understands, which a stylesheet would drop.
const EXTENDED = [":has-text(", ":-abp-", ":xpath(", ":upward(", ":remove", ":style(", ":matches-",
  ":min-text-length(", ":watch-attr(", ":others(", ":if(", ":if-not(", ":contains(", ":nth-ancestor(",
  ":spath(", ":shadow", ":matches-css"];

/**
 * One list's line as a rule about what to hide in pages, or null: `##sel` everywhere,
 * `a.com,~b.a.com##sel` by site, `a.com#@#sel` not there, and the exceptions by address that
 * are about hiding (`@@||site^$elemhide`, `$generichide`, `$document`).
 */
export function pageRule(line) {
  line = line.trim();
  if (!line || line.startsWith("!") || line.startsWith("[")) return null;
  if (line.startsWith("@@")) {
    const m = /^@@\|\|([^/^$*|]+)\^?\$(.+)$/.exec(line);
    if (!m) return null;
    const site = domain(m[1]);
    const options = m[2].split(",").map((o) => o.trim());
    if (!site) return null;
    if (options.some((o) => ["elemhide", "ehide", "document", "doc"].includes(o))) return { kind: "noHiding", sites: [site], notOn: [] };
    if (options.some((o) => ["generichide", "ghide"].includes(o))) return { kind: "noGeneric", sites: [site], notOn: [] };
    return null;
  }
  for (const [marker, unhide] of [["#@#", true], ["##", false]]) {
    const at = line.indexOf(marker);
    if (at < 0) continue;
    const before = line.slice(0, at), selector = line.slice(at + marker.length).trim();
    if (/[#$/]/.test(before)) return null;
    if (!plainSelector(selector)) return null;
    const sites = [], notOn = [];
    for (let part of before.split(",").map((p) => p.trim()).filter(Boolean)) {
      const not = part.startsWith("~");
      if (not) part = part.slice(1);
      const d = siteName(part);
      if (!d) return null;
      (not ? notOn : sites).push(d);
    }
    return { kind: unhide ? "unhide" : "hide", selector, sites, notOn };
  }
  return null;
}

/** A site as page rules name it: a domain, or `name.*` for it under any ending. */
function siteName(text) {
  text = text.toLowerCase();
  if (text.endsWith(".*")) return /^[a-z0-9.-]+$/.test(text.slice(0, -2)) ? text : null;
  return domain(text);
}

function plainSelector(selector) {
  if (!selector || selector.startsWith("+") || selector.startsWith("^")) return false;
  if (EXTENDED.some((e) => selector.includes(e))) return false;
  return !selector.includes("{") && !selector.includes("}");
}

/**
 * The class or id a generic selector can't match without, so it's sent only to pages that
 * have it: the last one, nearest what's hidden. Null when there's none (`a[href*="ad"]`).
 */
export function selectorKey(selector) {
  // Not inside brackets, parentheses or quotes, and nothing escaped.
  if (selector.includes("\\")) return null;
  const outside = selector.replace(/\[[^\]]*\]|\([^)]*\)|"[^"]*"|'[^']*'/g, " ");
  const tokens = outside.match(/[#.][A-Za-z_][\w-]*|[#.]-[A-Za-z_][\w-]*/g);
  return tokens ? tokens[tokens.length - 1] : null;
}

/**
 * Lists (`[{id, text}]`, in order) as one set of rules for Chrome and one index of what to hide.
 * Rules are numbered from 1 by list, and `ranges` says each list's numbers, so what was blocked
 * can be told apart by list. Past `limit` (or `regexLimit` for regular expressions), the lower
 * tiers are left out first, and `left` counts them.
 */
export function convertLists(lists, { limit = LIST_RULE_LIMIT, regexLimit = REGEX_RULE_LIMIT } = {}) {
  const found = [];
  const hiding = { generic: {}, always: [], genericNotOn: {}, bySite: {}, unhide: {}, noGeneric: [], noHiding: [] };
  for (const [index, list] of lists.entries()) {
    const seen = new Set();
    for (const line of list.text.split(/\r?\n/)) {
      const net = networkRule(line);
      if (net) {
        const key = JSON.stringify(net.rule);
        if (!seen.has(key)) { seen.add(key); found.push({ ...net, list: index }); }
        continue;
      }
      const page = pageRule(line);
      if (page) addPageRule(hiding, page);
    }
  }

  // The tiers in order, each list's rules in its order; then numbered by list.
  const kept = [];
  let regexes = 0;
  for (const tier of [0, 1, 2, 3]) {
    for (const r of found) {
      if (r.tier !== tier || kept.length >= limit) continue;
      if (r.rule.condition.regexFilter) {
        if (regexes >= regexLimit) continue;
        regexes += 1;
      }
      kept.push(r);
    }
  }
  // By list, and in each its exceptions first (tier 0), so `ranges` can say where its blocking
  // starts: `[first, last, firstBlock]`, for counting what each list blocked.
  kept.sort((a, b) => a.list - b.list || (a.tier === 0 ? 0 : 1) - (b.tier === 0 ? 0 : 1));
  const ranges = {};
  const rules = kept.map((r, i) => {
    const id = i + 1;
    const name = lists[r.list].id;
    const range = (ranges[name] ||= [id, id, null]);
    range[1] = id;
    if (range[2] === null && r.rule.action.type === "block") range[2] = id;
    return { id, ...r.rule };
  });
  for (const range of Object.values(ranges)) if (range[2] === null) range[2] = range[1] + 1;
  for (const [key, value] of Object.entries(hiding)) {
    if (Array.isArray(value)) hiding[key] = [...new Set(value)];
    else if (key !== "genericNotOn") for (const k of Object.keys(value)) value[k] = [...new Set(value[k])];
  }
  return { rules, ranges, hiding, left: found.length - kept.length };
}

function addPageRule(hiding, rule) {
  const push = (map, key, value) => (map[key] ||= []).push(value);
  if (rule.kind === "noHiding" || rule.kind === "noGeneric") {
    hiding[rule.kind].push(...rule.sites);
  } else if (rule.kind === "unhide") {
    for (const site of rule.sites.length ? rule.sites : ["*"]) push(hiding.unhide, site, rule.selector);
  } else if (rule.sites.length) {
    for (const site of rule.sites) push(hiding.bySite, site, rule.selector);
    // `a.com,~b.a.com##sel`: not on b.a.com, though it's under a.com.
    for (const site of rule.notOn) push(hiding.unhide, site, rule.selector);
  } else {
    const key = selectorKey(rule.selector);
    if (key) push(hiding.generic, key, rule.selector);
    else hiding.always.push(rule.selector);
    if (rule.notOn.length) hiding.genericNotOn[rule.selector] = rule.notOn;
  }
}
