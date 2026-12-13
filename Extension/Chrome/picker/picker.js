// Block Ad Manually (#296): for an ad the lists miss. The page dims and what's under the pointer
// is outlined; a click picks it, Wider and Narrower move the outline out and in, and Hide It saves
// a rule for this site (`site##selector`) that hides it on every visit. Started from the toolbar
// menu, or from the right-click menu on the ad itself, which `content.js` remembers. Injected in
// the page's top frame by the extension, in its own world: the page can't call it.
(() => {
  if (globalThis.nmPicker) return;
  const t = (key, ...subs) => chrome.i18n.getMessage(key, subs.map(String));
  const host = location.hostname;
  const site = host.startsWith("www.") && host.split(".").length > 2 ? host.slice(4) : host;

  // MARK: Selectors.

  // A class or id a site wrote, not one its build tools made up (`css-1x2y3z`, `a8f3k2`), which
  // would change with the next deploy.
  const stable = (name) => /^[A-Za-z_][\w-]{0,40}$/.test(name) && !/\d{3,}/.test(name)
    && !/^(css|sc|jsx|emotion|svelte)-/.test(name) && !/[a-z][A-Z].*[a-z][A-Z].*\d/.test(name);
  const quote = (value) => `"${value.replace(/["\\]/g, "\\$&")}"`;

  /** What names `element` alone, without its place: its id, its classes, or what it shows. */
  function own(element) {
    const tag = element.localName;
    if (element.id && stable(element.id)) return `${tag}#${element.id}`;
    const classes = [...element.classList].filter(stable).slice(0, 2);
    if (classes.length) return `${tag}.${classes.join(".")}`;
    for (const attribute of ["src", "data-ad-slot", "data-ad", "aria-label", "title", "alt", "href"]) {
      const value = element.getAttribute(attribute);
      if (value && value.length < 160 && !value.startsWith("data:")) return `${tag}[${attribute}=${quote(value)}]`;
    }
    return null;
  }

  /** Its place among its parent's children of the same kind. */
  function place(element) {
    let n = 1;
    for (let e = element.previousElementSibling; e; e = e.previousElementSibling) if (e.localName === element.localName) n++;
    return `${element.localName}:nth-of-type(${n})`;
  }

  const count = (selector) => { try { return document.querySelectorAll(selector).length; } catch { return 0; } };

  /**
   * A selector for `element` that a site's next visit will still match: its own name if it has
   * one, with its parents' while it names more than a few things or nothing of its own.
   */
  function selectorFor(element) {
    let path = own(element) ?? place(element);
    let named = own(element) !== null;
    let node = element;
    for (let depth = 0; depth < 4 && (!named || count(path) > 3); depth++) {
      node = node.parentElement;
      if (!node || node === document.body || node === document.documentElement) break;
      const name = own(node);
      path = `${name ?? place(node)} > ${path}`;
      if (name) named = true;
    }
    return path;
  }

  /** Where its picture or frame comes from, when that's another site: blocked too, if chosen. */
  function sourceHost(element) {
    for (const e of [element, ...element.querySelectorAll("img, iframe, video, source, embed, object")]) {
      const url = e.currentSrc || e.src || e.data;
      if (!url) continue;
      let other;
      try { other = new URL(url, location.href).hostname; } catch { continue; }
      if (other && other !== host && !other.endsWith("." + site) && !site.endsWith("." + other)) return other;
    }
    return null;
  }

  function kind(element) {
    const names = { img: "kindPicture", picture: "kindPicture", iframe: "kindFrame", video: "kindVideo", a: "kindLink" };
    return t(names[element.localName] || "kindBox");
  }

  // MARK: What's on the screen, in a shadow root of its own so the page's styles can't reach it.

  const frame = document.createElement("nm-block-ad");
  frame.style.cssText = "all: initial; position: fixed; inset: 0; z-index: 2147483647; pointer-events: none;";
  const root = frame.attachShadow({ mode: "open" });
  root.innerHTML = `<style>
    :host { color-scheme: light dark; --text: #1d1d1f; --secondary: #3a3a3c; --ground: #ffffff; --line: rgba(0,0,0,0.15);
      --code: #f5f5f7; --accent: #0a66d8; --off: #d1d1d6; }
    @media (prefers-color-scheme: dark) { :host { --text: #f5f5f7; --secondary: #c7c7cc; --ground: #1e1e1e;
      --line: rgba(255,255,255,0.18); --code: #2c2c2e; --accent: #3b8cf0; --off: #48484a; } }
    * { box-sizing: border-box; font: 12px/16px -apple-system, BlinkMacSystemFont, system-ui, sans-serif; }
    .dim { position: fixed; inset: 0; background: rgba(0,0,0,0.28); }
    .box { position: fixed; border: 2px solid var(--accent); background: rgba(10,102,216,0.10);
      box-shadow: 0 0 0 100vmax rgba(0,0,0,0.28); border-radius: 2px; }
    .also { position: fixed; border: 1px dashed var(--accent); }
    [role=dialog] { position: fixed; right: 20px; bottom: 20px; width: 340px; pointer-events: auto; color: var(--text);
      background: var(--ground); border-radius: 10px; border: 1px solid var(--line); box-shadow: 0 10px 30px rgba(0,0,0,0.22);
      padding: 14px 16px; display: flex; flex-direction: column; gap: 12px; }
    .head { display: flex; align-items: center; gap: 8px; }
    .title { flex-grow: 1; font-size: 13px; font-weight: 600; }
    .text { color: var(--secondary); }
    .row { display: flex; gap: 8px; }
    button { font: inherit; color: var(--text); cursor: pointer; }
    button:focus-visible, input:focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
    .close { width: 24px; height: 24px; border: 0; border-radius: 12px; background: var(--code); display: flex;
      align-items: center; justify-content: center; padding: 0; }
    .plain { flex: 1; height: 30px; border-radius: 6px; border: 1px solid var(--line); background: var(--ground); }
    .plain:disabled { opacity: 0.4; cursor: default; }
    .end { display: flex; justify-content: flex-end; gap: 8px; }
    .end button { flex: none; padding: 0 14px; }
    .primary { height: 30px; padding: 0 14px; border-radius: 6px; border: 0; background: var(--accent); color: #ffffff; font-weight: 600; }
    label { display: flex; align-items: center; gap: 10px; }
    label.check { align-items: flex-start; gap: 8px; }
    label.check input { margin: 2px 0 0; }
    label > span { flex-grow: 1; }
    strong { font-weight: 600; }
    [role=switch] { flex: none; width: 32px; height: 19px; border: 0; padding: 0; border-radius: 10px; background: var(--off); position: relative; }
    [role=switch][aria-checked=true] { background: var(--accent); }
    [role=switch] span { position: absolute; top: 2px; left: 2px; width: 15px; height: 15px; border-radius: 8px; background: #fff;
      box-shadow: 0 1px 2px rgba(0,0,0,0.3); transition: left 0.15s; }
    [role=switch][aria-checked=true] span { left: 15px; }
    code { font: 11px/15px ui-monospace, Menlo, monospace; color: var(--secondary); background: var(--code); border-radius: 6px;
      padding: 6px 8px; overflow-wrap: anywhere; }
    [role=status] { position: fixed; right: 20px; bottom: 20px; display: flex; align-items: center; gap: 10px; padding: 10px 12px;
      background: #1d1d1f; color: #ffffff; border-radius: 8px; pointer-events: auto; box-shadow: 0 6px 18px rgba(0,0,0,0.2); }
    [role=status] button { height: 26px; padding: 0 12px; border-radius: 6px; border: 0; background: #3a3a3c; color: #fff; font-weight: 600; }
    [hidden] { display: none !important; }
  </style>
  <div class="dim"></div><div class="box" hidden></div><div class="others"></div>
  <div role="dialog" aria-labelledby="title">
    <div class="head">
      <svg width="18" height="18" viewBox="0 0 20 20" aria-hidden="true"><rect width="20" height="20" rx="5" fill="#1d1d1f"/><path d="M7 5v9m0 0-3-3m3 3 3-3" stroke="#30d158" stroke-width="1.8" fill="none" stroke-linecap="round" stroke-linejoin="round"/><path d="M13 15V6m0 0-3 3m3-3 3 3" stroke="#ffffff" stroke-width="1.8" fill="none" stroke-linecap="round" stroke-linejoin="round"/></svg>
      <div class="title" id="title"></div>
      <button class="close" id="close"><svg width="10" height="10" viewBox="0 0 10 10" stroke="currentColor" stroke-width="1.5" aria-hidden="true"><path d="M2 2l6 6M8 2 2 8"/></svg></button>
    </div>
    <div class="text" id="text" aria-live="polite"></div>
    <div id="chosen" hidden>
      <div class="row"><button class="plain" id="narrower"></button><button class="plain" id="wider"></button></div>
    </div>
    <label id="previewRow" hidden><span id="previewLabel"></span><button role="switch" id="preview" aria-checked="false"><span></span></button></label>
    <label class="check" id="alsoRow" hidden><input type="checkbox" id="also" checked><span id="alsoText"></span></label>
    <code id="rule" hidden></code>
    <div class="end"><button class="plain" id="cancel"></button><button class="primary" id="hide" hidden></button></div>
  </div>
  <div role="status" hidden><span id="done"></span><button id="undo"></button></div>`;
  const $ = (id) => root.getElementById(id);
  const box = root.querySelector(".box"), dim = root.querySelector(".dim"), others = root.querySelector(".others");
  const dialog = root.querySelector("[role=dialog]"), toast = root.querySelector("[role=status]");
  $("title").textContent = t("blockAdManually");
  $("close").setAttribute("aria-label", t("cancel"));
  $("narrower").textContent = t("narrower");
  $("wider").textContent = t("wider");
  $("previewLabel").textContent = t("previewHidden");
  $("preview").setAttribute("aria-label", t("previewHidden"));
  $("cancel").textContent = t("cancel");
  $("hide").textContent = t("hideIt");
  $("undo").textContent = t("undo");
  $("text").textContent = t("pickerPrompt");
  document.documentElement.append(frame);

  // MARK: Picking.

  let hovered = null, chosen = null, selector = null;
  let trail = [];                  // from what was clicked out to `chosen`, for Narrower
  let previewed = [];              // [element, display, priority] while Preview is on

  const ours = (event) => event.composedPath().includes(frame);

  function outline(element, target = box) {
    if (!element) { target.hidden = true; dim.hidden = false; return; }
    const r = element.getBoundingClientRect();
    Object.assign(target.style, { left: `${r.left}px`, top: `${r.top}px`, width: `${r.width}px`, height: `${r.height}px` });
    target.hidden = false;
    if (target === box) dim.hidden = true;
  }

  function drawOthers() {
    others.replaceChildren();
    if (!chosen || $("preview").getAttribute("aria-checked") === "true") return;
    let matches = [];
    try { matches = [...document.querySelectorAll(selector)].filter((e) => e !== chosen).slice(0, 50); } catch {}
    for (const element of matches) {
      const d = document.createElement("div");
      d.className = "also";
      others.append(d);
      outline(element, d);
    }
  }

  function redraw() {
    if (previewed.length) { box.hidden = true; dim.hidden = false; return; }
    outline(chosen || hovered);
    drawOthers();
  }

  function choose(element, keepTrail = false) {
    setPreview(false);
    if (!keepTrail) trail = [element];
    chosen = element;
    selector = selectorFor(element);
    const n = count(selector);
    $("text").textContent = t("pickerChosen", kind(element), n);
    $("rule").textContent = `${site}##${selector}`;
    const from = sourceHost(element);
    $("alsoRow").hidden = !from;
    if (from) {
      const [before, after] = t("alsoBlock", "@@HOST@@").split("@@HOST@@");
      const strong = document.createElement("strong");
      strong.textContent = from;
      $("alsoText").replaceChildren(before, strong, after ?? "");
      $("also").dataset.host = from;
    }
    for (const id of ["chosen", "previewRow", "rule", "hide"]) $(id).hidden = false;
    $("narrower").disabled = trail.length < 2 && !largestChild(element);
    $("wider").disabled = !wider(element);
    redraw();
  }

  const wider = (element) => {
    const parent = element.parentElement;
    return parent && parent !== document.body && parent !== document.documentElement ? parent : null;
  };
  const largestChild = (element) => {
    let best = null, area = 0;
    for (const child of element.children) {
      const r = child.getBoundingClientRect();
      if (r.width * r.height > area) { best = child; area = r.width * r.height; }
    }
    return area > 0 ? best : null;
  };

  function setPreview(on) {
    for (const [element, display, priority] of previewed) element.style.setProperty("display", display, priority);
    previewed = [];
    $("preview").setAttribute("aria-checked", String(on));
    if (on && selector) {
      for (const element of document.querySelectorAll(selector)) {
        previewed.push([element, element.style.getPropertyValue("display"), element.style.getPropertyPriority("display")]);
        element.style.setProperty("display", "none", "important");
      }
    }
    redraw();
  }

  function onMove(event) {
    if (ours(event) || chosen) return;
    const element = document.elementFromPoint(event.clientX, event.clientY);
    if (element && element !== hovered && element !== document.documentElement && element !== document.body) {
      hovered = element;
      redraw();
    }
  }

  function onClick(event) {
    if (ours(event)) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    if (event.type !== "click") return;
    const element = document.elementFromPoint(event.clientX, event.clientY);
    if (element && element !== document.documentElement && element !== document.body) {
      choose(element);
      $("hide").focus();
    }
  }

  function onKey(event) {
    if (event.key === "Escape") { event.preventDefault(); event.stopImmediatePropagation(); close(); }
  }

  const blockers = ["mousedown", "mouseup", "pointerdown", "pointerup", "click", "auxclick", "dblclick"];
  function listen(on) {
    const method = on ? "addEventListener" : "removeEventListener";
    window[method]("mousemove", onMove, true);
    for (const type of blockers) window[method](type, onClick, true);
    window[method]("keydown", onKey, true);
    window[method]("scroll", redraw, true);
    window[method]("resize", redraw, true);
  }

  function close() {
    setPreview(false);
    listen(false);
    frame.remove();
    delete globalThis.nmPicker;
  }

  $("close").onclick = $("cancel").onclick = close;
  $("wider").onclick = () => {
    const parent = chosen && wider(chosen);
    if (parent) { trail.push(parent); choose(parent, true); }
  };
  $("narrower").onclick = () => {
    if (!chosen) return;
    if (trail.length > 1) { trail.pop(); choose(trail[trail.length - 1], true); return; }
    const child = largestChild(chosen);
    if (child) { trail = [child]; choose(child, true); }
  };
  $("preview").onclick = () => setPreview($("preview").getAttribute("aria-checked") !== "true");
  $("hide").onclick = async () => {
    const blockHost = !$("alsoRow").hidden && $("also").checked ? $("also").dataset.host : null;
    const saved = selector;
    setPreview(false);
    listen(false);
    dialog.hidden = true;
    dim.hidden = box.hidden = true;
    others.replaceChildren();
    const rule = await chrome.runtime.sendMessage({ type: "addOwnRule", host, selector: saved, blockHost });
    $("done").textContent = t("hiddenOn", site);
    toast.hidden = false;
    $("undo").focus();
    const timer = setTimeout(close, 8000);
    $("undo").onclick = async () => {
      clearTimeout(timer);
      await chrome.runtime.sendMessage({ type: "removeOwnRule", id: rule.id });
      close();
    };
  };

  globalThis.nmPicker = { close };
  listen(true);
  // From the right-click menu: what was right-clicked is picked already.
  const target = globalThis.nmContextTarget;
  delete globalThis.nmContextTarget;
  if (target?.isConnected && target !== document.body && target !== document.documentElement) {
    choose(target.nodeType === Node.ELEMENT_NODE ? target : target.parentElement);
    $("hide").focus();
  } else {
    $("cancel").focus();
  }
})();
