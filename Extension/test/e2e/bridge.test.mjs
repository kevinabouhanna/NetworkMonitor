// The extension and the app, through the real host (#298): Chromium starts NetworkMonitor's
// native messaging host, built from this checkout, and a stand-in for the app listens on the
// socket the host looks for, in a folder of the test's own. Your rules and the pause come from
// the app, changes go back, what's blocked is reported, and while the app is closed the host
// keeps the changes for it.
import { test, before, after } from "node:test";
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createServer as createHTTP } from "node:http";
import { createServer as createSocket } from "node:net";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, dirname } from "node:path";
import { fileURLToPath } from "node:url";
import { chromium } from "playwright";

const here = dirname(fileURLToPath(import.meta.url));
const extension = join(here, "../../Chrome");
const repo = join(here, "../../..");
const SITE = "news.example", BLOCKED = "blocked.example";
const EXTENSION_ID = "fnecfkmdgjnhklbdkilkmokbfeffndad";

let web, port, context, worker, profile, folder, host;
let app = null;
const received = [];
let clients = [];

/** The stand-in for the app: one JSON object a line, as the host speaks to it. */
function openApp(rules, paused = false) {
  app = createSocket((socket) => {
    clients.push(socket);
    let buffer = "";
    socket.on("data", (data) => {
      buffer += data;
      let newline;
      while ((newline = buffer.indexOf("\n")) >= 0) {
        const message = JSON.parse(buffer.slice(0, newline));
        buffer = buffer.slice(newline + 1);
        received.push(message);
        if (message.type === "hello") send({ type: "sync", rules, paused }, socket);
      }
    });
    socket.on("error", () => {});
  });
  return new Promise((resolve) => app.listen(join(folder, "browser.sock"), resolve));
}

function send(message, socket) {
  for (const client of socket ? [socket] : clients) client.write(JSON.stringify(message) + "\n");
}

async function closeApp() {
  for (const client of clients) client.destroy();
  clients = [];
  await new Promise((resolve) => app.close(resolve));
  app = null;
}

const messages = (type) => received.filter((m) => m.type === type);
const stored = (key) => worker.evaluate(async (key) => (await chrome.storage.local.get(key))[key], key);

before(async () => {
  // The host, built from this checkout.
  execFileSync(join(repo, "Scripts/swiftpm.sh"), ["build", "--product", "NetworkMonitorBrowserHost"], { cwd: repo, stdio: "ignore" });
  const bin = execFileSync(join(repo, "Scripts/swiftpm.sh"), ["build", "--show-bin-path"], { cwd: repo }).toString().trim().split("\n").at(-1);
  host = join(bin, "NetworkMonitorBrowserHost");
  assert.ok(existsSync(host), host);

  web = createHTTP((request, response) => {
    response.writeHead(200, { "content-type": request.url.endsWith(".html") ? "text/html" : "text/plain" });
    response.end(request.url === "/page.html" ? `<!doctype html><title>News</title><img src="http://${BLOCKED}:${port}/ad.png">` : "");
  });
  await new Promise((resolve) => web.listen(0, "127.0.0.1", resolve));
  port = web.address().port;

  // Short: a socket's path can't be longer than 104 bytes.
  folder = mkdtempSync(join(tmpdir(), "nmb-"));
  profile = mkdtempSync(join(tmpdir(), "nm-bridge-"));
  // Where Chromium looks for hosts with a profile of its own, as the app writes it for Chrome.
  mkdirSync(join(profile, "NativeMessagingHosts"));
  writeFileSync(join(profile, "NativeMessagingHosts/com.kevinabouhanna.networkmonitor.json"), JSON.stringify({
    name: "com.kevinabouhanna.networkmonitor", description: "NetworkMonitor", path: host, type: "stdio",
    allowed_origins: [`chrome-extension://${EXTENSION_ID}/`],
  }));
  await openApp({ allow: ["bank.example"], block: [BLOCKED], hide: [{ site: SITE, selector: ".promo", created: 1 }] });

  context = await chromium.launchPersistentContext(profile, {
    headless: true,
    channel: "chromium",
    env: { ...process.env, NM_BROWSER_BRIDGE_FOLDER: folder },
    args: [
      `--disable-extensions-except=${extension}`,
      `--load-extension=${extension}`,
      `--host-resolver-rules=MAP ${SITE} 127.0.0.1, MAP ${BLOCKED} 127.0.0.1, MAP easylist.to ~NOTFOUND`,
    ],
  });
  worker = context.serviceWorkers()[0] || await context.waitForEvent("serviceworker");
});

after(async () => {
  await context?.close();
  web?.close();
  if (app) await closeApp();
  for (const dir of [profile, folder]) if (dir) rmSync(dir, { recursive: true, force: true });
});

async function waitFor(check, timeout = 15_000) {
  const end = Date.now() + timeout;
  while (Date.now() < end) {
    if (await check()) return;
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  throw new Error("timed out");
}

/** Chrome's own rules, which the extension changes just after it saves what the app sent. */
async function waitForRule(matches) {
  await waitFor(async () => (await worker.evaluate(() => chrome.declarativeNetRequest.getDynamicRules())).some(matches));
}

test("the extension says hello through the host, and takes the app's rules", async () => {
  await waitFor(() => messages("hello").length > 0);
  const [hello] = messages("hello");
  assert.equal(hello.version, "0.2.0");
  assert.deepEqual(hello.local, { allow: [], block: [], hide: [] }, "the first time, its own rules");
  assert.ok(hello.browser?.id && hello.browser.path.includes(".app/"), "the host says which browser");

  await waitFor(async () => (await stored("linked")) === true);
  assert.deepEqual((await stored("rules")).block, [BLOCKED]);
  await waitForRule((r) => r.action.type === "block" && r.condition.requestDomains.includes(BLOCKED));
  assert.equal(await worker.evaluate(() => globalThis.nm.appState()), "open");
});

test("a change in the browser goes to the app, and what's blocked is reported", async () => {
  await worker.evaluate(() => globalThis.nm.setBlocking("example.org", false));
  await waitFor(() => messages("changes").length > 0);
  assert.deepEqual(messages("changes")[0].changes, [{ op: "add", kind: "allow", site: "example.org" }]);

  const page = await context.newPage();
  await page.goto(`http://${SITE}:${port}/page.html`);
  await waitFor(() => messages("blocked").length > 0);
  const [item] = messages("blocked")[0].items;
  assert.deepEqual({ host: item.host, page: item.page, list: item.list }, { host: BLOCKED, page: SITE, list: "own" });
  await page.close();
});

test("paused in the app, Chrome lets everything through, and the menu says so", async () => {
  send({ type: "sync", rules: await stored("rules"), paused: true });
  await waitFor(async () => (await stored("paused")) === true);
  await waitForRule((r) => r.priority === 200 && r.action.type === "allowAllRequests");

  const page = await context.newPage();
  await page.goto(`http://${SITE}:${port}/page.html`);
  const tabId = await worker.evaluate(async (url) => (await chrome.tabs.query({ url })).at(-1).id, page.url());
  const menu = await context.newPage();
  await menu.goto(`chrome-extension://${EXTENSION_ID}/popup/popup.html?tab=${tabId}`);
  await menu.waitForSelector("main:not([hidden])");
  assert.ok(await menu.isVisible("#paused"));
  assert.ok(await menu.isHidden("#blocking"));
  assert.ok(await menu.isDisabled("#switch"));
  assert.ok(await menu.isVisible("#openAds"));
  assert.match(await menu.textContent("#lists"), /Your rules are NetworkMonitor's\.$/);
  await menu.click("#openAds");
  await waitFor(() => messages("open").length > 0);
  assert.equal(messages("open")[0].what, "ads");
  await page.close();

  send({ type: "sync", rules: await stored("rules"), paused: false });
  await waitFor(async () => (await stored("paused")) === false);
});

test("while the app is closed, the host keeps the changes, and says hello again when it opens", async () => {
  await closeApp();
  await waitFor(async () => (await worker.evaluate(() => globalThis.nm.appState())) === "closed");
  const page = await context.newPage();
  await page.goto(`http://${SITE}:${port}/page.html`);
  const tabId = await worker.evaluate(async (url) => (await chrome.tabs.query({ url })).at(-1).id, page.url());
  const menu = await context.newPage();
  await menu.goto(`chrome-extension://${EXTENSION_ID}/popup/popup.html?tab=${tabId}`);
  await menu.waitForSelector("main:not([hidden])");
  assert.ok(await menu.isVisible("#closed"));
  assert.ok(await menu.isHidden("#openAds"));
  await menu.close();
  await page.close();

  await worker.evaluate(() => globalThis.nm.setBlocking("kept.example", false));
  const pending = join(folder, "browser-pending.jsonl");
  await waitFor(() => existsSync(pending) && readFileSync(pending, "utf8").includes("kept.example"));
  const line = JSON.parse(readFileSync(pending, "utf8").trim().split("\n").at(-1));
  assert.deepEqual(line.changes, [{ kind: "allow", op: "add", site: "kept.example" }]);
  assert.ok(line.browser?.id);

  const hellos = messages("hello").length;
  await openApp({ allow: ["kept.example"], block: [], hide: [] });
  await waitFor(() => messages("hello").length > hellos);
  assert.equal(messages("hello").at(-1).local, undefined, "said again without what it handed over");
  await waitFor(async () => (await worker.evaluate(() => globalThis.nm.appState())) === "open");
  assert.deepEqual((await stored("rules")).allow, ["kept.example"]);
});
