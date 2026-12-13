// In every page and frame, from the moment it starts loading (#295): asks for the page's own
// hiding rules, then tells the extension each class and id the page has, as they appear, so it's
// sent only the rules that can match. It never reads the page's text, and sends nothing outside
// the browser.
(() => {
  if (location.protocol !== "http:" && location.protocol !== "https:") return;
  const host = location.hostname;
  // Once the extension is updated or reloaded, an open page's script can't reach it: it stops.
  const send = (message) => {
    try { chrome.runtime.sendMessage(message).catch(() => {}); } catch { observer?.disconnect(); }
  };
  let observer;
  send({ type: "pageStart", host });

  const sent = new Set();
  let waiting = [];
  let timer = 0;
  const flush = () => {
    timer = 0;
    if (waiting.length) send({ type: "pageKeys", host, keys: waiting });
    waiting = [];
  };
  const note = (key) => {
    if (sent.has(key)) return;
    sent.add(key);
    waiting.push(key);
    if (!timer) timer = setTimeout(flush, 30);
  };
  const look = (element) => {
    if (element.id) note("#" + element.id);
    for (const name of element.classList || []) note("." + name);
  };
  const lookUnder = (node) => {
    if (node.nodeType !== Node.ELEMENT_NODE) return;
    look(node);
    for (const element of node.querySelectorAll("[id],[class]")) look(element);
  };

  observer = new MutationObserver((changes) => {
    for (const change of changes) {
      if (change.type === "attributes") look(change.target);
      else for (const node of change.addedNodes) lookUnder(node);
    }
  });
  observer.observe(document, { childList: true, subtree: true, attributes: true, attributeFilter: ["id", "class"] });

  // What was right-clicked, for Block Ad Manually from the right-click menu (#296): its picker
  // runs in this script's world, and starts with it.
  document.addEventListener("contextmenu", (event) => { globalThis.nmLastContextTarget = event.target; }, true);
  if (document.documentElement) lookUnder(document.documentElement);
})();
