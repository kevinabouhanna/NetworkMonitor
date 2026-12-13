// The Chrome Web Store's pictures (#299), taken from the extension itself: Playwright's Chromium
// runs `Chrome/` on a made-up news page served from this Mac, with test lists, and the toolbar
// menu is placed over the page where Chrome shows it. 1280×800 each, in English and Chinese,
// and the 440×280 promo tile. Run `make extension-shots`; nothing leaves the Mac.
//
// The only differences from the shipped extension: a copy with `declarativeNetRequestFeedback`,
// so the menu can count what was blocked without its toolbar button being clicked, which
// Playwright can't do; and for the Chinese pictures, only its Chinese words, as Chromium on a
// Mac speaks macOS's language, whatever --lang says. What it shows is the same.
import { createServer } from "node:http";
import { cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const here = dirname(fileURLToPath(import.meta.url));
const source = join(here, "../Chrome");
const out = join(here, "screenshots");
const SITE = "dailyexample.news", ADS = "ads.example", CDN = "cdn.example";

const EASYLIST = `[Adblock Plus 2.0]
/banner/*$image,third-party
/ads/show.js$script,third-party
##.ad-slot
##.sponsored-rail
`;
const EASYPRIVACY = `[Adblock Plus 2.0]
/collect/pixel.gif
/beacon.js$script,third-party
`;

const WORDS = {
  en: {
    paper: "The Daily Example", section: "Science",
    headline: "Lake levels rise for a third year as winter rains return",
    stand: "Researchers say the change is steady, not sudden, and that the shoreline will settle by spring.",
    body: [
      "The lake has risen by just over a metre since the last dry summer, according to readings taken every week at the old pier. Most of it came in the wettest months, and most of that from the rivers to the north.",
      "Volunteers who walk the shore each morning have noticed the water reaching paths that were dry for a decade. The town has moved two benches and a notice board, and says the boardwalk is safe.",
      "The readings go back to 1962. Only twice before has the lake risen three years in a row, and both times it fell again within five.",
    ],
    promo: "Sponsored · Weekend sale", more: "More in Science",
    links: ["How the readings are taken", "A decade of dry summers", "The rivers to the north"],
  },
  zh: {
    paper: "示例日报", section: "科学",
    headline: "冬雨回归，湖泊水位连续第三年上涨",
    stand: "研究人员表示，这一变化是渐进的而非突然的，湖岸将在春季前趋于稳定。",
    body: [
      "根据老码头每周的读数，自上一个干燥的夏天以来，湖水已上涨了一米多。大部分来自最潮湿的几个月，其中大部分又来自北面的河流。",
      "每天早晨沿湖散步的志愿者注意到，湖水已漫到十年来一直干燥的小路上。镇上已挪走了两张长椅和一块公告板，并表示木栈道是安全的。",
      "读数可追溯到 1962 年。此前湖泊只有两次连续三年上涨，两次都在五年内回落。",
    ],
    promo: "赞助 · 周末特卖", more: "更多科学新闻",
    links: ["读数是如何测得的", "十年干燥的夏天", "北面的河流"],
  },
};

function page(lang, port) {
  const w = WORDS[lang];
  const ad = (n) => `<div class="ad-slot"><img src="http://${ADS}:${port}/banner/${n}.png" alt=""></div>`;
  return `<!doctype html><html lang="${lang === "zh" ? "zh-Hans" : "en"}"><meta charset="utf-8"><title>${w.paper}</title>
<style>
body { margin: 0; font: 17px/1.6 Georgia, "Songti SC", serif; color: #1b1b1b; background: #faf8f4; }
header { border-bottom: 1px solid #ddd6c8; padding: 18px 56px; display: flex; align-items: baseline; gap: 22px; background: #fff; }
header b { font-size: 28px; letter-spacing: .5px; } header span { color: #8a6d3b; font: 600 13px -apple-system, "PingFang SC", sans-serif; text-transform: uppercase; }
main { display: grid; grid-template-columns: 1fr 300px; gap: 48px; padding: 36px 56px; }
h1 { font-size: 38px; line-height: 1.15; margin: 0 0 12px; } .stand { color: #5b5b5b; font-size: 19px; margin: 0 0 24px; }
.photo { height: 250px; border-radius: 6px; background: linear-gradient(160deg, #9cc2d6, #4f7f9a 60%, #2f566c); margin-bottom: 22px; }
aside h2 { font: 600 13px -apple-system, "PingFang SC", sans-serif; text-transform: uppercase; color: #8a6d3b; margin: 0 0 10px; }
aside a { display: block; color: #1b1b1b; text-decoration: none; border-top: 1px solid #e6dfd2; padding: 10px 0; font-size: 16px; }
.promo-unit { margin-top: 22px; border: 1px solid #e6dfd2; border-radius: 6px; background: #fff; padding: 12px; font: 13px -apple-system, "PingFang SC", sans-serif; color: #6b6b6b; }
.promo-unit img { display: block; width: 100%; height: 120px; border-radius: 4px; margin-top: 8px; }
.ad-slot img, .sponsored-rail img { display: block; width: 100%; height: 90px; background: #f0c8c8; }
</style>
<header><b>${w.paper}</b><span>${w.section}</span></header>
${ad(1)}
<main><article><h1>${w.headline}</h1><p class="stand">${w.stand}</p><div class="photo"></div>
${w.body.map((p) => `<p>${p}</p>`).join("")}</article>
<aside><h2>${w.more}</h2>${w.links.map((l) => `<a href="#">${l}</a>`).join("")}
<div class="sponsored-rail"><img src="http://${ADS}:${port}/banner/2.png" alt=""></div>
<div class="promo-unit">${w.promo}<img src="http://${CDN}:${port}/creative.svg" alt=""></div></aside></main>
<img src="http://${ADS}:${port}/collect/pixel.gif" alt="" width="1" height="1">
<script src="http://${ADS}:${port}/ads/show.js"></script>
<script src="http://${ADS}:${port}/beacon.js"></script>
</html>`;
}

async function shoot(lang, port) {
  const extension = copy(lang);
  const profile = mkdtempSync(join(tmpdir(), "nm-shots-"));
  const context = await chromium.launchPersistentContext(profile, {
    headless: true, channel: "chromium", viewport: { width: 1280, height: 800 }, deviceScaleFactor: 1,
    locale: lang === "zh" ? "zh-CN" : "en-US", colorScheme: "light",
    args: [
      `--disable-extensions-except=${extension}`, `--load-extension=${extension}`,
      `--host-resolver-rules=MAP ${SITE} 127.0.0.1, MAP ${ADS} 127.0.0.1, MAP ${CDN} 127.0.0.1, MAP easylist.to ~NOTFOUND`,
    ],
  });
  try {
    const worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker");
    const id = new URL(worker.url()).host;
    await waitFor(() => worker.evaluate(async () => !!(await chrome.storage.local.get("lists")).lists?.error));
    await worker.evaluate(async (base) => {
      await chrome.storage.local.set({ listURLs: { easylist: `${base}/easylist.txt`, easyprivacy: `${base}/easyprivacy.txt` } });
      await globalThis.nm.updateLists();
    }, `http://127.0.0.1:${port}/lists`);

    const news = await context.newPage();
    await news.goto(`http://${SITE}:${port}/${lang}.html`);
    await news.waitForTimeout(800);

    // 1: the page without its ads, and the toolbar menu saying what was blocked.
    const tabId = await worker.evaluate(async (url) => (await chrome.tabs.query({ url })).at(-1).id, news.url());
    const menu = await context.newPage();
    await menu.setViewportSize({ width: 320, height: 600 });
    await menu.goto(`chrome-extension://${id}/popup/popup.html?tab=${tabId}`);
    await menu.waitForSelector("main:not([hidden])");
    await overlay(news, menu, `${lang}-1-blocked.png`);

    // 2: Block Ad Manually, with the sponsored box picked.
    await menu.close();
    await worker.evaluate((tabId) => globalThis.nm.startPicker(tabId, false), tabId);
    await news.locator("nm-block-ad").waitFor({ state: "attached" });
    const box = await news.locator(".promo-unit img").boundingBox();
    await news.mouse.move(box.x + box.width / 2, box.y + box.height / 2);
    await news.mouse.click(box.x + box.width / 2, box.y + box.height / 2);
    await news.locator("nm-block-ad #wider").click();
    await news.waitForTimeout(300);
    await news.screenshot({ path: join(out, `${lang}-2-block-ad-manually.png`) });
    await news.keyboard.press("Escape");
  } finally {
    await context.close();
    for (const dir of [profile, extension]) rmSync(dir, { recursive: true, force: true });
  }
}

/** The extension, able to count without a click, speaking `lang`. */
function copy(lang) {
  const extension = mkdtempSync(join(tmpdir(), "nm-shots-ext-"));
  cpSync(source, extension, { recursive: true });
  const manifest = JSON.parse(readFileSync(join(extension, "manifest.json"), "utf8"));
  manifest.permissions.push("declarativeNetRequestFeedback");
  if (lang === "zh") {
    manifest.default_locale = "zh_CN";
    rmSync(join(extension, "_locales/en"), { recursive: true });
  }
  writeFileSync(join(extension, "manifest.json"), JSON.stringify(manifest, null, 2));
  return extension;
}

/** The menu, as Chrome shows it under its toolbar button: over the page's top right. */
async function overlay(news, menu, name) {
  const height = await menu.evaluate(() => document.body.scrollHeight);
  const picture = (await menu.screenshot({ clip: { x: 0, y: 0, width: 320, height } })).toString("base64");
  await news.evaluate((src) => {
    const img = document.createElement("img");
    img.id = "nm-menu-shot";
    img.src = `data:image/png;base64,${src}`;
    Object.assign(img.style, {
      position: "fixed", top: "8px", right: "16px", width: "320px", borderRadius: "10px", zIndex: 2147483647,
      boxShadow: "0 12px 40px rgba(0,0,0,.28), 0 0 0 1px rgba(0,0,0,.08)",
    });
    document.body.append(img);
    return img.decode();
  }, picture);
  await news.screenshot({ path: join(out, name) });
  await news.evaluate(() => document.getElementById("nm-menu-shot").remove());
}

/** The small promo tile: the icon and the name, little text, as the store asks. */
async function tile(browser) {
  const page = await browser.newPage({ viewport: { width: 440, height: 280 }, deviceScaleFactor: 1 });
  const icon = readFileSync(join(source, "icons/icon-128.png")).toString("base64");
  await page.setContent(`<body style="margin:0;width:440px;height:280px;display:flex;flex-direction:column;align-items:center;justify-content:center;gap:14px;background:linear-gradient(160deg,#0f2f57,#0a66d8);font-family:-apple-system,sans-serif;color:#fff">
<img src="data:image/png;base64,${icon}" width="96" height="96" alt="">
<div style="font-size:30px;font-weight:700">NetworkMonitor</div>
<div style="font-size:16px;opacity:.85">Ads and trackers, blocked inside the page</div></body>`);
  await page.screenshot({ path: join(here, "promo-440x280.png") });
  await page.close();
}

async function waitFor(check, timeout = 15_000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    if (await check()) return;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error("timed out");
}

/** The sponsored box's picture, made up: a chair on sale. */
const CREATIVE = `<svg xmlns="http://www.w3.org/2000/svg" width="274" height="120" viewBox="0 0 274 120">
<rect width="274" height="120" fill="#f6dcb4"/><circle cx="214" cy="60" r="44" fill="#eab676"/>
<path d="M190 38h34v30h-34z M186 68h44v8h-44z M190 76h4v22h-4z M222 76h4v22h-4z" fill="#7a4b22"/>
<text x="20" y="52" font-family="-apple-system, sans-serif" font-size="22" font-weight="700" fill="#5a3412">-30%</text>
<text x="20" y="78" font-family="-apple-system, sans-serif" font-size="13" fill="#5a3412">Oak chairs</text></svg>`;

const server = createServer((request, response) => {
  if (request.url === "/creative.svg") {
    response.writeHead(200, { "content-type": "image/svg+xml" });
    return response.end(CREATIVE);
  }
  const body = {
    "/lists/easylist.txt": EASYLIST, "/lists/easyprivacy.txt": EASYPRIVACY,
    "/en.html": page("en", port), "/zh.html": page("zh", port),
  }[request.url];
  response.writeHead(200, { "content-type": request.url.endsWith(".html") ? "text/html; charset=utf-8" : "text/plain" });
  response.end(body ?? "");
});
await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
const port = server.address().port;

mkdirSync(out, { recursive: true });
try {
  for (const lang of ["en", "zh"]) await shoot(lang, port);
  const browser = await chromium.launch({ headless: true, channel: "chromium" });
  await tile(browser);
  await browser.close();
} finally {
  server.close();
}
console.log(`extension-shots: ${out}`);
