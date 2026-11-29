# iOS ↔ panel parity

The app and the Home Assistant panel follow one design spec: the server's
[`design/tokens.json`](../design/tokens.json) and
[`design/components.md`](../design/components.md), copied here from
thermitehash/ha-laundry-hub at the tag in [`design/UPSTREAM`](../design/UPSTREAM)
(v0.3.4). The panel's own notes are in its `docs/parity.md`.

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

27–33 come from `UITests/V3UITests.swift` in light and dark, on the demo
household with `-demoV3` scenarios.

## Intentional differences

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
