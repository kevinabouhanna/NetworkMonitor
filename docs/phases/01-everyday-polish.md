# Phase 1: Everyday polish

**Milestone:** Phase 1: Everyday polish · **Status:** Later

**Goal:** what people touch every day feels finished: the popover never jumps, the main
window's three lists behave the same, and the VoiceOver and keyboard work of 1.29 is checked.

## The plans

Done on 2 Jan 2027, in the next release: **said when macOS keeps refusing connections while the filter
says it runs** (#1106), left from
#1097: the app tested every two minutes for ever and said nothing. It's said after about six minutes.
The app still never switches the filter off for this by itself, not even as an option: it can't tell a
stuck filter from a router that's down.

Done on 2 Jan 2027, in the next release: **the app checks that the filter really stopped and started**
(#1097), and leaves it off, and says so, if it can't. The second half of #1096. In a VM, a frozen filter
cut the network off as it did there, and the app had it back after 21 s. Why it went quiet in the first
place still isn't known; the log now says where the silence starts.

Done on 1 Jan 2027: **a quiet filter never costs the Mac its network** (#1096). The app had switched
the filter off and straight on again, and macOS cut a home server off for 82 minutes.

- The app no longer switches a quiet filter by itself, and says it isn't responding (#1098).
- **1.42.1** is out for everyone (#1099): this fix alone on 1.42.0, as `main` has the home server's
  work, which isn't ready for everyone.

Later: **on macOS 13 and 14, a settings row answers a click anywhere on it**, not only on its
words (#1035), found while fixing #1031.

Later, after the data limit (#1012), from Kevin's choice in the iPhone research (#958):

- **At the data limit, only the apps you allow** (#1013): the step after it, once the limit has
  been used for a while. Its design comes first.

Done on 27 Dec 2026, on `main` for the next release:

- **macOS no longer slows the app down while its windows aren't in use** (#1093), found beside Home
  Control's: on a busy Mac the menu bar's speed, a data limit's pause and the alerts could come late.

Done on 24 Dec 2026, in 1.42.0, for everyone, which takes in 1.41.1's points (Kevin: one dense release
instead of several small ones):

- **Turn off the features you don't use** (#1045), Kevin on 24 Dec 2026: "maybe some users don't want ad
  blocking because they already have an ad blocking application … I don't want to feel really
  intrusive." One switch each for Usage History, Connections, Ads and Trackers and Network, in
  Settings › General; off stops the work behind it and keeps what it saved, and the feature stays in
  the sidebar in gray. Setup asks the same question first, in three steps instead of four, then only
  for the permissions those picks can use. Built as Kevin picked in the mockup.
- **The feature switches and the content filter agree everywhere** (#1057), from the review of the
  whole release before its beta: ad blocking is offered only while it's switched on, encrypted lookups
  work by themselves, and nothing asks macOS for a filter that nothing needs.

Done on 24 Dec 2026, in 1.41.1 beta 3:

- **After the first five minutes** (#1041): Data used is one larger line with its icon beside it
  (#1049), well-known sites go by their own names and Usage History has no false "No history yet"
  (#1047). Its first opening, timed on a real Mac, takes 0.2 s. Setup's third step went to #1045.

Done on 24 Dec 2026, in 1.41.1 beta 2:

- **A new user's first five minutes** (#1038): setup fits the screen and asks before it adds a login
  item, the shield has its tick only while ads are blocked, and opening the app again opens it.

Done on 24 Dec 2026, in 1.41.1 beta 1:

- **A settings row answers a click anywhere on it** (#1031): "the setting here seems buggy, I was
  clicking it at first in live, I clicked several times it didn't work".

Done on 24 Dec 2026: **1.41.0 for everyone, and the website** (#1020); its pictures were retaken with
1.42.0.

Done on 23 Dec 2026, in 1.41.0 beta 12:

- **Save data on a network: one plain switch, and a data limit** (#1012): "just like a simple one
  that Windows has". **Save data on this network** in place of *This is a hotspot* and *Stop
  apps updating on hotspots*; and for each network an amount a month with its restart day, what's
  used and left on the Network page and the popover's Network button, and a notification at 80%
  and at the limit. It counts this Mac only: Kevin didn't want to type in what his phone used,
  and an iPhone app that could say it is for later ("we can see what we can do").
- **The limit takes amounts under 1 GB, and the Network page's total stays current** (#1018),
  found trying it in a VM: each key was applied as it was typed, so 0.5 became 0.1.
- **The menu bar's names answer a click with the tour off** (#1008): "if I click the chips on
  the top (live speed, data used, ad blocking), I cannot click them. I can click them only in
  the preview."

Done on 23 Dec 2026, in 1.41.0 beta 11, from Kevin's review of beta 9:

- **Data used gets a color, and the preview shows the colors picked** (#1009): "I should be
  able to change the color of data too, just like live speed … The menu bar item in the
  preview should also reflect the selected color."

Done on 23 Dec 2026, in 1.41.0 beta 10:

- **A map that shows both directions** (#979), Kevin on 22 Dec 2026: "current map looks boring,
  and it doesn't show both input and output connections", and his pick on 23 Dec: "build two
  arcs per country". A solid arc for what came down and a dashed one for what went up, wider for
  more, dots moving to the countries answering now (none with Reduce Motion), and the countries
  listed under it with both figures. Blocked keeps its shades. The website's copy is #988.
- **One list in Connections instead of three** (#978), Kevin on 22 Dec 2026: "combine
  Companies Apps Countries in connections … lets make it simpler." One list by company, each
  naming its apps and countries, in the window and the popover; *Group by* is gone, and Filter
  or search shows all of one app or country.

Done on 23 Dec 2026, in 1.41.0 beta 9:

- **The names above the preview answer a click on every step of the tour** (#1003),
  Kevin on 23 Dec 2026, on 1.41.0 beta 8: "when I click on the chips … they are not opening.
  They're opening only when I click from the preview". From the tour's second step the dimmed
  page took every click outside what it pointed at; the names' row now stays bright and
  clickable.
- **A shorter popover** (#1004), Kevin on 23 Dec 2026: "it has too much height now,
  especially when I have the banner." The top card is two lines (56 points, not 84), and a
  line under the buttons takes its room from a long list.

Done on 23 Dec 2026, in 1.41.0 beta 7:

- **Pick what's on top of the popover, and drag its buttons into order** (#994), Kevin on
  23 Dec 2026: "if I drag Data on top, I have an expanded view of Data with more information",
  and on the design: "I still want the feature to be able to drag … if I hover over the item in
  the preview, the cursor becomes a grab … do it in an accessible way." Any view on top, shown
  big; the buttons dragged into order in Settings' preview, with Show on Top, Move Left and
  Move Right for the keyboard and VoiceOver. The menu bar's order stays macOS's (⌘-drag).
- **Appearance's names work on a real click, and it's the preview** (#992), Kevin on 23
  Dec 2026, on 1.41.0 beta 4: "I should also be able to click the chips, not only on the image
  … let's not call it image." During the tour the dimmed page took every click, the names it
  pointed at included; the app and the docs called the preview "the picture".

Done on 23 Dec 2026, in 1.41.0 beta 6:

- **Only download, or only upload, and who started it** (#955), Kevin on 22 Dec 2026: "by
  default show download and upload, the user can filter between both … I need to see what
  requests came out from my end and what requests came in." Built from his picks: the total is
  the switch in Usage History and Connections, map and chart included; *Started by* shows
  Anyone, This Mac or Others, told from the ports each app listens on, without the filter; a
  device new to the Mac gets a line and one notification. Devices go by their address: asking
  for their names needs macOS's Local Network permission.

Done on 23 Dec 2026, in 1.41.0 beta 4:

- **Settings you can find your way in** (#974), Kevin on 23 Dec 2026, reviewing 1.41.0
  beta 3: "I found it difficult to find the settings … I forgot that I have to click on the
  menu bar itself in the preview to open the settings." Built from his picks in the design
  artifact: every part of Appearance named above the picture, its settings in the picture on
  a wide window, a six-step tour (once, then Take the Tour), setup's Make it yours step with a
  live picture, and the popover's Ad blocking as one big green switch.
- **The popover's Ad blocking holds still, and its pauses are badges** (#991), Kevin on
  23 Dec 2026, reviewing 1.41.0 beta 4: "when I turn it on and off … the button goes up and
  down." Every part keeps its place, on, paused or off; the three pauses are badges, the one
  in use lit.

Done on 22 Dec 2026, in 1.41.0 beta 1:

- **A menu bar you can always read, and no order to set** (#956), Kevin on 22 Dec 2026,
  on 1.40.0: "The text in the menu bar is not visible … the default colors should be
  accessible", and "forget about the priority and the reordering … The priority then would be
  only for the app icon and the dock." Built: the menu bar's parts are drawn in its own colour,
  as macOS's icons, with picked colours still a choice; the order is gone; Connections left the
  menu bar; Ad blocking is a shield showing its state; the Dock icon shows one thing: Live
  speed, Data used, Ad blocking, Network or the app's icon.

Done on 21 Dec 2026, in 1.40.0 beta 3:

- **The 1.40.0 beta's release, its tests on GitHub** (#950): beta 2 stopped in its tests on
  GitHub's runner, and nothing was published. The picture's popover and its panel followed
  each other both ways, each setting the other while the first was still being set. Fixed:
  the panel follows the popover only, and the release's tests have a 45-minute limit.
- **Settings › Appearance that does what it shows** (#946), Kevin on 21 Dec 2026, trying
  1.40.0 beta 1 (shipped in beta 3): "When I click on the General tab, nothing happens. Also, the priority row
  doesn't seem to be user-friendly… In the preview, nothing is happening. Design should follow
  function." Built: the page switch is in the toolbar, a place is one switch, 1 to 4, and the
  picture's popover is the app's own, live, its panel following the view it shows, with
  Data's totals there instead of in General.

Done on 21 Dec 2026, in 1.40.0 beta 1:

- **Settings you can see** (#936), Kevin on 21 Dec 2026 after 1.39.0: "the settings is
  crowded now and not very UX friendly. And it should be more visual". Built: Settings has
  Appearance, a picture of the menu bar, the popover and the Dock on your wallpaper with a
  panel for what's clicked, and General. **What matters most** orders the menu bar's parts;
  the Dock shows the first (#938), Ads blocked as a shield, not a count; the welcome window
  sets it up on first launch (#940).

Done on 21 Dec 2026, in 1.39.0:

- **A click on the menu bar keeps the popover open** (#924), a bug defragekb found in
  1.35.1 on macOS 27.2.1, a regression of #233: macOS activated the app 1.1 seconds after the
  click, past the second the main window was kept off screen for (#234), and the activation
  was taken for ⌘-Tab, so the popover closed and the main window came over the app in front.
  On this Mac the activation took a second too. Built: an activation up to five seconds after
  the popover asked is still its own, so the popover stays and the main window stays behind;
  if the popover closed first, focus goes back to the app it opened over.

Done on 12 Dec 2026, in 1.35.1 beta 17, bugs defragekb found in beta 16:

- **The helper's status read only when the popover's notice needs it** (#899), a follow-up
  to #848: with the helper allowed, `backgroundtaskmanagementd` read NetworkMonitor's
  executable (14 MB) every four seconds, because every nettop sample asked macOS for the
  helper's status for the notice "The total may include your own network", which nearly
  always had nothing to say. On Kevin's Mac it was every 10 seconds. Fixed: the status is
  read only once 1 MB went uncounted, then once, and again only when the popover opens or
  the helper's state changes in the app.
- **Background downloads named in the log keep their name** (#898), a follow-up to #767
  and #809: 7.9 GB stayed under `nsurlsessiond` in one hour, though the log named the client
  `auto-asset-client`, because only `softwareupdated` was read as a bare name. Built: any
  label in the log is kept; the app or service it is gets the bytes as before, and otherwise
  a row of the label's own in the System group, marked as the log's name. Two closes for one
  connection, or a hidden name, still leave the bytes under `nsurlsessiond`.

Done on 3 Dec 2026, in 1.35.1 beta 16 (beta 15 stopped on the new test, which read another element on GitHub's runner, #895), a bug Kevin found in beta 14:

- **Live's switch where the period's is** (#892): "it is fixed between data, connections and
  ads blocked, but between live and the rest (except network) is not fixed". Live's 1 min ·
  5 min · 15 min sat 2 points lower than Today | Week | Month, so the switch seemed to step up
  or down as one faded into the other. Both now sit 8 points under the header, and a test
  holds them to one place.

Done on 3 Dec 2026, in 1.35.1 beta 14 (beta 13 stopped on a test that failed on GitHub's runner, #889), a bug Kevin found in beta 12:

- **The popover's views no longer jump as they change** (#886): moving between Data,
  Connections, Ads blocked and Live, the Today | Week | Month switch and the grouping switch
  under it were drawn twice for a moment, one rising into place. The period's switch is now
  drawn once for the three views, and the views cross-fade in place; a test films every move.

Done on 3 Dec 2026, in 1.35.1 beta 12, from Kevin's Inbox:

- **Uploads beside downloads in Data and Usage History** (#883): the popover's Data and
  Usage History gave one figure, downloads and uploads added together, so it read as
  downloads only (Kevin, after seeing Traffic Monitor on Windows show both). Built from
  [the design](https://claude.ai/artifact/6mNS4Ff1fvEwJAfZBqEXyR), every recommendation
  chosen: the period's ↓ and ↑ beside Apps | Networks, each row's bar ending paler for its
  upload with its ↑ figure, uploads hanging below Usage History's line, and ↓ and ↑ on its
  heading. Every hour already kept the two apart, so past periods have the split too.

Done on 30 Nov 2026, in 1.35.1 beta 7:

- **The Dock's speeds follow a dark Mac with Appearance set to System** (#860), a bug
  defragekb found in 1.35.1 beta 5: the tile stayed light, because the Dock tile's view has no
  window to inherit the Mac's appearance through. Fixed: System reads the
  app's own appearance, held by a test with no window, as in the Dock.
- **Traffic between the Mac and a virtual machine counts as internet, or comes off Today's
  total** (#855), a bug found by #738: 150 MB copied from a VM to the Mac went to `lume`'s
  row as 110 MB of internet, and 40 MB came off Today's total, because nettop's local bytes on
  the VM's bridge are taken off a total that never counted them. Fixed: a LAN peer's bytes
  come off the total only on an interface it counts, and bytes on a connection too short to
  be listed are placed as the program's other connections were over the last 30 s. Then #856.
- **A *Virtual machines* row** (#856), from #738: what a VM downloads is in the total once
  but under no row (a 200 MB download: 304.6 MB in the total, 9.6 MB in all the rows). One row
  from the VMs' own interfaces (`vmenet`), capped by what no app was credited with. Built: a
  row of its own among the apps, with a computer icon and an ⓘ, in the popover, History and
  the CSV ([the design](https://claude.ai/artifact/14H2vyBNCiN1XQQjoberj3)).
- **The menu bar stays shown while the popover is open** (#795), a bug Kevin found with
  the menu bar on auto-hide: macOS holds the bar for its own menus, but not for an
  `NSPopover`, so the popover is left under an empty strip. Found in a VM: macOS does hold it
  for a popover that hangs from its menu bar item, and ours hung from an invisible window over
  the item. Built: the popover hangs from the item itself again, so the bar stays until it
  closes and hides by itself after; nothing of the bar's settings is changed or put back.
- **Traffic through Shadowrocket counted twice** (#838), a bug reported by Starlight0721:
  with Shadowrocket's VPN on, an app's traffic (Codex, 1.7 GB) also shows under Shadowrocket
  (1.8 GB). They suspect Shadowrocket isn't among the known proxies of #356 and #589, and that
  the tunnel's deduction only looks at one sampling interval. Reproduced by replaying nettop
  samples of that shape. All three of their suspicions were real for a tunnel macOS shows,
  as a Network Extension's is. Shadowrocket installed as the iPad app wasn't recognised (its
  Info.plist is in the iOS layout); an upload the tunnel sent on later, or a download the app
  read a sample after, was counted twice; and so was a connection too short to be listed.
  Fixed: both layouts are read, the two sides are matched for up to 10 s, and a short
  connection is the tunnel's in its sockets' share. The day's total, from the interface, was
  never inflated.
- **Settings' switches change with ← and →, as the toolbar's do** (#830), found while
  building #807: the keyboard tour reaches each one, named, but its arrow keys don't change
  the choice. Built: Settings' switches are now the toolbar's own control,
  so ← and → choose, and a test holds every Settings switch to it.

Answered on 29 Nov 2026, research with nothing built:

- **Does the app count a virtual machine's data, connections and ads?** (#738), Kevin's
  question. Measured in a `mac-vm` clone: the total and the menu bar's speed include a VM's
  traffic, once; no row shows it, Connections doesn't list its servers, and ad blocking and
  rules don't reach it (three ad scripts this Mac refused all loaded in the VM). The docs say so
  ([Virtual machines and containers](../accuracy-and-battery.md#virtual-machines-and-containers));
  #855 and #856 follow from it.

Done on 29 Nov 2026, in 1.35.1 beta 5:

- **A finished macOS upgrade counts for Software Update** (#809), a bug reported by
  defragekb: 17.8 GB stayed under `nsurlsessiond` because the log names its client
  `softwareupdated`, not a bundle identifier, which the owner lookup of #767 doesn't read.
  Fixed: the bare name is read, and trusted only for Apple's own signed
  program of that name, running or found from macOS's own launchd job; anything else stays
  under `nsurlsessiond`.
- **The helper offered for accurate totals, not only for Hotspot mode** (#848), asked for
  by defragekb, split out of #522: the Network page offers the background helper in a section
  of its own with Hotspot mode off, and the popover says when the total may include your own
  network for want of it (at least 1 MB of UDP traffic with no known peer it couldn't place).
  Built: the same registration and approval as Hotspot mode's, only where
  the daemon can run.
- **One refresh interval for the live speeds** (#808), asked for by defragekb: Auto, or
  1–5 seconds, averaged over the interval, so the menu bar and the Dock agree. Built:
  **Refresh speeds every**, a slider in Settings › General under Show speeds in.
  Auto leaves the sampler, the smoothing and the Dock's one-second hold as they were; a number
  of seconds reads the counters at that interval and shows the average over it, and the Dock
  icon changes with the menu bar.

Done on 27 Nov 2026, in 1.35.0 beta 2 (#792, as Kevin chose in its design artifact, from
defragekb's ask for what they open iStat Menus to see):

- **Live**, a line of the speeds now above the popover's buttons, and its view: a graph of
  download and upload over 1, 5 or 15 minutes, the apps using the network now with their
  speeds, and the speed test, moved from Network. The popover opens on it (#802).
- **Settings › Popover** shows or hides each view and orders the four buttons (#802).
- **Network** shows this Mac's address and, once you turn it on, the internet address with its
  country and provider: the first thing the app asks an outside service, so it asks first (#803).
- **Live, finished** (#812), from Kevin trying beta 3, as he chose in its design artifact:
  Today / Week / Month moved into Data, Connections and Ads blocked; the Live line beside ⊞
  and the gear, its small graph only while another view is open, in the speed colors chosen;
  and Live first in the main window's sidebar (⌘L), with the speed test moved there from
  Network. In 1.35.0 beta 4.
- **Safari with Private Relay, measured and decided** (#799): defragekb's signed runs on 1.35.0
  beta 1 showed the filter's received bytes hold over Relay (2,008,998 counted for a
  2,000,000-byte download nettop didn't see; to the byte on the direct path), Relay stays on
  with the filter, and the CPU cost is too small to measure in short runs. Its sent bytes
  don't hold: macOS adds a buffer's free space, not what's in it, and reading every sent packet
  (#816) costs too much, so uploads stay as they are. The build is #817.
- **The Private Relay download trial** (#817, #818): defragekb's #815, with review fixes, in
  1.35.0 beta 5, off unless switched on by hand. Turning it on for everyone is #821.
- **Safari's downloads over Private Relay count for everyone with the content filter on**
  (#821): under Relay, WebKit's QUIC flows report the unspecified peer `::` with the site's
  name, so the local-address check refused them (found with #837 and #843). defragekb's #841
  counts such a named placeholder and still refuses a real LAN peer. Their run on 1.35.1 beta 3
  bore it out: Safari credited, nothing extra on the direct path or the LAN, totals unchanged,
  0.05 s more CPU over 64 s. #845 removed the switch, in 1.35.1 beta 4.
- **No "Live" caption under the popover's speeds** (#823), Kevin's ask from beta 4: the speeds
  say what they are, and the caption didn't line up with the graph beside them. In 1.35.0
  beta 6.
- **Live and Settings fill the window** (#825), as Kevin picked in its design artifact: Live's
  apps fill the left and scroll by themselves, the speed test has its own column on the right
  (under a list of eight rows on a narrow window), and Settings, Network and each section's
  settings run edge to edge. In 1.35.0 beta 7.
- **The Connections map's shades tell nearby amounts apart** (#797), as Kevin chose in its design
  artifact: six fixed steps with a key, under 1 MB up to 10 GB or more. In 1.35.0 beta 7.
- **Connections: no chart in List, Map | Chart in the corner, and "Showing only"** (#798), as
  Kevin chose in its design artifact, with **Show everything** in place of the filter chips in
  Connections, Ads and Trackers and Usage History alike. In 1.35.0 beta 7.
- **Light, Dark or System for the Dock's speeds** (#807), asked for by defragekb, as Kevin chose
  in its design artifact: an **Appearance** switch, System · Light · Dark, under Dock icon
  while it's Speeds, one choice for Dock and Both. In 1.35.0 beta 8.

All of these were released in 1.35.0 on 28 Nov 2026, once Kevin approved beta 8.

Done on 26 Nov 2026, released in 1.34.0 the same day (#778):

- Usage History left on **Today** moves on to the new day at midnight, and a period you chose
  stays (#770), reported and first written by defragekb (#771).
- **Speed on top** in Settings › Speed colors puts download or upload on top, in the menu bar
  and on the Dock icon (#772), asked for and first written by defragekb (#773, #783).
- Downloads an app hands to macOS count for that app in Usage History once they end (#767),
  reported and first written by defragekb (#768, #782): the owner comes from macOS's log after
  the close, since the content filter can't tell (a rule on the app didn't block its background
  download); checked on a signed build in a VM, where 44.1 MB of a test app's downloads moved
  to it. What doesn't match stays under the service.
- Connections and Ads and Trackers move on to the new day at midnight too (#776), found while
  reviewing #771: the three windows share one piece that follows the calendar.

Done on 25 Nov 2026, released in 1.33.0 on 26 Nov (#747):

- your own network's traffic on an unconnected UDP socket, as remote desktops use, no longer
  counts as internet (#753). Reported and first written by defragekb (#748), NetworkMonitor's
  first outside contributor; the helper counts it, looking only at packets between two addresses
  on your own network.
- what was seen on the network before isn't taken off the traffic of the one after (#759),
  reported and first written by defragekb (#760); and the helper's own-network counts hold in a
  signed, notarized build (#757): a test build (#704) in a VM.
- what Safari, Mail and other apps' web views load counts for the app, not System, and a rule on
  the app covers those pages (#761), reported and first written by defragekb (#762): macOS's
  responsible process, asked by the app and by the content filter alike; checked on a signed
  build in a VM, with a rule on Safari and one on WebKit.
- a late sample of a network keeps its own-network share on that network over an offline gap
  (#763), reported and first written by defragekb (#764): in 1.33.0.

Done on 25 Nov 2026, released in 1.32.0 (#722):

- the popover closes on a click in the app's own window, and stays still between its views
  (#728): the app listened only for clicks in other apps; and with a mouse connected, a long
  list's scroll bar made the popover's content 13 points wider than the popover, which slid the
  header 6 points left in Data and Connections. Reproduced and checked in a VM, and held by tests.

Done on 19 Nov 2026, on `main`, not released yet (releases are on hold until Kevin says):

- the menu bar readout reads on a light wallpaper too (#672): on a light bar every colour it
  takes is darkened to read, keeping its hue, and a speed test's are chosen clear of the live
  ones there; unchanged on a dark bar; it follows the wallpaper without a relaunch.
- ready-made speed colors (#688): six pairs (Green, Teal, Blue, Gold, Pink, Violet) that read
  on dark and light menu bars, and Custom… for your own.
- copies of one app are one row (#663): every iPhone Simulator install of an app is one row,
  *(Simulator)*; a build signed by the installed app's team is that app, and other builds of
  it are one row of their own, *(other copies)*. History already recorded is folded the same
  way, every byte kept.

Done on 17 Nov 2026, on `main`, not released yet (releases are on hold until Kevin says, #667):

- the popover's scroll bar keeps one size when the list scrolls past an opened entry (#660):
  its lists lay out every row rather than guessing the height of those off screen, checked in
  a VM in Today, Connections and Ads blocked, and held by a test.

Done on 13 Nov 2026, and shipped since:

- the popover keeps one height in all four views (#599);
- the main window's three lists expand, collapse and filter the same way (#593): a click
  anywhere on a row opens or closes it, the arrows stay, and filtering is the row's own
  **Filter** button (Kevin's revised option B, after he found "a click filters" misleading);
- the accessibility tests read the real main window, sidebar and all (#527);
- the sidebar's button and the search's glass read in the language shown (#621);
- the VoiceOver and keyboard checks after 1.29.0 (#525), which Kevin asked a session to do
  rather than him ("you do the test"): done in a VM, with View and Period now choosing with
  ← →.
