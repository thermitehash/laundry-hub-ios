# TestFlight checklist

Uploading needs Heather's Apple Developer account, so the steps marked **(person)** can't be automated here.

## One-time setup

1. **Done:** App IDs `com.thermitehash.laundryhub` (NFC Tag Reading, App Groups) and
   `com.thermitehash.laundryhub.widgets` (App Groups), plus App Group `group.com.thermitehash.laundryhub`.
   Xcode registered them through automatic signing on the first signed build; check them under
   [Identifiers](https://developer.apple.com/account/resources/identifiers/list).
2. **(person, per Mac)** `Config/Local.xcconfig` (git-ignored) sets `DEVELOPMENT_TEAM`. Copy it from
   `Local.xcconfig.example` on a new Mac. Xcode → Settings → Accounts must be signed in to the Apple account.
3. **(person)** In [App Store Connect](https://appstoreconnect.apple.com) → Apps → **+** → New App: platform iOS, name
   **"Laundry Hub: NFC Wardrobe"** (done. "Laundry Hub" was taken, and "Laundry Hub for Home Assistant" was
   dropped because "Home Assistant" is a trademark. It's only the store name: the home screen still shows
   "Laundry Hub"), bundle ID `com.thermitehash.laundryhub`, SKU
   `laundryhub-ios`, primary language English, user access Full. Uploads fail until this record exists.
4. **(person)** Turn on GitHub Pages for this repo (Settings → Pages → main, `/docs`) so the OAuth client page
   `https://thermitehash.github.io/laundry-hub-ios/client/` is live. HA's web sign-in fails without it.

## Each build

1. `make test` passes (and `make screenshots` if the UI changed).
2. `make bump` (next build number), then `make testflight`: archives the Release build with automatic signing and
   uploads it. Builds count up from 1 per `MARKETING_VERSION` in `Config/Base.xcconfig`; commit the bump. The first upload may ask macOS for keychain access to create the Apple Distribution certificate.
   - The Xcode alternative also works: scheme **LaundryHub**, **Any iOS Device** → Product → Archive → Distribute App.
3. Export compliance is answered in the app (`ITSAppUsesNonExemptEncryption = NO`, Apple TLS only), so builds
   don't stop at "Missing Compliance".
4. **(person)** App Store Connect → TestFlight → Internal Testing → add a group with the household's Apple IDs.
   Internal builds need no review. External testers need a one-time Beta App Review; use the review notes below.

## Builds

| Build | Date | Notes |
|---|---|---|
| 1.0 (202611280511) | 2026-11-27 | Rejected in processing: ITMS-90626, "iPhone" in an App Intent description. |
| 1.0 (202611280529) | 2026-11-27 | First TestFlight build. Internal testers added. |
| 1.1 (2) | 2026-11-28 | Items 1–6 (first-use fixes, untagged garments, Wore it), checked against server v0.2.8. Internal testing only. |
| 1.1 (3) | 2026-11-28 | Add a garment gets Cancel and a discard prompt (nothing is saved before Save); Settings shows Home, Remote and the address in use, updated live. Internal testing only. |
| 1.2 (4) | 2026-11-29 | Laundry Hub 0.3 features: wearing and the pile, fit check-ins, today's outfit with the forecast, still want this?, wardrobe stats, tried & returned, smart add, drafts and the "Add to Laundry Hub" share extension; design tokens from the server. Internal testing only. |
| 1.3 (5) | 2026-11-29 | Care suggestions (Confirm care, the bulk screen, care rules), washer settings per bin and dry type, Wash a bin with the split by dry type, loads (manual timer, power sensor or a linked washer), Settings → Washer, and server v0.3.9's Pause / Resume, offline fallback, Clean (to put away) count and "Whose was this?". Internal testing only. |
| 1.4 (6) | 2026-11-29 | Washer parity with the panel (server 0.3.10–0.3.13): Undo that removes the learned rule, remote start only after an admin confirms, Settings → Washer in the panel's layout with Find washer, roles summary and the power sensor picker, drying set by hand, two-line Settings rows, the Closet badge off the icon. Internal testing only. |
| 1.0 (202611280546) | 2026-11-28 | The saved sign-in is updated in place, so a failed Keychain write can't lose it. |
| 1.0 (202611280602) | 2026-11-28 | Same app code. Uploaded after the store name changed to "Laundry Hub: NFC Wardrobe" (the store name comes from App Store Connect, not the build). |

## Getting a crash report off the iPhone

- On the phone: Settings → Privacy & Security → Analytics & Improvements → Analytics Data → the newest
  `LaundryHub-….ips` → Share.
- Or with the phone plugged in: Xcode → Window → Devices and Simulators → the phone → View Device Logs.
- TestFlight crashes also appear in Xcode → Window → Organizer → Crashes (that's where the 1.0 wake crash came from).
- In the app: Settings → Sync → Share diagnostics sends the app's own log (connection and sync events, no tokens).

**What to Test** text for TestFlight (paste it under the build):

> Sign in to your Home Assistant (or try "Explore with sample data"), scan a garment tag with Scan, and try
> editing while in Airplane mode. Report anything that looks wrong with a screenshot.

## App Store Connect answers

| Question | Answer |
|---|---|
| Category | Lifestyle |
| Privacy: data collection | **Data Not Collected.** Everything stays on the phone or goes to the user's own Home Assistant. |
| Tracking | No |
| Age rating | 4+ |
| Devices | iPhone only (phone NFC is the core feature) |
| Subtitle | "Know where every garment is" (27 of 30 characters). Keeps the trademark out of the name and subtitle. |
| Description, first line | "Laundry Hub works with your own Home Assistant to track every NFC-tagged garment, from closet to wash bin and back." Mention Home Assistant only descriptively; no HA logo or "Works with Home Assistant" badge without certification. |
| Sign-in for review | Not needed: **Explore with sample data** on the first screen shows every feature. Say so in the review notes. |
| NFC | "Reads the UID of the NFC tags sewn into garments, like the user's Home Assistant tap stations. Never writes." |
| Local network | "Finds the user's Home Assistant server on the home network." |

## Hardware checks before a wider release

- [ ] Real HA sign-in (OAuth) on the home network, then on cellular using the external URL.
- [ ] Token refresh: leave the app for more than 30 minutes, reopen, and confirm it syncs without asking to sign in.
- [ ] Read a real NTAG213 garment tag. The UID matches what the closet station reports (Settings → Laundry Hub → recent taps).
- [ ] Unknown tag → Add opens with the UID filled in; the panel's Add page sees it too.
- [ ] Continuous scan of a basket; it stops after 60 s idle.
- [ ] Control Center control and the lock-screen widget start a scan.
- [ ] Airplane mode: edit, tap, add; back online → everything arrives, and a conflicting panel edit shows the banner.
- [ ] A member (household HA user) sees only their garments; admin actions are hidden.
- [ ] 1.2: "Tried — returning" on an assigned card shows up under that person in Tried & returned (unassigned cards can't be returned).
- [ ] 1.2: Settings → Wear & fit reads and saves the person's settings (fit, child, scores, pile reminder, today's outfit).
- [ ] 1.2: Notification buttons (fit answer, Back to closet, Wear this) work when the app was closed (iOS starts it in the background).
- [ ] 1.2: Share a product page from Safari → Add to Laundry Hub → the preview → Add garment.
- [ ] 1.3: Heather's Samsung: Settings → Washer → Find washer fills the roles; Start load puts Darks' settings on the idle washer (read-back on the load card); remote start only when turned on and the washer allows it.
- [ ] 1.3: A phone tap into another bin on a "Confirm care" garment: "Got it: … goes in … from now on." and Undo.
- [ ] 1.3: The first laundry tap's "… — right?" notification: Yes confirms, Change opens the garment (app closed too).
- [ ] 1.3: A manual load's "take out before drying" notification at the wash-phase estimate, then Load done → Clean (to put away).
- [ ] 1.4: A phone tap into another bin, then Undo: the bin comes back and Settings → Care rules no longer lists the rule.
- [ ] 1.4: As an admin with remote start on, Start load asks "Start the washer remotely too?"; "Start load only" doesn't start the Samsung. A member is never asked and the machine doesn't start.
- [ ] 1.4: Settings → Washer: Find washer lists the Samsung as Best match; Roles shows the summary and two-line rows; Power sensor offers the SPAN circuit first with live watts.
- [ ] 1.4: Wash a bin with machine-dry garments shows "Set drying on the washer: … (this washer can't take drying settings)".
- [ ] 1.4: The Closet tab badge sits off the icon's corner, light and dark, selected and not.
- [ ] 1.3: Pause washer / Resume on a running Samsung load with remote control on (the buttons only appear then; members too).
- [ ] 1.3: Home → Clean (to put away) shows the same count as `sensor.laundry_hub_clean_to_put_away` (a member: their own count).
- [ ] 1.3: "Tried — returning" on an unassigned purchase card asks "Whose was this?"; the card moves to that person's Tried & returned.
- [ ] 1.3: After Dec 15 (SmartThings removed): 10 minutes later the "Washer not connected — settings shown as instructions" banner, the plan's written steps, Manual loads, and Re-detect offering only live devices / power sensors.
