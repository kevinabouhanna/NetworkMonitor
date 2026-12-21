# Accuracy and battery

English · [简体中文](zh-Hans/accuracy-and-battery.md)

## The total is the one to trust

**Your speed and connection total come straight from the kernel's own byte counters,**
and run all the time. Checked against the kernel across three independent transfers:

| Transfer | Recorded vs the kernel's own count |
|---|---|
| 10 MB download | 100.2% |
| 50 MB download | 100.0% |
| 6.5 MB, sustained over 15 seconds, to look for lost samples | 99.6% |

The kernel's figure is a little above the payload because it includes TCP, TLS and HTTP
overhead, which is real traffic you pay for. The live rate tracks to within 0.4%.

**Per-app rows won't quite add up to the total, and shouldn't.** The kernel counts
everything on the wire, including overhead that belongs to no app; `nettop` counts what each
app's sockets moved. In the 50 MB test, `curl` was credited with 94.8% of the kernel's
figure, and the rest was wire overhead. The final second before you quit is never
completed either. So the big total is the one to trust; the rows tell you where it went.

**A process that comes and goes between two samples may not get a row.** `nettop` reports
the processes alive when it samples, every 1 to 10 seconds depending on the power
profile. A socket that opens and closes in between still reaches its process's row, but a
process that starts and ends in between may never be named. Its bytes are still in the
total, so the rows add up to a little less: the popover and History show no line for the rest,
and only the CSV lists it, as *Not attributed to an app*.

**With iCloud Private Relay on, the content filter counts what apps download.** Private
Relay carries Safari's traffic through Apple's servers, where `nettop` can't tell which app it
belongs to. With the content filter on, what it saw each app receive goes to that app's row,
taken only from bytes no app was credited with, so the total stays the same (#821). What apps
send over Private Relay can't be counted this way, since macOS's own count of it is wrong, so
it stays in the total with no app's row (*Not attributed to an app* in the CSV), as do
downloads while the content filter is off.

## Internet, not your own network

Mirroring your screen to an Apple TV, Time Machine to a NAS, a Plex stream from your own
server: they cross your Wi-Fi but cost no internet data, so they're left out. AirPlay through
a router alone can move 4 to 13 GB an hour, which would otherwise swamp the day.

Every connection's other end is checked: private addresses (`10/8`, `172.16/12`,
`192.168/16`, link-local) are your own network; everything else, and anything that can't be
read, is internet. Under-reporting is the one error the app can't afford, so ambiguity counts
as internet. [Architecture](architecture.md#internet-not-your-own-network) has the details,
including why multicast is never subtracted and why the total is clamped between the app
rows and the kernel's count.

A connection that opens and closes between two of `nettop`'s samples leaves no address to
check, only bytes in its app's row (#855). Those are placed as the app's other connections
were over the last half minute: what went to a virtual machine on your Mac, or over AirDrop,
is left out of its row, the rest stays internet, and the total keeps them all. And only what crossed an interface the
total counts comes off it: traffic to a virtual machine on your Mac, or AirDrop's, was never
in the total.

Some UDP apps talk to several peers through one socket, so `nettop` may omit the remote
address (#753). When [the helper](hotspot-mode.md#the-helper) is enabled, NetworkMonitor
leaves out the traffic it confirmed stayed on your own network, even if the same socket also
uses the internet. Traffic it can't classify still counts, and so do the first moments after
such traffic begins.

Without the helper, all of it counts as internet. So once at least 1 MB of such traffic in the
current total went uncounted for want of the helper, the popover says under the total
**The total may include your own network**, with an **Allow Helper** button (#848). Not all of
it need be your own network's, since a call can reach the internet the same way, hence *may*.
The line goes once the helper is on (what was counted before stays in that total), and starts
again with the total or on another network. With Hotspot mode off,
the Network page offers the helper too, in a section of its own
([the helper](hotspot-mode.md#the-helper)).

## Through a proxy or a VPN

A proxy such as Clash Verge (Mihomo) or sing-box, in its TUN mode or set as the system's
proxy, carries every app's traffic, and so does a VPN. macOS then sees one app on the
internet, the proxy, and that's all it would show (#356).

NetworkMonitor sees which app sent each connection into the proxy, through its tunnel or its
port on your Mac, and counts those bytes for that app. The proxy keeps only what it adds
itself: its own connections and its overhead. While it does, **Network** says *Traffic through
Clash Verge: Counted for each app*. Your total doesn't change: it comes from the network
interface, which counts every byte once.

It's never more than the proxy moved, so the apps can't add up to more than before. It
starts a second or two after the proxy starts carrying traffic, and stops two minutes after
it goes quiet; meanwhile a second copy of `nettop` runs, about as much CPU again as the first.
The servers in Usage History stay the proxy's for its share.

A VPN app such as Shadowrocket carries the traffic in its own tunnel, and there macOS shows
each app's connections through the tunnel as well as the tunnel's own. So those bytes come off
the VPN: counted once, as the app's (#838). The two sides don't always arrive at the same
moment. The VPN may take an upload at once and send it on over the next few seconds, or get a
download a moment before the app reads it. NetworkMonitor matches them for up to ten seconds,
including a connection too short for macOS to list, so the VPN's own share can show a second
or two late. Shadowrocket is recognised whether it's
installed as the Mac app or as the iPad app.

## Virtual machines and containers

A virtual machine on your Mac (another macOS, Linux or Windows running inside it, with UTM, Parallels,
lume or Tart) reaches the internet through your Mac's Wi-Fi or Ethernet, but not through your
Mac's apps (#738). Measured with a 200 MB download inside a VM on macOS's shared networking:

- **The total and the menu bar's speed include it, once.** They come from your Mac's own
  network interface. The VM's side of it (`vmenet`, `bridge`) is left out on purpose, as it
  would count every byte again.
- **It has a row of its own, *Virtual machines*** (#856). Nothing on your Mac made those
  connections, so no app's row has them: in that hour, the apps had 31 of 423 MB. Each
  running VM has its own network connection to your Mac (`vmenet`), and the row is what
  those carried while your Mac's Wi-Fi or Ethernet carried as much, every second. A copy
  between your Mac and a VM, or between two VMs, crosses the VM's connection but not your
  Wi-Fi or Ethernet, so it isn't in the row. And it's never more than the bytes no app was
  counted for, so the total doesn't change and the rows still add up to it or less. All
  the VMs share the one row: macOS doesn't say which program each connection belongs to.
  A copy between your Mac and a VM while something else no app was counted for crosses your
  Wi-Fi (a call, say) can still put some of that here.
- **Connections doesn't list its servers,** and **blocking doesn't reach it:** the content
  filter, the ad and tracker lists, Enhanced ad blocking and your rules only see connections
  your Mac's own apps make. Ads inside the VM play, and aren't counted in Ads blocked. To block
  them there, use a blocker inside the VM.

Some VMs and containers make their connections through a program on your Mac instead, and
then show under it like any app, in Connections too, and can be blocked as it: Docker Desktop
(as Docker), UTM with *Emulated VLAN*, and possibly Parallels' *Shared Network*. These weren't
measured.

**Copying files between your Mac and a VM is your own Mac's traffic, not internet,** and
counts as neither (#855). It crosses the VM's side of the network, which the total leaves
out, so nothing comes off the total for it, and it doesn't go to the VM program's row (lume,
UTM…), even when the copy is over before macOS lists its connection. Replayed from the
measurements: 150 MB from a VM to the Mac had put 110 MB in `lume`'s row and taken 40 MB
off Today's total; now it adds nothing to either.

## Why it won't match Activity Monitor

Activity Monitor's Network tab counts bytes since each process **started**, often days ago.
NetworkMonitor reports what it saw today, this week or this month, from the period's start,
and on the Network page what it saw on the connection you're on, since you joined it or
since midnight. Neither is wrong; they answer different questions.

## Battery

NetworkMonitor samples less often when it can, and never counts less. Both sources report
the bytes moved **between** samples, so sampling less often changes how fresh the figures
are, not how complete. There's nothing to configure, and **Settings › Sampling**
says which mode is in force.

| | Readout updates | App list updates | While nobody can see the menu bar |
|---|---|---|---|
| **Plugged in** | every 0.5 s | every 1 s | counters every 5 s |
| **On battery** | every 1 s | every 3 s | counters every 10 s |
| **Low Power Mode**, plugged in or not | every 2 s | every 10 s | counters every 15 s |

With **Refresh speeds every** (Settings › Appearance, Live speed) set to a number of seconds (#808), the readout
updates at that interval instead, in every mode, and each figure is the average over it;
the rest of the table stays as it is.

"Nobody can see the menu bar" means the display is asleep, the screen is locked, or another
user's session is in front. Then the readout isn't drawn at all, and it catches up the moment
someone can see it.

Measured on an M1 MacBook Air with its own everyday background traffic, two minutes each,
the app and its `nettop` together:

| | Share of one CPU core |
|---|---|
| Plugged in | 2.68% |
| On battery | **1.19%** |
| Low Power Mode | **0.53%** |
| On battery, with nobody watching | **0.47%** |

Most of the app's own share is drawing the menu bar readout. Over a day, Activity Monitor's
12-hour power figure puts it alongside other menu bar utilities that run all the time.

### The drain that was a bug

Early versions cost about **1.4 CPU cores**, and switched per-app tracking off on battery
because of it. The cost turned out to be a bug, not a price. `nettop`, the tool macOS
provides for per-app numbers, polls its input for keystrokes. It was given an input that's
always "ready" (`/dev/null`), so it spun on an empty loop forever. Given an input that waits
properly, the same data cost **0.55% of a core**, 256 times less, and arrived just as fast.

The fix also showed that switching tracking off on battery was backwards: it turned
attribution off exactly where it matters, on a phone's hotspot. One hotspot session showed
25.4 MB on the interface against 1.1 MB attributed to apps. So per-app tracking now always
runs, on every network and on battery.

[Development](development.md#measuring-power) shows how to measure a profile without
unplugging.
