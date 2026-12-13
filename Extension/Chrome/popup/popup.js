// The toolbar menu (#295): what was blocked on this page, by list, and a switch for this site.
import { blockedOnPage } from "../lib/count.js";
import { canRunOn } from "../lib/site.js";

const t = (key, ...subs) => chrome.i18n.getMessage(key, subs.map(String));
const $ = (id) => document.getElementById(id);

for (const element of document.querySelectorAll("[data-i18n]")) element.textContent = t(element.dataset.i18n);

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

async function show() {
  const tab = await page();
  const host = tab?.url && canRunOn(tab.url) ? new URL(tab.url).hostname : null;
  const state = await chrome.runtime.sendMessage({ type: "state", host });
  $("lists").textContent = listsLine(state.lists);

  if (!host) {
    $("switch").hidden = true;
    $("site").textContent = "";
    $("blocking").hidden = true;
    $("cant").hidden = false;
    document.querySelector("main").hidden = false;
    return;
  }
  $("site").textContent = state.site;
  const toggle = $("switch");
  toggle.setAttribute("aria-checked", String(state.on));
  toggle.setAttribute("aria-label", t("blockOn", state.site));
  $("blocking").hidden = !state.on;
  $("off").hidden = state.on;
  $("offText").textContent = t("alwaysAllowedText", state.site);

  if (state.on) {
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
  toggle.onclick = async () => {
    const on = toggle.getAttribute("aria-checked") !== "true";
    toggle.setAttribute("aria-checked", String(on));
    await chrome.runtime.sendMessage({ type: "setBlocking", site: state.site, on });
    await chrome.tabs.reload(tab.id);
    show();
  };
  document.querySelector("main").hidden = false;
}

show();
