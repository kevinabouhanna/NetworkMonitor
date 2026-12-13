# The Chrome Web Store's privacy practices

What goes in the developer dashboard's **Privacy** tab for NetworkMonitor's extension (#299).
Each permission is in `Chrome/manifest.json`; when one is added, its reason goes here too.

## Single purpose

Blocks ads and trackers in the pages you visit, with EasyList, EasyPrivacy and your own rules,
shared with NetworkMonitor for Mac when it's installed.

## Why each permission

| Permission | Why |
|---|---|
| `declarativeNetRequest` | Chrome blocks the requests EasyList, EasyPrivacy and your rules name, itself, from rules the extension gives it. The extension never sees the requests. |
| `storage` | Keeps the lists' rules, what to hide, your rules, and when the lists were last downloaded, on this computer. |
| `alarms` | Downloads the lists again once a week. |
| `scripting` | Adds the stylesheet that hides ads' boxes in a page, and puts Block Ad Manually and YouTube's ad removal in the page. |
| `activeTab` | Says in the toolbar menu how many requests were blocked on the page you're looking at. |
| `contextMenus` | Block Ad Manually in the right-click menu. |
| `nativeMessaging` | Talks to NetworkMonitor for Mac, when it's installed, through the helper it puts on the computer: your rules, its pause, and what was blocked, for its Ads and Trackers window. Nothing goes beyond the computer. |
| `webRequest` | Notices which requests were blocked, to list them in NetworkMonitor's log. It only observes, and only the requests Chrome refused. |
| Host permission `<all_urls>` | Ads appear on any site: hiding them, and the content script that says which classes a page has, run in every page. |

## Remote code

No. Every script is in the package. The lists are data, downloaded from easylist.to, and turned
into Chrome's blocking rules and stylesheets; nothing in them runs.

## Data usage

Collects none of the kinds the form lists: no personally identifiable information, health,
financial, authentication, personal communications, location, web history, user activity or
website content. The page's classes and ids are read inside the browser, to choose what to
hide, and never leave it.

Certify each of these:

- I do not sell or transfer user data to third parties, outside of the approved use cases.
- I do not use or transfer user data for purposes that are unrelated to my item's single purpose.
- I do not use or transfer user data to determine creditworthiness or for lending purposes.

**Privacy policy:** https://kevinabouhanna.github.io/NetworkMonitor/docs/privacy/#the-browser-extension
