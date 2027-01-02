# Architecture

NetworkMonitor is one menu bar process that runs `nettop` as a long-lived child. A
build signed with the Developer ID adds two parts macOS runs on its behalf, each allowed
once by you: a **content filter** (a system extension) for Connections, blocking and
Hotspot mode, and a **helper** (a launch daemon) for Hotspot mode's system settings and
UDP traffic accounting. It goes online for four things only: a [speed test](speed-test.md) you
start, the daily [update check](installing.md), the
[monthly country data](privacy.md#what-it-sends), and the weekly ad and malware lists
while they're on (#176).

## How data flows

```mermaid
flowchart LR
    subgraph mac["macOS"]
        PK["PKTAP, your own network only<br/>UDP packet headers"]
        K["Kernel byte counters<br/>sysctl NET_RT_IFLIST2"]
        N["nettop<br/>long-lived child, on a PTY,<br/>restarted if it dies or stalls"]
        P["NWPathMonitor<br/>route + configd: gateway MAC,<br/>DHCP lease"]
        E["Power source, Low Power Mode,<br/>display sleep, screen lock"]
    end

    subgraph app["NetworkMonitor"]
        S["Sampler<br/>InterfaceCounters → DeltaTracker → RateSmoother"]
        NS["NettopStream → NettopParser<br/>→ UDPUsageCredit → SampleSummary"]
        ID["AppIdentityResolver<br/>pid → outermost .app"]
        NW["NetworkIdentityWatcher<br/>+ MeteredHeuristic"]
        VM(["MonitorViewModel"])
        US["UsageStore<br/>usage.json"]
        H["UsageHistory<br/>history.sqlite → Export CSV"]
        M["MeteringController<br/>suppressors + journal + UpdateWatch"]
        F["FilterController<br/>rules, Ask Me"]
        SP["SpeedTestController<br/>networkQuality"]
        UP["UpdateController (Sparkle)<br/>GeoDataUpdater"]
        UI["Menu bar readout · Popover ·<br/>Main window · Settings"]
    end

    subgraph signed["Developer ID builds"]
        FX["Content filter<br/>system extension"]
        HP["Helper<br/>launch daemon"]
    end

    GH[("GitHub releases<br/>appcast, data")]

    K --> S --> VM
    N --> NS --> VM
    VM <--> ID
    P --> NW --> VM
    E --> VM
    VM --> US --> H
    H -->|"read by History<br/>and Connections"| UI
    VM --> M
    UI -->|"Save data on this network: on or off"| M
    M -->|"XPC, signature checked both ways"| HP
    PK --> HP
    HP -->|"optional UDP byte counts<br/>over signed XPC"| NS
    VM -->|"rules, and whether<br/>on a hotspot"| F
    F <-->|"XPC, signature checked both ways"| FX
    F -->|"server names,<br/>blocked connections"| H
    VM --> SP
    VM --> UP
    GH -->|"signed appcast<br/>and data"| UP
    UP -->|"each month's data"| F
    VM --> UI
```

**`MonitorViewModel` is the hub, and holds little logic of its own.** It owns the parts
and passes each one what it needs: the samplers' figures to the store, network changes
to Hotspot mode, nettop's processes to Connections. The decisions are made in the parts,
and each is tested on its own: `SampleSummary` folds a nettop sample into apps, servers
and LAN bytes; `MeteredHeuristic` decides what's a hotspot; `MeteringController`,
`UpdateWatch`, `FirewallPolicy`, `UsageStore` and `UsageHistory` keep their own state.
`AppDelegate`, in the thin `NetworkMonitor` target, owns the status item, the popover,
the right-click menu and the windows.

**Where the rest is described:**
- **Hotspot detection and its manual override:**
  [Hotspot mode](hotspot-mode.md#what-counts-as-a-hotspot). **Save data on this
  network**, on the Network page and in the popover, beats every check.
- **The data limit** (#1012): `DataLimitWatch` reads the network in use's total for the
  limit's month from Usage History every 30 seconds, only while that network has a limit, and
  posts the warnings. The limit, its start day and the last warning given are per network in
  `usage.json` (`dataLimits`).
- **How the helper is reached:** [Hotspot mode › The helper](hotspot-mode.md#the-helper).
  It's over XPC, the helper answers only NetworkMonitor signed by the team, and the app
  only talks to a helper signed by it.
- **The content filter and blocking:** [Connections](#connections-which-servers-each-app-talked-to)
  below.
- **What asks for permission, and what each permission unlocks:**
  [Privacy › Permissions](privacy.md#permissions).
- **Retention, pruning and Export CSV:** [Usage History](usage-history.md).
- **VPNs and several interfaces:** below. The total counts a tunnel's traffic once, on
  the physical interface, and a network is named after the interface carrying the
  default route, never a tunnel.

## Threads

| Queue | What runs there |
|---|---|
| main | `MonitorViewModel`, `UsageStore` and every write to it, `AppIdentityResolver` (it touches `NSWorkspace`), notifications, the UI |
| `com.networkmonitor.sampler` | reading the kernel counters, deltas and smoothing |
| `com.networkmonitor.nettop` | spawning `nettop`, reading its PTY, parsing |
| `com.networkmonitor.udp-usage` | requesting UDP counts from the helper and applying them to a sample |
| `com.networkmonitor.path` | path changes, the 2-second debounce, gateway lookup |
| `com.networkmonitor.history` | Usage History reads (writes happen on main) |
| `com.networkmonitor.speedtest` | running `networkQuality` and reading its PTY |

## Two sources, on purpose

### The kernel's counters: the total you can trust

Every 0.5 to 2 seconds (see [power profiles](accuracy-and-battery.md#battery)), the
sampler reads every interface's lifetime byte counters with
`sysctl(NET_RT_IFLIST2)`. These are the 64-bit counters `netstat -ib` shows.
`getifaddrs()` was rejected: its counters are 32-bit and wrap every 4 GiB, which had
already turned a true 5.52 GB into 1.23 GB.

- **Which interfaces count:** physical ones (`IFT_ETHER`), up, not loopback, and not on
  a short exclusion list: `awdl` (AirDrop, Sidecar), `llw`, `ap`, `bridge` and `bond`
  (which would double-count their members), `vmenet` (VM networking), `anpi` and `XHC`.
  VPN tunnels aren't `IFT_ETHER`, so encrypted traffic is counted once, on the physical
  interface.
- **Deltas never spike.** The first reading of an interface is its baseline and adds
  nothing; a counter going backwards (the interface was reset) re-baselines; an
  interface that disappears and returns starts again from a baseline. So the app never
  bills you for traffic from before it started.
- **The live rate** is an exponential moving average (α = 0.7) over a monotonic clock,
  snapping to zero when traffic stops so an idle Mac shows no ghost rate.
- **The VMs' interfaces are read too, apart** (`InterfaceCounters.readAll`, #856), for the
  *Virtual machines* row (`VirtualMachines.swift`). In each reading, a `vmenet`'s bytes out
  are its VM's download, up to what the counted interfaces received in the same reading, and
  its bytes in the VM's upload, up to what they sent. So a copy between the Mac and a VM, or
  between two VMs, which never crosses a counted interface, mostly drops out. The bucket
  keeps the sum apart from the apps (`NetworkBucket.virtualMachineBytesIn`), and Usage
  History in `vm_traffic`. Both are capped when read, never more than the internet bytes no
  app was counted for (`NetworkBucket.virtualMachines`, the `vm_credit` view, after #799's
  `download_credit`). So the total is untouched and the rows never add up to more. The bucket
  caps over its whole window and History hour by hour, so the live row can be a little more
  than History's sum when one hour's VM bytes overran what that hour had left.

The headline total doesn't depend on `nettop` at all. It was checked with `nettop`
suspended: a 20 MB download was recorded at 99.9% of the kernel's own count.

### nettop: who used it

macOS has no public API for network use per process, but it ships `nettop`, which works
without privileges, even for processes owned by root. NetworkMonitor runs **one
long-lived** `nettop`:

```
nettop -n -x -d -L 0 -s <1|3|10> -t external -J time,bytes_in,bytes_out
```

| Flag | Why |
|---|---|
| `-n` | Numeric addresses. The LAN/internet split needs the address, and a reverse DNS lookup would be the monitor generating traffic |
| `-x` | Raw byte counts |
| `-d` | **Delta mode.** Cumulative totals fall when sockets close, so diffing them under-counted browsers |
| `-L 0` | CSV output, unlimited samples |
| `-s N` | Seconds per sample, from the power profile. Each sample is a delta, so a longer interval changes freshness, not totals |
| `-t external` | "All defined non-loopback interfaces": Wi-Fi, wired, cellular, AWDL. Drops localhost chatter from dev servers, and also a proxy's tunnel (`utun`), which has no type: see [proxies and VPNs](#proxies-and-vpns) |
| `-J time,interface,bytes_in,bytes_out` | Only the columns read; `interface` says which connection rows are a tunnel's |
| no `-P` | `-P` collapses each process to one row and throws away the per-connection rows that carry the remote address |

### Proxies and VPNs

A proxy in TUN mode (Clash Verge's Mihomo, sing-box), a proxy set as the system's, and a VPN
carry every app's traffic and send it out as their own, so `-t external` credits all of it to
them (#356). Measured in a VM with Mihomo 1.19.34: a 30 MB download by `curl` through its
tunnel showed as 30 MB by `mihomo` and nothing by `curl`, with either TUN stack. Without
`-t`, `curl`'s socket is there, on `utun4`, with its bytes; as the system's proxy, on `lo0`
to `127.0.0.1:7890`.

`TunnelCredit` (`TunnelCredit.swift`) puts it back:

- **The carrier.** `TunnelCarrier`: a proxy by its executable's name (`mihomo`,
  `verge-mihomo`, `clash`, `sing-box`, `FlClashCore`, `xray`, `v2ray`, `hysteria`,
  `tun2socks`), or any Network Extension packet tunnel, an app extension's or a system
  extension's, from its Info.plist: in `Contents`, or beside the executable in an iPhone or
  iPad app's iOS layout (`Shadowrocket.app/Wrapper/…/PacketTunnel.appex/Info.plist`, #838).
- **A second `nettop`, with no `-t`,** only while a carrier moves traffic, stopped two minutes
  after it goes quiet. Of its rows it reads only two kinds: an app's bytes on a tunnel the
  main stream doesn't show, and an app's bytes over loopback to a port the carrier listens on
  (below 49152: the ports it connects from aren't a proxy's).
- **Credited, never more than the carrier moved** in the main stream's sample, each way: added
  to each app in proportion, and taken off the carriers. So the rows add up to what they did
  before, and what's left on the carrier is its own traffic and overhead. What isn't credited
  waits one more sample, as the two streams sample a moment apart.
- **A tunnel the main stream shows** is already the apps': its bytes only come off the
  carrier, so they're counted once. That's a Network Extension's tunnel, such as Shadowrocket's
  (#838): its utun has the Wi-Fi interface as its delegate, so `-t external` takes the app's
  socket on it, as well as the extension's on `en0`. Missed as a carrier (Shadowrocket as the
  iPad app, whose Info.plist wasn't read), Codex's 1.7 GB was Shadowrocket's 1.8 GB too. The
  two sides don't always land in one sample, so `TunnelCredit.Ledger` carries what's
  unmatched, each way in the only order it can happen. An upload reaches the tunnel first: what
  the carrier hasn't sent yet comes off its next traffic (after the apps behind its port are
  credited), for up to 10 s. A download reaches the carrier first: while an app is on a shown
  tunnel, what the carrier received and no app read yet is held off its row for one sample,
  and what an app reads of it then stays the app's; the rest goes back to the carrier. And an
  app's bytes no socket row explains (a connection that opened and closed between two samples)
  are the tunnel's in the share its sockets were, each way, this sample's or, with none, its
  last within 10 s (by pid and name). Its sockets include a wildcard peer's, which `servers`
  leaves out (`NettopRow.internetSocketBytes`). So the rows never add up to more than the
  carrier moved.
- **Network names it** (`MonitorViewModel.tunnelCarrierName`) for a minute after the last
  credit.

Checked end to end in the VM with the development build: through Mihomo's tunnel, a 10 MB
download was `curl`'s 10.4 MB; through it as the system's proxy, 10.2 MB. Connections and the
firewall see apps' own connections already; Usage History's servers stay the carrier's for
its share.

<a id="nettop"></a>How it's run matters as much as the flags:

- **stdout is a pseudo-terminal.** Through a pipe, `nettop` block-buffers and delivered
  one 16 KB block about every 30 seconds.
- **stdin is a pipe nobody writes to.** `nettop` polls stdin for keystrokes, and
  `/dev/null` is always ready to read, so with it `nettop` spun at about 140% of a CPU
  core forever. That was the battery drain reported in
  [issue #1](https://github.com/kevinabouhanna/NetworkMonitor/issues/1). With a blocking
  pipe it's well under 1%.
- **Read with `read(2)`**, not `FileHandle.availableData`, which raises an Objective-C
  exception Swift can't catch when the PTY closes.
- **The first sample is discarded:** in delta mode it's a cumulative baseline.
- **A sample is closed after 120 ms of quiet** rather than when the next header arrives,
  which would add a whole interval of latency (the first sample after launch took 2.05 s
  instead of 1.24 s).
- **Restarts back off** from 1 to 30 seconds if it dies or can't be launched, and the
  popover says per-app figures are paused until a sample arrives again.
- **A stall is a fault too** (#110). `nettop` writes a header every interval even when
  nothing moves, so five intervals without a sample, and at least 30 seconds, means it's
  hung, or a new macOS has changed its output so that no sample is recognised. Either
  way it's restarted. The first time, nothing is said; a second stall in a row, or
  output that arrives but can't be read, puts the paused line in the popover. The clock
  stops while the Mac sleeps, so waking up isn't taken for a stall. Changing the interval means
  restarting it, so it only changes with the power source or Low Power Mode, never with
  screen sleep or the popover.
- **Never orphaned.** Replacing it detaches its termination handler, sends `SIGTERM` and
  escalates to `SIGKILL`. Quit signals are routed through a normal quit. Any `nettop`
  left behind by a crash is reaped at the next launch. (A `pkill` of the app once left
  one holding 1.4 cores.)

### From process to app

Each `nettop` row is a process name and pid, followed by its connections.
`AppIdentityResolver` turns a pid into an app:

1. `proc_pidpath` gives the executable's path.
2. The **outermost** `.app` in that path is the app, so Chrome's dozen helper processes
   all become one *Google Chrome* row. Process names can't be keys: `nettop` truncates
   them to 15 characters.
3. **Copies of one app are one key** (#663), still a path: an iOS simulator install drops
   its device's and its install's random folders (`…/CoreSimulator/Home Control.app`,
   named *Home Control (Simulator)*); a copy outside `/Applications`, `~/Applications`,
   `/System` and `/Library` with the same bundle id and folder name as
   `/Applications/<name>.app` is that app when the app's team signed it, and otherwise
   one of its *other copies*, one key for them all (`<app path>\u{2}copies`): a bundle id
   is anyone's to write, and an app's rules hold only for its team's code (#202). An app
   macOS moved aside (`AppTranslocation`) and a simulator runtime's daemons drop their
   random folder. The filter files a connection by the same `AppKey`, reading a copy's
   bundle id and team from its own signature (the starting app's by its pid), as its
   sandbox may keep the copy's files closed. Rows stored apart before are folded once
   when the history opens, and today's totals at launch; a build deleted since is among
   the other copies, as who signed it can't be read.
4. A process outside any `.app` is **adopted** by its nearest ancestor that is one,
   walking up to 8 parent pids. So `node`, `git` or `curl` started from a terminal or an
   editor shows as a child of iTerm2 or VS Code instead of vanishing into System. A
   process's own path is tried first, so a helper that ships inside another app's
   bundle stays with that app.
5. What an app loads through **WebKit** is that app's (#761). Safari, Mail and any app with
   a web view each have a `com.apple.WebKit.Networking` of macOS's own, a child of `launchd`,
   so neither its path nor its parents say whose it is. macOS's responsible process does
   (`responsibility_get_pid_responsible_for_pid`, private, looked up once, 3 to 6 µs a call).
   It's asked only about Apple's own networking process, and believed only for a live app of
   the same account that started before it. Otherwise the bytes stay WebKit's. The content
   filter asks the same (`WebKitOwner`), so a rule on the app's row covers its pages, and a rule
   on WebKit itself still covers them all. An app started
   by its path in a terminal is the terminal's here, as macOS sees it. Days already stored keep
   their WebKit row, which can hold several apps' bytes.
6. Anything left (daemons, `kernel_task`) is **System**, one collapsed row, because
   `mDNSResponder` alone was measured at 263 MB against 6 MB for the top real app.

Rows with the same app merge, an app's total includes its children, and an app shows at
most four children: the top three, then *Other (n)* for the rest, so the numbers still
add up. pid → app lookups are cached and evicted when a pid disappears, because macOS
reuses pids.

### Internet, not your own network

Each connection's remote address is classified (`TrafficScope.swift`):

| Scope | Addresses | Effect |
|---|---|---|
| internet | everything else, including CGNAT `100.64/10`, and anything unparseable | counted |
| local unicast | `10/8`, `172.16/12`, `192.168/16`, `169.254/16`, loopback, IPv6 link-local and ULA | left out of app rows, **subtracted** from the total when on an interface the total counts |
| local multicast | `224/4`, broadcast, `ff00::/8`, and wildcard sockets on mDNS, SSDP, DHCP and similar ports | left out of app rows, **not** subtracted |

Multicast isn't subtracted because `nettop` over-reports it: `mDNSResponder`'s socket
listens on several interfaces at once and `nettop` bills its full count to each. Measured
claims came out at least 12.6 times what the interface physically carried. Anything
that can't be classified counts as internet, because **under-reporting is the one error
this app can't afford**.

A local connection comes off the total only on an interface the total counts, by its name
in `nettop`'s `interface` column (`InterfaceCounters.mayCount`, #855). Between this Mac and a
virtual machine on it, the bytes cross the VM's bridge (`bridge100`, `vmenet0`), which the
total leaves out, so taking them off lowered it: 40 MB for a 150 MB copy from a `mac-vm`
VM. The same held for AirDrop's `awdl0` and for a private address through a VPN's `utun`.

A process's bytes that no connection row explains (a socket that opened and closed between
two samples) are placed as its connection rows were over the last 30 s
(`UnlistedTraffic.swift`): the share that went to a LAN peer on an interface the total doesn't
count (the VM's bridge, AirDrop's) is left out of its row, the rest stays internet. A LAN peer
on Wi-Fi or Ethernet isn't taken as evidence: an app casting to a TV, or keeping a port open
on the router, also makes short internet connections, which would look local. The same copy, on a `lume` socket to the VM that closed within a
second, had put 100 MB in `lume`'s row. That estimate is never subtracted from the total.

The headline is then clamped, per direction:

```
internet = min(kernel, max(kernel − local unicast, sum of app rows))
```

It's never below what the app rows prove went to the internet, and never above what the
kernel counted. Without the clamp, a measured 90 seconds gave 367 KB of "internet" with
1,174 KB of app rows beneath it, which isn't an estimate but a contradiction.

### UDP sockets with no peer address

**The problem** (#753). An unconnected UDP socket shows as
`udp4 *:4000<->*:*`: bytes, and no address to classify, so all of it is internet. NoMachine's
media, some calls and remote desktops work that way. With the helper's daemon allowed, the
app asks it, while such sockets move more than 16 KB in a sample, how many bytes each socket
moved between two private addresses (`UDPUsageCredit`, `UDPUsageMonitor`), and takes that
much off, as local unicast. Details that mattered:

- **The filter is in the kernel** (`UDPObservation.filter`): UDP with both ends private. A
  capture of all UDP, 400 packets a second of it, cost 8.9% of a core in the helper and 4.8%
  in `tcpdump`; private only, read in batches, 0.4% and 0.3%. Idle, it isn't running.
- **Matched by process and port**, since a dual-stack socket is `udp6` to `nettop` and IPv4
  on the wire, and a socket that only receives may have no interface in `nettop`'s rows.
- **The daemon's counts only run up**, so asking takes nothing from another account's copy.
  A new `epoch` (the capture started, or too many sockets) means no comparison for one sample.
- **What was seen and not matched yet waits one sample**, the two being read a moment apart.
  Never more than was seen comes off, nor more than the socket moved, so what's left is
  internet: the first sample of a burst and anything the capture missed.
- **It starts again when the link changes** (#759), in the app: the first answer after it is
  only compared with. The watcher waits 2 s before it reports a change, and `tcpdump` holds
  a packet 0.1 s at most (7,980 of them in a VM, also with every core busy), so the old link's
  are all in that answer. And a sample that waited for the helper while the Mac moved to
  another network is left out of that one. A sample tagged with the last joined network
  can finish while the watcher says offline. `UsageStore` keeps it in that network's
  bucket. The provisional offline bucket holds traffic whose network is still unknown.
- **VPNs and proxies are left alone**: their socket to a gateway on your network carries
  other apps' internet traffic.

## A total per connection

**Telling networks apart.** A network is identified by its default gateway's hardware
address, stored as `gw:<mac>`. The gateway's IP comes from `route -n get default`, and
its address from configd (`ARPResolvedHardwareAddress` in the service's IPv4 state), then
`arp`. Its Wi-Fi name would need Location permission. The gateway address needs none,
tells apart two routers with the same Wi-Fi name, and stays the same while roaming
between access points. With no address (a captive portal, IPv6-only) it falls back to
the interface and the gateway's IP, `if:en0@172.20.10.1`. Path changes are debounced for
2 seconds, longer than a DHCP burst.

**Wi-Fi names** (`WiFiNames.swift`, issue #85). The name is a label, kept per network in
`usage.json` (`wifiNames`), first seen first. macOS 27 shares it only with Location
permission: without it CoreWLAN's `ssid()` is nil, configd's `SSID_STR` is empty and
`ipconfig getsummary` prints `<redacted>`. So the app asks with
`requestAlwaysAuthorization()` when the person turns names on, in the welcome window or
Settings (#134; macOS has no "while using"), reads
`ssid()` on the path watcher's queue once allowed, and evaluates the path again when the
answer changes. A name arriving for the network already in use is not a change of link,
so it doesn't re-baseline the counters. Releases are all signed with one certificate,
so the answer survives updates (issue #86); an ad-hoc build is a new app to macOS and is
asked again.

**Why configd** (issue #70). macOS 27 hides the ARP table from apps without Local Network
permission: `arp` run by the app answers "no entry" for a router a terminal can see.
From 27.0.1 until 1.9.7, every network on Wi-Fi therefore fell back to one key, `if:en0`,
and home Wi-Fi and an iPhone hotspot were one network. configd resolves the router
itself and publishes it to any process.

**Buckets** (`UsageStore.swift`). Each network has a bucket: kernel bytes, LAN bytes,
per-app totals, and when counting started.

- **Joining a different network** clears that network's bucket, even if it has
  figures from earlier today. The bucket you left keeps its figures until midnight.
- **Going offline is not a switch.** A Wi-Fi drop and a rejoin resume the same count.
  Bytes seen while offline are merged into the next network.
- **Relaunching** on the same network resumes, because the last network is saved. A
  lid closed in one place and opened in another is a real switch.
- **Midnight** (local, not a rolling 24 hours) clears every bucket. It's checked on
  every sample and on wake, because timers don't fire during sleep.
- **Reset Now** clears the current network only. Resetting all exists in code but isn't
  offered.
- **Counting since** is stored per bucket and shown in Settings, so a total is never
  read over the wrong window. The popover reads its figures from Usage History, from the
  period's start on every network (#449, `TodayGlance`); this counter is the Network
  page's, and the popover's Data total until History first answers.

**Saving.** `~/Library/Application Support/NetworkMonitor/usage.json`, written to a
temporary file then swapped in, about every 15 seconds and on every network change,
popover close, sleep and quit. A crash loses at most those 15 seconds; a torn write
can't corrupt it. Every field decodes as optional, so old files load after an upgrade,
and a file that can't be read starts the day afresh rather than blocking launch. Usage
History is written on exactly the same occasions; see [Usage History](usage-history.md).

## The menu bar readout

Two stacked lines, `↓` download in green (`#51FF70`) over `↑` upload in light grey
(`#E5E5E5`), the arrows' colours in the app icon.

- **Fixed width.** Each rate is a five-character number field and a four-character unit
  field in a fully monospaced 8.5-point font, so nothing beside it moves as the numbers
  change. A digits-only monospaced font let the width wander between 97 and 126 points.
  In bits the units are written `Kb/s` and `Mb/s` to stay four characters.
- **Drawn into an image.** `NSButton` lays out a two-line title with one-line
  assumptions and clipped the top line at every font size tried. Left alignment, because
  right alignment makes CoreText drop the trailing padding. Not a template image, which
  would lose the colours.
- **Redrawn only when the text changes.** Each redraw is a round trip to WindowServer;
  an idle Mac redraws nothing. While nobody can see the menu bar (display asleep, screen
  locked, another user's session in front), nothing is drawn at all, and the readout is
  redrawn and resampled the moment someone can.
- **Colours you choose.** Settings changes both lines (`MenuBarColors`). A colour
  is saved as sRGB `#RRGGBB`, and only while it differs from the default, so a later
  default reaches everyone who never picked one.
- **A speed test takes it over** at the same width, and holds the result for 8 seconds.
  It's drawn in the first of four pairs (cyan, pink, amber, violet) whose colours stay clear
  of both live ones, measured in OKLab: at least 0.15 for its download colour and 0.05 for
  its pale upload colour. With the default colours that's always cyan.

## App lifecycle

- **Startup** (`main.swift`): accessory activation policy (menu bar only, no Dock icon);
  three command-line switches for the scripts (`--unregister-login-item`,
  `--revert-metering`, `--metering-report`); a **single-instance guard**, since two
  copies would each run a `nettop` and double-count every byte; and quit signals
  (`SIGTERM`, `SIGINT`, `SIGHUP`) routed through a normal quit, so `nettop` is always
  stopped.
- **Menu bar, Dock or both** (#69, `AppPlacement`): the app starts as an accessory
  and `AppDelegate.apply(_:_:)` sets it up from the setting, and again whenever it
  or the Dock icon choice changes. The status item is hidden (`isVisible`), not removed, so it comes back where
  it was. One function, `settleActivationPolicy`, decides between regular and accessory
  for every case: a window open, Sparkle's update window, or Dock and Both modes, which
  never drop to accessory. In Dock or Both with **Dock icon: Speeds** (#523, `DockIcon`,
  kept per mode)
  the Dock tile's content view (`DockSpeedView`) is the whole icon, drawn on the app
  icon's grid, squircle and lighting (Scripts/make-icon.swift), light or dark with the
  Mac, with `MonitorViewModel.readout`, the same lines the menu bar draws, as the icon's
  arrows, figures cut to three significant figures, and units, as large as fit. The Dock
  is handed one 256 px picture whatever it's given (`NSDockTile` and
  `applicationIconImage` alike) and shrinks it to its size, so legibility comes from the
  figures' size and weight, with edges on whole pixels of that picture. It's drawn on the
  readout's own signal and at most once a second, and again when the appearance
  changes; `MenuBarColors.readable` darkens the speed colors on light (and lightens
  any too dark on dark) by OKLab lightness alone. The menu bar's readout is drawn when it's
  shown, in its bar's appearance (an `NSImage` drawing handler, never cached): on a light
  bar `MenuBarTints.onBar` darkens every colour to an OKLab lightness of 0.4, darker than
  the Dock's 0.5 so a light bar over a mid-grey wallpaper still reads at 3 : 1 (#672). With App icon the tile has no content
  view, so the Dock shows the app's icon. `applicationDockMenu` builds the right-click
  menu's items, with the speeds in words first when they're on the icon.
  `DesignShots --dock-icons <dir>` draws the icon at the Dock's sizes, light and dark.
- **Start at login** uses `SMAppService.mainApp`, which works with an ad-hoc signature.
  It replaced a hand-written LaunchAgent, which Login Items showed as a generic "exec"
  tile because macOS ignores `AssociatedBundleIdentifiers` without a Team ID. It's on by
  default, set exactly once, so turning it off is never undone: on a first launch by the
  welcome window as it closes (`LoginItemSwitch.settle`, #1038), so macOS's "Login Item
  Added" never comes before the question. There's no `KeepAlive`:
  **Quit** stays quit until the next login.
- **While a window is open** (the main window, or the welcome window), the app becomes a
  regular app with a Dock icon, a main menu (⌘W, ⌘,, ⌘Y, ⌘K, ⌘B, ⌘F, and View › Hide
  Sidebar, ⌃⌘S) and a ⌘-Tab entry, then goes back to menu bar only when the last one
  closes. Without that, revealing an auto-hidden menu bar activated another app, whose
  windows covered the main window with no way back to it.
- **The popover leaves the main window where it is** (issue #71). Activating the app for
  the popover brought the window forward over the app you were in, and AppKit makes it the
  main window for that whatever it's told. So it goes off screen until the activation
  has happened, which on macOS 27.2 is a moment after it's asked for (#233), and then back
  below the window that was in front of it (`WindowStack`). Esc or a second
  click on the item hands focus back to that app. ⌘-Tab, the Dock icon or a click on
  the window closes the popover and shows the window alone.
- **A click outside the popover closes it** (issue #728): one in another app through a
  global event monitor, one in the app's own windows through a local one, since a global
  monitor never hears those. The click goes on to the window. What opens from the popover
  (an ⓘ, a menu) and the menu bar's windows don't count (`PopoverClicks`).

### The auto-hidden menu bar

Several fixes exist only because of macOS's "Automatically hide and show the menu bar"
(issue #6):

- **The popover is anchored to an invisible window** placed over the status item when
  you click, because with the bar hidden the status item resolves off-screen and the
  popover re-anchored to the far left whenever its content resized.
- **The popover is semi-transient**, not transient: revealing the bar activates the
  previously frontmost app, which closed a transient popover. The app decides when to
  close it: on Esc, a click elsewhere, or switching to another app.
- **The menu bar is 30 points tall on macOS 27**, while `NSStatusBar.system.thickness`
  still says 22. The real height comes from the status item's own window, and keeps
  the main window's title bar clear of a revealed bar.

## Performance decisions in the UI

- **Live rates aren't `@Published`.** `@ObservedObject` invalidates on any change, so
  publishing them re-measured the hidden popover twice a second. A plain signal tells
  `AppDelegate` when the title changed.
- **The app list is rebuilt only while the popover is open.** Counting never stops;
  only showing it waits for someone to look.
- **The speed test's live readings** are a separate object from its phase, so the app
  list isn't rebuilt five times a second during a test.
- **The map's moving dots are a layer and an object of their own** (#182). Each sample
  updates `LiveCountries`, which only that layer watches, so neither the list nor
  the arcs redraw for it. The arcs' shapes, colors and timing are all in `MapArcs` (#979).
  Only the dots redraw 20 times a second, and only while a
  country is answering and the window can be seen.
- **The popover's height is computed** from the number of rows, not measured, so it
  never starts from zero and the list never strobes a scrollbar. The list stops at 372
  points, eight rows and part of a ninth, so the cut-off row says "more below".
- **The popover is 320 points wide whatever it shows** (#728). A row fills what the list
  gives it, and the list keeps clear of a scroll bar with a place of its own (17 points,
  with a mouse connected or Show scroll bars on Always) whether or not it scrolls. At a
  fixed 316 points beside that bar, a long list was wider than the popover, and SwiftUI
  centred the header on it: 6 points further left than with a short list.
- **Command Line Tools constraints**: no `@State` (it's an Xcode-only macro in the macOS
  27 SDK), so view state lives in small `ObservableObject`s. See
  [development](development.md#command-line-tools-quirks).

## Connections: which servers each app talked to

`nettop`'s connection rows carry the far end's address. The LAN split above uses them
to recognise local traffic, and since #111 the internet ones are kept too:

1. **`NettopParser`** adds each internet socket's bytes to its process row's `servers`,
   by address. A wildcard peer has no address, and its bytes count only through the
   process row.
2. **`MonitorViewModel`** folds the processes into apps, as it does for the popover, and
   hands `UsageHistory` each app's bytes by server.
3. **`UsageHistory`** stores them hourly, per visit to a network. Each app and server
   pair is stored once (`app_servers`, with the hour it was first seen), so the hourly
   rows (`server_traffic`) carry a small number rather than an app's path. An app keeps
   at most 500 servers by address in an hour; past that, a BitTorrent client's peers or
   a big call's are added up under `*`, so one app can't grow the file without bound.
   Servers are written in a transaction of their own, so a failure there can't cost
   Usage History its figures. Retention and **Clear History** cover them like the rest.
4. **`ServerDirectory`** names them when they're read: the country, and the network's
   owner and company, from DB-IP's data in `Resources/Geo`. Naming at read time means a
   newer copy of the data improves old records too. Its files are sorted range starts,
   memory-mapped, and found with a binary search, so a lookup reads a few pages.

5. **Connections**, a section of the main window (`ConnectionsWindowController`,
   `ConnectionsViewModel`, `ConnectionsView`, placed by `MainWindowController`), asks `UsageHistory.loadServers` for a span and the period's hourly
   totals, names the servers off the main thread, and groups them with
   `ConnectionsReport`, which is pure and tested. Grouping, narrowing and search only
   regroup what's loaded, so they answer at once. Each app's maker comes from its code
   signature (`AppMaker`).

6. **The content filter** (#128, `Sources/NetworkMonitorFilter`) is a Network Extension
   system extension, in the bundle at `Contents/Library/SystemExtensions/` only in
   Developer ID builds. `FilterController` installs it (`OSSystemExtensionRequest`),
   switches it on (`NEFilterManager`), and listens for what it saw over XPC on
   `GRQKG7M8CL.com.kevinabouhanna.NetworkMonitor.Filter`. Both ends check each other's code
   signature by team. Each new flow is allowed and reported in batches; its name goes to
   `UsageHistory.noteServerNames`, and `Company.named(byHostname:)` names the company,
   so a host's customer is no longer *Hosted on…*. Well-known sites go by the name they write
   (`SiteNames`: CNN, The Guardian); a rule made under the old one, *Cnn*, is read as theirs (#1041).

   **Names from the handshake** (#196). A flow to port 443 that arrives with no
   `remoteHostname`, as Chrome's do, gets a data verdict for its first outbound bytes, and
   `HandshakeName` reads the server name from the TLS ClientHello, or from QUIC's Initial
   packets, whose keys anyone can derive from the connection ID (RFC 9001 §5.2). Nothing
   is passed until the name is read or known to be missing, so each look starts at the
   flow's first byte however the offsets are counted; then one verdict lets the whole flow
   go, and after 2 seconds `update(_:using:for:)` lets it go regardless. The name arrives
   as a second `FlowReport`. The resolver's own flows (`mDNSResponder`) carry the name
   being looked up, not the server's, so they're reported without one, and the app takes
   no name from port 53 or 853 either. The contract between the two lives in
   `FilterProtocol`, Foundation only. It's offered, never switched on unasked: in the
   welcome window (`WelcomeWindowController`) on first launch, and by `WebsiteNamesRow`
   in Connections' settings and above Connections' list (#134). `FilterController`
   follows `NEFilterConfigurationDidChange`, so turning it off in System Settings shows.
   With features switched off (`FeatureSwitches`, #1045), `MonitorViewModel` takes their rules
   and lists out of the policy (`FirewallPolicy.without`), and tells `FilterController`
   whether anything on still needs the filter (`setNeeded`): when nothing does, it's switched
   off, marked as resting, and switched back on unasked once something does.
   At each launch with the filter on, it asks macOS to activate the extension in its own
   bundle: macOS keeps running the one it last activated, so without this an update never
   reached the filter (#136). It connects only once that request is through. Even so, a
   swap now and then left the new filter's launchd job with no Mach service, and every
   look-up failed until a restart (twice in six swaps): every version declared the same
   name, and the outgoing one could still hold it. So each build's name is its own,
   `…NetworkMonitor.Filter.<build>`, stamped by `bundle.sh` and read from the filter's
   Info.plist at both ends (#142).

7. **Blocking** (#114). `FirewallPolicy`, Foundation only, holds the rules, the mode and the
   decision, and `AppKey` the folding of an executable path into the app Connections lists
   it under, shared with `AppIdentityResolver`. The app keeps the rules (`FirewallRules`) and
   sends the filter a `FirewallPolicy` over XPC on connecting and after every change,
   hotspot state included; the filter stores it in its container and applies it from
   launch. For each new flow it works out the app keys from both audit tokens (the app the
   flow is for and the process making it), through `proc_pidpath` and the parent chain,
   which the sandbox allows; whether Apple signed it (`anchor apple`); the company, from the
   hostname or the address's owner; and the country. The country and owner tables live in
   the extension's bundle, which runs from `/Library/SystemExtensions`, and the app's
   `Resources/Geo` links to them there, so they ship once. With no rules and the default
   mode it looks nothing up. A blocked flow is reported with its rule and the app it was
   for (the app token's key, as the process may be gone), and Usage History counts it in
   `server_traffic.blocked`, beside the bytes, so Connections shows it through the same
   queries (`ServerMeasure`).

   **Names** (#247) are kept per app and address in `server_names`, never for an address
   alone: a CDN or a Google front end answers for many sites at one address, so another
   app's name for it would mislabel this app's bytes. An allowed connection's name counts
   for traffic and a blocked one's for Blocked, so a blocked name never titles bytes. The
   app is the blocked report's key, or else the process, while it runs, as nettop sees it.

   **Ask Me** (#129): a flow nothing decided gets `NEFilterNewFlowVerdict.pause()`, and the
   filter sends the app a `FlowQuestion` over XPC, one per app and company, holding every
   flow between them on it. The answer comes back as a `FlowAnswer` and the filter resumes
   them through the provider; with none in 30 seconds it resumes them allowed and says so.
   Answers are remembered by app and company: an hour for Allow Once, a minute for the
   others, until the rule the app makes arrives. With the app not connected, nothing is
   held. `AskController` shows the questions in a non-activating panel.

8. **The monthly data refresh** (#121). The *Data refresh* workflow converts DB-IP's new
   month on the 3rd, trying again on the 10th and 17th unless that month is already out,
   and `GeoDataBuilder package` compresses the tables (LZFSE) and signs a
   manifest of their sizes and SHA-256s with an Ed25519 key from the repository secrets. It
   publishes them as the `geodata` release, never marked latest. `GeoDataUpdater` checks
   at most daily while the data is from an earlier month, and never on a metered or
   constrained connection (`URLRequest` refuses those too). It verifies the signature
   against the public key in the app, then each table, opens them, and swaps the copy in
   `~/Library/Application Support/NetworkMonitor/Geo` whole. `ServerDirectory.newest`
   picks between it and the shipped copy by month. The filter gets the tables as open
   files over XPC (`applyGeoData`), keeps a copy in its container, and uses the newest
   from launch. Under Only Where I Allow and Ask Me, NetworkMonitor's own connections,
   checked against `FilterIdentity.appRequirement`, aren't held back, though a rule can
   still block them.

9. **Ads, trackers and malware** (#176). `FirewallPolicy` carries the lists that are on;
   `Blocklists` (in the same module) holds each list as sorted 64-bit FNV-1a hashes of its
   names, looked up for the name and each domain above it down to its site (`SiteName`).
   The filter adds the listed topics to each flow's facts, from its own name or the
   handshake's, and `decide` blocks after the rules. The *Blocklists* workflow runs
   `BlocklistBuilder` every Monday, checks the result with the test suite, and publishes it
   signed with the country data's key as the `blocklists` release. `BlocklistUpdater`
   fetches it weekly while the lists are on, and `FilterController.applyBlocklists` hands
   the filter the newest copy as open files, like the country tables. The app ships one in
   `Resources/Blocklists`. `ListBlockCount` counts what the lists blocked today from the
   filter's reports.

   **Downloaded lists** (#254). `ListLibrary` keeps the lists the app downloads on the Mac
   from their makers: `ListCatalogue`'s and any added by `https://` address
   (`ListSource.id(forURL:)` names one `url-…`). `BlocklistParser.read` turns a hosts file, a
   list of names or site-wide Adblock rules into names and exceptions; a `DownloadedList`
   holds both as `BlocklistTable`s, and the most specific name decides, so `@@||cdn.site^`
   carves out of `||site^`. Each is kept in `Application Support/NetworkMonitor/Lists`, and
   those switched on are written to one `Enabled.nmdl` file (`DownloadedList.encode`) that
   `FilterController.applyDownloadedLists` hands the filter as one open file; the filter keeps
   it in its container. `FirewallPolicy.downloadedLists` names those in use, only while a
   built-in list is, and `decide` blocks with `.downloadedList(id)` after the built-in ones,
   reported as `list:<id>`.

   **Trackers behind a site's own name** (#255). For a plain DNS lookup, over UDP or TCP (#321), while a
   list is on, the filter asks to see the first inbound bytes, the answer, and lets it go
   unchanged. `DNSAnswer.aliases` reads the CNAME chain from it (following compressed
   names, refusing loops), and `AliasMemory` keeps each name's chain for its TTL, at least
   five minutes and at most a day (#321), up to 20,000 names. `Firewall.listed` and
   `listedDownloaded` then match a connection's name and every alias it stands for, with
   an alias you never block (for every app or this one) counting only for the malware
   lists (#317, #321), and `FlowFacts.aliases` lets an *always block* on an alias block
   the name, so `metrics.example.com`, an alias of
   `example.com.sc.omtrdc.net`, is blocked as the ads list's `omtrdc.net`, with its app
   known. Lookups over DNS over HTTPS or TLS can't be read.

   **Encrypted lookups** (#291). The same system extension is also a DNS proxy
   (`DNSProxyProvider`, declared in its Info.plist with the `dns-proxy-systemextension`
   entitlement and outgoing connections in its sandbox). `EncryptedLookups` in the app
   configures it through `NEDNSProxyManager` and checks names still resolve after switching
   it on; the resolver's id travels in `FirewallPolicy.lookupResolver`, so it's there when the
   proxy starts. `Lookups` sends each UDP query to the resolver by address (no lookup needed
   to reach it) with `POST application/dns-message`, fixes the answer's ID, hands it to the
   filter's alias reading, and writes it back as though from the server it was sent to.
   `EncryptedDNS.staysOnNetwork` keeps local names on the network's server, and
   `EncryptedDNS.Fallback` sends lookups there for a minute after three failures. TCP lookups
   are relayed unchanged. The filter allows the extension's own connections before anything
   else. `FilterController` switches the proxy off and on around an update's swap, remembered
   in `lookupsOffForUpdate` in case the app quits partway.

10. **Updating itself** (#132). Sparkle 2.10.0, an exact SwiftPM dependency, linked by
   `NetworkMonitorCore` and carried in `Contents/Frameworks` by every build (`bundle.sh`
   re-signs it inside out, without its XPC services, which only sandboxed apps need).
   Developer ID builds get `SUFeedURL` (`releases/latest/download/appcast.xml`) and
   `SUPublicEDKey`. The Release workflow signs the disk image with the matching Ed25519 key
   (`Scripts/ed25519-sign.swift`, as Sparkle's `sign_update` does), writes the appcast
   (`Scripts/appcast.sh`, which refuses a key the app doesn't trust) and publishes both.
   `UpdateController` refuses a background check on a metered connection, and again before
   the download it would start (`shouldProceedWithUpdate`); a download already under way as
   the Mac joins a hotspot isn't stopped. A check refused that way is remembered
   (`updatesSkippedOnHotspot`, until GitHub answers, across launches) and goes ahead ten
   seconds after the connection is no longer metered, or at launch off one (#810), rather
   than a day later, when Sparkle would schedule the next one. It uses Sparkle's gentle reminders, since the app
   lives in the menu bar. **Install updates automatically** (#710) is Sparkle's own
   `automaticallyDownloadsUpdates`, never copied, so Settings, the welcome window and the tick
   box in Sparkle's window are one choice. Sparkle would install such an update when the app
   quits, which a menu bar app rarely does, so `willInstallUpdateOnQuit` takes it over:
   `installReadyIfQuiet` runs it once no titled window, modal or popover is open and no speed
   test is running or ended in the last five minutes (its result is in memory only), on each
   window, popover or menu closing and every minute; never with an uninstall or a change of
   the filter under way. Switched off meanwhile, or Get beta versions for a beta, it waits for
   Restart Now or for the app to quit; until it installs, Sparkle's session stays open and
   nothing newer is looked for, which Settings says. Settings' last check is the last appcast
   read (`updatesLastChecked`), not Sparkle's date, which counts attempts. `willRestart` remembers the
   section open as the app goes, for the new copy to open again within five minutes.

An app's servers can add up to a little less than its total: a socket that opened and
closed between two samples leaves no connection row. In a 30-second capture on the
development Mac, servers accounted for 95.4% of the apps' internet bytes.

Addresses are read the same way whatever wrote them: the family comes from the
protocol's last character (`tcp6`, `udp6`, `quic6`), an IPv4-mapped peer
(`::ffff:a.b.c.d`) is its IPv4 address, and `ServerDirectory` reads NAT64's
`64:ff9b::/96`, used on IPv6-only networks, as the IPv4 address inside it. Server names come from the
content filter (#128). Without it, a server is its address, and a network that hosts
other companies is marked as a host rather than taken for the company behind the traffic.

## Devices and the home server

Devices (#1062) reads AdGuard Home over its own HTTP interface, from `Sources/HomeServer`,
which is pure Foundation and knows nothing of the app:

1. **`HomeAddress`** takes what's typed. Plain http is only for an address that can be nowhere
   but at home, since the password goes with every question.
2. **`AdGuardHome`** asks: no redirects, no proxy, nothing cached. Each way it can fail is a
   `HomeError` of its own. `HomeBlocker` is what any other blocker has to answer.
3. **`HomeReader`** pages back through the query log to midnight once, then reads only what's
   new, and `HomeDay` adds it up per device. In memory only.
4. **`HomeLook`** finds names for devices the server has none for (#1089): one Bonjour question sent straight to
   each (`HomeNameQuery`), then its maker, from the prefix of its hardware address in the list
   AudioVideoBridging.framework carries. macOS 27 shows an app no neighbors, whatever it's allowed, so the
   helper reads them (`home-neighbors`). `HomeFacts` is what's kept per address: another hardware address there is another device.
   Virtual machines on the Mac that is the server are told by the bridge they're on (#1085).

`HomeServerController`, in the app, keeps the address in the preferences and the password in the
login keychain. It reads every 10 seconds while Devices is on screen, and over http only on the
network it was connected on, looked up afresh before each reading. A refused password stops it until someone asks again, as AdGuard Home
locks an address out after a few.

Changes (#1063) go through `HomeControl`, which `AdGuardHome` answers:

- **A site** is a custom rule, `||site^$important` with `client=` for one device, that `HomeRules`
  keeps between two marker lines. The server takes only the whole list, so it's read again
  just before each writing, and every other line goes back as it was. A list that can't be read is never written.
- **`HomeEditor`** then asks the server (`filtering/check_host`) whether the choice holds, a few
  times, since rules take a moment, and puts the rules back when it doesn't.
- **A service** goes on the server's own blocked-services list, the home's or the device's: as
  rules it can be 443 lines. A device's settings go back whole, with what the app doesn't know in them.
- **A pause** is timed by the server.

On a Mac that stays on (#1064), the app installs AdGuard Home itself:

- **`HomeSetup`**, in the app, has the helper allowed, downloads the version compiled into
  `HomeRelease`, checks it, and hands it to the helper, which checks it again: root never takes the
  app's word.
- **`HomeProgram`**, in the helper, unpacks it to `/Library/Application Support/NetworkMonitor/Home`, writes
  its first settings, and starts it as a launch daemon that runs as `nobody`, under `caffeinate -s`. It
  answers lookups on port 53 and has its page on 127.0.0.1 only. A new version keeps its settings and
  gets a new password. One that doesn't start is taken away again, or replaced by the one before.
  Only root and `nobody` may run the program, so no app can borrow what the filter lets through.
- **Its password** is made by the helper, stored hashed there, and passed to the app once for the keychain.
- **Its verbs have a queue and a lock of their own** in the helper: they take seconds, and Hotspot mode's must not wait.
- **The content filter** lets that one program through before every other rule (`AllowReason.homeServer`):
  held back, it can't answer the home, whatever this Mac's own settings are.
- **`self-heal` leaves it in place** when the app is trashed: taking it away would stop every device that uses it.

On a Linux PC (#1065), `Linux/home-server.sh` does the helper's part, and a code pairs the two:

- **The command fetches the script from `main`**, so every published version of the app runs the newest one. Its version of
  AdGuard Home and its first settings are the Mac's; `HomeCodeTests` fails when they part. The checksums for Linux are in the script.
- **The code** is the PC's address, a secret of 10 bytes, and a check byte, in base32. `HomeCode` reads it. The password is a hash
  of the secret. So is the name in the PC's own certificate, together with its public key: `AdGuardHome` takes that
  certificate and no other, and sends nothing before. What the code means can't change without a new number in the
  hashed texts, as older apps read it.
- **It answers on the PC's own address**, never on 0.0.0.0, so systemd-resolved keeps 127.0.0.53 and nothing of the PC's own
  lookups is touched. The price is that a new address stops it until the command is run again, which also makes a new code.
- **It runs as a systemd service** under a `DynamicUser`, with one right: ports under 1024. An update that doesn't
  start is replaced by the version before.
- **Try it in an Ubuntu VM**: [development.md](development.md#a-linux-pc-in-a-vm).

## The Data Today widget

The widget (#108) is a WidgetKit extension, `Contents/PlugIns/NetworkMonitorWidgets.appex`,
built by SwiftPM like the rest: `Sources/NetworkMonitorWidgets` is its entry point, linked
as Xcode links an extension (`-application-extension`, and `_NSExtensionMain` as its entry),
and `Sources/DataTodayWidget` holds what it draws, shared with the app and the tests.
`bundle.sh` gives it its Info.plist, the SDK keys Xcode would write, and the app's
language tables, and signs it before the app.

macOS runs it in a sandbox, so it reads nothing of the app's but one folder:
`DataTodayFeed`, in the app, reads today from `UsageHistory` (the same SQL as the Day
view, on the history's queue) and writes `today.json` and the top apps' icons there,
then asks WidgetKit for a new timeline. It does so at each quarter hour and at midnight,
and only while a widget is out, which it asks WidgetKit once a minute until one is, then
every half hour. The widget's timeline has an entry for now, one for when the figures
go stale (half an hour after they were taken), and one for midnight, when a new day
starts empty. `DataTodayContent` turns the figures into what each size says, pure and
tested; `DataTodayView` draws it. A click opens a `networkmonitor://` link, which the
app takes only in the forms `WidgetLink` writes.

## When something goes wrong

Each part fails on its own, and says so where you'd look, rather than taking the rest
down with it.

| What fails | What happens |
|---|---|
| `nettop` exits, can't start, stalls or can't be read | Restarted, backing off to 30 s. The popover says per-app figures are paused; the total carries on, since it never depends on `nettop` |
| `history.sqlite` can't be opened | Usage History is off, and everything else runs. Servers are written in a transaction of their own, so a failure there costs History none of its figures |
| The content filter isn't allowed, or this build has none | Connections, blocking and stopping every app's updater say so in setup and in their settings, with a way to turn it on. The rest works without it |
| The content filter goes quiet while it's on (#272) | After two minutes with no report, the app makes a test connection to 192.0.2.1 (a documentation-only address nothing answers), which a working filter reports at once. No report within 10 s: it reconnects and tests again; still nothing: it says so in the app, with how to switch the filter off and on, and goes on testing. It never does that itself on a network that works (#1096): macOS saves "off" before it has stopped the filter, skips an "on" that comes meanwhile, and once went on dropping every packet for 82 minutes. A test connection macOS refuses with *no route to host* while the Mac has an address isn't taken for "no network" (#1097): the filter is asked whether it runs, and if it doesn't, or macOS handed it connections it never reported, the app goes on to say so. If it runs, the refusals are counted: three in a row, about six minutes, and the app says this Mac's connections keep failing, without blaming the filter, as a router that's down looks the same (#1106). Test connections are kept out of the log and History |
| An update replaces the content filter (#278) | Taking over a running filter's session twice left macOS dropping every packet for minutes. The new version's app switches the filter off, has macOS replace it, and switches it on again, so the new filter starts a session of its own; rules stop applying for the few seconds it's off (up to 10 when the old filter, from before #1097, can't say it has stopped). If the app quits partway, the next launch switches it back on. For two minutes afterwards it checks every 5 s that the internet answers (a connection to a public address by number, which needs no Local Network permission, #871); if it answered before the swap and misses three in a row, it switches the filter off and on (#1096) |
| The filter is switched off or on, and macOS saves it without doing it (#1097) | `FilterSwitch` makes every such change, one at a time, and takes the filter's word, never macOS's: off waits until the filter says it has stopped (5 s when it can't say), and on until a *new* start of it says its settings are applied. An old start's answer doesn't count. Nothing within 20 s: it's switched off and the app says so, as unprotected is better than cut off. Switched off by hand meanwhile, it stays off |
| The helper daemon is switched on but can't start (#243) | At launch, before anything asks it, a new build checks it off the main thread and registers it again if needed (#238). Until that's done, and for a minute after it last failed to answer, verbs return at once instead of waiting; on the main thread one waits 5 s at most. Hotspot mode is re-applied once the check is done |
| The helper isn't allowed | Hotspot mode pauses what needs no helper. The Network page lists the rest as paused once you allow it |
| NetworkMonitor quits or crashes on a hotspot | Every change Hotspot mode made is in its journal, put back at the next launch before anything is decided afresh. If the app is gone, the helper's hourly self-heal job puts back what it changed |
| The monthly data or an update can't be fetched, or doesn't check out | Nothing changes: the copy in use stays, and the next check is the next day |
| The network flaps | Changes are debounced for 2 seconds, and going offline keeps the last verdict, so a phone that sleeps doesn't undo Hotspot mode every time |

## Testing and diagnosis

- **`make test`** runs about 600 tests in a small harness of its own (`Check.suite`,
  `Check.test`), since Command Line Tools has no XCTest. The pre-push hook runs it.
  Tests that need live traffic or a real `nettop` skip themselves on CI.
- **CI** (`build-and-test`, `universal`) builds, tests, bundles, and runs
  `Scripts/smoke-test.sh`, which fails if the app isn't still running five seconds after
  launch.
- **`--metering-report`** prints Hotspot mode's state without changing anything: the
  verdict, what's paused, the helper's status.
- **Console** has every failure the app logs, prefixed `NetworkMonitor:`.
- **The filter's connection** logs each step under the subsystem
  `com.kevinabouhanna.NetworkMonitor`, category `filter`: its state, connecting, losing
  the connection, the watchdog's tests and reconnects, each step of switching it (`switch:`), and each step of an
  update's swap with `net.necp.drop_all_level` around it. When it's quiet, `quiet:` and `silent:`
  say which start of the filter runs and when macOS last handed it a connection: recently, and
  the silence is between it and the app; not for minutes, and it's macOS's. The filter logs its
  own starts, stops (with macOS's reason) and applied settings under
  `com.kevinabouhanna.NetworkMonitor.Filter`, category `run`.
  `log show --last 1h --predicate 'subsystem == "com.kevinabouhanna.NetworkMonitor"'`
- **Launch arguments** point a development build at local test data, open a window, or
  pick a power profile: see [development](development.md#launch-arguments).

## Files and preferences

| Path | What |
|---|---|
| `~/Library/Application Support/NetworkMonitor/usage.json` | Per-network totals |
| `~/Library/Application Support/NetworkMonitor/history.sqlite` | Usage History, and the servers each app talked to |
| `~/Library/Application Support/NetworkMonitor/suppression.json` | Hotspot mode's undo journal |
| `~/Library/Application Support/NetworkMonitor/Geo/` | The country and network data downloaded since the app's own (#121) |
| `~/Library/Application Support/NetworkMonitor/Widgets/` | The Data Today widget's figures and app icons (#108), written only while a widget is out |
| `/Library/Application Support/NetworkMonitor/` | The helper's own records (root) |
| `/Library/PrivilegedHelperTools/com.kevinabouhanna.NetworkMonitor.helper` | The helper |

Preferences (`com.kevinabouhanna.NetworkMonitor`):

- **The menu bar and speed test:** `speedTestUnit`, `speedTestStyle`,
  `menuBarDownloadColor`, `menuBarUploadColor`.
- **Windows and the popover:** `connectionsLayout`, `welcomeShown`, `welcomeShownOutsideApplications`,
  `websiteNamesOfferClosed`, and the popover's period and groupings (`popoverPeriod`,
  `popoverDataGrouping`, `popoverConnectionsGrouping`, `popoverAdsGrouping`).
- **History and Connections:** `historyRetention`, `firewallMode`, `firewallRules`,
  `geoDataUpdates`, `geoDataLastChecked`.
- **Hotspot mode:** `meteringEnabled`, `meteringExcludedItems`, `meteringUpdateSightings`,
  `meteringUpdatesInHistory`, `helperOfferedForBuild`.
- **Features** (#1045): `featuresOff`, the ones switched off (absent until someone chooses),
  `featureAdsAwaitChoice` while setup's own choice left Ads and Trackers off, and
  `filterRestingUnneeded` while the content filter is off because nothing on needs it.
- **Start at login:** `hasConfiguredLoginItem`.
- **Menu bar, Dock or both:** `showIn` (`menuBar` when absent; `-showIn dock` as a
  launch argument tries it for one run), and what the Dock icon shows in each mode:
  `dockIcon` in Dock (`speeds` when absent) and `dockIconInBoth` in Both (`appIcon`
  when absent); `-dockIcon appIcon` and `-dockIconInBoth speeds` likewise.
- **Updates:** Sparkle's own `SU…` keys, `updatesIncludeBetas`, `updateInstalledByItself` (the
  version a card has yet to say installed) and `reopenAfterUpdate`.

`powerProfile` is read only as a launch argument, never stored.
