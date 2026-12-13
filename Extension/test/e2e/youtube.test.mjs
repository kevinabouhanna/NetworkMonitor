// YouTube's ads (#297): the extension takes the ad slots out of the player's data wherever the
// player reads it, and leaves them when blocking is off on YouTube. A stand-in www.youtube.com on
// this Mac, over HTTPS (Chrome reaches YouTube only that way), with a certificate made for the
// test; nothing reaches YouTube.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { createServer } from "node:https";
import { execFileSync } from "node:child_process";
import { mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const extension = join(dirname(fileURLToPath(import.meta.url)), "../../Chrome");
const ADS = { adPlacements: [{ kind: "preroll" }], adSlots: [{ kind: "slot" }], playerAds: [{ kind: "overlay" }] };
const PLAYER = JSON.stringify({ videoDetails: { videoId: "test" }, ...ADS });
const WATCH = JSON.stringify([{ playerResponse: JSON.parse(PLAYER) }, { response: { contents: {} } }]);
const PAGE = `<!doctype html><title>Watch</title>
<script>var ytInitialPlayerResponse = ${PLAYER};
window.saw = { initial: Object.keys(ytInitialPlayerResponse) };</script>
<script>(async () => {
  const fetched = await (await fetch("/youtubei/v1/player?key=x", { method: "POST" })).json();
  const watch = JSON.parse(await (await fetch("/youtubei/v1/get_watch", { method: "POST" })).text());
  const xhr = await new Promise((ok) => {
    const request = new XMLHttpRequest();
    request.open("POST", "/youtubei/v1/reel/reel_item_watch");
    request.responseType = "json";
    request.onload = () => ok(request.response);
    request.send();
  });
  Object.assign(window.saw, {
    fetched: Object.keys(fetched), watch: Object.keys(watch[0].playerResponse), xhr: Object.keys(xhr),
    native: String(JSON.parse).includes("[native code]"),
  });
  window.done = true;
})();</script>`;

let server, port, context, worker, folder;

before(async () => {
  folder = mkdtempSync(join(tmpdir(), "nm-youtube-"));
  execFileSync("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=www.youtube.com",
    "-keyout", join(folder, "key.pem"), "-out", join(folder, "cert.pem")], { stdio: "ignore" });
  server = createServer({ key: readFileSync(join(folder, "key.pem")), cert: readFileSync(join(folder, "cert.pem")) }, (request, response) => {
    const path = request.url.split("?")[0];
    const json = path === "/youtubei/v1/get_watch" ? WATCH : path.startsWith("/youtubei/v1/") ? PLAYER : null;
    response.writeHead(200, { "content-type": json ? "application/json" : "text/html" });
    response.end(json ?? PAGE);
  });
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  port = server.address().port;
  context = await chromium.launchPersistentContext(join(folder, "profile"), {
    headless: true,
    channel: "chromium",
    ignoreHTTPSErrors: true,
    args: [
      `--disable-extensions-except=${extension}`,
      `--load-extension=${extension}`,
      "--host-resolver-rules=MAP www.youtube.com 127.0.0.1, MAP easylist.to ~NOTFOUND",
    ],
  });
  worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker");
  await waitFor(() => worker.evaluate(async () => (await chrome.scripting.getRegisteredContentScripts({ ids: ["youtube"] })).length === 1));
});

after(async () => {
  await context?.close();
  server?.close();
  if (folder) rmSync(folder, { recursive: true, force: true });
});

async function waitFor(check, timeout = 10_000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    if (await check()) return;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error("timed out");
}

async function watch() {
  const page = await context.newPage();
  await page.goto(`https://www.youtube.com:${port}/watch?v=test`);
  await page.waitForFunction(() => window.done);
  const saw = await page.evaluate(() => window.saw);
  await page.close();
  return saw;
}

test("the player finds no ads, in the page or in any reply it reads", async () => {
  const saw = await watch();
  assert.deepEqual(saw.initial, ["videoDetails"]);
  assert.deepEqual(saw.fetched, ["videoDetails"]);
  assert.deepEqual(saw.watch, ["videoDetails"]);
  assert.deepEqual(saw.xhr, ["videoDetails"]);
  assert.equal(saw.native, true, "JSON.parse still reads as the browser's own");
});

test("with blocking off on YouTube, the player gets its data as YouTube sent it", async () => {
  await worker.evaluate(() => globalThis.nm.setBlocking("youtube.com", false));
  const all = ["videoDetails", "adPlacements", "adSlots", "playerAds"];
  const saw = await watch();
  assert.deepEqual(saw.initial, all);
  assert.deepEqual(saw.fetched, all);
  await worker.evaluate(() => globalThis.nm.setBlocking("youtube.com", true));
  assert.deepEqual((await watch()).initial, ["videoDetails"]);
});
