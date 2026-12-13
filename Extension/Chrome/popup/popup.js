// The toolbar menu (#295, #296): what was blocked on this page, by list, a switch for this site,
// Block Ad Manually, and this site's rules. With NetworkMonitor on the Mac (#298): a way to its
// Ads and Trackers, whether it's open, and whether it has paused ad blocking.
import { blockedOnPage } from "../lib/count.js";
import { canRunOn } from "../lib/site.js";

const t = (key, ...subs) => chrome.i18n.getMessage(key, subs.map(String));
const $ = (id) => document.getElementById(id);

for (const element of document.querySelectorAll("[data-i18n]")) element.textContent = t(element.dataset.i18n);
$("back").setAttribute("aria-label", t("back"));

/** The page the menu is about: the active tab, or for the tests the one named in `?tab=`. */
async function page() {
  const named = new URLSearchParams(location.search).get("tab");
  if (named) return chrome.tabs.get(Number(named));
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  return tab;
}

function listsLine(lists) {
  if (lists?.error && !lists.updated) return t("listsFailed", lists.error);
  if (!lists?.updated) return t("listsGetting");
  const days = Math.floor((startOfToday() - startOfDay(lists.updated)) / 86_400_000);
  const line = days <= 0 ? t("listsToday") : days === 1 ? t("listsYesterday") : t("listsDaysAgo", days);
  return lists.error ? `${line} ${t("listsRetrying")}` : line;
}
const startOfDay = (time) => new Date(time).setHours(0, 0, 0, 0);
const startOfToday = () => startOfDay(Date.now());

function breakdownLine(count) {
  const ads = count.easylist === 1 ? t("oneAd") : t("manyAds", count.easylist);
  const trackers = count.easyprivacy === 1 ? t("oneTracker") : t("manyTrackers", count.easyprivacy);
  return `${t("onThisPage")} · ${ads}${t("listSeparator")}${trackers}`;
}

let tab, state;

async function show() {
  tab = await page();
  const host = tab?.url && canRunOn(tab.url) ? new URL(tab.url).hostname : null;
  state = await chrome.runtime.sendMessage({ type: "state", host });
  $("lists").textContent = state.app === "open" ? `${listsLine(state.lists)} ${t("rulesAreTheApps")}` : listsLine(state.lists);
  $("closed").hidden = state.app !== "closed";
  $("openAds").hidden = state.app !== "open";

  if (!host) {
    $("switch").hidden = true;
    $("site").textContent = "";
    $("blocking").hidden = true;
    $("rows").hidden = true;
    $("cant").hidden = false;
    document.querySelector("main").hidden = false;
    return;
  }
  $("site").textContent = state.site;
  const toggle = $("switch");
  toggle.setAttribute("aria-checked", String(state.on));
  toggle.setAttribute("aria-label", t("blockOn", state.site));
  // Paused in the app: the switch says this site's rule, and nothing blocks anywhere.
  toggle.disabled = state.paused;
  $("paused").hidden = !state.paused;
  $("blocking").hidden = !state.on || state.paused;
  $("off").hidden = state.on || state.paused;
  $("offText").textContent = t("alwaysAllowedText", state.site);
  $("blockAd").hidden = !state.on || state.paused;
  const ruleCount = state.rules.hidden.length + (state.rules.allowed ? 1 : 0);
  $("rulesCount").textContent = ruleCount ? String(ruleCount) : "";
  $("rulesRow").setAttribute("aria-label", ruleCount ? t("siteRulesCount", ruleCount) : t("siteRules"));

  if (state.on && !state.paused) {
    try {
      const { rulesMatchedInfo } = await chrome.declarativeNetRequest.getMatchedRules({ tabId: tab.id });
      const count = blockedOnPage(rulesMatchedInfo, state.lists?.ranges);
      $("count").textContent = t("blockedCount", count.total);
      $("breakdown").textContent = breakdownLine(count);
    } catch {
      // Chrome answers only while the menu was opened from the page's own toolbar button.
      $("count").textContent = t("blocking");
      $("breakdown").textContent = t("onThisPage");
    }
  }
  if (!$("rulesView").hidden) showRules();
  document.querySelector("main").hidden = false;
}

$("switch").onclick = async () => {
  const on = $("switch").getAttribute("aria-checked") !== "true";
  $("switch").setAttribute("aria-checked", String(on));
  await chrome.runtime.sendMessage({ type: "setBlocking", site: state.site, on });
  await chrome.tabs.reload(tab.id);
  show();
};

$("openAds").onclick = async () => {
  await chrome.runtime.sendMessage({ type: "openApp", what: "ads" });
  window.close();
};

$("openApp").onclick = async () => {
  await chrome.runtime.sendMessage({ type: "openApp", what: "app" });
  window.close();
};

$("blockAd").onclick = async () => {
  await chrome.runtime.sendMessage({ type: "startPicker", tabId: tab.id });
  window.close();
};

// MARK: This site's rules.

function ruleItem(what, detail, label, remove) {
  const item = document.createElement("li");
  item.className = "rule";
  const text = document.createElement("div");
  text.className = "what";
  text.append(what);
  if (detail) {
    const more = document.createElement("div");
    more.className = "detail";
    more.textContent = detail;
    text.append(more);
  }
  const button = document.createElement("button");
  button.textContent = t("remove");
  button.setAttribute("aria-label", label);
  button.onclick = async () => {
    await remove();
    await chrome.tabs.reload(tab.id);
    await show();
    (document.querySelector("#rulesList button") || $("back")).focus();
  };
  item.append(text, button);
  return item;
}

function showRules() {
  $("home").hidden = true;
  $("rulesView").hidden = false;
  $("rulesSite").textContent = state.site;
  const items = [];
  if (state.rules.allowed) {
    const what = document.createElement("span");
    what.textContent = t("alwaysAllowedRule");
    items.push(ruleItem(what, null, t("removeAlwaysAllowed", state.site),
      () => chrome.runtime.sendMessage({ type: "setBlocking", site: state.site, on: true })));
  }
  for (const rule of state.rules.hidden) {
    const what = document.createElement("code");
    what.textContent = `${rule.site}##${rule.selector}`;
    items.push(ruleItem(what, rule.blockHost ? t("alsoBlocks", rule.blockHost) : null, t("removeRule", what.textContent),
      () => chrome.runtime.sendMessage({ type: "removeOwnRule", id: rule.id })));
  }
  $("rulesList").replaceChildren(...items);
  $("rulesEmpty").hidden = items.length > 0;
}

$("rulesRow").onclick = () => {
  showRules();
  $("back").focus();
};
$("back").onclick = () => {
  $("rulesView").hidden = true;
  $("home").hidden = false;
  $("rulesRow").focus();
};

show();
