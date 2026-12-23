# Phase 4: Pictures, videos and docs

**Milestone:** Phase 4: Pictures, videos and docs · **Status:** Now

**Goal:** everything people see before installing (the website, the README, the docs) shows
the app as it is today, and the app links into its docs.

## The plans

- **The website, version 2** (#959), Now, Kevin's ask (22 Dec 2026): a short home page that
  tells a story, and a page each for Usage History, Connections, Ad blocking and Hotspot, in
  plain words, never more than three lines under a headline; a chat with
  Kevin (#964), which asks for a message and never a name (#980). The pictures are retaken
  after #956.
- **Short videos of features on their docs pages** (#539), Later: Pause, the Connections map,
  a firewall rule and Enhanced ad blocking's switch, 10–20 seconds each. They take real work,
  so Kevin says when.
- **The launch video, remade** (#458), Later: the website's animated video (`brag.mp4`) and
  its poster, still from before the redesign.
- **A roadmap for users in the README and on the website** (#755), Later, Kevin's ask: a few
  high-level lines of what's coming (Now, Next, Later, no dates), in a section of its own, in
  step with GitHub (the hand-written one left the site with #980), written from the plan by a
  script and published only in a pull request Kevin approves. The script is product-kit's (in
  its Inbox as a gap, 27 Nov 2026); NetworkMonitor is its first user.

The videos come after the new name and logo (#582, phase 6): made before, they'd be made
twice (#644).

Done: **every picture shows the current app** (#499, closed 13 Nov 2026). The pictures are
retaken automatically, in a VM, whenever the window they show changes (#561); the last false
alarms and gaps in `site-check` (#526, done 13 Dec 2026: the menu bar and the popover read on
macOS 27, and spoken speeds are masked) were tooling, a step of #606.

Done: **each ⓘ links to its page in the docs** (#230, 13 Dec 2026): its explanation ends with
**Learn more**, opening the docs page and heading for that setting in the app's language,
with a test that fails when a heading moves.
