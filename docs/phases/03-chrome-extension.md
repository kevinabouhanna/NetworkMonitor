# Phase 3: The Chrome extension

**Milestone:** Phase 3: The Chrome extension · **Status:** Now

**Goal:** in Chrome (and Edge, Brave, Arc, Vivaldi), NetworkMonitor's own extension removes
what no app can reach from outside the page: in-page ads, pop-ups, the empty boxes ads leave,
and YouTube's ads. Kevin wants this to be NetworkMonitor, not uBlock Origin (#257).

## The plan

**A NetworkMonitor extension for Chrome** (#257), in steps, the rest of them:

1. one set of rules with the app, so the Ads window shows both (#298);
2. published on the Chrome Web Store, with Kevin's developer account (#299).

Done, on 13 Dec 2026, in `Extension/Chrome`, loaded by hand until the store listing (#299), as
the design Kevin approved shows. Its tests run it in real Chromium (`make extension-test`):

- **Blocking and hiding from EasyList and EasyPrivacy** (#295): the lists are downloaded weekly
  as data, 29,000 of their rules go to Chrome's own engine, pages are told only the hiding rules
  that can match them, and the toolbar menu's switch turns it off for a site.
- **Block Ad Manually** (#296): from the toolbar menu or the right-click menu, with Wider and
  Narrower, a preview, blocking where the ad's picture comes from, Undo, and This site's rules
  to take one away. The app gets them with #298.
- **YouTube's ads** (#297): the ad slots the app's Enhanced ad blocking renames (#741) are taken
  out of the player's data inside the page, except where the site switch is off.
