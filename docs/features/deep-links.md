---
kind: reference
summary: Associated domains, join and shared-plan links, the attnd:// scheme.
read-when: changing link handling
owns:
  - "Attnd/QRScannerView.swift"
  - "Attnd/LaunchScreen.swift"
  - "docs/checklists/links.md"
shared:
  - system/auth-and-links.md
---
# Deep links and Universal Links

## Deep Linking (Universal Links)

**Domains**: `applinks:attnd.app` + `applinks:dev.attnd.app` + `applinks:www.attnd.app` (app; www: the website's "Open in Attnd" buttons on attnd.app link to `https://www.attnd.app/join/<code>/`, a Universal Link Safari opens from attnd.app because it is another host; without the app the browser follows www's redirect to the join page with the App Clip card. The `attnd://` scheme made Safari say "the address is invalid" when the app wasn't installed), `appclips:attnd.app` + `appclips:dev.attnd.app` (clip); the dev server makes `https://dev.attnd.app/...` join and share links and serves the same AASA. Link parsing only checks the path (`/join/<code>/`, `/p/<code>/<payload>`; `PlanShare.parseLink` reads both hosts), and the app looks the code up on its own server either way. Links the app builds (`PlanShare.planLink` / `itemLink`, `SharedPlanLink.url`) use `ServerSwitch.linkHost` (dev.attnd.app while on the dev server).

`https://attnd.app/join/<event_code>/` → `AppState.handleDeepLink(_:)` → `join(code:)`: looks the event up, leaves any current event, then joins. The App Clip uses the same URL (its AASA entry is `appclips`).

**`attnd://` scheme** (app only): still registered and handled, but the website no longer links to it (without the app Safari showed "the address is invalid" before falling back; the buttons use `www.attnd.app` Universal Links instead, see Domains). It was used by the console's **Open in Attnd** button on the QR card (`attnd://join/<code>`, `attnd://p/<code>/<payload>`). `CFBundleURLTypes` in `Attnd/Info.plist` registers `attnd` next to `attnd-live`; `AttndApp.onOpenURL` hands it to `AppState.handleOpenURL`, which converts it with `DeepLink.httpsURL(fromAppScheme)` (pure, tested in `BusinessLogicTests`: code and payload must be plain letters, digits, `-`, `_`) to the equivalent `https://attnd.app/…` link and calls `handleDeepLink`, which reads only the path. App Clips can't register custom schemes, so the clip has no `attnd` entry.

Shared plan links (API-015, the AASA claims `/p/*` for the app and the App Clip): `https://attnd.app/p/<EVENT_CODE>/<payload>` (trailing `/` optional; payload = base64url without padding of `{"v":1,"ids":[…],"d":"YYYY-MM-DD"}`, ≤ 1,500 characters) → `SharedPlanLink.parse` → join the event, then (payload of the right alphabet and length) `AppState.pendingSharedPlan` for the plan page's proposal ("Use This Plan" / "Merge with Mine"; only with the on-device model). A payload the app can't read just joins. A scanned QR code of such a link joins too (`DeepLink.eventCode(fromScanned:)`).

The launch screen's field and the QR scanner read a join link in any case (scheme, host and `join`: an all-caps QR code, a capitalised typed link; attnd-web `docs/system/auth-and-links.md` → Join links in the apps, the same cases as Android's `JoinLinksTest` in `BusinessLogicTests.testDeepLink_LinksInAnyCase`). A link pasted or typed into the field (`http(s)://…`) joins by its code (`DeepLink.eventCode(fromTyped:)`, with its `?preview=` token); anything else typed is looked up as a code or an exact event name.
