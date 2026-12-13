// The extension in a real Chromium (#295): it gets the lists, blocks what they name, hides what
// they hide, and its switch turns both off for a site and on again. Playwright's own Chromium,
// headless, against a server on this Mac; nothing leaves it. Playwright's browser must be
// installed (`npx playwright install chromium`; CI on Kevin's Mac already has it).
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:http";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const extension = join(dirname(fileURLToPath(import.meta.url)), "../../Chrome");
const SITE = "news.example", ADS = "ads.example", CDN = "cdn.example";

const EASYLIST = `[Adblock Plus 2.0]
! Test list: what NetworkMonitor's extension should block and hide.
/ads/banner.js$script,third-party
##.ad-box
##[data-ad-slot]
##.late-ad
${SITE}##.site-banner
other.example##.content
`;
const EASYPRIVACY = `[Adblock Plus 2.0]
/track/pixel.gif
`;
const PAGE = `<!doctype html><title>News</title>
<section class="sidebar"><div class="promo-unit"><img src="http://${CDN}:PORT/creative.png" width="200" height="100" alt="Sale"><span>Sale on now</span></div></section>
<div class="content">The news.</div>
<div class="ad-box">An ad.</div>
<div data-ad-slot="1">Another ad.</div>
<div class="site-banner">This site's own ad.</div>
<div class="nothing">Not an ad.</div>
<img src="http://${ADS}:PORT/track/pixel.gif" alt="">
<script src="http://${ADS}:PORT/ads/banner.js"></script>
<script src="http://${ADS}:PORT/ok.js"></script>
<script>setTimeout(() => { const d = document.createElement("div"); d.className = "late-ad"; d.textContent = "A late ad."; document.body.append(d); }, 200);</script>
`;

let server, port, context, worker, profile;
const hits = [];

before(async () => {
  server = createServer((request, response) => {
    hits.push(`${request.headers.host.split(":")[0]}${request.url}`);
    const body = {
      "/lists/easylist.txt": EASYLIST, "/lists/easyprivacy.txt": EASYPRIVACY,
      "/page.html": PAGE.replaceAll("PORT", String(port)),
    }[request.url];
    const type = request.url.endsWith(".html") ? "text/html" : request.url.endsWith(".js") ? "text/javascript" : "text/plain";
    response.writeHead(body === undefined && !request.url.endsWith(".js") && !request.url.endsWith(".gif") && !request.url.endsWith(".png") ? 404 : 200, { "content-type": type });
    response.end(body ?? "");
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  port = server.address().port;

  profile = mkdtempSync(join(tmpdir(), "nm-extension-"));
  context = await chromium.launchPersistentContext(profile, {
    headless: true,
    channel: "chromium",
    args: [
      `--disable-extensions-except=${extension}`,
      `--load-extension=${extension}`,
      // The test's sites are this Mac, and the real lists can't be reached: the extension's
      // first download fails, and the test points it at its own lists.
      `--host-resolver-rules=MAP ${SITE} 127.0.0.1, MAP ${ADS} 127.0.0.1, MAP ${CDN} 127.0.0.1, MAP easylist.to ~NOTFOUND`,
    ],
  });
  worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker");
  await waitFor(() => worker.evaluate(async () => !!(await chrome.storage.local.get("lists")).lists?.error));
  const base = `http://127.0.0.1:${port}/lists`;
  await worker.evaluate(async (base) => {
    await chrome.storage.local.set({ listURLs: { easylist: `${base}/easylist.txt`, easyprivacy: `${base}/easyprivacy.txt` } });
    await globalThis.nm.updateLists();
  }, base);
});

after(async () => {
  await context?.close();
  server?.close();
  if (profile) rmSync(profile, { recursive: true, force: true });
});

async function waitFor(check, timeout = 10_000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    if (await check()) return;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error("timed out");
}

const shown = (page, selector) => page.$eval(selector, (e) => getComputedStyle(e).display !== "none");

async function openPage() {
  hits.length = 0;
  const page = await context.newPage();
  await page.goto(`http://${SITE}:${port}/page.html`);
  await page.waitForSelector(".late-ad", { state: "attached" });
  return page;
}

async function popupFor(page) {
  const tabId = await worker.evaluate(async (url) => (await chrome.tabs.query({ url })).at(-1).id, page.url());
  const popup = await context.newPage();
  await popup.goto(`chrome-extension://${new URL(worker.url()).host}/popup/popup.html?tab=${tabId}`);
  await popup.waitForSelector("main:not([hidden])");
  return popup;
}

test("the lists become Chrome's rules, numbered by list", async () => {
  const lists = await worker.evaluate(async () => (await chrome.storage.local.get("lists")).lists);
  assert.equal(lists.error, null);
  assert.equal(lists.rules, 2);
  assert.deepEqual(lists.ranges, { easylist: [1, 1, 1], easyprivacy: [2, 2, 2] });
  const rules = await worker.evaluate(() => chrome.declarativeNetRequest.getDynamicRules());
  assert.deepEqual(rules.map((r) => r.condition.urlFilter), ["/ads/banner.js", "/track/pixel.gif"]);
});

test("what the lists name is blocked, and the rest gets through", async () => {
  const page = await openPage();
  await waitFor(() => hits.includes(`${ADS}/ok.js`));
  assert.ok(!hits.includes(`${ADS}/ads/banner.js`), "an ad's script");
  assert.ok(!hits.includes(`${ADS}/track/pixel.gif`), "a tracker's picture");
  await page.close();
});

test("what the lists hide is hidden, even when it comes later, and nothing else", async () => {
  const page = await openPage();
  for (const selector of [".ad-box", "[data-ad-slot]", ".site-banner", ".late-ad"]) {
    await waitFor(async () => !(await shown(page, selector))).catch(() => assert.fail(`${selector} still shown`));
  }
  assert.ok(await shown(page, ".content"), "a rule for another site");
  assert.ok(await shown(page, ".nothing"));
  await page.close();
});

test("the toolbar menu names the site, and its switch turns blocking off there and on again", async () => {
  const page = await openPage();
  const popup = await popupFor(page);
  assert.equal(await popup.textContent("#site"), SITE);
  assert.equal(await popup.getAttribute("#switch", "aria-checked"), "true");
  assert.equal(await popup.getAttribute("#switch", "aria-label"), `Block on ${SITE}`);
  assert.equal(await popup.textContent("#lists"), "Lists updated today.");

  hits.length = 0;
  await popup.click("#switch");
  await waitFor(() => hits.includes(`${ADS}/ads/banner.js`));
  await page.waitForSelector(".late-ad", { state: "attached" });
  await popup.waitForSelector("#off:not([hidden])");
  assert.equal(await popup.getAttribute("#switch", "aria-checked"), "false");
  assert.ok(await shown(page, ".ad-box"), "nothing hidden with blocking off");

  hits.length = 0;
  await popup.click("#switch");
  await waitFor(() => hits.includes(`${ADS}/ok.js`));
  await page.waitForSelector(".late-ad", { state: "attached" });
  await waitFor(async () => !(await shown(page, ".ad-box")));
  assert.ok(!hits.includes(`${ADS}/ads/banner.js`));
  await popup.waitForSelector("#blocking:not([hidden])");
  await page.close();
  await popup.close();
});

test("Chrome's own pages say the extension can't block there", async () => {
  const page = await context.newPage();
  await page.goto("about:blank");
  // Chrome hides the address of a page the extension has no rights to: the newest tab is it.
  const tabId = await worker.evaluate(async () => (await chrome.tabs.query({})).at(-1).id);
  const popup = await context.newPage();
  await popup.goto(`chrome-extension://${new URL(worker.url()).host}/popup/popup.html?tab=${tabId}`);
  await popup.waitForSelector("#cant:not([hidden])");
  assert.ok(await popup.isHidden("#switch"));
  await page.close();
  await popup.close();
});

// MARK: Block Ad Manually (#296).

const tabOf = (page) => worker.evaluate(async (url) => (await chrome.tabs.query({ url })).at(-1).id, page.url());
const panel = (page, id) => page.locator(`nm-block-ad #${id}`);
const ownRules = () => worker.evaluate(async () => (await chrome.storage.local.get("ownRules")).ownRules || []);

async function pick(page, selector) {
  const box = await page.locator(selector).boundingBox();
  await page.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
  await page.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
}

test("Block Ad Manually hides a picked ad on every visit, and blocks where its picture comes from", async () => {
  const page = await openPage();
  const popup = await popupFor(page);
  assert.equal((await popup.textContent("#blockAd")).trim(), "Block Ad Manually…");
  await popup.click("#blockAd");
  await panel(page, "cancel").waitFor();
  assert.equal(await panel(page, "text").textContent(), "Click the ad to hide. Escape cancels.");

  await pick(page, ".promo-unit img");
  assert.equal(await panel(page, "rule").textContent(), `${SITE}##img[src="http://${CDN}:${port}/creative.png"]`);
  assert.equal(await panel(page, "text").textContent(),
    "The outlined picture, 1 on this page. Wider takes in the box around it; Narrower, a part of it.");
  await panel(page, "wider").click();
  assert.equal(await panel(page, "rule").textContent(), `${SITE}##div.promo-unit`);
  await panel(page, "narrower").click();
  assert.match(await panel(page, "rule").textContent(), /##img\[src=/);
  await panel(page, "wider").click();
  assert.equal(await panel(page, "alsoText").textContent(),
    `Also block ${CDN}, where its picture comes from, so it isn't downloaded at all`);

  await panel(page, "preview").click();
  assert.ok(!(await shown(page, ".promo-unit")), "hidden while previewed");
  await panel(page, "preview").click();
  assert.ok(await shown(page, ".promo-unit"), "back once the preview is off");

  await panel(page, "hide").click();
  await panel(page, "done").waitFor();
  assert.equal(await panel(page, "done").textContent(), `Hidden on ${SITE}`);
  await waitFor(async () => !(await shown(page, ".promo-unit")));
  const [rule] = await ownRules();
  assert.deepEqual({ site: rule.site, selector: rule.selector, blockHost: rule.blockHost },
    { site: SITE, selector: "div.promo-unit", blockHost: CDN });
  await page.close();

  const again = await openPage();
  await waitFor(() => hits.includes(`${ADS}/ok.js`));
  assert.ok(!hits.includes(`${CDN}/creative.png`), "its picture isn't downloaded");
  await waitFor(async () => !(await shown(again, ".promo-unit")));
  await popup.close();

  // Taken away from This site's rules: it shows again, and its picture loads.
  const menu = await popupFor(again);
  assert.equal(await menu.textContent("#rulesCount"), "1");
  await menu.click("#rulesRow");
  assert.equal(await menu.textContent("#rulesList code"), `${SITE}##div.promo-unit`);
  assert.equal(await menu.textContent("#rulesList .detail"), `Also blocks ${CDN}`);
  hits.length = 0;
  await menu.click("#rulesList button");
  await waitFor(() => hits.includes(`${CDN}/creative.png`));
  await again.waitForSelector(".late-ad", { state: "attached" });
  assert.ok(await shown(again, ".promo-unit"));
  await menu.waitForSelector("#rulesEmpty:not([hidden])");
  assert.deepEqual(await ownRules(), []);
  await again.close();
  await menu.close();
});

test("from the right-click menu, what was right-clicked is picked, and Undo takes the rule back", async () => {
  const page = await openPage();
  await page.click(".promo-unit span", { button: "right" });
  await worker.evaluate((tabId) => globalThis.nm.startPicker(tabId, true), await tabOf(page));
  await panel(page, "hide").waitFor();
  assert.equal(await panel(page, "rule").textContent(), `${SITE}##div.promo-unit > span:nth-of-type(1)`);
  assert.ok(await panel(page, "alsoRow").isHidden(), "a part with no picture of its own");
  await panel(page, "hide").click();
  await waitFor(async () => !(await shown(page, ".promo-unit span")));
  assert.equal((await ownRules()).length, 1);
  await panel(page, "undo").click();
  await waitFor(async () => (await ownRules()).length === 0);
  await waitFor(() => shown(page, ".promo-unit span"));
  await waitFor(async () => (await page.locator("nm-block-ad").count()) === 0);
  await page.close();
});

test("Escape closes the picker, and a click while picking doesn't reach the page", async () => {
  const page = await openPage();
  await page.evaluate(() => document.querySelector(".content").addEventListener("click", () => { window.clicked = true; }));
  await worker.evaluate((tabId) => globalThis.nm.startPicker(tabId, false), await tabOf(page));
  await panel(page, "cancel").waitFor();
  await pick(page, ".content");
  assert.equal(await page.evaluate(() => window.clicked ?? false), false);
  await page.keyboard.press("Escape");
  await waitFor(async () => (await page.locator("nm-block-ad").count()) === 0);
  assert.deepEqual(await ownRules(), []);
  await page.close();
});
