# Devices

English · [简体中文](zh-Hans/devices.md)

Every device at home, phones, TVs and consoles included: what each one looks up, and what
was blocked. It's a section of the main window (#1062).

It needs a **home server**: a computer at home that stays on and runs
[AdGuard Home](https://github.com/AdguardTeam/AdGuardHome), a free blocker. Your router tells
every device to ask it where each website is, and it refuses the ones on its lists. Your
router keeps its own software. NetworkMonitor reads what AdGuard Home saw and shows it.

## Connect

If AdGuard Home already runs at home, open **Devices** and type:

- **Address**: the one of its own page, such as `192.168.1.20:3000` or `https://dns.example.com`.
- **User name** and **Password**: the ones you sign in to that page with.

Then **Connect**. macOS may ask whether NetworkMonitor may find devices on your local network: allow
it, or the server can't be reached. Nothing else in the app needs that.

- **The password is kept in this Mac's keychain**, and nowhere else.
- **Without https, the password crosses your home network unencrypted**, as it does from your
  browser to that page. So NetworkMonitor takes an address without `https://` only when it's at
  home (a private number such as 192.168.1.20, or a name ending in `.local`), and asks it only on
  the network you connected it on. In a café, it asks nothing.
- **A certificate macOS doesn't trust is refused**, and so is being sent on to another address.

## Read the window

- **At the top**, how many lookups were blocked today, of how many, and from how many devices.
- **On the left**, every device that asked today, the most blocked first. The name is the one
  AdGuard Home has for it; a device it can't name goes by its address. Name it in AdGuard Home,
  under *Settings › Client settings*, and it keeps that name when its address changes.
- **On the right**, the chosen device's day: a bar for each hour, then every site it looked up,
  with how many times, and whether the last one **Opened** or was **Blocked**.
- **The keyboard**: Tab to the list, which is one stop, then ↑ and ↓.

It reads the server every 10 seconds while the page is on screen, and not at all otherwise.

## What it can't tell

- **Lookups aren't data.** A device looks a site up before opening it, then remembers the
  answer for a while. A count says how often it asked, not how much it downloaded, so it's never
  shown in MB.
- **Some lookups go around it.** A device that uses its own encrypted DNS, a VPN or iCloud Private
  Relay doesn't ask the home server, so it shows less here, or nothing.
- **Only what the server wrote down.** With AdGuard Home's query log off, there's nothing to show,
  and the page says so. A very busy home's day is read back as far as 60,000 lookups, and the page
  says since when it counts.

## When the server stops

If the home server is off, the devices that use it may not open websites. The page says since when
it hasn't answered (after two tries in a row), and **Do Without It…** has the steps to set your router back. What it had read
of the day stays below.

## Disconnect

The gear has the server's address, the user name and its version, and **Disconnect**, which forgets
the server and deletes the password from the keychain. The server itself isn't changed: it goes on
blocking for your home.
