# Devices

English · [简体中文](zh-Hans/devices.md)

Every device at home, phones, TVs and consoles included: what each one looks up, and what
was blocked. It's a section of the main window (#1062).

It needs a **home server**: a computer at home that stays on and runs
[AdGuard Home](https://github.com/AdguardTeam/AdGuardHome), a free blocker. Your router tells
every device to ask it where each website is, and it refuses the ones on its lists. Your
router keeps its own software. NetworkMonitor reads what AdGuard Home saw and shows it.

**Devices** starts with a choice: **Use this Mac**, **Use a Linux PC**, or **I already have AdGuard Home**.

## Set up on this Mac

Any Mac can be the home server, a laptop too, while it's home and awake (#1064, #1082). When it's off, asleep
or taken out, websites stop opening on the devices that use it, so keep a laptop open and plugged in.
**Set Up…** says so on a laptop, and has three steps:

1. **Install AdGuard Home.** NetworkMonitor downloads it from its makers (12 MB) and installs it only if it's
   exactly the file they published. NetworkMonitor's helper puts it in place, so macOS may ask you to
   switch the helper on first.
2. **Try it with one device.** In a phone's Wi-Fi settings, set DNS to manual with only the
   address shown. The page says once a device is using it. Nothing else at home changes.
3. **Tell your router.** Reserve this Mac's address in the router, write down what its DNS says now,
   and put this Mac's address there instead. The page also has how to put it back.

What to know about it:

- **It runs on its own**, also when NetworkMonitor is closed, and starts with this Mac, before anyone
  signs in. It has no rights over this Mac's files or settings.
- **This Mac doesn't go to sleep by itself when plugged in** while it runs. Closing a laptop's lid or choosing
  Sleep still does it.
- **Its own page is reachable from this Mac only**, with a password NetworkMonitor made and keeps
  in the keychain.
- **It starts with AdGuard's own list**, and sends lookups on to Cloudflare, encrypted, or
  unencrypted when that doesn't answer. It keeps seven days of lookups on this Mac.
- **NetworkMonitor's own settings don't hold it back**: with *Block Everything*, or when
  only what you allow may connect, it still answers your home.
- **This Mac isn't in the list** unless you set its own DNS to that address too. With *Encrypt
  lookups* on, this Mac's lookups don't go through the home server at all.
- **If this Mac's address changes**, the page says so, with the old and the new one.

- **It answers only addresses inside a network**, never the internet. On another network, such as a
  café's, someone there could ask it too: something to know before you take a laptop out.
- **With a new router**, choose **Show the Steps** at home, then **Use This Network**.

The gear has its version, **Update** when NetworkMonitor comes with a newer one, **Show the Steps**, and
**Remove from This Mac…**, which removes AdGuard Home, its settings and its record. Set your router
back first. Uninstalling NetworkMonitor removes it too; dragging the app to the Trash doesn't, so
that your home doesn't lose its websites without a word. If an update can't start, the version
before goes on. **Set Up Again** appears if NetworkMonitor ever loses its password: it makes a new one and
keeps everything else.

## Set up on a Linux PC

For a small PC that stays on, with Ubuntu or Debian (#1065). **Set Up…** has three steps:

1. **Install it on the PC.** Open Terminal on the PC, paste the command the page shows, and type the PC's
   password. It ends with a **code** of 24 letters and digits. Type it in NetworkMonitor, in capitals
   or not, with or without the dashes, and choose **Pair**.
2. **Try it with one device**, as on a Mac, with the PC's address.
3. **Tell your router**, reserving that address for the PC.

The command runs [a script you can read](https://github.com/kevinabouhanna/NetworkMonitor/blob/main/Linux/home-server.sh).
It downloads AdGuard Home from its makers and installs it only if it's exactly the file they published.

- **Everything else on the PC stays as it is.** AdGuard Home answers at the PC's address at home, and
  the PC's own lookups go on as before. It runs under an account of its own that can't
  read anyone's files, and starts with the PC. If the PC's firewall (ufw) is on, the script lets your home network in,
  and nothing else.
- **The code is a key.** Whoever has it, and is on your network, can change what's blocked at home. NetworkMonitor
  keeps it in this Mac's keychain.
- **What the Mac and the PC say to each other is encrypted.** NetworkMonitor recognizes the PC by the code, so
  nothing else on the network can pass for it.
- **To see the code again, or to update AdGuard Home**, run the command again. Its settings and its record stay. If an
  update can't start, the version before goes on.
- **If the PC's address changes**, it stops answering. Run the command again, choose
  **Type a New Code…** in **Devices**, and reserve the address in your router so that it doesn't happen again.
- **With a new router**, Devices may say that your home server is on another network. Do the same: the command, then the new code.
- **If something on the PC does this job already**, such as Pi-hole, the script says so and
  changes nothing.
- **Its first settings are the same as on a Mac**: AdGuard's own list, lookups sent on to Cloudflare, and seven
  days of lookups kept, on the PC.

To remove it, set your router back first. The gear has the command that removes AdGuard Home from the PC, with its settings and its
record; then choose **Disconnect**.

## Connect

If AdGuard Home already runs at home, choose **Connect…** in **Devices** and type:

- **Address**: the one of its own page, such as `192.168.1.20:3000` or `https://dns.example.com`.
- **User name** and **Password**: the ones you sign in to that page with.

Then **Connect**. macOS may ask whether NetworkMonitor may find devices on your local network: allow
it, or the server can't be reached. Only Devices needs that.

- **The password is kept in this Mac's keychain**, and nowhere else.
- **Without https, the password crosses your home network unencrypted**, as it does from your
  browser to that page. So NetworkMonitor takes an address without `https://` only when it's at
  home (a private number such as 192.168.1.20, or a name ending in `.local`), and asks it only on
  the network you connected it on. In a café, it asks nothing.
- **A certificate macOS doesn't trust is refused** (a PC paired with its code is known by that instead), and so is being sent on to another address.

## Read the window

- **At the top**, how many lookups were blocked today, of how many, and from how many devices.
- **On the left**, every device that asked today, the most blocked first, each with [a name](#names).
  When the server is this Mac, the virtual machines on it are one row, **Virtual machines** (#1085).
- **On the right**, the chosen device's day: a bar for each hour, then every site it looked up,
  with how many times, whether the last one **Opened** or was **Blocked**, and a button to
  change that.
- **The keyboard**: Tab to the list, which is one stop, then ↑ and ↓.

It reads the server every 10 seconds while the page is on screen, and not at all otherwise.

## Names

Every device gets a name by itself (#1089), the first of these there is:

1. The name you gave it, with **Rename…**.
2. The one AdGuard Home has for it, often from the router.
3. What it calls itself. NetworkMonitor asks each device in the list, as Macs ask each other over Bonjour. Phones, computers,
   speakers and many TVs answer.
4. A guess, from what only one kind of device looks up (*PlayStation*), or from its maker (*Xiaomi device*). The page says
   when a name is a guess.

A device nothing is known about goes by its address, until you choose **Name…**.

- **macOS may ask** whether NetworkMonitor may find devices on your local network. Without it, devices can't be asked
  their names.
- **It asks only at home**, on the network the server is on, while the page is on screen. A server you connected over https can
  be anywhere, so its devices aren't asked: they're named by what they look up.
- **Makers** are known where NetworkMonitor's helper is on, as when this Mac is the server. A phone that hides
  its hardware address, as most do, has none to show.
- **A device that's asleep keeps its name.** The names found are kept on this Mac, and forgotten when you disconnect the server.

## Block and allow

**Block** or **Allow** beside a site asks where (#1063): **On** the device you're looking at, or **On
Every Device**. It covers the site and everything under it, and the line below its name then says
that you chose it, and where.

- **It asks the server whether the change holds** before saying so. If another rule is stronger, or
  its filtering is off, the page says so and puts things back as they were. An AdGuard Home older
  than 0.107.58 can't be asked about one device, so there the change is made without asking.
- **A device may go on opening a site for a few minutes**: it remembers the last answer.
- **A device's own choice comes before every device's**, and a site or a wider one (`example.com` over
  `www.example.com`) that's allowed opens, whatever else is blocked. Choosing **On Every Device** replaces the
  choices made for that site on each one.
- **Block Services…** blocks YouTube, Roblox or any of the services AdGuard Home knows, whole, in
  the same way. The server keeps a device's services with its name, so a device without one is
  listed there by the name AdGuard Home has for it, or its address. A device with services of its own no longer follows what you change for
  the whole home in AdGuard Home itself; what you choose here for every device still reaches it.
- **Pause for 10 Minutes** stops all blocking at home. The server counts the time itself, so blocking comes
  back even if this Mac is off. **Resume Blocking** ends it early.
- **Rename…** gives a device another name, kept on the server. The name goes with the device's address,
  so it can end up on another device if your router gives that address away; in AdGuard Home, under
  *Settings › Client settings*, you can put the device's MAC address instead.

In AdGuard Home, the sites are under *Filters › Custom filtering rules*, between two lines that name
NetworkMonitor. It writes only there: every other rule stays as it was. Disconnecting leaves them in place.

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
of the day stays below. It says so while **Devices** is open: there's no notification.

## Disconnect

For a server you connected to yourself, the gear has the server's address, the user name and its version, and **Disconnect**, which forgets
the server and deletes the password from the keychain. The server itself isn't changed: it goes on
blocking for your home.
