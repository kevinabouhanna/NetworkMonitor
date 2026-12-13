// The site a page belongs to, for the toolbar menu's switch (#295): its address's name without a
// leading `www.`, so turning blocking off on www.example.com covers example.com and every name
// under it, as a rule for a site does in the app (#253).

export function siteOf(hostname) {
  hostname = hostname.toLowerCase().replace(/\.$/, "");
  return hostname.startsWith("www.") && hostname.split(".").length > 2 ? hostname.slice(4) : hostname;
}

/** Whether the extension can act on a page at `url`: Chrome keeps its own pages and its store. */
export function canRunOn(url) {
  let parsed;
  try { parsed = new URL(url); } catch { return false; }
  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") return false;
  return !["chromewebstore.google.com", "chrome.google.com"].includes(parsed.hostname);
}
