// NetworkMonitor's extension for Chrome (#257, #295): downloads EasyList and EasyPrivacy once a
// week, gives Chrome their rules to block requests with (it never reads a page's traffic
// itself), and hides what the lists name in each page, from a stylesheet Chrome adds as the
// person's own, which the page can't undo.

import { convertLists, LIST_RULE_LIMIT } from "./lib/convert.js";
import { genericSelectors, siteSelectors, stylesheet } from "./lib/hiding.js";
import { siteOf } from "./lib/site.js";

/** The lists, by what they block. Downloaded as data, never shipped: their licences stay theirs. */
const LISTS = [
  { id: "easylist", url: "https://easylist.to/easylist/easylist.txt" },
  { id: "easyprivacy", url: "https://easylist.to/easylist/easyprivacy.txt" },
];
const WEEK = 7 * 24 * 60;
const RETRY = 60;
/** The person's own rules are numbered from here, the lists' below it. */
const OWN_RULES = 1_000_000;

// The index of what to hide, read once per run of the worker.
let hidingIndex = null;
async function hiding() {
  if (!hidingIndex) hidingIndex = (await chrome.storage.local.get("hiding")).hiding || null;
  return hidingIndex;
}

/** Downloads the lists, and gives Chrome their rules. Says what happened in `lists` in storage. */
async function updateLists() {
  const { listURLs = {} } = await chrome.storage.local.get("listURLs");
  try {
    const texts = [];
    for (const list of LISTS) {
      const response = await fetch(listURLs[list.id] || list.url, { cache: "no-cache" });
      if (!response.ok) throw new Error(`${list.id}: HTTP ${response.status}`);
      texts.push({ id: list.id, text: await response.text() });
    }
    const { rules, ranges, hiding: index, left } = convertLists(texts, { limit: LIST_RULE_LIMIT });
    const added = await replaceListRules(rules);
    hidingIndex = index;
    await chrome.storage.local.set({
      hiding: index,
      lists: { updated: Date.now(), ranges, rules: added, left, error: null },
    });
    chrome.alarms.create("update-lists", { delayInMinutes: WEEK, periodInMinutes: WEEK });
  } catch (error) {
    const { lists = {} } = await chrome.storage.local.get("lists");
    await chrome.storage.local.set({ lists: { ...lists, error: String(error.message || error), tried: Date.now() } });
    chrome.alarms.create("update-lists", { delayInMinutes: RETRY });
  }
}

/**
 * Puts `rules` in place of the lists' rules, keeping the person's own. Chrome refuses the whole
 * change for one rule it can't take, and says which: that one is left out and the rest tried
 * again. Regular expressions are checked first, as Chrome's engine takes fewer kinds.
 */
async function replaceListRules(rules) {
  const checked = [];
  for (const rule of rules) {
    if (rule.condition.regexFilter) {
      const { isSupported } = await chrome.declarativeNetRequest.isRegexSupported({
        regex: rule.condition.regexFilter, isCaseSensitive: !!rule.condition.isUrlFilterCaseSensitive,
      });
      if (!isSupported) continue;
    }
    checked.push(rule);
  }
  const old = (await chrome.declarativeNetRequest.getDynamicRules()).filter((r) => r.id < OWN_RULES).map((r) => r.id);
  let addRules = checked;
  for (let attempt = 0; attempt < 50; attempt++) {
    try {
      await chrome.declarativeNetRequest.updateDynamicRules({ removeRuleIds: old, addRules });
      return addRules.length;
    } catch (error) {
      const id = Number(/id (\d+)/.exec(String(error.message))?.[1]);
      if (!id) throw error;
      addRules = addRules.filter((r) => r.id !== id);
    }
  }
  throw new Error("Chrome refused too many of the lists' rules");
}

// MARK: The person's own rules: sites where blocking is off.

async function offSites() {
  return (await chrome.storage.local.get("offSites")).offSites || [];
}

/** Turns blocking on or off on `site` and everything under it: off is an allowing rule. */
async function setBlocking(site, on) {
  const sites = await offSites();
  const existing = sites.find((s) => s.site === site);
  if (on && existing) {
    await chrome.declarativeNetRequest.updateDynamicRules({ removeRuleIds: [existing.ruleId] });
    await chrome.storage.local.set({ offSites: sites.filter((s) => s !== existing) });
  } else if (!on && !existing) {
    const ruleId = Math.max(OWN_RULES, ...sites.map((s) => s.ruleId)) + 1;
    await chrome.declarativeNetRequest.updateDynamicRules({
      addRules: [{
        id: ruleId, priority: 100, action: { type: "allowAllRequests" },
        condition: { requestDomains: [site], resourceTypes: ["main_frame", "sub_frame"] },
      }],
    });
    await chrome.storage.local.set({ offSites: [...sites, { site, ruleId }] });
  }
}

async function blockingOn(hostname) {
  const sites = await offSites();
  return !sites.some(({ site }) => hostname === site || hostname.endsWith("." + site));
}

// MARK: Hiding, as each page asks.

async function hide(sender, selectors) {
  if (!selectors.length || !sender.tab) return;
  await chrome.scripting.insertCSS({
    target: { tabId: sender.tab.id, frameIds: [sender.frameId] },
    css: stylesheet(selectors),
    origin: "USER",
  }).catch(() => {});
}

async function handle(message, sender) {
  switch (message.type) {
    case "pageStart": {
      const index = await hiding();
      if (!index || !(await blockingOn(message.host))) return;
      await hide(sender, siteSelectors(index, message.host));
      return;
    }
    case "pageKeys": {
      const index = await hiding();
      if (!index || !(await blockingOn(message.host))) return;
      await hide(sender, genericSelectors(index, message.host, message.keys));
      return;
    }
    case "state": {
      const { lists = null } = await chrome.storage.local.get("lists");
      const site = message.host ? siteOf(message.host) : null;
      return { lists, site, on: site ? await blockingOn(message.host) : true };
    }
    case "setBlocking":
      await setBlocking(message.site, message.on);
      return { on: message.on };
    case "updateLists":
      await updateLists();
      return (await chrome.storage.local.get("lists")).lists;
  }
}

chrome.runtime.onMessage.addListener((message, sender, reply) => {
  handle(message, sender).then(reply, (error) => reply({ error: String(error) }));
  return true;
});

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === "update-lists") updateLists();
});

async function start() {
  // The number on the toolbar button: what Chrome's engine blocked on this page.
  await chrome.declarativeNetRequest.setExtensionActionOptions({ displayActionCountAsBadgeText: true });
  await chrome.action.setBadgeBackgroundColor({ color: "#c5221f" });
  const { lists } = await chrome.storage.local.get("lists");
  const due = !lists?.updated || Date.now() - lists.updated > WEEK * 60_000;
  if (due && !(await chrome.alarms.get("update-lists"))) await updateLists();
}

chrome.runtime.onInstalled.addListener(start);
chrome.runtime.onStartup.addListener(start);

// For the tests, which drive the worker directly.
globalThis.nm = { updateLists, setBlocking };
