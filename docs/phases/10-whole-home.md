# Phase 10: The whole home

**Milestone:** Phase 10: The whole home · **Status:** Later

**Goal:** see what every device at home looks up, and block ads and sites for all of them, from
the Mac app. Phones, TVs and consoles included, with no change to the router's firmware.

Kevin approved this plan on 24 Dec 2026. The research and the decision are on #820.

## What was decided

- **The app is the screen, a free blocker does the work.** AdGuard Home first: it runs on Mac,
  Linux and routers with OpenWrt. Pi-hole second, on Linux, which is all it officially supports.
- **Both stay programs of their own,** downloaded when asked and driven through their own
  interfaces, never copied into the app.
- **We support router firmware, we don't make it.** OpenWrt has a package for AdGuard Home.
- **It counts lookups, not data.** Data used by each device needs an OpenWrt router.

## The plan, in order

1. **The design** (#1061), done on 24 Dec 2026. Kevin chose a section of its own called **Devices**,
   a list with the chosen device's details beside it, and a Block button that asks where: this
   device, or every device.
2. **Connect to an AdGuard Home that's already running** (#1062), done on 24 Dec 2026: devices,
   lookups and what was blocked, with the password in the Keychain.
3. **Block sites and services** (#1063), done on 24 Dec 2026: for one device or the whole home, name a
   device, and pause. Sites are rules between two marker lines on the server; nothing else there changes.
4. **Set up on a Mac that stays on** (#1064), done on 25 Dec 2026. The app downloads AdGuard Home, checks it and has the
   helper run it. The app's own filter and AdGuard Home work on one Mac, once the filter lets
   AdGuard Home's own lookups through (checked in a VM). Steps 1 to 4 are ready for the first beta,
   when Kevin says so.
5. **Set up on a Linux PC** (#1065), done on 26 Dec 2026: one command on Ubuntu or Debian, and a code that pairs the Mac app
   with it, encrypted. It answers at the PC's own address, so the PC's own lookups are left alone.
6. **Kevin's home on it** (#1066). His MacBook is the home's server today, beside Home Control, so it starts there: first one
   phone, then the whole home once he says yes, then the Linux PC when that replaces the Mac.
7. **Pi-hole** (#1067) in the same section, once the Linux PC is the server: it doesn't run on a Mac, where AdGuard Home does
   the same job.
8. **Routers with OpenWrt** (#1068): no other computer needed, and data for each device.
9. **Our own blocker** (#1069): the app's lists and rules on the server, with a plan of its own.
   It replaces AdGuard Home only once it does better in tests.

## What it can't do

- Remove YouTube ads, or ads inside pages, on phones and TVs. That needs the Mac app or the
  extension.
- Tell which app on a device made a lookup, or see lookups an app hides by encrypting its own.
- Keep websites opening when the server stops. The app warns, and shows how to switch back.
