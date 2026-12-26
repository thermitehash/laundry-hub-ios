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
| 1.5 (7) | 2026-11-29 | Server v0.3.14: "Done, I set it" on drying set by hand and the server's Clean (to put away) count. Distribution prep: Try the demo on the first screen (release builds too), Settings → About (versions, Privacy, Support), plain-word permission strings, the token cleared on the first launch after a reinstall, docs/app-store.md and docs/privacy-audit.md. Uploaded internal-only (`make testflight INTERNAL=1` sets `testFlightInternalTestingOnly`), so it can't go to the external group; the first external build needs a plain `make testflight`. |
| 1.6 (9) | 2026-11-30 | Server v0.3.15: the progress flow at the top of Home (Standby pile → Laundry bin → Drying → Closet, your own garments, live), each step opening the filtered Closet. |
| 1.7 (10) | — | Server v0.3.16: review one purchase at a time (each card's own Review button, or tap its photo or title): Whose is it? → details → care → Tag it now / Wardrobe only, prefilled from the order email and tagged "from email" / "suggested"; ×N cards and multi-item orders one item at a time. Archived, not uploaded on its own: folded into 1.8 (11). |
| 1.8 (11) | 2026-12-01 | App-only: when the account has only a Home or only a Remote address, the app adds the missing one from Home Assistant's `get_config` (Bonjour on home Wi-Fi as the fallback), only after Bonjour shows the same instance `uuid`; Settings marks it "Found automatically" with Remove. Includes 1.7 (10)'s per-card purchase review. Uploaded with plain `make testflight` export settings (public group allowed). |
| 1.9 (12) | 2026-12-04 | App-only. Settings → Home Assistant: add, edit or clear Home and Remote after sign-in (each checked by connecting first: same Home Assistant or nothing changes), Access token → Replace for long-lived tokens, "Use as Home?" when a matching Home Assistant is seen on home Wi-Fi. The Remote address and the token are masked everywhere. Home and Remote pointing at two different Home Assistants is detected on every connect: the wrong one is never synced through and Settings says so. Uploaded with plain `make testflight` export settings (public group allowed). |
| 1.20 (24) | — | What you're wearing isn't on the Standby pile (Laundry Hub 0.3.31): the pile's count, list and reminder leave it out, and the picker lists Wearing now first. |
| 1.19 (23) | 2026-12-24 | Today's outfit shows the weather in Home Assistant's units: °F and mph, or °C and km/h (Laundry Hub 0.3.30; older versions keep °C). |
| 1.18 (22) | 2026-12-24 | Garment page: Edit details opens the purchase review's pickers already filled (kind, size with length, colors and shades, materials and blend, Fit & shape, care symbols), and Save changes only what you changed; Status moved into the ⋯ menu, shown beside where it is when not Active; care symbols under the name; one "Out" badge in the scan sheet (Laundry Hub 0.3.29). Includes 1.17 (21)'s garments without an owner. |
| 1.17 (21) | — | Settings → Garments without an owner: give them all to one person, or review them one by one in the Closet, which has a No owner filter. Assign all needs Laundry Hub 0.3.10. Not uploaded on its own: folded into 1.18 (22). |
| 1.16 (20) | 2026-12-22 | Settings → Days & suggestions, as in the panel: the weather source, and per person a weekly plan, rotation, calendar or usual days, shift start and length, uniform days, single changed days, and when today's outfit is sent. Works with the Laundry Hub versions that have outfit suggestions. |
| 1.15 (19) | 2026-12-22 | Today's outfit: pick what you're wearing, change it or clear it, Standby pile listed first; the card shows it until midnight (Laundry Hub 0.3.28). |
| 1.14 (18) | 2026-12-22 | Garment page: where it is now at the very top; one compact row of tiles instead of large buttons; only the closet assigned to the garment's owner (every closet when it has no owner, or its owner has no closet); the closet it's already in and other actions that can't be used aren't shown. |
| 1.13 (17) | 2026-12-21 | Garment page: Color → Match with camera or From a photo names the color and adds it (Laundry Hub 0.3.18 or later). Laundry Hub 0.3.20: Standby pile button on any garment (untagged too); Settings → Closets → Whose closet sets people's default closet; an untagged garment's Clean puts it in its owner's closet. |
| 1.12 (16) | 2026-12-20 | Laundry Hub 0.3.19: Settings → Closets to add, rename and delete closets, and wash bins added, renamed, recolored and deleted; deleting moves what's inside first, to where you pick, and asks once more. Untagged garments get a Move row (any closet, To laundry, Clean, not put away). Home, the Closet filters, Add and the default tap action list every closet. Older Laundry Hub keeps the two closets. Signing out clears saved purchase-review choices (#30). Uploaded with plain `make testflight` export settings (public group allowed). |
| 1.11 (15) | 2026-12-20 | Purchase review: Done is now Cancel, which keeps your choices so far (not the item) and reopens where you left off; a failed Add says why in the review. Fix: Match with camera showed a black picture and never matched; it now starts reliably and says why if the camera can't run (Try again). Care symbols: Gentle reads “Gentle / Delicate”. Purchase review: each step opens at its top (no more landing mid-page on Care), and the Scan button no longer covers chips or buttons (a band at the bottom of the review keeps them clear). |
| 1.11 (14) | 2026-12-20 | Laundry Hub 0.3.18: the purchase review's pickers (kind, size by kind with length, colors with shades and a photo or live camera match, materials with blend, Fit & shape), suggestions from the store's brand and the closet, care symbols with their words, and "Read the email again". US English throughout. Uploaded with plain `make testflight` export settings (public group allowed). |
| 1.10 (13) | 2026-12-20 | Fix: Tried — returning on a purchase card is saved again (if_rev only sent where the server accepts it; Laundry Hub 0.3.17 accepts it on every write). A refused change takes down its success toast. Uploaded with plain `make testflight` export settings (public group allowed). |
| 1.5 (8) | 2026-11-30 | Same code as 1.5 (7), uploaded with plain `make testflight` so it can go to the Public (external) group and Beta App Review. |
| 1.0 (202611280546) | 2026-11-28 | The saved sign-in is updated in place, so a failed Keychain write can't lose it. |
| 1.0 (202611280602) | 2026-11-28 | Same app code. Uploaded after the store name changed to "Laundry Hub: NFC Wardrobe" (the store name comes from App Store Connect, not the build). |

## Getting a crash report off the iPhone

- On the phone: Settings → Privacy & Security → Analytics & Improvements → Analytics Data → the newest
  `LaundryHub-….ips` → Share.
- Or with the phone plugged in: Xcode → Window → Devices and Simulators → the phone → View Device Logs.
- TestFlight crashes also appear in Xcode → Window → Organizer → Crashes (that's where the 1.0 wake crash came from).
- In the app: Settings → Sync → Share diagnostics sends the app's own log (connection and sync events, no tokens).

**Release notes, 1.20 (24)** (What to Test for this build):

> Clothes you have on no longer count as on the Standby pile. They go there when you take them off, or at midnight.
> "What are you wearing?" lists Wearing now first. Needs Laundry Hub 0.3.31.

**Release notes, 1.19 (23)** (What to Test for this build):

> Today's outfit on Home shows the temperature and wind in the units your Home Assistant uses. Needs Laundry Hub 0.3.30.

**Release notes, 1.18 (22)** (What to Test for this build):

> On a garment's page, Edit details opens the same pickers as a purchase review, with what the garment already has
> chosen: size and length, colors and shades, materials, Fit & shape and the care symbols. Save changes only what you
> changed. Status (Active, Stored, For sale…) moved into the ⋯ menu; a garment that isn't Active says so beside where it
> is. The care label's symbols show under the name. Needs Laundry Hub 0.3.29.
>
> Give every garment an owner. If some have none, Settings shows how many: pick a person and tap Assign all, or tap
> Review one by one to see just those in the Closet. The Closet also has a No owner filter.

To check on a phone: a garment added through a purchase review opens with its size, colors and care symbols chosen; a change saved in
the app shows in the panel's Edit, and the other way around.
The number of garments without an owner in Settings matches the panel's Settings → Wardrobe, and an owner set in the app shows in
the panel.

**Release notes, 1.16 (20)** (What to Test for this build):

> Set your work days on the phone. In Settings, under Days & suggestions, tap your name: a weekly plan, a rotation such
> as 24 on and 48 off, a Home Assistant calendar, or what you usually wear. Set your shift start and length, change a
> single day, and choose when today's outfit is sent.

To check on a phone: a change saved in the app shows in the panel's Settings → Days & suggestions, and the other way
around; the calendar list shows Home Assistant's calendars by name.

**Release notes, 1.15 (19)** (What to Test for this build):

> Tell the app what you have on. On Home, under Today's outfit, tap Pick what I'm wearing and choose: what's on the
> Standby pile comes first, then the closet. The card, the panel and any outfit display show it until midnight. Change
> it, clear it, or look at suggestions any time. Needs Laundry Hub 0.3.28.

To check on a phone: a pick made in the app shows on the bathroom display and in the panel, and a pick made in the panel
shows in the app within a few seconds.

**Release notes, 1.14 (18)** (What to Test for this build):

> A garment's page now says where it is at the very top, and its buttons fit in one compact row. Only its owner's
> closet is offered (set in Settings → Closets → Whose closet). A garment with no owner gets Put away, with every
> closet in a menu. The closet it's already in isn't listed.

**Release notes, 1.13 (17)** (What to Test for this build):

> On a garment's page, tap Color, then Match with camera (or From a photo): point at the fabric and the color is
> named and added. Tap Save to keep it. Untagged garment: tap Standby pile, then Back to closet. Settings → Closets →
> a closet → Whose closet: pick people and Save; Back to closet and an untagged garment's Clean then put their
> clothes there. Needs Laundry Hub 0.3.20
> for the last two.

**Release notes, 1.12 (16)** (What to Test for this build):

> Settings → Closets: add a closet, rename one, or delete it. Deleting asks where the garments inside go (another
> closet or "Not put away"), then asks once more. Wash bins: Add wash bin, and tap a bin to rename it, change its
> color or delete it (its garments move to the bin you pick, even ones in the wash now). A garment without a tag
> now has Move buttons for each closet. Needs Laundry Hub 0.3.19.

**Release notes, 1.11 (15)** (What to Test for this build):

> In a purchase review, Cancel keeps your choices so far without adding the item; open it again to finish. Match with camera works again: point at the fabric and the color is named. If the camera can't start, the
> sheet says why, with Try again. In the purchase review, Next and Back now open each step at its top, and the Scan button no longer sits on top of
> the last row of choices.

**Release notes, 1.11 (14)** (What to Test for this build):

> Reviewing a purchase now uses pickers instead of typing. Pick the kind of item and its size the way it's sized
> (letter, number with US/UK/EU, waist × inseam, or shoe size with width), Length, up to three colors with an
> optional shade, the materials, and optional Fit & shape. "Match with camera" or "From a photo" names the color
> for you. On the care step, tap the symbols from the tag; choices that contradict each other turn off. Needs
> Laundry Hub 0.3.18; older versions keep the text boxes.

**Release notes, 1.10 (13)** (What to Test for this build):

> Fixed: "Tried — returning" on a purchase card said "Added to Tried & returned" and then "wasn't saved: not a valid
> option at 'if_rev'". It now saves with any Laundry Hub version. If a change is ever refused, the "Added…" message
> goes away so it never shows next to the error.

**Release notes, 1.9 (12)** (What to Test for this build):

> Settings → Home Assistant now lets you add or change your Home and Remote addresses after signing in, and replace a
> long-lived access token. Each change is checked by connecting first, and nothing changes if it's a different Home
> Assistant or doesn't answer. Your remote address and token are only ever shown partly. If Home and Remote ever
> point at two different Home Assistants, the app keeps using the right one and tells you which to fix.

**What to Test** text for TestFlight (paste it under the build):

> You need the Laundry Hub integration on your own Home Assistant (github.com/thermitehash/ha-laundry-hub), or tap
> "Try the demo" on the first screen. Sign in, scan a garment tag with Scan, wash a bin, and try editing in Airplane
> mode. Report anything that looks wrong with a screenshot (TestFlight → Send Beta Feedback).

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
| Sign-in for review | Not needed: **Try the demo** on the first screen shows every feature (release builds too, from 1.5). Say so in the review notes; full text in [app-store.md](app-store.md). |
| NFC | "Reads the UID of the NFC tags sewn into garments, like the user's Home Assistant tap stations. Never writes." |
| Local network | "Finds the user's Home Assistant server on the home network." |

## External testing (public link)

- Group: **Public** (external), public link on, open to anyone, no tester limit. Created 2026-11-30.
- Public link: **https://testflight.apple.com/join/FrjE89mb**. Testers can join once Beta App Review approves a build in the group.
- 1.5 (8) submitted for Beta App Review on 2026-11-30 (status: Waiting for Review). What to Test and Test Information are filled from docs/app-store.md.
- Heather adds the link to the ha-laundry-hub README.
- Each later build: add it to the Public group. Builds with the same version usually skip a second full review.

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
- [ ] 1.6: Home shows the flow strip in one row (light and dark); the counts match the panel's for the same person.
- [ ] 1.6: Tap a garment's tag at a station: the strip moves within a few seconds without pulling to refresh.
- [ ] 1.6: Each step opens the filtered Closet ("Yours · <step>" chip removes it; Home goes back); Drying shows both groups.
- [ ] 1.6: VoiceOver on the strip reads "Laundry bin, N items, button".
- [ ] 1.6: A member sees only their own counts; an HA user not linked to a person sees no strip.
- [ ] 1.8: Sign out, sign in away from home (cellular) with only the Remote address; back on home Wi-Fi, open the app: Settings → Home shows the home address with "Found automatically" and Using switches to Home (allow Local Network when asked).
- [ ] 1.8: Settings → Remove found Home address: Home says "Not set", Using goes to Remote, and it isn't added back on the next launch.
- [ ] 1.8: Turn Local Network off for Laundry Hub in iOS Settings: a found Home address isn't used (Using stays Remote), and nothing new is added.
- [ ] 1.8: An account with both addresses typed: nothing changes, no "Found automatically".
- [ ] 1.9: Heather's account (Remote + long-lived token, Home "Not set"): on home Wi-Fi, Settings → Home → Add → 192.168.1.38:8123 → Save. Home shows it, Using switches to Home, Remote and Access token unchanged, nothing reloads.
- [ ] 1.9: Settings → Home → Edit → an address of another Home Assistant (or a wrong IP): an error, nothing saved.
- [ ] 1.9: Settings → Remote → Edit: the field is empty with "nz78…ui.nabu.casa" as the hint; Cancel leaves it as it was.
- [ ] 1.9: Settings → Access token shows ••••••xxxx; Replace with a mistyped token: an error, the old one still works; Replace with a new token from the HA profile: still connected after.
- [ ] 1.9: Nowhere shows the full Remote address or the token: Settings, Sync → Server, About, Share diagnostics.
- [ ] 1.9: If 1.9 shows "Found 192.168.1.38:8123 on your network. Use as Home?": Use saves it; Not now hides it until the next launch.
- [ ] 1.9: Share diagnostics after a launch on home Wi-Fi with Home not set: an "address finder: saved nothing: …" line says why.
- [ ] 1.9: Update from 1.8 keeps the sign-in, the cache and anything waiting to send.
- [ ] 1.5: A Samsung load with machine-dry garments: "Done, I set it" hides the banner, on this phone and in the panel.
- [ ] 1.5: Home → Clean (to put away) matches the panel's count after a load (a member: their own count).
- [ ] 1.5: Resume shows only for an admin with remote start on; a member sees Pause only.
- [ ] 1.5: Delete the app, reinstall from TestFlight: it opens on sign-in (the old token isn't reused).
- [ ] 1.5: Signed out: Try the demo → every tab works → Settings → Leave the demo → back to sign-in.
- [ ] 1.5: Settings → About: app 1.5 (7), server Laundry Hub 0.3.14, Privacy and Support open the GitHub pages.
- [ ] 1.5: First Scan, first camera photo and first notification each ask once, with the new wording.
- [ ] 1.3: Pause washer / Resume on a running Samsung load with remote control on (the buttons only appear then; members too).
- [ ] 1.3: Home → Clean (to put away) shows the same count as `sensor.laundry_hub_clean_to_put_away` (a member: their own count).
- [ ] 1.3: "Tried — returning" on an unassigned purchase card asks "Whose was this?"; the card moves to that person's Tried & returned.
- [ ] 1.3: After Dec 15 (SmartThings removed): 10 minutes later the "Washer not connected — settings shown as instructions" banner, the plan's written steps, Manual loads, and Re-detect offering only live devices / power sensors.
