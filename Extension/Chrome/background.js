// NetworkMonitor's extension for Chrome (#257, #295): downloads EasyList and EasyPrivacy once a
// week, gives Chrome their rules to block requests with (it never reads a page's traffic
// itself), and hides what the lists name in each page, from a stylesheet Chrome adds as the
// person's own, which the page can't undo. With NetworkMonitor on the Mac, your rules and its
// pause are the app's, and what it blocks goes in the app's log (#298).

import { convertLists, LIST_RULE_LIMIT } from "./lib/convert.js";
import { genericSelectors, siteSelectors, stylesheet } from "./lib/hiding.js";
import { applyChange, covers, engineRules, hideId, listFor, normalized, OWN_RULES } from "./lib/rules.js";
import { siteOf } from "./lib/site.js";

/** The lists, by what they block. Downloaded as data, never shipped: their licences stay theirs. */
const LISTS = [
  { id: "easylist", url: "https://easylist.to/easylist/easylist.txt" },
  { id: "easyprivacy", url: "https://easylist.to/easylist/easyprivacy.txt" },
];
const WEEK = 7 * 24 * 60;
const RETRY = 60;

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


// MARK: Your own rules (#298): the app's, when NetworkMonitor is on this Mac. Kept here too,
// so they apply while it's closed, and before the extension ever reaches it.

async function rules() {
  return normalized((await chrome.storage.local.get("rules")).rules);
}

async function isPaused() {
  return !!(await chrome.storage.local.get("paused")).paused;
}

/** Gives Chrome your rules, in place of the ones it had, and puts YouTube's script in or out. */
async function applyRules() {
  const { rules: saved, paused = false } = await chrome.storage.local.get(["rules", "paused"]);
  const old = (await chrome.declarativeNetRequest.getDynamicRules()).filter((r) => r.id >= OWN_RULES).map((r) => r.id);
  await chrome.declarativeNetRequest.updateDynamicRules({ removeRuleIds: old, addRules: engineRules(saved, paused) });
  await syncYouTube();
}

/** One change of yours: made here at once, and sent to the app, or kept until it can be. */
async function change(change) {
  await chrome.storage.local.set({ rules: applyChange(await rules(), change) });
  await applyRules();
  await toApp({ type: "changes", changes: [change] }, [change]);
}

/** Turns blocking on or off on `site` and everything under it: off is Always Allow. */
async function setBlocking(site, on) {
  await change({ op: on ? "remove" : "add", kind: "allow", site });
}

/** Whether your rules block on `hostname`'s pages: not where it's always allowed. */
async function siteOn(hostname) {
  return !(await rules()).allow.some((site) => covers(site, hostname));
}

/** Whether to block there now: not while ad blocking is paused in the app either. */
async function blockingOn(hostname) {
  return !(await isPaused()) && (await siteOn(hostname));
}

// MARK: YouTube's ads (#297).

const YOUTUBE = ["youtube.com", "youtube-nocookie.com"];

/**
 * Puts youtube.js in YouTube's pages, in their own world, except where blocking is off. Chrome
 * keeps it registered across restarts; it's registered again as the switch changes.
 */
async function syncYouTube() {
  const off = (await rules()).allow.filter((site) => YOUTUBE.some((y) => covers(y, site) || covers(site, y)));
  const script = {
    id: "youtube", js: ["youtube.js"], world: "MAIN", runAt: "document_start", allFrames: true,
    matches: YOUTUBE.map((y) => `*://*.${y}/*`),
  };
  // Off on all of YouTube: not put in at all. Off on a part of it: left out there.
  const everywhere = (await isPaused()) || YOUTUBE.every((y) => off.some((site) => covers(site, y)));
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
  const rule = { site: siteOf(host), selector, created: Date.now() };
  if (blockHost) rule.blockHost = blockHost;
  await change({ op: "add", kind: "hide", ...rule });
  if (sender?.tab) {
    await chrome.scripting.insertCSS({
      target: { tabId: sender.tab.id, frameIds: [sender.frameId] }, css: stylesheet([selector]), origin: "USER",
    }).catch(() => {});
  }
  return { ...rule, id: hideId(rule) };
}

/** Takes a rule of your own away. What it hid shows again from the page's next load, or at once in `sender`'s frame. */
async function removeOwnRule(id, sender) {
  const rule = (await rules()).hide.find((r) => hideId(r) === id);
  if (!rule) return false;
  await change({ op: "remove", kind: "hide", site: rule.site, selector: rule.selector });
  if (sender?.tab) {
    await chrome.scripting.removeCSS({
      target: { tabId: sender.tab.id, frameIds: [sender.frameId] }, css: stylesheet([rule.selector]), origin: "USER",
    }).catch(() => {});
  }
  return true;
}

/** This site's rules, for the toolbar menu: whether it's always allowed, and what you hid there. */
async function siteRules(site) {
  const { allow, hide } = await rules();
  return {
    allowed: allow.includes(site),
    hidden: hide.filter((r) => covers(r.site, site) || covers(site, r.site)).map((r) => ({ ...r, id: hideId(r) })),
  };
}

// MARK: NetworkMonitor, through its host (#298). Chrome starts the host the app put on this Mac,
// and keeps the worker running while it's connected. Without the app, there's no host, and the
// extension works on its own.

const HOST = "com.kevinabouhanna.networkmonitor";
let port = null;
/** `none`: no NetworkMonitor on this Mac; `closed`: it's there, not open; `open`. */
let app = "none";
let reports = [];
let reportTimer = 0;

function connect() {
  if (port) return;
  try {
    port = chrome.runtime.connectNative(HOST);
  } catch {
    port = null;
    return;
  }
  const opened = port;
  opened.onMessage.addListener((message) => fromApp(message).catch(() => {}));
  opened.onDisconnect.addListener(() => {
    void chrome.runtime.lastError;
    if (port === opened) port = null;
    app = "none";
  });
  hello(opened);
}

/** Says hello: the version, what changed while it couldn't reach the app, and the first time, every rule made before. */
async function hello(to) {
  const { linked = false, pending = [] } = await chrome.storage.local.get(["linked", "pending"]);
  const message = { type: "hello", version: chrome.runtime.getManifest().version, changes: pending };
  if (!linked) message.local = await rules();
  try {
    to.postMessage(message);
    await chrome.storage.local.set({ pending: [] });
  } catch {
    // Gone already: kept for next time.
  }
}

/** Sends `message` to the app; while it can't be, keeps `changes` to say with the next hello. */
async function toApp(message, changes = []) {
  if (port) {
    try {
      port.postMessage(message);
      return;
    } catch {
      port = null;
    }
  }
  const { linked = false, pending = [] } = await chrome.storage.local.get(["linked", "pending"]);
  // Never linked: the next hello sends every rule anyway.
  if (linked && changes.length) await chrome.storage.local.set({ pending: [...pending, ...changes] });
  connect();
}

async function fromApp(message) {
  if (message.type === "app") {
    app = message.open ? "open" : "closed";
  } else if (message.type === "sync") {
    app = "open";
    await chrome.storage.local.set({ rules: normalized(message.rules), paused: !!message.paused, linked: true });
    await applyRules();
  }
}

/** What Chrome's engine blocked, for the app's log, sent every few seconds while it's open. */
function noteBlocked(details) {
  if (details.error !== "net::ERR_BLOCKED_BY_CLIENT" || app !== "open") return;
  let host, page = null;
  try {
    host = new URL(details.url).hostname;
    if (details.initiator) page = new URL(details.initiator).hostname;
  } catch {
    return;
  }
  reports.push({ host, page, time: details.timeStamp });
  if (!reportTimer) reportTimer = setTimeout(sendReports, 3000);
}

async function sendReports() {
  reportTimer = 0;
  const batch = reports.slice(-500);
  reports = [];
  if (!batch.length || !port) return;
  const saved = await rules();
  await toApp({ type: "blocked", items: batch.map((item) => ({ ...item, list: listFor(saved, item.host) })) });
}

/** Rules kept by version 0.1.0, before they were the app's: moved over once. */
async function moveOldRules() {
  const { offSites, ownRules } = await chrome.storage.local.get(["offSites", "ownRules"]);
  if (!offSites && !ownRules) return;
  let next = await rules();
  for (const { site } of offSites || []) next = applyChange(next, { op: "add", kind: "allow", site });
  for (const r of ownRules || []) next = applyChange(next, { op: "add", kind: "hide", ...r });
  await chrome.storage.local.set({ rules: next });
  await chrome.storage.local.remove(["offSites", "ownRules"]);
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
      const own = (await rules()).hide.filter((r) => covers(r.site, message.host)).map((r) => r.selector);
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
      return {
        lists, site, on: site ? await siteOn(message.host) : true, rules: site ? await siteRules(site) : null,
        paused: await isPaused(), app,
      };
    }
    case "openApp":
      // Ads and Trackers, or just the app: the host opens it when it's closed.
      await toApp({ type: "open", what: message.what });
      return true;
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

chrome.webRequest.onErrorOccurred.addListener(noteBlocked, { urls: ["<all_urls>"] });

chrome.contextMenus.onClicked.addListener((info, tab) => {
  if (info.menuItemId === "block-ad" && tab?.id !== undefined) startPicker(tab.id, info.frameId === 0);
});

async function start() {
  // The number on the toolbar button: what Chrome's engine blocked on this page.
  await chrome.declarativeNetRequest.setExtensionActionOptions({ displayActionCountAsBadgeText: true });
  await chrome.action.setBadgeBackgroundColor({ color: "#c5221f" });
  await moveOldRules();
  await applyRules();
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

// Each time the worker starts: the app, if it's on this Mac.
connect();

// For the tests, which drive the worker directly.
globalThis.nm = { updateLists, setBlocking, startPicker, connect, appState: () => app };
