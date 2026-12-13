# Phase 3: The Chrome extension

**Milestone:** Phase 3: The Chrome extension · **Status:** Later

**Goal:** in Chrome (and Edge, Brave, Arc, Vivaldi), NetworkMonitor's own extension removes
what no app can reach from outside the page: in-page ads, pop-ups, the empty boxes ads leave,
and YouTube's ads. Kevin wants this to be NetworkMonitor, not uBlock Origin (#257).

## The plan

**Published on the Chrome Web Store** (#299), once Kevin has a developer account (a one-time
fee): it waits on him, in Later. Everything else is ready: the listing in both languages, the
privacy answers, the pictures, and the zip (`Extension/store/`, `make extension-zip`;
`docs/development.md#publishing-the-extension`).

Done, on 13 Dec 2026: **a NetworkMonitor extension for Chrome** (#257), in `Extension/Chrome`,
loaded by hand until the store listing, as the design Kevin approved shows. Its tests run it in
real Chromium (`make extension-test`):

- **Blocking and hiding from EasyList and EasyPrivacy** (#295): the lists are downloaded weekly
  as data, 29,000 of their rules go to Chrome's own engine, pages are told only the hiding rules
  that can match them, and the toolbar menu's switch turns it off for a site.
- **Block Ad Manually** (#296): from the toolbar menu or the right-click menu, with Wider and
  Narrower, a preview, blocking where the ad's picture comes from, Undo, and This site's rules
  to take one away.
- **YouTube's ads** (#297): the ad slots the app's Enhanced ad blocking renames (#741) are taken
  out of the player's data inside the page, except where the site switch is off.
- **One set of rules with the app** (#298): through a native messaging host in the app's
  bundle, Always Allow and Block for every app, and what Block Ad Manually hid, are the same in
  the app and every browser with the extension; the app's pause pauses it; what it blocks is in
  the Ads window's Log; Settings › Ads and Trackers lists each browser; Enhanced ad blocking
  leaves those browsers to it.
