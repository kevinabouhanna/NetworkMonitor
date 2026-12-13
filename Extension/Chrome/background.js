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


// MARK: The person's own rules: sites where blocking is off, and what Block Ad Manually hides.
// Numbered from OWN_RULES in Chrome's engine, apart from the lists'.

async function offSites() {
  return (await chrome.storage.local.get("offSites")).offSites || [];
}

async function ownRules() {
  return (await chrome.storage.local.get("ownRules")).ownRules || [];
}

async function nextRuleId() {
  const ids = (await chrome.declarativeNetRequest.getDynamicRules()).map((r) => r.id);
  return Math.max(OWN_RULES, ...ids) + 1;
}

const covers = (site, hostname) => hostname === site || hostname.endsWith("." + site);

/** Turns blocking on or off on `site` and everything under it: off is an allowing rule. */
async function setBlocking(site, on) {
  const sites = await offSites();
  const existing = sites.find((s) => s.site === site);
  if (on && existing) {
    await chrome.declarativeNetRequest.updateDynamicRules({ removeRuleIds: [existing.ruleId] });
    await chrome.storage.local.set({ offSites: sites.filter((s) => s !== existing) });
  } else if (!on && !existing) {
    const ruleId = await nextRuleId();
    await chrome.declarativeNetRequest.updateDynamicRules({
      addRules: [{
        id: ruleId, priority: 100, action: { type: "allowAllRequests" },
        condition: { requestDomains: [site], resourceTypes: ["main_frame", "sub_frame"] },
      }],
    });
    await chrome.storage.local.set({ offSites: [...sites, { site, ruleId }] });
  }
  await syncYouTube();
}

async function blockingOn(hostname) {
  return !(await offSites()).some(({ site }) => covers(site, hostname));
}

// MARK: YouTube's ads (#297).

const YOUTUBE = ["youtube.com", "youtube-nocookie.com"];

/**
 * Puts youtube.js in YouTube's pages, in their own world, except where blocking is off. Chrome
 * keeps it registered across restarts; it's registered again as the switch changes.
 */
async function syncYouTube() {
  const off = (await offSites()).map((s) => s.site).filter((site) => YOUTUBE.some((y) => covers(y, site) || covers(site, y)));
  const script = {
    id: "youtube", js: ["youtube.js"], world: "MAIN", runAt: "document_start", allFrames: true,
    matches: YOUTUBE.map((y) => `*://*.${y}/*`),
  };
  // Off on all of YouTube: not put in at all. Off on a part of it: left out there.
  const everywhere = YOUTUBE.every((y) => off.some((site) => covers(site, y)));
  const excludeMatches = off.map((site) => `*://*.${site}/*`);
  if (excludeMatches.length) script.excludeMatches = excludeMatches;
  const registered = await chrome.scripting.getRegisteredContentScripts({ ids: ["youtube"] });
  if (registered.length) await chrome.scripting.unregisterContentScripts({ ids: ["youtube"] });
  if (!everywhere) await chrome.scripting.registerContentScripts([script]);
}

/**
 * Block Ad Manually's rule (#296): hides `selector` on `host`'s site, and when chosen blocks
 * `blockHost`, where the ad's picture comes from, everywhere. Hidden at once in the frame it
 * was picked in.
 */
async function addOwnRule({ host, selector, blockHost }, sender) {
  const rules = await ownRules();
  const rule = { id: crypto.randomUUID(), site: siteOf(host), selector, created: Date.now() };
  if (blockHost) {
    rule.blockHost = blockHost;
    rule.ruleId = await nextRuleId();
    // Above the lists' exceptions, below a site where blocking is off.
    await chrome.declarativeNetRequest.updateDynamicRules({
      addRules: [{ id: rule.ruleId, priority: 50, action: { type: "block" }, condition: { requestDomains: [blockHost] } }],
    });
  }
  await chrome.storage.local.set({ ownRules: [...rules, rule] });
  if (sender?.tab) {
    await chrome.scripting.insertCSS({
      target: { tabId: sender.tab.id, frameIds: [sender.frameId] }, css: stylesheet([selector]), origin: "USER",
    }).catch(() => {});
  }
  return rule;
}

/** Takes a rule of your own away. What it hid shows again from the page's next load, or at once in `sender`'s frame. */
async function removeOwnRule(id, sender) {
  const rules = await ownRules();
  const rule = rules.find((r) => r.id === id);
  if (!rule) return false;
  if (rule.ruleId) await chrome.declarativeNetRequest.updateDynamicRules({ removeRuleIds: [rule.ruleId] });
  await chrome.storage.local.set({ ownRules: rules.filter((r) => r !== rule) });
  if (sender?.tab) {
    await chrome.scripting.removeCSS({
      target: { tabId: sender.tab.id, frameIds: [sender.frameId] }, css: stylesheet([rule.selector]), origin: "USER",
    }).catch(() => {});
  }
  return true;
}

/** This site's rules, for the toolbar menu: whether it's always allowed, and what you hid there. */
async function siteRules(site) {
  const allowed = (await offSites()).some((s) => s.site === site);
  const hidden = (await ownRules()).filter((r) => covers(r.site, site) || covers(site, r.site));
  return { allowed, hidden };
}

/** Opens Block Ad Manually in a tab's top frame, with what was right-clicked picked already. */
async function startPicker(tabId, fromContextMenu) {
  const target = { tabId, frameIds: [0] };
  await chrome.scripting.executeScript({
    target,
    func: (picked) => {
      if (picked) globalThis.nmContextTarget = globalThis.nmLastContextTarget;
    },
    args: [fromContextMenu],
  });
  await chrome.scripting.executeScript({ target, files: ["picker/picker.js"] });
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
      if (!(await blockingOn(message.host))) return;
      const index = await hiding();
      const own = (await ownRules()).filter((r) => covers(r.site, message.host)).map((r) => r.selector);
      await hide(sender, [...new Set([...own, ...(index ? siteSelectors(index, message.host) : [])])]);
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
      return { lists, site, on: site ? await blockingOn(message.host) : true, rules: site ? await siteRules(site) : null };
    }
    case "setBlocking":
      await setBlocking(message.site, message.on);
      return { on: message.on };
    case "addOwnRule":
      return addOwnRule(message, sender);
    case "removeOwnRule":
      // From the page that just added it (Undo), or from the toolbar menu, which reloads the page.
      return removeOwnRule(message.id, sender.tab ? sender : null);
    case "startPicker":
      await startPicker(message.tabId, false);
      return true;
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

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId === "block-ad" && tab?.id !== undefined) startPicker(tab.id, info.frameId === 0);
});

async function start() {
  // The number on the toolbar button: what Chrome's engine blocked on this page.
  await chrome.declarativeNetRequest.setExtensionActionOptions({ displayActionCountAsBadgeText: true });
  await chrome.action.setBadgeBackgroundColor({ color: "#c5221f" });
  await syncYouTube();
  const { lists } = await chrome.storage.local.get("lists");
  const due = !lists?.updated || Date.now() - lists.updated > WEEK * 60_000;
  if (due && !(await chrome.alarms.get("update-lists"))) await updateLists();
}

chrome.runtime.onInstalled.addListener(() => {
  // Right-click an ad: Block Ad Manually, with it picked (#296). Inside a frame, the frame is
  // picked from its page instead.
  chrome.contextMenus.removeAll(() => {
    chrome.contextMenus.create({
      id: "block-ad", title: chrome.i18n.getMessage("blockAdManually"),
      contexts: ["page", "image", "frame", "link", "video", "audio"],
      documentUrlPatterns: ["http://*/*", "https://*/*"],
    });
  });
  start();
});
chrome.runtime.onStartup.addListener(start);

// For the tests, which drive the worker directly.
globalThis.nm = { updateLists, setBlocking, startPicker };
