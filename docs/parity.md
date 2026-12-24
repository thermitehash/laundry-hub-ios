# iOS ↔ panel parity

The app and the Home Assistant panel follow one design spec: the server's
[`design/tokens.json`](../design/tokens.json) and
[`design/components.md`](../design/components.md), copied here from
thermitehash/ha-laundry-hub at the tag in [`design/UPSTREAM`](../design/UPSTREAM)
(v0.3.13; unchanged since v0.3.4). The panel's own notes are in its `docs/parity.md`.

## Design tokens

- `scripts/gen_tokens.py` generates
  `Packages/LaundryKit/Sources/LaundryUI/Tokens.generated.swift` from
  `design/tokens.json`: colours (light and dark), the laundry-state colours,
  type sizes, spacing, radii, shadows, the touch size and the icons (SF Symbols
  with the same meaning as the panel's Material Design Icons).
- The **Check design tokens** build phase runs `gen_tokens.py --check` before
  the app compiles. The build fails if the Swift file no longer matches
  `tokens.json`.
- CI also runs `gen_tokens.py --upstream`, which fails if `design/tokens.json`
  differs from the server's copy at that tag. To take a new spec: copy the file,
  update `design/UPSTREAM`, then run `python3 scripts/gen_tokens.py`
  (or `make tokens`).

## Labels

The labels are the same words as the panel's. Some come from the server and
are shown as they are: the fit question's text, `method_label`, the duplicates
text, outfit notes and listings. Examples:

- Tried — returning
- Returned it
- Back to closet / To laundry
- Tight · Snug · Just right · Loose · Baggy, then Skip / Pause 30 days
- Keep · Store · Donate · Sell
- Wildcard
- Styled like the store photos
- From the store page, with Pairs with / Similar
- You already own…
- Refresh from link
- Drafts to review
- Waiting for a tap (name)…
- Confirm care · Care to confirm · Accept all suggestions · All care confirmed
- Darks · Hang rod — right? with Yes / Change / Decide later, and Right per field
- New garment · decide care later
- Wash a bin · Start load · Wash done · Load done · Dry in machine · Take out before drying
- Timer / Power sensor / Following the washer · washer-dryer
- How loads are followed · Put the bin's settings on the washer · Start it remotely when allowed
- Care rules

## Screenshots

`make screenshots` writes `docs/screenshots/<name>-<device>.png`. The names
match the panel's `docs/screenshots/panel-mobile/<name>.png` without the device
suffix.

| Name | Screen | Notes |
| --- | --- | --- |
| `1-home` | Home | |
| `12-home-purchases` | Home with Purchases first | |
| `2-closet` | Closet | |
| `3-add` | Add (waiting for a tag) | |
| `4-settings` | Settings | |
| `5-detail` | Garment page | |
| `13-purchases-inbox` | Purchase inbox | |
| `15-purchases-review` | Purchase Review mode | |
| `19-closet-no-tag` | Closet filtered to No tag | |
| `21-untagged-tags` | An untagged garment's Tag section | |
| `27-attach-countdown` | Attach tag: "Waiting for a tap (Alex)…" | v0.3 |
| `28-move-tag-picker` | Move tag here | v0.3 |
| `29-scan` | Scan: the phone-tap answer with Wore it / Wearing / Out | v0.3; see below |
| `30-suggestions` | Today's outfit | v0.3.1 |
| `31-fit-question` | The fit question | v0.3.0 |
| `32-still-want` | Still want this? | v0.3.1 |
| `33-tried-returned` | Tried & returned | v0.3.2 |
| `34-care-confirm` | Care to confirm (the bulk screen) | v0.3.7, app only |
| `35-care-question` | Garment page: "Colors · Hang rod — right?" | v0.3.7, app only |
| `36-wash-bin` | Wash a bin: settings and the split by dry type | v0.3.8, app only |
| `37-load` | The load on Home | v0.3.8, app only |
| `38-washer-settings` | Settings → Washer (linked washer first, mode chips, options) | v0.3.13, app only |
| `39-find-washer` | Find washer: best match, "Other devices (N)" | v0.3.13, app only |
| `69-wearing-today` | Today's outfit with a pick | v0.3.28; panel 66-wearing-home |
| `70-wearing-pick` | What are you wearing? | v0.3.28; panel 65 |
| `76-no-owner-settings` | Garments without an owner: Assign all, Review one by one | v0.3.10; in the panel's Settings → Wardrobe |
| `77-no-owner-closet` | Closet filtered to No owner | v0.3.10 |
| `78-no-owner-confirm` | Assign all asks first | v0.3.10; the panel uses the browser's own prompt |
| `79-garment-care-status` | Garment page: care icons, Stored beside where it is | v0.3.29; panel same name |
| `80-garment-status-menu` | Status in the ⋯ menu | v0.3.29; panel same name |
| `81-garment-pickers` | Edit details: the review's pickers, filled | v0.3.29; panel same name |
| `82-garment-shape-care` | Edit details: Fit & shape and care symbols | v0.3.29; panel same name |

27–33 come from `UITests/V3UITests.swift` and 34–38 from `UITests/LaundryUITests.swift`, in
light and dark, on the demo household with `-demoV3` scenarios. The panel has no shots of its
own for 34–38 (it shows them inside 1-home, 4-settings and 5-detail), so they use the next
free numbers.

## Intentional differences

- **What you're wearing** (0.3.28) has the panel's words and order. Clear sits in the sheet's top bar instead of next to
  Wearing this, and the pick isn't saved offline (DECISIONS #224).
- **On-device NFC.** Scan reads a tag with the phone and answers at once with
  the moves and the v0.3 wear actions. The panel's Scan waits 2 minutes for a
  station tap instead. So `29-scan` shows the phone-tap answer, not a countdown.
  The simulator can't show the system NFC sheet: the UI test uses a debug-only
  `laundryhub://scan?uid=` link.
- **Swipe gestures.**
  - Purchase cards: right is Match / New garment / Tried — returning; left is
    Dismiss / Not clothing.
  - The drafts queue: right is Keep, left is Discard.

  Every swipe also has a visible button, and VoiceOver actions, as in the panel.
- **Widgets and Control Center.**
  - Home Screen widgets and the Scan control are iOS-only.
  - So are the "Scan Laundry Tag" App Intent (Siri, Shortcuts, the Action button)
    and the app icon badge.
- **The Share extension.** Safari or a store app's share sheet gets "Add to
  Laundry Hub". It reads the page with `import/preview` and opens the same
  editable preview as Add. The panel pastes a link instead.
  - Signed out, offline, or a store that blocks reading: the link waits in the
    App Group, and the app's Add sheet picks it up.
  - Add also offers "Use link from clipboard?" with the system Paste button, so
    iOS doesn't show a paste prompt.
- **Notifications come from the phone.** With the HA companion app, Laundry Hub
  sends its notifications through Home Assistant. The app plans the same ones
  as local notifications, with the same buttons:
  - the fit question;
  - the pile reminder;
  - today's outfit, in the morning or before the shift;
  - returns still open after 14 days.

  In Automatic mode it skips anyone Home Assistant already notifies.
- **Body data stays in Home Assistant.**
  - The app neither shows nor edits weight sensors or measurements, and doesn't
    decode them into its cache. The panel's settings do.
  - "Show fit scores" is a switch in both. The app shows a score only when the
    server sends one.
- **Phone-only settings.** Device name, default tap action, continuous scan,
  sync and sign-in, the icon badge, and the notifications mode. Bins, stations,
  purchase emails and the AI entity stay in Home Assistant (Configure).
- **Dynamic Type and the system font.** The app uses SF Pro with Dynamic Type at
  the token sizes. The panel uses Inter and the browser's zoom.
- **Sheets.** The Scan button floats over the app's full-height sheets. The
  panel's sheets cover its tab bar.
- **"Store" in Still want this?** The button reads "Store" as in the panel. Its
  VoiceOver hint says "Store for the season".
- **Wash a bin is its own screen.** The panel expands the plan inside the Home card; the app
  pushes a screen from the bin chip, with Start load at the bottom.
- **Start load asks first with a linked washer.** The panel starts at once; the app confirms,
  because the washer may start remotely.
- **Washer settings and dry types are edited in the app** (admins), with Save only when
  something changed. The panel does the same in its Settings.
- **The phone-tap Undo is a toast,** not a notification: the tap happens in the app.
- **"Whose was this?" is a sheet** of household people (you first, preselected) with
  "Tried — returning" to confirm. A member is never asked: they can only pick themselves.
- **Re-detect after the washer goes offline** opens the Find washer sheet (without the washer
  that went away) with "Or follow a power sensor" below; the panel lists them on the card.
- **Find washer is a sheet** with a spinner, the best match first and a collapsed "Other devices
  (N)", as the panel's sheet. Role rows are two lines like the panel's; the entity picker is a
  standard iOS menu.
- **Settings → Washer** has the panel's order and wording (linked washer, mode chips with the
  helper line, options, power fields only with a sensor). Toggles and pickers save on change with
  "Saved"; number fields save after a short pause or on Return, since iOS has no "change" on blur.
- **The Closet tab badge** sits off the icon's top-right corner as in the panel; the app draws it
  into the tab icon because the system badge can't be moved.
- **Side by side.** `docs/screenshots/side-by-side/` puts the panel's 390×844 screenshot (left)
  next to the app's on the iPhone 17e simulator, also 390×844 points (right), light and dark.
- **The Clean (to put away) count** comes from `data.clean_to_put_away` (0.3.14) while it's current, then the
  server's sensor over HA's REST API, then the app's own count. The list behind the tile is the garments this device
  can see.
- **The progress flow** uses `data.flow`, then each garment's server `flow` once garments move (`changes` doesn't
  carry `data.flow`), so it's live and always the server's mapping. "Home" sits in the navigation bar where the
  panel has its header button.
- **Per-card purchase review** (0.3.16) has the panel's four steps (Whose is it?, details, care, finish) with the
  same dots, tags and wording, as a full-screen cover over Purchases instead of replacing the list in place; the
  list keeps its scroll position underneath. The text fields stack under their labels as in the panel; wash bin and
  dry type are chips with "Suggest for me" first. iOS adds a keyboard Done button. Side by side: panel 39–42 next
  to the app's 44–47 (the app numbers the details step before care, in step order).
- **"Done, I set it"** shows on the load card only, as in the panel's home.js; the plan shows the steps without it.

- **Days & suggestions** (1.16) has the panel's fields on a page per person. The phone shows the week or the rotation,
  not both, and the calendar and uniform-days rows only when they apply. The calendar is a list of Home Assistant's
  calendars instead of a typed entity id, and the rotation is a picker per day instead of typed words. The weather source
  is changed in Home Assistant's Configure page from both.
- **Garments without an owner** (1.17) have their own section in Settings instead of a note inside Wardrobe. The count,
  Assign all with you preselected, the question before it and Review one by one are the panel's.
