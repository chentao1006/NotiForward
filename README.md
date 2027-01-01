# NotiForward

[中文](README_zh.md) · [Website](https://notiforward.ct106.com) · [Privacy](https://notiforward.ct106.com/privacy.html)

NotiForward is a macOS menu bar app that forwards selected Mac notifications to multiple clients and services. Configure and test each client independently; app and keyword rules run locally on your Mac.

## Supported clients

- <img src="assets/clients/Bark.png" width="24" height="24" alt=""> Bark
- <img src="assets/clients/Telegram.png" width="24" height="24" alt=""> Telegram
- <img src="assets/clients/Ntfy.png" width="24" height="24" alt=""> ntfy
- <img src="assets/clients/Gotify.png" width="24" height="24" alt=""> Gotify
- <img src="assets/clients/PushDeer.png" width="24" height="24" alt=""> PushDeer
- <img src="assets/clients/PushPlus.png" width="24" height="24" alt=""> PushPlus
- <img src="assets/clients/ServerChan.png" width="24" height="24" alt=""> Server酱 / Server Chan³
- <img src="assets/clients/Pushover.png" width="24" height="24" alt=""> Pushover
- <img src="assets/clients/Webhook.svg" width="24" height="24" alt=""> Webhook

Public endpoints are prefilled. Gotify and custom webhooks require your own URL. Webhooks support HTTP methods, JSON headers and bodies, and `{{title}}` / `{{body}}` variables.

## Install

- **Mac App Store**: get the same app with every feature included.

  <a href="https://apps.apple.com/app/id6826877013"><img src="assets/app-store/download-on-app-store-en.svg" height="40" alt="Download NotiForward on the App Store"></a>

- **Alternative — direct download**: the notarized DMG from [Releases](https://github.com/chentao1006/NotiForward/releases/latest), or Homebrew:
  ```sh
  brew install --cask chentao1006/tap/notiforward
  ```

Requires macOS 12 or later.

## Setup

1. Open **Settings → Client → Add client** and choose a service. Its configuration opens automatically.
2. Enter the service credentials and required parameters, send a test notification from that client's details, then save.
3. Grant access to the Notification Center folder under **General → Status**.
4. Choose app and keyword rules under **Forwarding Rules**. Add more clients to deliver matching notifications to several services.

Notifications are not sent back to the same recognized service they originated from; other clients still receive them. Repeated notifications or unusually high volume temporarily pause forwarding for five minutes, then it resumes automatically.

## How it works

1. **Capture.** The app watches the Notification Center database (`~/Library/Group Containers/group.com.apple.usernoted`) with kernel file events and reads new rows only when it changes, so it sleeps between notifications. A 60-second safety check covers missed events. Access comes from a security-scoped bookmark of that one folder, granted in a system open panel; no Full Disk Access is needed.
2. **Rules.** App and keyword rules run locally. Notifications that don't match never leave the Mac. Recently captured source identifiers are kept locally so processes missing from the app catalog can be added to the rules.
3. **Delivery.** Matching notifications enter a SQLite queue and are sent to configured clients. Messages include the source app, title and body; presentation depends on the receiving service. Webhook JSON fields are customizable.
4. **Retries.** If delivery fails on one device, only that device remains queued and retries with exponential backoff, so devices that already succeeded do not receive duplicates. Retries are up to one minute apart. Notifications older than six hours are dropped rather than delivered late, and notifications that arrive while forwarding is paused are skipped.

Notification Center itself commits a new notification to its database a few seconds after showing it, so pushes arrive about 3–5 seconds after the Mac shows the notification.

## Project layout

```
NotiForward/
  App/            entry point, menu bar, app model
  Capture/        database reader, change monitor, folder access, app catalog
  Forwarding/     delivery clients, rule engine, delivery queue, icon lookup
  Storage/        SQLite settings and queue
  Models/         settings, notification models
  Localization/   runtime language switching (L())
  Views/          menu and settings UI
  Resources/      assets, string catalogs, privacy manifest
  NotiForward.entitlements           direct build (sandbox + one migration exception)
  NotiForwardAppStore.entitlements   App Store build (no temporary exceptions)
Tests/            unit tests (Swift Testing)
scripts/          localization.py
index.html, index.css, privacy.html, CNAME   website (GitHub Pages)
project.yml       XcodeGen spec (source of truth for NotiForward.xcodeproj)
```

There are two app targets built from the same sources. `NotiForward` is the direct download, with Sparkle updates. `NotiForwardAppStore` is built with `-D APP_STORE`, which leaves out Sparkle and the code that needs a temporary-exception entitlement.

## Development

```sh
./test.sh               # localization check, unit tests, App Store build check, then Release build, install and launch
./test.sh --no-install  # checks and tests only
```

Logs: every rule decision, delivery and capture event goes to the unified log. In zsh, `log` is a shell builtin, so call `/usr/bin/log`:

```sh
/usr/bin/log stream --info --predicate 'subsystem == "com.ct106.notiforward"'
```

### Localization

The UI is available in English, 简体中文, 繁體中文, 日本語, 한국어, Deutsch, Français, Español, Italiano and Português (Brasil), and the language can be switched in Settings without relaunching. Every user-visible string goes through `L("…")`. `scripts/localization.py check` (run by `test.sh`) fails when a string is missing in any language, has mismatched placeholders, or is no longer used.

## Release

```sh
./release.sh 1.1.0                  # GitHub + Homebrew; archive Mac App Store build; open Organizer
./release.sh 1.1.0 --app-store      # also upload the App Store build to App Store Connect
./release.sh 1.1.0 --no-publish     # build both packages without publishing to GitHub
```

The direct release bumps the version in `project.yml` and runs the tests. It then archives, exports with Developer ID, and notarizes the app. Next it builds the DMG, notarizes and staples it, and verifies it with `stapler` and Gatekeeper. Finally it commits, tags, creates the GitHub release, and updates the `chentao1006/tap` cask through `release-to-brew.sh`. The final step archives the Mac App Store build in the standard Xcode archives directory and opens Organizer.

- Notarization needs `APPLE_ID` and `APPLE_PASSWORD` (an app-specific password). Failed uploads are retried, and a submission that isn't `Accepted` stops the release.
- An un-notarized DMG is never published; `ALLOW_UNNOTARIZED=1` overrides that.
- `SKIP_HOMEBREW_RELEASE=1` skips the cask update.
- `--app-store` additionally uploads with the Apple ID signed in to Xcode. Submit the build for review in App Store Connect.

### App Store submission

Before the first submission, in App Store Connect:

- Set the privacy policy URL to `https://notiforward.ct106.com/privacy.html`.
- Fill in App Privacy: **Other User Content** for App Functionality; **Product Interaction**, **Coarse Location** (country only) and **User ID** (app/day-scoped pseudonym) for Analytics. These are not linked to an account or used for tracking. The country and daily pseudonym are derived by AppStats on the server.

Suggested review notes:

> NotiForward forwards selected Mac notifications to configured clients, including Bark, Telegram, ntfy and custom webhooks. The user grants access to the Notification Center folder through a standard open panel. Rules run locally. To test, add and configure a client under Settings → Client, use its individual test button, grant folder access under General, and choose source apps under Forwarding Rules. Screenshots show the actual Mac app with illustrative configuration values.

## Privacy

- There is no account, advertising, or cross-app tracking. The Aptabase SDK sends content-free product-interaction events and standard technical context over HTTPS to the developer-operated AppStats service at `appstats.ct106.cc` in updated builds; older builds continue to use Aptabase. Events cover feature usage, settings actions and generic success/failure outcomes; background forwarding results are limited to once per category per day. They do not contain notification content, client credentials, app bundle identifiers, rule keywords, endpoint addresses, recipients or raw errors. AppStats receives an approximate country code from Cloudflare and estimates daily usage with a pseudonymous identifier produced server-side using a keyed hash of the connecting IP address, the app, the UTC date and the request’s user-agent (or coarse operating-system and locale information when no user-agent is supplied). The identifier is scoped to one app and one UTC day, and is not a permanent device ID. SDK session identifiers are also hashed per app and day. AppStats does not retain raw IP addresses or raw user-agent strings in its event database. Country estimates and these daily pseudonyms are used for aggregate usage analytics, not GPS location, account identification or cross-app tracking.
- Rules run on the Mac; only notifications that pass them are sent.
- Forwarded text goes to the services and endpoints configured for each client. Those services handle onward delivery; self-hosted endpoints are available where supported.
- Bark automatically uses real local macOS icons through the built-in icon service. Users only need the **Show app icons** switch; no storage URL or token is required. Only rendered icons are uploaded and made public, never notification content or app identifiers. Disabling the switch stops icon uploads. [Service implementation](cloudflare/icon-host/README.md).
- Settings, client credentials, recent notification source names and identifiers, and the outgoing queue live in the app's sandbox container. Recent sources never contain notification titles or bodies.

See the full [privacy policy](https://notiforward.ct106.com/privacy.html).
