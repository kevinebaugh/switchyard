# Changelog

All notable changes to Switchyard. Versions follow [Semantic Versioning](https://semver.org).

## [2.1.0] - 2026-12-22

- **Links can open in desktop apps.** Zoom meetings in Zoom, and the same for Figma, Microsoft Teams, Linear, Spotify, Apple Music and Apple Podcasts. Turn them on in Settings → General → "Open links in apps"; all are off until you do, and Recent offers once when a matching link comes through. Your rules file is unchanged, so Macs on 2.0 keep syncing. Zoom and Podcasts are tested; Figma, Teams and Linear follow published link formats but haven't been tried yet, so please report anything odd.
- **The API key field is visible, and can't remove your key by accident.** A saved key says so, with Replace… and Remove… (which asks first).
- The confidence slider snaps to its default, marked under the track.

## [2.0.2] - 2026-11-02

- **Calmer Settings:** General, Jev and Support up front; the confidence threshold, rules folder, Test a link, Copy Diagnostics and Run Setup Again move under **Advanced**. Version, Check for Updates… and About share one row at the bottom.
- Update notes now show formatting (bold, code and links) instead of raw Markdown.

## [2.0.1] - 2026-11-02

- **Brave, Edge and Vivaldi are supported:** tested opening links in a chosen profile (running or not) and reading their profile lists.

## [2.0.0] - 2026-11-02

Switchyard 2: every link in the right browser and profile, learned from you.

- **Several browsers at once.** Add browsers in Settings → System → Browsers: every profile of every browser is a destination (for example Firefox · Personal, Chrome · Projects). **Safari** is supported too, as one destination, since Safari can't be told which profile to use.
- **Picker first.** On a new install, a site Switchyard doesn't know yet asks where it goes, once; your answer becomes a rule. With a TypeSafe key, Jev preselects its guess, and after matching your picks ten times in a row Switchyard offers to let it decide confident links itself. Upgrading from 1.x with a key? Nothing changes: Jev keeps deciding. Settings → Jev → "Jev decides".
- **"Send all of acme.com to Work?"** After three sites on one domain go to the same place, one rule can cover the rest.
- Your 1.x rules, descriptions and settings carry over unchanged. A Mac still on 1.x goes read-only if your rules include Safari ones, and asks to be updated (see docs/COMPATIBILITY.md).

## [1.0.1] - 2026-10-28

- **When Jev is unsure, Switchyard asks.** The profile picker appears with Jev's guess marked; Esc opens the guess, and "Always for …" starts at the scope Jev suggested. Prefer the old way? Settings → Jev → "When Jev is unsure: Open its best guess".

## [1.0.0] - 2026-10-28

Switchyard 1.0: safe to depend on. Your rules survive every update and sync safely between Macs on different versions, it works with or without a TypeSafe key, and problems are easy to report.

- **Your data across versions, in writing:** [docs/COMPATIBILITY.md](docs/COMPATIBILITY.md). Rules files from every format are now read in tests on every build.
- **Copy Diagnostics** (Settings → System) for bug reports. It contains no links, profile names or keys. The README has a Troubleshooting section, and GitHub has issue templates.
- **Support syncs between your Macs.** After a payment, your other Macs stop reminding you too. If you paid but still see reminders, "Paid but still seeing this?" (on the reminder and in Settings → Support) links to a short form. "I've already supported" is gone.
- **VoiceOver:** icon-only buttons have labels, profile chips say what they are, and setup reports which browser is selected.

## [0.9.10] - 2026-10-28

- **Works without a TypeSafe key.** For a site Switchyard doesn't know yet, a small picker appears by the cursor: press 1, 2, 3… (or click) to choose the profile, or Esc for your default. "Always for …" saves your answer as a rule, so each site is asked about once, and three picks in a row from one app offer an app rule. Setup's Jev step can be skipped.
- No reminders about not having a key. A rejected key is mentioned once, not every hour, and shown in Settings.

## [0.9.9] - 2026-10-28

- New and renamed browser profiles show up as soon as the browser saves them, even with the menu open.

## [0.9.8] - 2026-10-23

- Profile descriptions only show "Saved" after a change; pressing Return on an unchanged description no longer does.

## [0.9.7] - 2026-10-23

- **Fixes lost rules for Dropbox users.** Rules were kept in Dropbox's `Apps` folder, and when that folder is excluded with Selective Sync, Dropbox moves anything written there aside ("Apps (Selective Sync Conflict)"), taking the rules with it. Rules now live in `Dropbox/Switchyard`. On first launch, Switchyard merges in the old folder and any moved-aside copies, and rebuilds rules that Recent still points to from its history.
- Editing a profile description: Return saves (Option-Return adds a line) and a "Saved" check confirms it. Each profile's name and colour are easier to read.
- A Profiles tab for what each profile is for (what Jev reads), with each profile's rule count and the fallback profile. It's also reachable from any Recent row's menu: **Edit What Each Profile Is For…**.

## [0.9.6] - 2026-10-18

- The support reminder uses calm accent colours instead of red.

## [0.9.5] - 2026-10-09

- Firefox support. Switchyard lists the profiles Firefox's profile menu shows, with their names and theme colours, and opens each link in the right one. Each Firefox profile runs as its own app, so a link may bring a different Firefox window forward. Setup asks once for access to Firefox's data folder, as it does for Chrome.

## [0.9.4] - 2026-10-09

- Runs on Intel Macs too: the app is now universal (macOS 26 or later).
- Works without internet. With no network, or a network that can't reach Jev (like in-flight Wi-Fi before you sign in), links without a rule open in the fallback profile right away instead of waiting 1.2 s each.
- Switchyard checks in the background (sooner after a network change) and, once Jev is back, asks about the links it opened without Jev. Confident answers learn rules; links Jev says belonged elsewhere get a **Move to …** button.
- One notification per outage instead of one per link, and offline links stay off the menu-bar badge until Jev has looked at them.
- Settings shows whether macOS allows Switchyard's notifications, with a shortcut to System Settings.

## [0.9.2] - 2026-10-02

- An occasional, one-time support reminder: every 50 links (at most weekly, never in your first week), as a card in Recent and a quiet notification. Routing is never affected.
- Pay what you want, once ($10 suggested; 1% goes to carbon removal). After checkout, Switchyard turns the reminders off on its own. "I've already supported" does the same.
- Settings has a Support section.

## [0.9.1] - 2026-10-02

- The About window shows the licenses as readable text instead of raw Markdown.

## [0.9.0] - 2026-10-02

The first public release.

- Opens every link in the right browser profile: local rules first, then Jev for links no rule covers, learning confident answers as rules.
- Works with Dia and Chrome; Brave, Edge and Vivaldi should work but are untested.
- Recent explains every routing, with one-click corrections at any scope (domain, host, path, account parameter, or every link from an app).
- Rules tab with search-or-add, profile filters and most-recently-used ordering.
- First-run setup: browser, permission, profiles, Jev key, drafted profile descriptions, default browser.
- Rules sync between Macs through iCloud Drive or Dropbox, safely across Switchyard versions.
- Notifications for fallbacks and unsure picks, with "was right" and "should be" actions.
- Requires macOS 26.
