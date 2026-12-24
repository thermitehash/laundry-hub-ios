# Laundry Hub for iOS

A native iPhone app for [Laundry Hub](https://github.com/thermitehash/ha-laundry-hub). It does what
the Laundry Hub panel does, plus what only a phone can: read garment tags with the iPhone's NFC, take photos, work
offline, and offer widgets, a Control Center control and Shortcuts.

**Home Assistant is the database.** There's no other backend, no account and no analytics. The app talks only to
your own Home Assistant.

Needs **Laundry Hub 0.2.3 or later** (app API version 1) and **iOS 18**. In TestFlight as
**Laundry Hub: NFC Wardrobe** (the home-screen name is Laundry Hub).

## Features

- **Home:** closet and wash-bin tiles with counts and covers, drying (with the oldest), and a Missing card.
- **Closet:** search (including description values), filter chips with counts, every taxonomy facet, Needs review,
  Needs photo, Archived, the purchase inbox, a photo grid, and Select mode with bulk move, dry type, owner, Set
  field… and delete.
- **Add:** live station taps, Scan with iPhone, recent unknown tags or a typed tag ID, then basics (owner, bin, dry
  type, location), then wardrobe (camera or library, Import from link, purchase details, "From a recent order?").
- **Garment detail:** photo carousel (cover, delete), description chips with locks (edit, Reset to AI,
  Re-describe), size, wear for, uniform, purchase, tags, recent taps, and move or delete.
- **Purchases:** waiting and archived cards, Match (searchable), Dismiss, Not clothing, Restore, and the uniform
  offer. Each card's review (Laundry Hub 0.3.18) uses pickers instead of text boxes: kind of item, size by the way
  it's sized (letter, number with US/UK/EU, waist × inseam, shoe with width), length, up to three colors with
  shades, a photo or live camera color match that says the color's name, materials with an optional blend, Fit &
  shape, and the care symbols from the tag (with the words tags print). Suggestions come from the store's own brand
  and the owner's closet.
- **Settings:** server and role, sync status, iPhone tap settings, closets, bins, dry types, station health,
  purchase-email status, and a link to Laundry Hub's options in Home Assistant. Setup itself stays in HA.
- **Garments without an owner** (admins): Settings counts them, gives them all to one person (Laundry Hub 0.3.10) or
  opens them one by one in the Closet, which has a No owner filter.
- **Closets and wash bins** (Laundry Hub 0.3.19, admins): add, rename and delete closets; add wash bins and rename,
  recolor or delete them from the bin's settings page. Deleting asks where everything inside goes (another closet
  or "Not put away"; another bin), then asks once more. Garments without a tag get a Move row to put them in a
  closet by hand.
- **Offline-first:** every screen reads the on-device cache. Edits apply at once and are sent in order with
  `if_rev` when Home Assistant is reachable. If someone changed the same garment meanwhile, Home Assistant's version
  wins and a banner offers **Re-apply**.
- **Purchase inbox:** "Purchases · N to review" on Home and first in Closet. Swipe right to match, left to dismiss,
  or use **Review** to step through cards one at a time. Laundry Hub 0.2.6 adds quantities, purchase history,
  split/merge and assigning cards to people; each appears only when the server has it.
- **Garments without a tag** (Laundry Hub 0.2.8): add wardrobe-only garments, mark them To laundry or Clean, and
  attach, move, replace or remove tags later. **Wore it** (with a 10-second Undo) works on every garment and counts
  wears. An unknown scanned tag can be linked to an untagged garment.
- **Laundry Hub 0.3** (each feature shows only when the server lists it; Settings → Laundry Hub features says which
  version adds the rest):
  - **Wearing and the pile:** Wearing / Out badges, Wore it / Wearing / Out after a phone tap, Back to closet / To
    laundry, and wear count, last worn, cost per wear and washes on the garment page.
  - **Fit check-ins:** opt-in per person, with neutral questions on Home, the garment page and a notification
    (Tight · Snug · Just right · Loose · Baggy, Skip, Pause 30 days).
  - **Today's outfit:** on Home, with the morning or before-shift notification.
  - **Still want this?:** Keep, Store, Donate or Sell, with a sale listing you can copy and an Archived filter.
  - **Wardrobe stats** in Settings.
  - **Tried & returned:** with size notes and "Tried on in store".
  - **Easiest adding:** "Add to Laundry Hub" in the share sheet, "Use link from clipboard?", a screenshot fallback,
    photo-first add, up to 20 photos as drafts, and the store page's styling and related items.
  - **Care suggestions** (0.3.7): new garments get a suggested wash bin and dry type, never a blocker. A "Confirm
    care" badge, a "Care to confirm" screen with "Accept all suggestions", "Darks · Hang rod — right?" on the garment
    page and when it first reaches the laundry, and Settings → Care rules.
  - **Washer settings and loads** (0.3.8): washer settings per bin and dryer settings per dry type; "Wash a bin"
    splits the load by each garment's dry type, with the gentlest heat and what to take out before drying; a timer,
    a smart-plug power sensor or a linked washer (Settings → Washer). Start load always asks before a washer can start
    remotely. After a load, machine-dried garments show under "Clean (to put away)".
  - **0.3.16 (app 1.7):** review one purchase at a time. Each card has its own Review button (or tap its photo or
    title): Whose is it? → details → care → Tag it now or Wardrobe only. Name, brand, size, colour, material and care
    come prefilled from the order email, and wash bin and dry type as suggestions, each tagged "from email" or
    "suggested"; edit anything and the tag goes. A ×2 card or a multi-item order goes one item at a time with Next,
    and Done returns to Purchases where you were.
  - **0.3.15 (app 1.6):** the progress flow at the top of Home: Standby pile → Laundry bin → Drying → Closet for
    your own garments, live. Tap a step to see those garments.
  - **0.3.14 (app 1.5):** "Done, I set it" on drying set by hand, and the server's own Clean (to put away) count.
  - **0.3.10–0.3.13 (app 1.4):** Settings → Washer laid out like the panel (Find washer with the best match, the
    roles summary, mode chips, the power sensor picker, save on change); Undo after a phone tap also removes the
    learned rule; remote start only after an admin confirms; drying the washer can't take shown as steps.
  - **0.3.9:** Pause washer / Resume when the washer allows it; "Washer not connected — settings shown as
    instructions" with the steps written out and Re-detect; the server's Clean (to put away) count; and "Whose was
    this?" when an unassigned purchase was tried and returned.
- **Compatibility:** if Home Assistant's Laundry Hub is newer than the app understands, or too old for it, a full
  screen says which one to update (Retry checks again). Unknown responses never crash the app.
- **Diagnostics:** Settings → Sync shows server, user, revisions, last sync and last error, with **Reset local
  data** and **Share diagnostics** (no tokens).
- **Members:** household members (non-admin HA users) see only their own garments and can edit and tap them.
  Admin-only actions are hidden, and the server enforces them anyway.

## Reading tags with the iPhone

Press the round **Scan** button at the bottom centre of every screen (or use the Control Center control, the
lock-screen widget, the Action button, or say "Scan laundry tag with Laundry Hub"), then hold the tag near the top of
the iPhone. Unknown tags go straight
to Add; known garments show their actions ("Put away in Closet 1", "Into Darks", "Hang rod"…). Turn on **Keep
scanning after each tag** to sort a basket; it stops after a minute without a tap. A **default action** in Settings
skips the sheet.

**Limits (iOS):**

- iOS reads plain tags **only while the app is open and scanning**. It can't read them in the background, and
  tapping a tag with the phone locked does nothing. So it's always one press, then the tap.
- The app **never writes to tags** and doesn't request the NFC write entitlement.
- Taps made offline are queued but **expire after 10 minutes**, so a stale tap can't move a garment wrongly. The app
  tells you when that happens.

## Signing in

1. The app finds Home Assistant with Bonjour, or you type its address. Add a remote address too, and the app uses
   it whenever the home one doesn't answer.
   - **1.8:** if you signed in with only one address (say, the remote one while away), the app adds the other by
     itself: from Home Assistant's own settings (`internal_url` / `external_url`), or from Bonjour on home Wi-Fi.
     It saves an address only after a Bonjour record with Home Assistant's instance id (`uuid`) shows it's the same
     server, and checks a found Home address again before each use, so your token never goes to another server.
     Settings → Home Assistant marks it "Found automatically", with Remove.
   - **1.9:** Settings → Home Assistant → Home or Remote adds, edits or clears an address at any time, and
     Access token → Replace swaps a long-lived token. Each change connects once first and is saved only if it's the
     same Home Assistant (name, version and user); otherwise nothing changes. The Remote address and the token are
     shown only partly (`nz78…ui.nabu.casa`, `••••••abcd`). The app pins the Home Assistant it first connected to
     and checks it on every connect, so if Home and Remote ever point at two different servers it never syncs
     through the wrong one and Settings says which address to fix. When a matching Home Assistant is seen on home
     Wi-Fi but can't be proven automatically, Settings offers "Use as Home?".
2. **Sign in with Home Assistant** opens HA's own login page. The app's OAuth client ID is
   `https://thermitehash.github.io/laundry-hub-ios/client/` ([docs/client/index.html](docs/client/index.html)),
   which declares the redirect URI `laundryhub://auth`. The page must be live on GitHub Pages (main branch, `/docs`)
   before the web sign-in works.
3. **Advanced → long-lived access token** for development or unusual setups.
4. **Try the demo** (every build, from 1.5): a sample household on an in-process demo server, for App Review and
   anyone without a server yet. Nothing goes over the network; the demo isn't saved, and Settings → Leave the demo
   (or the next launch) clears it. UI tests use the same demo with `-demo`.

Tokens are kept in the Keychain and survive app updates. **Sign out** revokes the token on Home Assistant and removes
it. Keychain items outlive a deleted app, so from 1.5 the first launch after a reinstall clears any token left behind.
Signing out also deletes the cache, queued changes and photos from the phone.

## Compatibility

Every build needs Laundry Hub **0.2.3** or newer: API version 1 with `changes` and `if_rev`. Older servers get the
"update Laundry Hub" screen. Everything newer is switched on by the server's capabilities, so an older server
just hides those features.

| App build | Minimum Laundry Hub | Everything in the build needs |
|---|---|---|
| 1.0 (TestFlight, Nov 27–28) | 0.2.3 | 0.2.3 |
| 1.1 (2), 1.1 (3) | 0.2.3 | 0.2.8 (untagged garments, Wore it) |
| 1.2 (4) | 0.2.3 | 0.3.6 (wearing, fit, suggestions, smart add, drafts) |
| 1.3 (5) | 0.2.3 | 0.3.9 (care, loads, pause, clean count) |
| 1.4 (6) | 0.2.3 | 0.3.13 (washer parity) |
| 1.5 (7), 1.5 (8) | 0.2.3 | 0.3.14 ("Done, I set it", clean counts) |
| 1.6 (9) | 0.2.3 | 0.3.15 (progress flow) |
| 1.7 (10) | 0.2.3 | 0.3.16 (per-card purchase review) |
| 1.8 (11) | 0.2.3 | 0.3.16 (app-only: missing Home/Remote address added automatically) |
| 1.9 (12) | 0.2.3 | 0.3.16 (app-only: edit addresses and the token, one Home Assistant per account) |
| 1.10 (13) | 0.2.3 | 0.3.16; 0.3.17 for `if_rev` on every write (fix: "Tried — returning" wasn't saved) |
| 1.11 (14) | 0.2.3 | 0.3.16; 0.3.18 for the review's pickers, suggestions and care symbols |
| 1.11 (15) | 0.2.3 | 0.3.16; 0.3.18 (review opens each step at its top; Scan button no longer covers choices) |
| 1.12 (16) | 0.2.3 | 0.3.16; 0.3.19 to add, rename and delete closets and wash bins and to move untagged garments |
| 1.13 (17) | 0.2.3 | 0.3.16; 0.3.18 for matching a garment's color with the camera on its page; 0.3.20 for Standby pile and Whose closet |
| 1.17 (21) | 0.2.3 | 0.3.16; 0.3.10 for giving all garments without an owner to one person |
| 1.16 (20) | 0.2.3 | 0.3.16; 0.3.6 for all of Days & suggestions (day plan 0.3.1, shift length 0.3.5, evening end 0.3.6) |
| 1.15 (19) | 0.2.3 | 0.3.16; 0.3.28 for picking what you're wearing today |
| 1.14 (18) | 0.2.3 | 0.3.16; 0.3.20 for showing only the owner's closet on a garment's page |
| 1.18 (22) | 0.2.3 | 0.3.16; 0.3.29 for the review's pickers and Status in the ⋯ menu on a garment's page |
| 1.19 (23) | 0.2.3 | 0.3.16; 0.3.30 for weather in Home Assistant's units |
| 1.20 (24) | 0.2.3 | 0.3.16; 0.3.31 to keep what you're wearing off the Standby pile |

The first 1.0 builds (Nov 27) assumed 0.2.3 without checking it; the check came with the 1.0 builds of Nov 28.

## Privacy

The app talks only to your own Home Assistant. It has no accounts, analytics, crash reporting, ads, tracking or
third-party SDKs. Notifications are local, scheduled by the app. See [docs/privacy-audit.md](docs/privacy-audit.md)
and the policy, `PRIVACY.md` in thermitehash/ha-laundry-hub.

## Building

Requirements: Xcode 26 or later, iOS 18 SDK. No third-party packages.

```sh
make test          # package unit + integration tests on the simulator, then the app build
make package-test-mac   # the same tests on the Mac, without a simulator (fastest)
make ui-test       # UI tests (every tab, light/dark, largest text) on the demo home
make screenshots   # UI tests on iPhone 17 and iPhone 18 Pro, exported to docs/screenshots/
make bump          # next build number (Config/Base.xcconfig)
make testflight    # signed Release archive + upload to App Store Connect (see docs/testflight.md)
make project       # regenerate LaundryHub.xcodeproj (only when targets or settings change)
```

These run on a Mac, not on GitHub: pull requests there only check the design tokens. To run the tests on
GitHub anyway, use Actions → CI → Run workflow.

To run on a device, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` (git-ignored) and set your team ID.

### Layout

| Path | What |
|---|---|
| `Packages/LaundryKit/Sources/LaundryAPI` | Models, taxonomy, commands, permissions and closet search (pure Swift) |
| `…/HAClient` | Websocket connection, OAuth and tokens, Keychain, Bonjour, reconnect, photo HTTP |
| `…/Store` | SwiftData cache, outbox, sync engine, photo cache, widget summary |
| `…/NFC` | Tag UID formatting and the Core NFC reader |
| `…/LaundryUI` | Design tokens generated from the server's `design/tokens.json`, the smart-add preview, small shared views |
| `…/FakeHA` | In-memory Home Assistant + Laundry Hub 0.2.3 for tests and demo mode |
| `App/` | The SwiftUI app: `Features/{Home,Closet,Add,Detail,Purchases,Settings,Scan}`, intents |
| `Widgets/` | Widgets and the Control Center control |
| `Shared/` | Code compiled into the app and its extensions (the Scan intent, shared config) |
| `ShareExtension/` | "Add to Laundry Hub" in the share sheet |
| `design/` | The server's design spec (`tokens.json`, `components.md`) at the tag in `UPSTREAM`; see [docs/parity.md](docs/parity.md) |
| `UITests/` | Screenshot and flow tests |

See [DECISIONS.md](DECISIONS.md) for why things are the way they are, and [docs/testflight.md](docs/testflight.md)
for releasing.
