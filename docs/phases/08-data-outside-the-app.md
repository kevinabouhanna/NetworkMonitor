# Phase 8: Your data outside the app

**Milestone:** Phase 8: Your data outside the app · **Status:** Later

**Goal:** NetworkMonitor's numbers where people already are: on the desktop, in Terminal, or
asked in plain words, or for the whole network from the router. The widget is done, data used
in the menu bar is done, and the other four are ideas, each starting by deciding who it's for
and what it should do.

## The plans

- **Data Today, a widget with today's data** (#108), done in 1.38.0: today's figure, its hours as
  bars and the busiest one; the medium size adds the top apps and a usual day by this time, the
  large one the last seven days and ads blocked. Of the two designs Kevin asked for, the day hour
  by hour; totals only, no speed, since a widget's numbers are minutes old. Built with SwiftPM,
  without Xcode.
- **Data used in the menu bar** (#923), done in 1.39.0 (a beta first), asked for by kh47c745mz-maker for a phone's
  hotspot or a limited plan. Built as in the design Kevin approved on 21 Dec 2026: Settings ›
  Menu bar has four parts, each its own menu bar item with its own right-click menu: **Live
  speed** (as before), **Data used** (today, this connection, this month or all time on this
  network, on every network or only on hotspots), **Ads blocked** and **Connections**. Only
  Live speed is on after the update.
- **A `networkmonitor` command for Terminal** (#77): who it's for, which command first, and
  whether it only reads or can block too.
- **Ask an AI about what the network is doing** (#308): for Kevin with his own agent (an MCP
  server, the cheapest), or for every user (on-device, or a key of their own).
- **NetworkMonitor on the router** (#820), research: Kevin's idea of the app's data and ad
  blocking for every device on the network, Pi-hole-style. First what it could run on, what it
  could see, what exists already and what it would cost; if it goes ahead, it becomes a phase
  of its own.
- **A NetworkMonitor app for iPhone, starting with the hotspot** (#958), research: Kevin
  on 22 Dec 2026, "If we can more accurately or easily do it through the app, it would be nice."
  Researched on 23 Dec 2026, and waiting for Kevin's choice. Apple gives apps no tool to see,
  count or limit the hotspot; an unofficial counter might add the data of the phone and of other
  devices, untested on a real iPhone. The recommendation is the Mac alone for now: a plainer
  switch to save data on a network, and a data limit. If the iPhone app goes ahead, it starts
  with a test on a real iPhone and becomes a phase of its own, with data usage and ad blocking
  later, feature by feature.
