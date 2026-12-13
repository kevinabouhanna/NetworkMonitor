# Phase 6: First run, name and logo

**Milestone:** Phase 6: First run, name and logo · **Status:** Later

**Goal:** a first-time user understands every permission the app asks for, and the app has a
name people remember and can search for, a logo that stands out, and a website at its own
address.

## The plans

- **Improve onboarding**: NetworkMonitor touches about ten permissions or approvals, and a
  feature switched on without its permission often shows nothing. Kevin approved the proposal
  on 1 Dec 2026 (#522, closed; the walk-through and mockups are on his private page linked
  there), and it's built now, in four parts:
  1. a notice in every feature that's on but can't work, with the button that fixes it (#868, done: 1.35.1 beta 8);
  2. say what happened on Don't Allow, and stop waiting forever for System Settings (#869, done: 1.35.1 beta 9);
  3. a welcome checklist with every permission, and Finish setting up in Settings (#870, done: 1.35.1 beta 10);
  4. permission fixes: the login item from Applications, Local Network, one name, and
     uninstall removing the DNS proxy (#871, done: 1.35.1 beta 11).
- **Branding** (#582), Now since the Chrome extension's last step waits on Kevin's developer
  account (13 Dec 2026), in order:
  1. a first check of what AI assistants say about the app today (#583);
  2. a distinctive name (#578), since "NetworkMonitor" is too generic to search for;
  3. a stronger logo, with the name (#579);
  4. a website at the app's own address (#580);
  5. a second check of search and AI answers, a few weeks after the launch (#581).

The name comes before the launch (phase 7): launching under the old name would waste the posts.

- **A plain icon in the menu bar** (#904, done: 1.35.1 beta 18), asked for by Hielkez: one
  still icon in the menu bar instead of the speeds, for someone who opens the app only to see
  which app uses their data; the popover opens from it as before. Kevin chose the design on
  12 Dec 2026: **Settings › Menu bar: Speeds | Icon**, the app icon's two arrows in one color,
  the speed test's colors and Block Everything's red kept, the speeds as its tooltip and for
  VoiceOver. Trying it, Kevin took the speed colors for unused with the icon: they still color
  Live, so a line under them now says where they show (beta 19). When the logo changes
  (#579), the icon follows its mark.
