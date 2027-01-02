# Connections

English · [简体中文](zh-Hans/connections.md)

Which companies your apps send data to, from which apps, in which countries, and to which
servers. It's a section of the main window: open it from **Open Connections** under
Connections in the popover, the four squares beside the popover's gear, **Connections…**
(⌘K) in the right-click menu, or the sidebar. Its settings, behind the gear in its
toolbar, also set the layout it opens with.

It runs quietly: until you make a rule or choose **Ask Me** (see [Blocking](#blocking)),
nothing pops up and nothing is blocked. NetworkMonitor records the servers each app talks
to as it already counts their data, and Connections shows them whenever you look.

## Reading the window

The toolbar holds the view (**List | Both | Map**), the period (**Day, Week, Month, Year**)
in the middle, **‹ Today ›**, search (⌘F) and the gear. The row under it says what's shown
(**Traffic** or **Blocked**), and which networks it
covers. Then the period's name, its figures, and the counts.

- **The total is a switch** (#955): *3.3 GB in all*, *↓ 2.5 GB downloaded*, *↑ 803 MB
  uploaded*. Click one and everything follows it: the list and its order, the bars, the
  map's arcs and the chart. What moved nothing that way is left out, and each figure
  keeps its arrow so it's never read as the whole. It's one choice with Usage History's,
  the *Showing only* line names it, and the app opens on everything. **Blocked** and
  **Rules** have none: they count times, not data. Down and up are which way the data
  went, not who started the connection: that's **Started by**, on the date's line.
- **Each row's upload** is under its figure, *↑ 37.3 MB*, and its bar ends in orange
  for it, the color of what goes up on the map (#979).
- **One list, by company** (#978), because that's the question: who gets your data. Under
  each company's name are the apps that talk to it and the countries its servers are in,
  the biggest two of each: *Google Chrome, Slack and 1 more · United States*.
- **Click a company, or its arrow,** to see what's inside it, and again to close it: its
  apps, its countries, and the servers themselves. What's open stays open while the window
  is.
- **All of one app, or one country:** press **Filter** on it inside any company, choose the
  country on the map or under it, or search for it. The list then holds every company it
  has to do with.
- **Filter**, the funnel at the end of each row, narrows everything to it, as in every
  list of the main window (#593): a company, or an app, country or server inside
  one. It shows its word when you point at the row. Filtering Teams shows every company
  Teams talks to; filter Microsoft too for Teams with Microsoft alone. A row filtered to is highlighted and its button reads
  **Filtered ✕**. Filtering opens and closes nothing: the list stays as you left it.
- **What the list is narrowed to is said in words** (#798): a line under the switches reads
  *Showing only Mon, 16 Nov · Microsoft · Teams*. Each part has its own ✕, **Show
  everything** at the end lets go of them all, and Escape lets go of one at a time, from
  the end. The search shows there too, and stays until you clear it. Usage History and Ads and Trackers have the same
  line.
- **The keyboard** (#546): Tab reaches the list as one stop, or click a row. ↑ and ↓ move
  from row to row, marked with a ring; → opens a group, ← closes it or goes back up to the
  group a row is in; Space does what a click on the row does, and Return what its Filter
  button does.
- **Drag across the chart**, or click a bar, to see one part of the day: what your
  apps contacted in the hour after a call, say. Click the same bar again, or its ✕ in the
  *Showing only* line, for the whole period.
- **Search**, the magnifying glass in the toolbar, finds a company, a network's
  registered name, an app, a country or an address. A company found by a server inside it
  opens to show it, and closes again when the search is cleared.
- **Day, Week, Month, Year**, the arrows and ⌘← ⌘→ move through time, as in every
  section, and **Networks: All / Wi-Fi / Hotspot** narrows it to one kind of network.
  Left on **Today**, Connections moves on to the new day at midnight, as Usage History does;
  a past period you chose stays (#776).
- **Under each app is who made it**, read from its code signature, and the companies it
  talks to besides its maker. Hosts aren't counted: an app on Amazon's network isn't
  talking to Amazon.

## Who started it

A connection moves data both ways, whoever opened it. **Started by**, on the date's line,
says who did (#955):

- **Anyone**, the default, is everything together. A row another device started is marked
  **CAME IN**.
- **This Mac** is only what your apps opened.
- **Others** is only what other devices opened to this Mac: a phone playing to AirPlay, a
  computer using a shared folder or Remote Login, a stranger reaching a file-sharing app.
  Each device is a row that says what it reached and whether it came from the internet or
  your own network, and opens into the apps it reached.

It works with the total's three figures, the chart, the map and the *Showing only* line,
which names it.

- **Your own network isn't in the total,** as everywhere in the app: it isn't your internet
  data. A line under the figures says how much it was. Under **Others** the total holds it
  too, and the same line says so. It has a line of its own under the map.
- **A new device is said once.** A line at the top of Connections and in the popover says
  *New: 192.168.1.20 reached AirPlay Receiver*, with **Show** and **Dismiss**, and a
  notification comes with it. It's once for each device and app on your own network, and
  once for each app from the internet, where a file-sharing app hears from strangers all
  day. macOS asks whether NetworkMonitor may notify you the first time there's something to
  say. **Notify me when a new device reaches this Mac**, in Connections' settings, turns the
  notification off; the line stays.
- **A device goes by its address.** Asking it for its name needs macOS's Local Network
  permission, which NetworkMonitor asks for only for a [home server](devices.md). A device can show at two addresses, one
  of them IPv6. Most IPv6 addresses change every day, so a device at one of those is said to
  be new once for each app, not once for each device.
- **What it can't tell.** Who started a connection is recorded from the version that brought
  this on; for an earlier day, Connections says so. Only TCP connections have a start to
  see, so calls and games over UDP count as this Mac's. AirDrop and virtual machines aren't
  told apart either. An app that listens on a high port only for a moment can be missed.
- **It only watches.** Nothing that comes in is stopped: rules are for what your apps open,
  so these rows have none. macOS's own firewall, in System Settings › Network › Firewall,
  is what turns devices away.

## The map

Connections shows the list, the map, or both side by side (**List | Both | Map**). Both is
the default, and whichever you choose is remembered. Too narrow for both, it shows
the list until you widen the window. List is only the list, as in the other sections.

In Both and Map, **Map | Chart** in the top-left corner shows the map or, in its place, a
chart of the period's traffic, one bar per hour, day or month (#798). Hover a bar for its
figure; click one, or drag across several, to narrow the list to that time. The map is the
default, and whichever you choose is remembered. A time picked on the chart stays picked in
List, where the *Showing only* line says so.

In a narrow window, a row's bar shortens before its name does, here and in Usage History's
and Ads and Trackers' Both (#534). A tag beside a name (*ALWAYS ALLOWED*, *ADS*, *METERED*)
becomes its icon before the name is cut short; hover it, or ask VoiceOver, for its word.

- **Two arcs for each country** (#979): a solid one, teal, for what came down to your Mac,
  and a dashed one, orange, for what went up from it, each with an arrow the way the data
  went. A thicker arc is more data, and the same thickness means the same amount whatever
  the period. A ring marks where your Mac is; your own country has no arc, only its figures
  under the map. Countries nothing went to are dots.
- **It follows the switches:** choose ↓ or ↑ in the total and only those arcs are drawn;
  **Started by** leaves out the rest. A diamond in a country's place, instead of a dot, is
  where another device started a connection to this Mac.
- **Under the map** are your own network, which is nowhere on a map, and each country, most
  data first, with what came down and went up. Click one to show only it, and again for
  everything. Tab reaches these as one stop: ↑ and ↓ move through them, and Return filters.
  VoiceOver reads each with both figures.
- **With Blocked shown**, there's no direction to draw: countries are shaded by times
  blocked, in six steps a key in the corner names, from under 10 to 100,000 or more (#797).
- **Hover a country** for a card with its top companies. **Click it** to narrow
  everything to it, and again to see everything.
- **The arcs start from your country**, the first of these that knows (#231): **Location**, when
  NetworkMonitor already has it for Wi-Fi names (it never asks for it just for this);
  your Mac's **own internet address**, when it holds one the internet sees, such as an
  IPv6 address; or your Mac's **Region setting**. Hover the ring where they meet
  to see which: *Your Mac, in Lebanon (from Location)*. Nothing is looked up online:
  the place Location gives is turned into a country with the map's own outlines, and
  only the country is kept.
- **Dots travel the arcs of the countries your apps reach right now** whenever the map shows
  traffic for a period that includes now, with no switch to turn on (#182). Only the
  dots redraw on their own, and nothing runs while Connections isn't on screen
  (another section, or the window closed, minimised or covered), while it shows Blocked
  or a past period, or while nothing is answering. With **Reduce Motion** on, in System
  Settings › Accessibility, nothing moves.
- **Drag to move, pinch or use the buttons to zoom.** Places too small to see at the
  current zoom, and places drawn inside another country such as Réunion, show as a dot
  when something went there.
- **Cloudflare, Fastly and similar networks aren't placed.** They answer each address from
  whichever data centre is nearest, so no one country is where the data went. A line
  under the map says how much went to them.

The outlines are Natural Earth's (public domain), drawn by the app. No map service is
used and nothing is downloaded.

## What the names mean

A server is an address. NetworkMonitor names it from data shipped inside the app: the
country DB-IP places the address in, and the network it belongs to. Nothing is looked up
online. The data is refreshed once a month, the same signed file for everyone, never on a
hotspot; **Update them monthly** in Connections' settings switches that off, and the
month in use is shown there (#121). See
[privacy](privacy.md#naming-servers-without-asking-anyone).

- **A company** is the owner of the network the server is on. That's right for
  companies that run their own networks: Google, Microsoft, Meta, Apple and many more.
- **Hosted on Amazon** (or Cloudflare, Akamai, Fastly, Google Cloud and others), marked
  **HOST**, means the server is on a network that carries thousands of companies'
  traffic. The data can't tell which one, so NetworkMonitor doesn't guess.
- **Unknown network** is an address the data doesn't list: a private, carrier or VPN
  address such as Tailscale's.
- **Other servers** is what an app talked to past 500 servers in one hour, added up as
  one. Only peer-to-peer apps and large calls get there.
- **A country** is where DB-IP places the address. It isn't where the company is, or
  where data ends up. For networks that answer one address from many places at once,
  such as Cloudflare's, the server that answered is usually much nearer.

## Website names

Without help, a server is only an address, and anything on a cloud's network reads as
*Hosted on Amazon*. With **See which websites your apps visit** turned on, a content filter,
the part of macOS made for apps like this one, tells NetworkMonitor the name each app
connected by. Then `wss-primary.slack.com` on Amazon's network reads as **Slack**, and the
Servers list shows names, with the address underneath.

- **Offered when you first open NetworkMonitor**, in the welcome window, and optional. Said
  no? **Turn On…** is in Connections' settings, and above the list in Connections until
  you close it there (#134).
- **macOS asks twice:** once in System Settings (General › Login Items & Extensions,
  ⓘ beside NetworkMonitor or Network Extensions), then once in a dialog. The row shows each step while it waits.
- **It runs in the background** from then on, with nothing to manage.
- **It blocks only what you block** (see below).
- **It fails open:** if the filter stops, nothing is cut off.
- **If it stops responding,** the popover, Connections and Ads and Trackers say so (#1096). In System
  Settings › Network › Filters, turn NetworkMonitor off, wait 10 seconds, then turn it on
  again. If the Mac has no network at all, leave it off.
- **If this Mac's connections keep failing** for about six minutes while the filter still answers,
  the same places say so (#1106). Your router may be down, or the filter stuck: if your other
  devices are online, turn NetworkMonitor off in System Settings › Network › Filters, and on
  again once the network is back. NetworkMonitor never switches it off for this by itself.
- **If it doesn't start,** NetworkMonitor switches it off again within about 20 seconds, so your
  network keeps working, and says so (#1097). Nothing is blocked until you choose **Try Again**.
- **Once it's on, the settings say nothing about it** (#181). It's switched off in System
  Settings › Network › Filters, and then Connections' settings offer **Turn On…** again.
  Uninstall removes it.
- **Apps that connect by address are named from the handshake** (#196). Chrome, Figma
  and other Chromium apps look addresses up themselves, often over encrypted DNS, so the
  filter gets no name from them. For those connections to port 443 it reads the site's
  name from the opening handshake, TLS's or QUIC's, which is sent for the network to read.
  Only that name: nothing after it, and nothing of a connection that already has a name.
- **What still reads by its network's owner:** a connection on another port, one that
  doesn't use TLS or QUIC, and a site that hides its name with Encrypted Client Hello,
  which shows its provider's public name instead, such as `cloudflare-ech.com`.

## Blocking

Right-click a company, app, country or server in Connections and choose
**Block**, **Block on Hotspots** or **Always Allow** (#114). The row says so beside its name.

**Rules** (#592), beside Traffic and Blocked under **Show**, with how many there are, lists
every rule you've made, whether or not the rule caught
anything:

- **Grouped by what each does:** Blocked, Blocked on hotspots, Always allowed. Each rule
  says what it's about (a company, an app, a country, a server or a site), the one app or
  network it's for when it's for one, and what it did in the period: *Stopped 52 times*,
  *94.9 MB let through*, or *Not used*. A block counts every connection stopped to what it
  covers, as Blocked does; an allow, what went through to it.
- **Three controls on each, and nothing hidden behind a click on the row:** what the rule
  does, as a menu that changes it (Block, Block on Hotspots, Always Allow); **Show**, which
  goes to Traffic, or to Blocked for a block, narrowed to what the rule covers; and **−**,
  which removes it.
- **Add a site** in the bar above: type it, or paste an address (`https://ads.example.com/x`,
  `*.example.com`), choose every app or one, and **Block** or **Always Allow**. A rule for a
  site covers every name under it.
- The period and All, Wi-Fi or Hotspot still apply, since they set what each rule did; the
  toolbar's search finds a rule by what it's about, its app or its network. The
  chart and the map are for Traffic and Blocked, so they hide.
- Under the list, Ads and Trackers' own rules are a click away, as Connections' are from
  there.

- **A server with a name is ruled by name** (#197), since a CDN moves a name from address to
  address. Each choice opens onto the name itself or its whole site: *stats.wp.com*, or
  *All of \*.wp.com*. A rule for a name covers every name under it too. A server without a
  name is ruled by its address, as before.
- **The narrowest rule wins:** a server's address, then a site (the longer name first), then
  an app, then a company, then a country. So *Block Meta* with *Always Allow WhatsApp* lets
  WhatsApp through, *Block United States* with *Always Allow Apple* lets Apple's servers there
  through, and *Block Google* with *Always Allow \*.youtube.com* lets YouTube through.
- **A connection that opens without a name is decided once its handshake names it** (#196,
  #197): Chrome's, for example. Its first bytes wait for that, and a name never found leaves
  it decided as it was without one.
- **On Hotspots** means while the Mac is on a hotspot, as the Network page judges it: also
  on any network where **Save data on this network** is on, and not on a hotspot where you turned it off.
- **On "this network"** (#200): the menu also offers **Block "…" on "Office Wi-Fi"**, for the
  network the Mac is on. The rule applies only there, keyed by the router's identity as
  Usage History tells networks apart, never by the Wi-Fi name; elsewhere, the next rule
  decides. Its badge names the network, and a rule for everywhere replaces it.
- **With Hotspot mode on, every app's updater waits on a hotspot** (#98): a program inside an
  app named like an updater (`opera_autoupdate`, Raycast's `Updater`, Sparkle's), Sparkle's
  downloader, or an updater of its own (GoogleUpdater, Microsoft AutoUpdate, Squirrel's
  `ShipIt`), and the update-only servers Hotspot mode's helper blocks. Your rules come first,
  so Always Allow lets one through, and macOS and Apple's apps follow Hotspot mode's system
  setting instead. What it stopped shows under Blocked.
- **Never blocked:** the local network, looking up names (DNS), the clock, and getting an
  address. Without them nothing else works.
- **Import… and Export…** in Connections' settings, beside **Show Rules…** (#201), save
  every rule to a JSON file, for a backup or another Mac. Import adds the rules that aren't there yet,
  never replaces one that is, and says how many it added.
- **Block Everything,** in the menu bar item's right-click menu (#198), stops every app's
  new connections at once, Apple's included and whatever your rules allow, until you
  choose it again. Only the essentials above and NetworkMonitor itself go through. While
  it's on, the readout turns red and the popover says so, with **Turn Off**. It lasts
  across a relaunch and a restart. Connections already open carry on until they close.
- **A rule about an app follows its signature** (#202): it remembers the team that signed
  the app when it was made, and doesn't apply to a program at that path signed by anyone
  else, so swapping in another program doesn't inherit the app's rules. Under Ask Me, that
  program is asked about afresh. Apps with no team (Apple's own, ad-hoc or self-signed
  ones) are matched by path, as before. An update signed by the same team carries on.
- **An app is the app and the programs it starts**, as Connections lists them: a rule on
  iTerm covers the `curl` you run in it, unless `curl` has a rule of its own. Safari's pages
  load through a WebKit process, and a rule on either catches them.
- **From the next connection:** a connection already open carries on until it closes.
- **The filter keeps its own copy of the rules**, so they apply with the app quit and after
  a restart, before the app is back.
- **Blocking needs website names on.** Choosing Block while they're off starts turning
  them on, with the steps above the list.

## Ads and trackers

**Block ads and trackers** (#176) blocks, in every app, the sites on two lists. Ad blocking
is a section of its own in the main window, **Ads and Trackers**, with **Overview**, **Log**
and **Rules**; its settings, behind the gear in its toolbar, hold the switch, **Update the
lists weekly**, bringing rules over and saving them, and **Lists**.

| List | What it holds | From | Licence |
|---|---|---|---|
| **Ads and trackers** | about 77,000 ad, tracking and analytics servers | StevenBlack's unified hosts | MIT |
| **Malware and phishing** | about 1,900 servers spreading malware now | URLhaus, by malware-filter | CC0 |

- **Your rules come first.** Always Allow on a site or a server in Connections lets it
  through, and a rule that blocks still blocks. Always Allow on an app, a company or a
  country (Ask Me's answers too, and the apps you allow under Only Where I Allow) lets it
  connect, and the lists still apply to it (#316): allowing Google in Chrome doesn't let
  `doubleclick.net` through.
- **A listed name covers every name under it,** down to its site: listing
  `doubleclick.net` blocks `static.doubleclick.net`. A list can never block a whole suffix
  such as `com`, `gov.lb` or `myshopify.com`. A name's site comes from the Public Suffix
  List (#318), as browsers judge it: `moph.gov.lb` and `shop.myshopify.com` are sites of
  their own.
- **It works for apps that connect by address too,** such as Chrome, through the name in
  the connection's handshake (#196).
- **It sees through a site's own name for a tracker** (#255): `metrics.example.com` that is
  an alias of a listed tracker, as the answer to the Mac's lookup says, is blocked as that
  tracker. The answers are read, never changed, over UDP or TCP, and an alias is kept as
  long as its answer says, up to a day. Your rules meet an alias as they meet the name
  (#321): *block* `omtrdc.net` stops `metrics.example.com` too, and *always allow*
  for every app or one keeps an alias from counting for the ad lists. Lookups an app
  encrypts itself, such as Chrome's Secure DNS, can't be read.
- **Connections tags each listed server** ADS or MALWARE, whether the lists are on or
  not, so it shows what's tracking you either way. **Show: Blocked** lists what
  they stopped.
- **The popover's Ads blocked** button counts them for its period, by site or by app, in
  red; **Open Ads and Trackers** (⌘B) at the bottom of its view opens the section.
- **What it can't block:** ads served from a site's own servers, like YouTube's, since
  they can't be told apart from the site by name; empty boxes in a page where an ad would
  have been; and anything without a name (another port, or not TLS or QUIC). **Enhanced ad
  blocking**, below, reaches the first two in your browsers.
- **The lists stay current by themselves.** A workflow rebuilds them every Monday, refuses
  a list that shrank (below a fixed floor, or to under half of last week's, #319) or that
  catches a site people use every day, and signs them; the app
  fetches them weekly while they're on, never on a hotspot (**Update them weekly**). It
  ships with a copy, so they work offline.

### Enhanced ad blocking

**Enhanced ad blocking** (#256), in the same settings, also removes the ads inside pages
and videos, which no name can stop: a site's own ad slots, and requests whose whole address
is an ad's or a tracker's (EasyList's and EasyPrivacy's rules, #681, #699). It's off until
you switch it on.

- **How it works.** NetworkMonitor opens your browsers' secure connections on this Mac,
  removes the ads from each page (hiding their places, and running a few small scripts the
  lists name), answers a refused request itself with an empty reply, and passes everything
  else on unchanged. On YouTube, the ads the player is told to play are taken out of the
  page's own data, so it plays only the video (#741). Nothing leaves your Mac. Technically: a transparent proxy in the same
  system extension as the filter, and a root certificate made on this Mac (HTTPS filtering,
  as AdGuard does).
- **Switching it on** says what it means once, then macOS asks for your password, to trust
  the certificate. The certificate
  is made for this Mac only; its key is made in the System keychain and can never be copied
  out of it. Until macOS trusts it, nothing is opened, and Settings says **Waiting for your
  approval** with **Try Again…**; ads are still blocked by name meanwhile.
- **What it never opens:** banking, health, government and payment sites (a built-in list,
  and names such as `.gov` and `.bank`), sites you **Always Allow** in your rules for every
  app, and an app that refuses the certificate because it only trusts its own: it's left
  alone from then on, listed under **Apps… › Left alone** with **Try Again**. A connection
  it can't read for certain goes on exactly as the site sent it. The few hosts that hold
  only YouTube's and Google's pictures, fonts and video, with no ads of their own, aren't
  opened either (#741).
- **Which apps:** Safari and the other browsers (Chrome, Edge, Brave, Arc, Opera,
  Vivaldi) by default. **Apps…** takes a browser away or adds another app. Firefox keeps its
  own certificates, so it's reached only once you've told it to use the Mac's.
- **Switching it off** asks for your password once more, to take the certificate's trust
  away, and the certificate, its key and the sites' certificates are deleted from the System
  keychain: nothing is left.
- **What it costs:** every page it opens is decrypted and encrypted again on this Mac, so it
  uses some more CPU and battery while you browse.

### The browser extension

NetworkMonitor's extension for Chrome and the browsers built on it (Edge, Brave, Arc, Vivaldi,
Opera) removes ads inside pages too, without opening secure connections: the browser does it
itself (#257).

- **What it blocks.** Requests EasyList and EasyPrivacy name, what they hide in each page, and
  YouTube's ads in the player's own data (#295, #297). It downloads the lists once a week.
- **Block Ad Manually.** Right-click an ad, or choose it in the extension's menu, and click
  the ad: it's hidden on that site from then on, and where its picture comes from can be
  blocked too (#296).
- **One set of rules with the app** (#298). With NetworkMonitor on the Mac, your rules are the
  app's: **Always Allow** and **Block** on a site for every app, and what you hid with Block Ad
  Manually, listed in **Rules** under **Hidden in the browser**. A change in the extension's
  menu is in the app, and one in the app is in every browser with the extension. **Pause** in
  the app pauses the extension too, and a network where ad blocking is off is off there as well.
  Rules for one app stay in the app.
- **What it blocked** shows in the **Log**, under the browser, from **EasyList and EasyPrivacy,
  in the browser** or **Your Rules**, and counts in the day's number.
- **Enhanced ad blocking leaves those browsers alone** while the extension is in them, since it
  blocks there: its footnote names them. Take the extension away and Enhanced ad blocking
  reaches the browser again within the hour.
- **Settings › Ads and Trackers** lists each browser built on Chrome on the Mac, with **Added**
  or **Add to …**. The extension's menu has **Open Ads and Trackers**; when NetworkMonitor isn't
  open it says so, with **Open NetworkMonitor**, and what you change waits for the app.
- **Without NetworkMonitor** the extension works on its own, with its own rules.
- **How it talks to the app.** The app puts a small helper's address in each browser's
  `NativeMessagingHosts` folder, for the extension only; the browser starts it, and it passes
  messages to the app over a socket in the app's folder that only you can open. Nothing leaves
  your Mac. Technically: a Manifest V3 extension with `declarativeNetRequest`, and native
  messaging.
- **Getting it.** It's coming to the Chrome Web Store. Until then, it can be loaded from
  `Extension/Chrome` in the source, in `chrome://extensions` with **Developer mode** on.

### The Ads and Trackers section

A section of the main window (#251, #436), from **Open Ads and Trackers** under Ads blocked
in the popover, the four squares beside the popover's gear, **Ads and Trackers…** in the
right-click menu, the sidebar, or ⌘B while a window is open. **Overview | Log** heads it,
and the toolbar's search (⌘F) covers both.

**Overview:**

- **How many were blocked** in the period (a day, week, month or year, with ‹ Today ›). The
  ⓘ beside the total says how it's counted, and what each list blocked, largest first
  (#402). A list switched off since keeps what it blocked while it was on, marked *off*.
  The period is in the toolbar on Overview only: the Log is the present, so it's hidden
  there (#311). Left on **Today**, it moves on to the new day at midnight (#776).
- **List, Both or Chart**, at the start of the toolbar, as Connections has List, Both or
  Map (#524): the list alone, the list on the left and the chart on the right (the
  default, side by side as Connections has its list and map, #534), or the chart filling
  the window. Whichever you choose is remembered, and it's hidden on Log with the period.
- **A chart** of blocks over the period, by hour, day or month, drawn and read as Usage
  History's (#536). Hover a bar for its time and count. Click one to narrow the list and
  the total to that hour or day, as a bar of Connections' chart does: its ✕ in the
  *Showing only* line above the list, **Show everything**, a click on the bar again, or
  Escape shows the whole period again.
- **Sites or Apps**, at the end of the row under the toolbar, where Connections and Usage
  History have All, Wi-Fi or Hotspot: **Sites**, by the part of the name a person would
  call the site (`doubleclick.net`), with the names under it that were blocked; or
  **Apps**, with the sites each tried most. One at a time, each list has the window's
  width (#524). The rows are Usage History's (#536):
  - **Click a row, or its chevron,** to open a site's apps, the apps that tried to reach
    it, or an app's sites, each with its count and the hour it was last blocked; the
    first eight, then **Show all**. Search opens a row found by what's inside it.
  - **Filter**, the funnel at the end of each row, shows only it, as in every list of the
    main window (#593): the list keeps just that row, the total is its own, and the chart
    shows its share of each bar, the bar's own colour under the rest, with the hovered
    bar's count for it. On a row inside one, it shows only that site in that app. Its
    button then reads **Filtered ✕**; that, its ✕ in the *Showing only* line, **Show
    everything**, or Escape (after a picked bar's) lets it go.
  - **Right-click** a row, as in the Log: block or always allow its site, in every app or
    only its app, stop filtering its app, remove a rule you made about it, or copy its
    name.
  - **The keyboard**, as in Usage History and Connections: Tab reaches the list as one
    stop, or click a row. ↑ and ↓ move from row to row, marked with a ring; → opens a row,
    ← closes it or goes back up to the row it's in; Space does what a click on the row
    does, and Return what its Filter button does.
- **Pause:** for an hour or until tomorrow, in every app. The lists stay chosen, the filter
  is sent none until then, and the popover says it's paused. Kept across a relaunch. The
  popover's **Ads blocked** and the menu bar's right-click menu pause and resume it too
  (#600): one setting, so all three always agree.
  **Whenever on** *this network* (#253) turns ad blocking off on the network the Mac is on,
  by the router's identity as History knows it, every time it's there; Rules lists
  those networks, and **Turn On Here** undoes it.

**Log** (#252), beside Overview: every connection the filter decides, live,
newest first, with the time, the app, the site (or its address, marked **No Name** when
nothing named it), Blocked or Let through, and why in plain words (*On the ads and trackers
list*, *Your rule: always allow example.com*, *Let through, though it's on a list*). Show
All, Blocked, On a List or No Name, and search. Right-click a row to block or always allow
its name or its whole site, in every app or only that one, to stop filtering its app, or to
remove a rule you made. **Pause**
holds the list still, **Clear** empties it, and **Export…** saves what's shown as text. It
keeps the last 5,000 in memory only; lookups aren't listed. It fills once ad blocking or
a rule is on, and starts afresh each time NetworkMonitor opens.

**Lists** (#254), in Ads and Trackers' settings: which lists block, and what each blocked
today (#311).

- **Built in:** the two above, switched on and off here.
- **Recommended** (#314), on by default: **HaGeZi Normal** and **OISD Big**, chosen by the app
  so nobody has to weigh lists against broken sites. Between them they block most ads and
  trackers; OISD is made to block ads without breaking sites and HaGeZi Normal is HaGeZi's
  all-round tier, below Pro, and the pair is a common low-breakage setup. They overlap rather
  than conflict. One switch for the pair; in Recommended the lists in use follow
  `ListCatalogue.recommended`, so a later version can change it. Installs that had chosen lists
  before #314 keep their choice.
- **Advanced**, collapsed while Recommended is on: every list, and Add List. Switching a list
  here, or adding one, makes it your own choice, starting from the lists in use; switching
  Recommended back on keeps your choice for when you switch it off again.
- **More lists**, under Advanced, downloaded on the Mac from where their makers publish them, by topic:

  | Topic | Lists |
  |---|---|
  | More ad and tracker lists | HaGeZi Light, Normal and Pro; OISD Small and Big; AdGuard DNS filter; Peter Lowe's list |
  | Trackers | EasyPrivacy, as Firebog extracts it |
  | Pop-ups | HaGeZi Pop-up Ads |
  | Malware and phishing | HaGeZi Threat Intelligence |

  No list that blocks encrypted DNS is offered: it would stop Private Relay and browsers' own,
  and let the internet provider see the sites (#246, #287). Hover a list for who keeps it and
  its licence. They're downloaded rather than shipped, so
  the GPL ones are fine to offer; the signed `blocklists` release keeps only lists we may
  republish.
- **Add List** takes any list's `https://` address: a hosts file, a plain list of names, or
  Adblock rules about whole sites (`||site^`, with `$important`; `@@||site^` and `$badfilter`
  are exceptions). Rules about parts of pages are skipped; a list with nothing else is refused.
  It's named from its `Title:` line, or its site.
- **Each switched-on list is downloaded weekly** while ad blocking is on, never on a hotspot,
  a metered connection or in Low Data Mode, and the last good copy is kept. A row says how
  many sites it has and when it was updated, or why it isn't there. Right-click for **Update
  Now**, **Copy Address**, or **Remove** for one you added.
- **They block only alongside a built-in list**, after it: a site on StevenBlack's list counts
  as *Ads and trackers*. The Overview and the Log name the list that blocked each connection,
  so one that blocks too much can be found and switched off.
- **Import…** in Ads and Trackers' settings switches on the lists a uBlock Origin backup or AdGuard's
  settings had that are here (Peter Lowe's, EasyPrivacy, AdGuard DNS filter), and adds the
  ones they had by address.

**Rules** (#253, #592), beside Overview and the Log: your own say over what the lists do,
laid out as Connections' Rules are, with the same words for the same thing.

- **Always Allow** a site, and every name under it: it goes through though a list has it.
  (It was called *Never Block* before.)
- **Block** a site that no list has. (It was *Always Block*.)
- Either for **every app** or **one app**, from the menu beside the site. One app's rule
  follows its signature, as firewall rules do (#320): a program at that path signed by
  another team isn't the app, so it doesn't inherit *don't filter*.
- **Don't Filter an App…**: the ad and tracker lists leave all its connections alone, for an
  app that breaks.
- **Grouped by what each does:** Blocked, Always allowed, Apps not filtered, and the
  Networks where ad blocking is off. Each says what it did in the period: *Stopped 7 times*
  for a block, what went through for a site always allowed or an app not filtered, or *Not
  used*. Each has the same three controls as Connections' rules: what it does, as a menu
  (Block or Always Allow); **Show**, which goes to the Overview for a site it blocks and to
  the Log for one it lets through; and **−**.
- **Malware lists still apply** (#317): *Always Allow* and *don't filter* change what the ad,
  tracker and pop-up lists do, and the built-in malware list and the downloaded ones in
  *Malware and phishing* block whatever they say. To let such a site through anyway, Always
  Allow it in Connections. The Overview doesn't offer *Always Allow* for a site only they
  blocked.
- Type a site in the bar above the list, or paste an address or a rule
  (`https://ads.example.com/x`, `*.example.com`, `||example.com^`): the name is read out of
  it. Return blocks it.
- Right-click a site in the Overview to block it or always allow it, or an app to stop
  filtering it.
- Under the list, Connections' own rules are a click away.
- **Import…**, in Ads and Trackers' settings, brings rules over from **uBlock Origin** (its backup file: trusted sites, My
  filters, and the lists it had on), **AdGuard** (its exported settings: the allowlist, user
  rules and its filters), or rules in Adblock syntax, chosen as a file or pasted. A summary
  comes first, and nothing changes until you accept it:
  - `||site^` is *block*, `@@||site^` *always allow*, `$app=` (a bundle ID, an app's name
    or path) makes it one app's, and `@@*$app=…` is *don't filter*. Hosts-file lines and bare
    names are *block*.
  - Trusted sites and the allowlist become *always allow*. There they mean "block nothing on this
    site's pages"; here, connections to the site itself go through, since the filter can't tell
    which page asked.
  - The lists it had on switch on the ones NetworkMonitor has (ads and trackers, malware, and
    those under Lists), lists it had added by address are added the same way (#254), and
    the rest are named as not offered yet.
  - Rules that hide parts of a page (`##`, scriptlets) are counted as waiting for the browser
    extension (#257); rules about part of a site (a path, `$third-party`, `$domain=`) as waiting
    for Enhanced ad blocking (#256); anything else is listed with why it can't be used.
- **Export…**, beside it, saves your rules in the same syntax, which uBlock Origin's My filters and
  AdGuard's user rules take, and Import reads back.

They change only what the lists do, and only while ad blocking is on: a firewall rule in
Connections still comes first, and *always allow* lets nothing through that your rules or
mode would stop. Decided in this order: one app's *always allow*, one app's *block*,
every app's *always allow*, every app's *block*, then the lists, with the longer name
first within each. What a *block* stops counts with the lists, as **Your Rules**, and
under its rule in Rules.

The overview reads `list_blocks` in History (#250), so it starts from when that was added, is kept as
long as History, and Clear History clears it.

**Show: Blocked** lists what was blocked instead of what was sent: the same
period, list, search and map, counting connections rather than bytes. Right-click one to
allow it.

**Let apps connect**, in Connections' settings, is one of three:

- **Anywhere**, the default: everything connects except what you block.
- **Ask Me** (#129): the first time an app connects to a company, it waits while a small
  panel at the top right asks. On a host's network, such as Amazon's or Cloudflare's, where
  the owner says nothing, it asks about the site instead (#199).
  - **The panel names the site** (#199): *Figma wants to connect to api.segment.io*, then
    whose it is, the country and the port. For an app that connects by address, such as
    Chrome, the name comes from the connection's handshake, read before asking.
  - **For:** the site (`segment.io` and every name under it) or the whole company.
  - **Allow:** **Once** lets it go and asks again in an hour; **Until It Quits** lasts until
    that app quits; **Always** makes a rule. **Block** makes a rule. Rules from answers are
    for that app only and listed under Rules in Connections ("\*.segment.io · for Figma, until it quits").
    The Allow button's menu also offers the app anywhere.
  - Every connection between the same app and company or site waits on the one question,
    and with no answer in 30 seconds they go ahead, and the panel says so. Nothing is asked
    about macOS or Apple's apps, or while NetworkMonitor isn't running.
- **Only Where I Allow**: every app is blocked until you allow it, apart from macOS and
  Apple's own apps, which can always connect unless you block them. It asks first, since
  that includes your browser, and Connections then opens on Blocked, where you allow each app
  or company with a right-click.

A rule for one app comes before any rule for every app: *Amazon · for Slack* allowed with
*Hosted on Amazon* blocked lets Slack through and nothing else.

## Encrypted lookups

**Encrypt lookups**, under Lookups in Connections' settings (#291), off until switched on, sends the
Mac's DNS lookups encrypted, over DNS over HTTPS, to **Cloudflare** (1.1.1.1), **Quad9**
(9.9.9.9) or **Google** (8.8.8.8). Without it they travel unencrypted to the network's DNS
server, so the internet provider and anyone on the Wi-Fi can read every name looked up.

- **It needs the content filter**, whose system extension carries it as a DNS proxy. macOS asks
  once to allow it. With Connections and Ads and Trackers both switched off (#1045), it still
  works by itself, once the filter has been allowed: switched on, it brings the filter back.
- **Answers come back unchanged**, and the filter still reads their aliases (#255).
- **Names only the network knows stay on it:** single names like `router`, `.local`, `.lan`,
  `.home`, `.home.arpa`, `.internal`, `.corp`, and reverse lookups of local addresses.
- **It fails towards working.** A lookup the resolver doesn't answer in 2.5 s goes to the
  network's DNS server, as it would have; after three in a row, every lookup does for a
  minute. Lookups over TCP, which are rare, go to the network's server unchanged.
- **It checks itself.** Switched on, or at launch with it on, the app looks up a name that
  exists nowhere: an answer, even *no such name*, means lookups work. If none comes in three
  tries while the internet answers (a connection to a public resolver by number, which needs no
  lookup and no Local Network permission, #871; see [Privacy](privacy.md)), it switches itself off again and says why under
  the switch.
- **Updates switch it off and on again** around replacing the extension, with the filter (#278).
- Apps that encrypt their own lookups, like Chrome with Secure DNS, aren't affected; ECH is never
  touched.

## What it costs

Nothing you'd notice. Recording uses rows `nettop` already reports, and measured no extra
CPU. The record is kept as long as Usage History (**Keep history for** in Usage History's
settings) and cleared with it. The data that names servers adds about 5.5 MB to the download.
