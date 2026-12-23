# Phase 9: The iPhone app

**Milestone:** Phase 9: The iPhone app · **Status:** Later

**Goal:** an iPhone shows how much mobile data its plan has used, by itself, and the Mac shows
the same number. Nothing to type in each day.

Kevin approved this plan on 24 Dec 2026. The research behind it is #958: what an iPhone app
can and can't see.

## The plan, in order

1. **A test on a real iPhone** (#1022). A bare test app (#1023) reads the phone's data
   counters, open, in the background and from a widget, for about 3 days on Kevin's phone. It
   goes on if the total stays within about 5% of what the phone's Settings say; if not, the
   iPhone app stops here and the Mac's limit stays as it is. Apple doesn't promise the counters
   will keep working, and could refuse the app because of them.
2. **The design** (#1024): the one main screen, the widgets and the warnings, for Kevin to
   choose from before the build.
3. **Version 1, your mobile data against your plan** (#1025): used, left and when it starts
   again, with widgets, and warnings at 80% and at the limit. In English and Chinese. It counts
   from the day it's installed, and can't stop data at the limit.
4. **The Mac shows the whole plan's use** (#1026), sent through the person's own iCloud, with
   this Mac's part of it and how old the number is.
5. **TestFlight, then the App Store** (#1027): Kevin tries it first, and is asked before it's
   submitted. Free, like the Mac app, unless he decides otherwise by then. The new name (#578)
   comes before the App Store.

## Later, one at a time

Ad and tracker blocking in Safari, then in other apps; after that, the speed test and network
details. An iPhone app can't show data per app or the connections map, or block one app.
