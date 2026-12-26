# Features

English · [简体中文](zh-Hans/features.md)

Everything NetworkMonitor does, and where to find it.

## The menu bar readout

The menu bar shows two lines, **↓ download** over **↑ upload**, in
**MB/s** or **Mbps** (**Settings › Appearance**, click Live speed: **Show speeds in**). Mbps matches how your line
is sold; MB/s matches the data totals. Amounts of data are always in MB and GB, the way
data plans are sold. By default the speeds are in **the menu bar's own color** (#956): white on
a dark bar and black on a light one, as macOS draws its own icons, so they're readable over
any wallpaper, light or dark. **Speed colors**, in the same place, is one choice (#968):
**Menu bar**, first and the default, or one of six ready-made pairs (Green, Teal, Blue, Gold,
Pink and Violet), each made to read on a dark and a light menu bar, or **Custom…** for your
own. A pair or your own colours colour the speeds in the menu bar too; the Dock icon and Live
always have the last pair picked (Green to begin with). **Speed on top** in that
section puts Download or Upload on the upper line, in the menu bar and on the Dock icon,
including when a speed test is shown.

In speed colors, the readout **follows the menu bar**: on a light one, as over a light
wallpaper, each colour is drawn darker in the same hue so it stays readable, and it switches by
itself when the wallpaper changes. On a dark menu bar the colours are drawn as picked.

The readout keeps a **fixed width**, so nothing beside it in the menu bar jumps around as
the numbers change. It updates up to twice a second, less often on battery and in Low Power
Mode (see [battery](accuracy-and-battery.md#battery)), each figure smoothed a little. For a
steadier readout, **Refresh speeds every** (Live speed, in **Settings › Appearance**) sets an interval of its own instead,
from 1 to 5 seconds in tenths (#808): each figure is then the average speed over that time,
short bursts included, and the Dock icon changes with the menu bar, from the same figure, as
does **Live** in the popover and the main window. **Auto**, at the slider's left end, is the
default. While a speed test runs, the readout
shows it in cyan, or in another pair of colours if yours come close to cyan, so a test never
looks like the live rates.

VoiceOver reads it in the order shown. With the default order,
it says *NetworkMonitor, Download 1.2 megabytes per
second, upload 30 kilobytes per second*, or *Speed test: download …* while a test shows (#497).

**The menu bar, in parts** (#923): **Settings › Appearance** shows your menu bar with the
app's parts in it: **Live speed**, **Data used** and **Ad blocking**, any of them, alone or
together. A dotted **+** puts one that's off in the menu bar; click one for its options and its
switch. Each is a menu bar item of its own: it has its own right-click menu, ⌘-drag moves it
where you like, as with macOS's own icons (the app keeps no order of its own; #956), VoiceOver
reads it on its own, and a full menu bar hides one part rather than the whole app. Only **Live
speed** is on to begin with, so the menu bar looks as it did; with every part off, the app's
icon stays.

- **Live speed**: the readout above. **Show** chooses **Both speeds**, **Download** or
  **Upload** alone (one line, a little larger), or **Icon** (#904): NetworkMonitor's two
  arrows, in one color that follows the menu bar like the icons beside it, the speed test's
  colors while a test shows, and red while **Block Everything** is on. Hold the pointer over
  the icon for the speeds; VoiceOver reads them as above. Click it for the popover on Live.
- **Data used**: how much data you've used, on one line near the clock's size (#1049). **Count**:
  **Today** (since midnight, the popover's Today), **This connection** (this visit to this
  network, the newest row in Usage History's Sessions: it starts over on another network or
  after 30 minutes with no traffic, not at midnight), **This month** (since the 1st) or **All
  time** on this network, as far back as Usage History keeps it. **Networks**: **All**, or
  **Hotspots only**. Click it for the popover on Data; hold the pointer over it for what it
  counts, then today, this connection and this month.
- **Ad blocking**: not a count, a shield that says whether ad blocking is working (#956):
  whole, with a check, while it's on; struck through while it's off or paused. Hold the pointer
  over it, or ask VoiceOver, for its state and until when it's paused. Click it for the popover
  on Ad blocking, with its switch.

Every part is drawn in the menu bar's own color, as macOS draws its icons, unless you pick
one: Live speed's **Speed colors**, and **Data used's color** (#1009): **Menu bar**, one of six
ready-made colors, or Custom… for your own, drawn darker on a light menu bar so it reads. Data used has the
sidebar's sign right beside it, and its digits are all as wide, so nothing shifts while they change. Counting this connection, it keeps
its last figure, greyed, while the Mac isn't connected; hold the pointer over it and it says *Offline*. VoiceOver
reads each part's name, then its figure and what it counts: *Data used, Today, 1.8 GB, on
every network*.

- **Click** a part for the popover, on that part's view.
- **Right-click** (or Control-click) a part for its own menu: what it shows now, as a line to
  read, its options (the same as in Settings, so changing one in either changes both), its
  window (Usage History…, Ads and Trackers… with Pause Ad Blocking, or for Live
  speed its Show, Speed on Top and Speeds In, and **Test Internet Speed** with the last
  result), and **Hide** it from the menu bar. Under that, the app's items, without what the
  part's section already has: **Test Internet Speed**, the last result, **Block Everything**
  (#198), **Pause Ad Blocking** for an hour, until tomorrow or whenever on this network, or
  **Resume Ad Blocking** while it's paused (#600), **Usage History…** (⌘Y), **Connections…**
  (⌘K), **Ads and Trackers…** (⌘B), **Network…**, **Settings…** (⌘,), **About
  NetworkMonitor**, **Check for Updates…**, **Uninstall NetworkMonitor…** and **Quit**.

## In the Dock instead

**Show NetworkMonitor in** (**Settings › Appearance**, click the Dock) chooses where the app lives (#69). It takes effect
at once.

- **Menu bar**, the default: the readout above, and a Dock icon only while a window is open.
- **Dock**: nothing in the menu bar. A **Dock icon shows** choice appears under it (#523):
  - **Live speed**, Dock's default, **Data used**, **Ad blocking** or **Network**: what matters
    most to you, one thing, which is all the Dock has room for (#938, #956). **Data used**: its
    figure, big, in the data blue, with its unit and what it counts under it (*1.8* over
    *GB · Today*), the caption in the hotspot orange when it counts hotspots. **Ad blocking**:
    not a count, but a shield that says whether ad blocking is working: green with a check
    while it's on, orange with a pause while it's paused, a grey outline crossed out while it's
    off, with the word under it. **Network**: the sign of the network you're on, Wi-Fi,
    Ethernet or a hotspot (in the hotspot orange), with its name under it. These change every
    15 seconds. **Live speed**: the
    whole Dock icon shows the live speeds, download over upload by default,
    drawn like the app's icon: its shape and lighting, near black in dark mode and near
    white in light. Under it, **Appearance** chooses which (#807): **System**, the default,
    follows the Mac as it switches; **Light** or **Dark** keeps it that way whatever the
    Mac is set to. It changes at once, even with both speeds at zero, and Dock and Both
    share it. Each speed is the icon's arrow and
    its figure to three significant figures (12.3), as large as fits, with its unit under
    it, in the speed colors (on light, drawn darker so they read). It updates as the
    readout would, at most once a second, in the order **Speed on top** sets. With
    **Refresh speeds every** set to a number of seconds, it changes with the readout.
  - **App icon**: NetworkMonitor's own icon, with no speeds.

  Click the icon for the main window, on the section it was last on. Its menu has what the
  readout's right-click menu has, the Dock's own Quit included; unless it's the app's icon it
  starts with what the icon shows in words, which is how VoiceOver reads it there. There's no popover in this
  mode: a speed test that needs your OK on a hotspot asks on the **Live** page.
- **Both**: the readout in the menu bar, and a Dock icon all the time. The same **Dock
  icon shows** choice appears under it, with **App icon** to begin with, so the Dock icon is
  the app's until you choose another. Dock and Both each keep their own App icon or not; what
  it shows otherwise is one choice for both.

There's no choice of neither: there'd be no way back to the app.

## The popover

- **Live**, at the top beside the four squares and the gear, shows the download and upload
  speeds right now, in your speed colors, with a small graph of the last minute while
  another view is open (#802, #812). Click it for the Live view, where the popover opens.
- **Four buttons**: **Data**, **Connections**, **Ad blocking** and **Network**, each with
  its figure; Ad blocking's is **On**, **Paused**, **Off**, or
  **Not on** while it waits for the content filter (#974, #991). Click one to see its view
  underneath. The colours are the same everywhere in the app: data blue, connections teal,
  blocked red, hotspots orange, and on green.
- **Today | Week | Month**, at the top of Data and Connections, sets their
  period: today, this week or this month so far, on every network, read from Usage History.
  It sets what their buttons count too, and the popover opens on the period you chose last.
  Live and Network are about now, so they don't have it (#812).
- **Live** graphs download and upload together over **1 min**, **5 min** or **15 min**,
  lists the apps using the network now with their download and upload speeds, fastest
  first, and has the [speed test](speed-test.md): the last result and **Test Speed**.
- **Data** lists the **Apps** or the **Networks** that used it, biggest first, each with a
  bar for its share. The apps re-sort live as they overtake each other, and a dot marks
  apps moving data right now.
  - **Downloads and uploads** (#883): the period's ↓ download and ↑ upload sit beside
    **Apps | Networks** (point at the switch for how many there are). Each row's bar ends
    in a paler part for what it uploaded, and *↑ 37.3 MB* after its figure says how much.
  - **Helpers fold into their app**: Chrome's dozen helper processes are one *Google
    Chrome* row, and the pages Safari, Mail or another app loads through macOS's WebKit are
    that app's (#761).
  - **Copies of one app are one row**: a build of an app you have installed counts as
    that app when its maker signed it; every other copy of it is one row of its own,
    *Home Control (other copies)*. An iPhone or iPad app in Xcode's Simulator is one row,
    *Home Control (Simulator)*, however often it's reinstalled.
  - **Commands break out beneath the app that started them.** Open iTerm2 or VS Code to
    see the `node`, `git` or `curl` it launched, each with its own figure. More than four
    become *Other (n)*.
  - **System**: macOS's own daemons collapse into one row at the bottom. Open it when
    you're curious.
  - **Virtual machines**: what VMs on your Mac (UTM, lume, Tart…) used of the
    internet, one row for all of them, sorted among the apps, with a computer for its icon
    and an ⓘ that says how it's counted (#856). It comes only from bytes no app was counted
    for, so the total doesn't change.
- **Connections** lists the companies your apps talked to, each opening into its apps
  (#978), with how many companies, countries and apps there were. Each app talking to a
  server counts once.
- **Ad blocking** is one big switch, green while ads are blocked (#974), with a shield beside
  it that says the same. Under it, three badges pause it (#600, #991): **1 Hour**, **Until Tomorrow** and
  **This Network**, which keeps it off whenever you're on that network. The one in use is lit,
  and the line under the switch says until when; click it again, or the switch, to turn ad
  blocking back on. Switched off, it keeps the lists
  you chose, to put back when you turn it on. One quiet line, *188 blocked today ›*, opens
  Ads and Trackers, which has what was blocked.
- **Network** shows the connection the Mac is on; its addresses: **This Mac** on the
  network, and **Internet**, the address websites see, with where it is (country and
  provider), each with a copy button (#803); and a **Save data on this network** switch, on every
  network because some phones aren't recognised (#1012). With a
  [data limit](hotspot-mode.md#a-data-limit), what's left of it is under the switch, and on
  the Network button in place of *Wi-Fi* or *Hotspot*. While Live is hidden, the speed test is
  here. The internet address is asked of an outside service, so it's off until you click
  **Show** and say yes, or turn on **Look up the internet address** in Network's settings
  ([privacy](privacy.md#what-it-sends)).
- **Which views show** is yours to choose in **Settings › Appearance**: click the popover in
  the preview, or its name above it.
- **What's on top** (#994): one view sits at the top of the popover, big and with more about
  it: Live's speeds with the last minute as a line, Data's total with download, upload and the
  apps that used the most, Connections' count with its companies and countries, Ad blocking's
  switch, or Network's name with whether it saves data, or what's left of its limit. The others are the buttons under it.
  Live is on top to begin with; the popover opens on what's on top, and the top keeps one
  height whichever it is: two lines, beside the window and Settings buttons (#1004). A line
  under the buttons, such as a new device on your network, takes its room from a long list,
  so the popover keeps its height. In Settings › Appearance, the pointer becomes a hand over the
  preview's buttons: drag one onto the top to put it there (what was on top takes its place),
  or sideways to change their order. A view's settings have **Show on Top**, and **Move
  Left** and **Move Right** for its button, which VoiceOver also offers on the button itself.
- **Open …**, at the bottom of each view, opens that section of the main window on the same
  period: **Open Usage History** (⌘Y), **Open Connections** (⌘K), **Open Ads and Trackers**
  (⌘B) or **Open Network**. The **four squares** beside the gear do the same, and open the
  **Live** page (⌘L) from Live. The **gear** opens Settings.
- **Lines under the buttons** say what needs saying:
  - a hotspot you've joined that the Mac isn't using, with how to switch behind an ⓘ;
  - on a hotspot with [Hotspot mode](hotspot-mode.md) on, an update that downloaded anyway;
  - **Everything is blocked**, with **Turn Off**, while Block Everything is on;
  - with **Ad blocking**'s button hidden, ad blocking paused, or off on this network: click it for Ad blocking and its switch;
  - **Per-app figures paused**, in grey, if macOS's `nettop` can't be started.
    NetworkMonitor keeps retrying, and the total keeps counting regardless.

A list holds six rows and part of a seventh, so a cut-off row tells you there's more. It
keeps one height whichever grouping you choose. Esc or a click elsewhere closes it.

## A total per connection

The popover counts every network. The **Network** page counts the one you're on: join a
different Wi-Fi network or hotspot and its total starts from zero, so what you see is what
*this* connection has used. Open your hotspot somewhere new and you know exactly what it
cost. To compare networks over a period, choose **Networks** under Data in the popover.

- **A dropout and a reconnect** to the same network picks up where it left off.
- **It resets at midnight** too, for a connection you never leave.
- **It survives restarts**, and a relaunch on the same network carries on.
- **Reset Now** (Settings › Appearance, the popover's Data) starts the current network's total over.
- **Counting since** (Settings › Appearance, the popover's Data) shows when the current total began.

Networks are told apart by their router's hardware address, which needs no permission,
and named after their Wi-Fi network. macOS shares the name only with Location
permission, which the app asks for once; refused, a network is named like
*Wi-Fi · 3f2a*.

Every hour of every network goes to [Usage History](usage-history.md).

## Internet only

Mirroring to an Apple TV, Time Machine to a NAS, a Plex stream from your own server: these
cross your Wi-Fi but cost no internet data, so they're never counted. An app that only
talked to your own network doesn't appear at all. See
[accuracy](accuracy-and-battery.md#internet-not-your-own-network).

## Usage History

Every hour, per app and per network, for as long as you choose. Look back by day, week,
month or year; see each visit to a network as a session; narrow everything to one app, one
network or every hotspot at once; export it as CSV. See [Usage History](usage-history.md).

## Connections

Which companies your apps send data to, from which apps, in which countries, and to which
servers: one list by company, narrowed to any app or country, searched, read hour by
hour on a chart, split by who started each connection, and drawn on a world map with an arc for what comes down from each country and another for what goes up. Nothing is looked up
online. Block a company, app, country, site or server, or have it ask the first time an app
connects; **Rules**, beside Traffic and Blocked, lists every rule with what it did. See
[Connections](connections.md).

## Ads and Trackers

One switch blocks ads, trackers and malware sites in every app. **Overview** shows what was
blocked in the period, on a chart and by site and app, both used as Usage History's are:
hover or click a bar, choose or open a row (#536); **Log** shows each connection live,
as the filter decides it; **Rules** lists your own, as Connections lists its (#592). The
lists are in its settings, with **Enhanced ad blocking**, which also removes the ads inside
pages and videos in your browsers (#685). See [Ads and Trackers](connections.md#ads-and-trackers).

## Speed test

One click runs a fresh test with the tool built into macOS: download, then upload, then
ping, jitter, and ping under load, in Mbps or MB/s. If another app was competing for the
line, the result names it. On a hotspot it asks first. See [Speed test](speed-test.md).

## Hotspot mode

One switch, **Save data on this network**, stops your apps updating while you're on a mobile
hotspot or any network you choose, puts the connection in Low Data Mode, and tells you which
apps it can't stop. Beside it, a **data limit** for each network shows what this Mac has used
and what's left, and tells you at 80% and at the limit (#1012). See
[Hotspot mode](hotspot-mode.md).

## The main window

One window with a sidebar: **Live**, **Usage History**, **Connections**, **Ads and Trackers**,
**Devices** and **Network**, in the popover's order, with **Settings** pinned at the bottom. Hide the sidebar
with its button or **View › Hide Sidebar** (⌃⌘S). When a new version is out, a card above
**Settings** offers it, or says it's about to install, or that it did
([Update](installing.md#update)).

Each section's toolbar starts with the view: **List, Both or Chart** in Usage History and
Ads and Trackers, **List, Both or Map** in Connections (#524); Both is always the list on
the left and the chart or the map on the right (#534). It has the period (**Day,
Week, Month, Year**) in the middle, then
**‹ Today ›**, a search button that opens into a field (⌘F), and a **gear**. The gear shows
that section's own settings in place, with a back button. Live and Network are about now,
so Network has only the gear, and Live its graph's **1 min | 5 min | 15 min** on the page.

Every section uses the window's whole width (#825). On a wide window, Live puts the apps
under the graph on the left, filling the window's height and scrolling inside themselves,
and the speed test in a column of its own on the right, with your last result. On a
narrower window the test is under the apps, whose list keeps the height of eight rows, so
the test stays in the same place however many apps come and go. Settings and Network run
each row from edge to edge, its control at the right.

| Section | What's in it | Behind its gear |
|---|---|---|
| **Live** | The download and upload speeds now, and the fastest in the graph · a graph of both over 1, 5 or 15 minutes · every app using the network now, with its speeds · the speed test (#812) | Show the test in the popover as Card or Compact |
| **Usage History** | The period's use by network type, then its apps, networks or sessions · Export CSV… | Keep history for · Clear History… |
| **Connections** | Who your apps talked to, on a list and a map, or what was blocked · Rules: every rule you've made, with what each did | Website names, Turn On… while they're off · Let apps connect · Your rules: Show Rules…, Import… and Export… · Encrypt lookups · Opens with List, Both or Map · Where the names come from, and Update them monthly |
| **Ads and Trackers** | Overview: the period, a chart, sites or apps · Log: each connection as the filter decides it · Rules: your own, with what each did | Block ads and trackers · Update the lists weekly · Your rules: Show Rules…, Import… and Export… · Lists |
| **[Devices](devices.md)** | Every device at home, what it looks up and what was blocked, with blocking for one device or all (#1063), once you've set up a home server on this Mac (#1064) or a Linux PC (#1065), or connected one (#1062) | The home server's address, user name and version · Disconnect, or Update, Show the Steps and Remove from This Mac · for a Linux PC, the commands that update and remove it |
| **Network** | The connection you're on · Save data on this network, and what it's detected as Right now · Data limit for this network: what's used and left, the limit and the day it starts again · Traffic through a proxy or VPN, counted for each app ([how](accuracy-and-battery.md#through-a-proxy-or-a-vpn)) · While saving data: what's paused and what can't be paused | Look up the internet address |

## Settings

**Settings** (⌘,), at the bottom of the sidebar, holds what applies to the whole app, on two
pages: **Appearance** and **General** (#936). What a row means is behind an ⓘ beside it, which
appears when you point at the row (#185, #189). Click it and the explanation ends with **Learn
more**, which opens the part of these docs that covers it, in the app's language (#230). So do
the ⓘs in the other sections' settings, Ads and Trackers' lists and rules, and Connections' rules.

**Appearance** is a preview of your Mac, on your own wallpaper (a quiet gradient when the
wallpaper is a moving one or a folder of pictures): the menu bar with the app's parts as they
are now, the app's own popover open under it, and the Dock. Every part also has a button with
its name above the preview (#974): **Menu bar** Live speed, Data used and Ad blocking;
**Popover** Live, Data, Connections, Ad blocking and Network; **Dock** Dock icon. Click a name,
or the part in the preview, and its options show: on a wide window in the preview itself,
beside the popover; on a narrower one under it. A dotted **+** in the menu bar puts a
part that's off in it. The popover is the real one, live (#946): its buttons move between its
views as they do from the menu bar, and the panel follows the view it shows; a dotted **+** under it
brings back a view that's hidden. Appearance and General are a switch in the window's toolbar.

**Take the Tour**, at the end of the names, shows you around the page in six steps, each
pointing at its part, with **Next**, **Back** and **Skip Tour** (Return goes on, Escape ends
it). It starts by itself the first time you open Appearance, or straight after setup when
**Show me around Settings afterwards** is on (#974). The names stay bright and answer a click
on every step (#1003).

- **A part** (in the menu bar): **In the menu bar**, its switch, and its options: Live speed's
  Show; Data used's Count, Networks and **Data used's color** (#1009). Ad blocking has none: its switch is in the popover.
  The preview's menu bar shows a color as soon as it's picked, and its figures as they change.
  Live speed's also has **Show speeds in** MB/s or Mbps, **Refresh speeds every**: Auto, or 1 to
  5 seconds (#808), and **Speed colors** (#968): **Menu bar**, the menu bar's own color (the
  default), or the speed colors (the Dock icon's and Live's, in the popover and the main window,
  and the readout's when picked; a line under them says where they show): six ready-made pairs, Custom… for your own Download and Upload, the speed test's
  colours, and **Speed on top** while both speeds show in the menu bar or on the Dock icon
- **A view of the popover** (Live, Data, Connections, Ad blocking or Network; #946): **In the
  popover**, its switch; **On top of the popover**: **Show on Top**, or a tick while it's there;
  **Among the buttons**: **Move Left** and **Move Right** (#994; or drag its button in the
  preview). One view always shows, and so does Live or Network, which hold the speed test.
  The popover opens on what's on top, or on the first button shown while it's hidden. **Show
  All** brings every view back (#802), and **Put Back as It Came** puts Live on top and the
  buttons in their first order. Data has the **Popover totals**: Counting since,
  Sampling, Reset Now (with no menu bar, the Dock's panel has them while it shows Data used). Each has a row to its section's own
  settings.
- **The Dock**: **Show NetworkMonitor in** the Menu bar, the Dock or Both; with the Dock or
  Both, **Dock icon shows**: Live speed, Data used, Ad blocking, Network or App icon, then
  the **Appearance** of a Dock icon that draws (System, Light or Dark) and the options of what
  it shows (Live speed's, or Data used's)

**General** has the rest:

- **Language**: the Mac's, or one chosen for the app
- **Start at login**
- **Updates** ([how it updates](installing.md#update)): your version, when it last checked and Check Now, **Check for updates automatically**, **Install updates automatically** and **Get beta versions**
- **Finish setting up** (#870): website names, Wi-Fi names and the background helper, each
  while it's still off and a feature that's on can use it; gone once everything is on
- **Features** (#1045): a switch for each, and the row or its arrow to its own settings, the
  same page its gear shows

### Turning a feature off

Usage History, Connections, Ads and Trackers, Devices and Network each have a switch, in
**Features** in Settings › General (#1045), and all but Devices in setup. Live is always on. A feature that's off leaves the
popover, the menu bar, the Dock icon and the right-click menu. In the sidebar it stays, in gray
and marked **Off**; its page has **Turn On**, and its settings are still behind the gear.

Off means it stops working, not only that it's hidden. What it saved is kept: turned on again,
its history, rules, lists and settings are as they were.

| Off | What stops |
|---|---|
| **Usage History** | Recording how much each app and network used. [Data limits](hotspot-mode.md#a-data-limit) wait too, as they count from it |
| **Connections** | Recording which servers your apps talk to and what comes in. Your blocking rules, Ask Me and Block Everything pause |
| **Ads and Trackers** | Blocking ads and trackers, Enhanced ad blocking included, and downloading lists |
| **Devices** | Asking your home server. The server goes on blocking for your home |
| **Network** | Saving data on hotspots, put back as when you leave one, and data limits |

The content filter runs only while something that's on needs it: Ads and Trackers, Connections,
encrypted lookups, or Network with Save data on. Otherwise NetworkMonitor switches it off, and
back on when it's needed again, without asking you. To delete what a feature saved, use its own
settings: Clear History… in Usage History's.

**About NetworkMonitor**, in the right-click menu and the app menu, is the standard About
window: the version, links to the website, what's new and the source code, and the licence.

While the main window is open, NetworkMonitor has a Dock icon and a menu, so ⌘W, ⌘,, ⌘Y,
⌘K, ⌘B and ⌘F work and ⌘-Tab can find it. It goes back to living in the menu bar when you
close it, unless it's set to show in the Dock or both.

With the main window open behind another app, a click on the menu bar item shows only the
popover, and the window stays behind. ⌘-Tab or the Dock icon shows the window on its own.

## Staying out of the way

- No Dock icon, no app switcher entry, no window to manage. Just the menu bar, unless you
  choose the Dock or both.
- **Starts at login** by default, once, from the end of setup (#1038). Turn it off in Settings and it stays off.
- **Quit stays quit.** Quitting ends it for the session without turning off Start at
  login, and turning that off doesn't quit the running app.
- Works with the menu bar set to hide automatically: while the popover is open the bar stays
  shown, as it does for macOS's own menus such as Wi-Fi and Sound, and it hides again once the
  popover closes. The main window stays in front.
