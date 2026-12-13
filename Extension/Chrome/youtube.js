// YouTube's ads (#297). Its player is told what to play by the page, or by a reply it asks for
// as you go from video to video: the video, and beside it the ads before, during and after it,
// each under a name of its own. They come from YouTube's own servers, so no address tells them
// apart and the lists have no rule for them. This takes those names out of the data, wherever
// the player reads it, so it finds no ads; everything else stays as YouTube sent it. The app's
// Enhanced ad blocking does the same outside the browser (Sources/PageRewriter/AdSlots.swift,
// #741). It runs in the page's own world, from the moment the page starts loading, on YouTube
// only, and only while blocking is on there (background.js registers it).
(() => {
  const NAMES = ["adPlacements", "adSlots", "playerAds"];
  // Where the player's data keeps them: at its top, or under these, in a reply that may be a
  // short list of parts (`/youtubei/v1/get_watch`).
  const UNDER = ["playerResponse", "response", "playerConfig"];

  function prune(value, depth = 0) {
    if (!value || typeof value !== "object" || depth > 3) return value;
    if (Array.isArray(value)) {
      if (value.length <= 8) for (const part of value) prune(part, depth + 1);
      return value;
    }
    for (const name of NAMES) if (Object.prototype.hasOwnProperty.call(value, name)) delete value[name];
    for (const key of UNDER) if (value[key] && typeof value[key] === "object") prune(value[key], depth + 1);
    return value;
  }

  // Wrapped, not replaced: what a page reads of them (their text, their name) stays the browser's.
  const wrap = (owner, name, after) => {
    const original = owner[name];
    if (typeof original !== "function") return;
    owner[name] = new Proxy(original, {
      apply(target, self, args) { return after(Reflect.apply(target, self, args)); },
    });
  };

  wrap(JSON, "parse", prune);
  wrap(Response.prototype, "json", (promise) => promise.then(prune));

  // A reply read as JSON by the browser itself.
  const response = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, "response");
  if (response?.get) {
    Object.defineProperty(XMLHttpRequest.prototype, "response", {
      ...response,
      get: new Proxy(response.get, {
        apply(target, self, args) {
          const value = Reflect.apply(target, self, args);
          return self.responseType === "json" ? prune(value) : value;
        },
      }),
    });
  }

  // The first video's, written into the page as it loads.
  let initial;
  try {
    Object.defineProperty(window, "ytInitialPlayerResponse", {
      configurable: true,
      get: () => initial,
      set: (value) => { initial = prune(value); },
    });
  } catch {}
})();
