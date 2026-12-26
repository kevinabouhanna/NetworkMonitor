# Privacy

English · [简体中文](zh-Hans/privacy.md)

NetworkMonitor measures how much data moves, never what it is. Nothing it learns
leaves your Mac. What you don't use, you can [turn off](features.md#turning-a-feature-off): it
then records and downloads nothing for it (#1045).

## What it reads

- **Byte counters per network interface**, from the kernel (`sysctl`), for the live
  speed and the connection total.
- **Bytes per process and connection**, from macOS's own `nettop` tool, for the app
  list. It sees which process moved how many bytes, and the address of the other end:
  whether it was on the internet or on your own network, and which server it was. It
  never sees the contents of any traffic. It also tells which connections another device
  opened to this Mac, from the ports macOS says each app is listening on (#955).
- **UDP packet headers on your own network, only with
  [the helper](hotspot-mode.md#the-helper) switched on** (#753). Some apps, such as remote
  desktops, use sockets that don't say where their traffic goes, so it would count as
  internet. While one moves data, the helper runs macOS's own `tcpdump` with a fixed filter
  that only lets through packets between two addresses on your own network; packets to or
  from the internet never reach it. It counts bytes per socket, tells the app those counts
  and nothing else, writes nothing to disk, and stops two minutes after the app last asked.
- **Which app asked for a background download** (#767): when a download macOS's download
  service (`nsurlsessiond`) did for an app ends, the app reads that service's own
  connection-closed lines in macOS's log, for the few seconds around it, to learn the
  app's name. Only those lines, only then, and nothing is kept but the name on the row:
  the app's, or the client's name as the log gives it when no app is found for it (#898).
- **The default gateway's hardware address**, to tell one network from another (see
  [how it tells networks apart](features.md#a-total-per-connection)). It comes from
  macOS's own network configuration, which needs no permission.
- **The Wi-Fi network's name**, to show it in Usage History instead of *Wi-Fi · 3f2a*.
  macOS shares it only with Location permission, so NetworkMonitor asks for that.
- **Which country your Mac is in**, for where the Connections map's lines start (#231),
  only while the map is on screen and at most every ten minutes. From Location, once
  you've allowed it for Wi-Fi names (it's never asked for just for this): the place is
  turned into a country on your Mac, with the map's own outlines, not Apple's address
  lookup, which would send it to Apple. Only the country is kept, and only in memory.
  Without Location, the country of your Mac's own internet address when it holds one
  the internet sees (behind a home router it doesn't, and no outside service is asked),
  then your Mac's Region setting.
- **The installed apps' update settings**, only when you switch on
  [Hotspot mode](hotspot-mode.md), to know what it can pause and to put it back.

`nettop` runs with `-n`, so it never looks up host names. Looking them up would itself
send traffic.

## What it sends

Six things, and nothing else:

- **The speed test, when you start it.** It runs `networkQuality`, the tool Apple ships
  with every Mac, against Apple's own test servers.
- **Once a month, the country and network data** (#121). DB-IP publishes a new month at
  the start of each, and the app downloads it from this repository's `geodata` release on
  GitHub: a signed manifest and two compressed tables, about 5.5 MB. It's the same file
  for everyone, so it says nothing about which servers your Mac talks to; GitHub sees
  your IP address and that this Mac runs NetworkMonitor.
  - It checks at most once a day, and only while its data is from an earlier month.
  - Never on a hotspot, a metered connection or in Low Data Mode.
  - It's used only if the manifest's signature checks out against the key built into the
    app, and each table's size and SHA-256 match. Anything less keeps the copy already
    there.
  - On by default. Switch it off with **Update them monthly** in Connections' settings.

- **Once a week, while you've switched them on, the ad, tracker and malware lists**
  (#176), from this repository's `blocklists` release: a signed manifest and two
  compressed lists, about 0.6 MB. The same file for everyone, signed with the same key as
  the country data, never on a hotspot, and used only if the signature and each list's
  size and SHA-256 match. Off until you switch the lists on; then **Update the lists
  weekly**, in Ads and Trackers' settings, switches the download off. The app ships with a copy, so the
  lists work without it.

- **Once a day, whether there's a newer version** (#132). Sparkle, the updater many Mac
  apps use, fetches the newest release's appcast from GitHub, a small file listing that
  version. GitHub sees your IP address and which version of NetworkMonitor asked. Never
  on a hotspot or metered connection, unless you choose **Check for Updates…**. An update
  downloads and installs only when you say so, or by itself with **Install updates
  automatically** on (#710), which it isn't to begin with; either way, only if its disk image
  is signed with the key built into the app. Switch the daily check off with **Check for updates
  automatically** in Settings. With **Get beta versions** on (#585), it fetches the beta
  appcast instead, from the same place on GitHub.

- **Your internet address, only once you've turned it on** (#803): **Show** in the popover's
  Network view, after it says what it asks and of whom, or **Look up the internet address**
  in Network's settings. Behind a router, only an outside service can tell the address
  websites see, so the app asks Cloudflare's trace at `one.one.one.one` (1.1.1.1): no
  account, no key, no cookies. Cloudflare learns that address, as every website does, and
  that this Mac asked; nothing else. Once on each network you join, never on a hotspot, a
  metered connection or in Low Data Mode, and the answer is kept in memory only. Its country
  and provider come from the country data already in the app. Off to begin with. This Mac's
  own address on the network is read from the Mac and sends nothing.

- **Whether the internet answers, only to check itself** (#871): while **Encrypt lookups**
  checks names still resolve with it on, and for two minutes after an update replaces the
  content filter, the app opens a connection to a public resolver by its number (1.1.1.1,
  9.9.9.9, 8.8.8.8 or 223.5.5.5, port 443) and closes it at once. Nothing is sent over it. It
  replaces pinging the router, which macOS counts as using the local network.

- **Your home server, only once you've connected one** (#1062): while [Devices](devices.md) is on
  screen, the app asks the AdGuard Home you typed the address of for its state, its named devices
  and today's lookups, with your user name and password. Only that address, and without https only
  at home, on the network you connected it on. The answers are kept in memory only. When you
  block, allow, name or pause something there (#1063), it sends the server that change.
- **The devices in that list, for their names** (#1089): while Devices is on screen, and only at home, it asks
  each one what it calls itself, with one small packet that goes to that device and nowhere else. With the helper on, it also reads which hardware
  address is behind each, for the maker's name, from a list macOS comes with. What it learns stays on this Mac.

- **A home server on this Mac, only if you set one up** (#1064): **Install** and **Update** download
  [AdGuard Home](devices.md#set-up-on-this-mac) from GitHub, and the app asks it for the state of your home as above.
  AdGuard Home is a program of its own. It sends what your devices look up to Cloudflare
  (encrypted; unencrypted to 1.1.1.1 when that doesn't answer), and gets its list from AdGuard. It
  asks nobody about updates, and removing it stops all of it.

- **A home server on a [Linux PC](devices.md#set-up-on-a-linux-pc), only if you set one up** (#1065): the command you
  run there fetches its script and AdGuard Home from GitHub, and `curl` or `openssl` from the PC's own software source if they're
  missing. The app sends that PC the same questions as above, encrypted, and no password until it has recognized it by its code.
  AdGuard Home does there what it does on a Mac.

There is no analytics, no telemetry, no crash reporting and no account.

Other speed test services were considered and turned down. One of them publishes
every result, with the tester's IP address, as open data.

## What it stores, and where

Everything stays on your Mac:

| What | Where |
|---|---|
| Totals for each network you've joined | `~/Library/Application Support/NetworkMonitor/usage.json` |
| Usage History, by hour, app and network, including the address of each server an app talked to, and of each device that connected to this Mac | `~/Library/Application Support/NetworkMonitor/history.sqlite` |
| How to undo what Hotspot mode changed | `~/Library/Application Support/NetworkMonitor/suppression.json` |
| The country and network data downloaded since the app's own (#121) | `~/Library/Application Support/NetworkMonitor/Geo/` |
| Today's figures for the Data Today widget, and the icons of today's top apps, while a widget is out (#108) | `~/Library/Application Support/NetworkMonitor/Widgets/` |
| The content filter's copy of your rules and of that data | its own container, which macOS removes with it |
| The helper's own undo records (only with the helper) | `/Library/Application Support/NetworkMonitor/` |
| Your settings, with your home server's address and user name, and the names found for your devices (#1089) | the app's preferences (`com.kevinabouhanna.NetworkMonitor`) |
| Your home server's password, or its code (#1062, #1065) | your login keychain, as *NetworkMonitor home server* |
| AdGuard Home, its settings and seven days of your devices' lookups, only if you set it up on this Mac (#1064) | `/Library/Application Support/NetworkMonitor/Home/` |
| The same on a Linux PC, only if you set it up there (#1065) | on that PC: `/var/lib/private/networkmonitor-home` and `/usr/local/lib/networkmonitor-home` |

The speed test works in a temporary folder that is deleted as soon as the result is
read. The last result is kept in memory only, and dropped when you change network.

**Clear History**, in Usage History's settings, deletes Usage History, servers included, and the
**Keep history for** setting applies to them too.
[Uninstalling](installing.md#uninstall) deletes all of it.

## Naming servers without asking anyone

A server's address says nothing to a person, so NetworkMonitor names it: the country it's
in, and the company whose network it belongs to. The answers come from DB-IP's free
databases, shipped inside the app and refreshed once a month (see
[What it sends](#what-it-sends)). Nothing is looked up online: asking a service about each address would tell
it every server your Mac talks to. The data is
[IP geolocation by DB-IP](https://db-ip.com), under
[CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

## Permissions

- **Location, to read the Wi-Fi network's name**, and then also to find your country
  for the Connections map (#231). Offered in the welcome window when the
  app first opens, and in Settings after that (#134). Leave it off and
  everything works, with networks named like *Wi-Fi · 3f2a* and the map starting from
  your Mac's Region setting.
  Updates keep the answer: every release is signed with the same Developer ID.
  Updating from 1.13 or earlier asks once more, because that signature is new (#119).
- **A content filter, only if you allow it** (#128), in the welcome window or
  Connections' settings. It's the part of macOS made for apps like this one: it sees
  each connection as it opens, the process that opened it and the server's address and
  name, and tells NetworkMonitor, which keeps the name with that server in Usage History.
  When an app connects by address, as Chrome does, it reads the site's name from the
  connection's opening handshake, where it's sent for the network to read, and nothing
  after it (#196). It blocks only what you block (#114), never sees the contents of any
  traffic (unless you switch on Enhanced ad blocking, below), and sends nothing anywhere. macOS asks you twice to allow it; System Settings › Network › Filters
  switches it off, and Uninstall removes it.
- **A proxy and a certificate, only if you switch on Enhanced ad blocking** (#685), in Ads
  and Trackers' settings. To remove the ads inside pages, it opens your browsers' secure
  connections on this Mac, through a certificate made for this Mac only, whose key never
  leaves its System keychain. It reads pages only to remove their ads, keeps and logs none
  of their contents, and sends nothing anywhere. It never opens banking, health, government
  or payment sites, sites you always allow, or apps that refuse the certificate. macOS asks
  for your password to trust the certificate; switching it off asks
  for the password again and deletes the certificate and its key. See
  [Enhanced ad blocking](connections.md#enhanced-ad-blocking).
- **Notifications**, to tell you when a new device reaches this Mac (#955), and when a network's [data limit](hotspot-mode.md#a-data-limit) is
  at 80% and used up (#1012). macOS asks the first time one is due, or when you set a limit. Say no, or switch it off in Connections' settings, and a line in
  Connections and the popover still says it; what's left of a limit stays on the Network page.
- **Local Network, only if you have a [home server](devices.md)** (#1062): macOS may ask the first time the
  app reaches one on another computer, or asks your devices their names (#1089).
- **Nothing else, normally.** no Accessibility, no Full Disk Access.
- **A helper, once, if you choose it.** Switching on Hotspot mode offers a small helper, and
  so does **Allow Helper…** on the Network page with Hotspot mode off (#848),
  which macOS lists under NetworkMonitor in System Settings › General › Login Items &
  Extensions for you to switch on (#131), which macOS may confirm with your password or
  Touch ID. It answers only NetworkMonitor, checked by its
  developer's signature, and can do a fixed handful of things and nothing else: Hotspot
  mode's changes, and counting [what stays on your own network](#what-it-reads) (#753); see
  [Hotspot mode](hotspot-mode.md#the-helper). One approval covers both. Leave it off, and
  everything except the parts that need it keeps working. A build from source, without a
  Developer ID, asks for your
  password instead.

## The browser extension

NetworkMonitor's extension for Chrome and the browsers built on it
([The browser extension](connections.md#the-browser-extension)) collects nothing.

- **What it downloads:** EasyList and EasyPrivacy, from `easylist.to`, once a week. The request
  is the same for everyone, with no account or identifier.
- **What it reads:** the classes and ids in a page, inside the browser, to choose what to hide.
  Chrome blocks requests itself, from the rules the extension gives it; the extension learns
  only which requests Chrome refused, to list them in NetworkMonitor's log.
- **What it sends:** nothing beyond your computer. With NetworkMonitor for Mac installed, it
  talks to the app through a small helper the app puts on the Mac, and a socket only you can
  open: your rules, the pause, and the sites it blocked, with the page each was on.
- **What it stores:** the lists' rules, your rules, and when the lists were last downloaded, in
  the browser's storage for extensions. Removing the extension removes them.

## Why it isn't in the App Store

App Store apps must be sandboxed, and a sandboxed app can't run `nettop`, which is the
only way macOS offers to see network use per app.
