// What to hide on a page (#295), from the index `convertLists` makes: the rules for its site
// when it starts loading, and the rules for every site whose class or id the page turns out to
// have, as it goes. Sending a page only what can match it keeps each page's stylesheet small,
// as uBlock Origin Lite does, instead of 13,000 rules on every page. Pure, for the tests.

/** The site and every site it's under: a.b.example.com, b.example.com, example.com. */
export function sitesOf(hostname) {
  const labels = hostname.toLowerCase().replace(/\.$/, "").split(".");
  const out = [];
  for (let i = 0; i < labels.length - 1; i++) out.push(labels.slice(i).join("."));
  if (labels.length === 1) out.push(labels[0]);
  return out;
}

/** Whether `name` (a site, or `name.*`) covers `hostname`. */
function covers(name, hostname) {
  if (name.endsWith(".*")) {
    // `example.*`: example.com, www.example.co.uk; not example.com.evil.net.
    const stem = name.slice(0, -2);
    let at = -1;
    if (hostname.startsWith(stem + ".")) at = 0;
    else {
      const i = hostname.indexOf("." + stem + ".");
      if (i >= 0) at = i + 1;
    }
    if (at < 0) return false;
    const rest = hostname.slice(at + stem.length + 1);
    return rest.length > 0 && rest.split(".").length <= 2;
  }
  return hostname === name || hostname.endsWith("." + name);
}

function matching(map, hostname) {
  const out = [];
  for (const [name, values] of Object.entries(map)) if (covers(name, hostname)) out.push(...values);
  return out;
}

/** The selectors this site doesn't hide, though a rule elsewhere would. */
function unhidden(hiding, hostname) {
  return new Set([...(hiding.unhide["*"] || []), ...matching(hiding.unhide, hostname)]);
}

function onList(list, hostname) {
  return list.some((name) => covers(name, hostname));
}

/** A stylesheet that hides each selector; one rule each, so one bad selector drops only itself. */
export function stylesheet(selectors) {
  return selectors.map((s) => `${s}{display:none!important}`).join("\n");
}

/**
 * What to hide on `hostname` as it starts loading: its own rules, and the rules for every site
 * that name no class or id. Empty where the lists say not to hide.
 */
export function siteSelectors(hiding, hostname) {
  hostname = hostname.toLowerCase();
  if (onList(hiding.noHiding, hostname)) return [];
  const skip = unhidden(hiding, hostname);
  const own = [...new Set(matching(hiding.bySite, hostname))];
  const generic = onList(hiding.noGeneric, hostname) ? [] : hiding.always.filter((s) => allowedHere(hiding, s, hostname));
  return [...own, ...generic].filter((s) => !skip.has(s));
}

/** What to hide on `hostname` for the classes and ids (`.name`, `#name`) a page has. */
export function genericSelectors(hiding, hostname, keys) {
  hostname = hostname.toLowerCase();
  if (onList(hiding.noHiding, hostname) || onList(hiding.noGeneric, hostname)) return [];
  const skip = unhidden(hiding, hostname);
  const out = [];
  for (const key of keys) {
    for (const s of hiding.generic[key] || []) {
      if (!skip.has(s) && allowedHere(hiding, s, hostname)) out.push(s);
    }
  }
  return [...new Set(out)];
}

function allowedHere(hiding, selector, hostname) {
  const notOn = hiding.genericNotOn[selector];
  return !notOn || !onList(notOn, hostname);
}
