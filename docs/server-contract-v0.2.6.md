# How the app uses Laundry Hub v0.2.6–v0.2.8

Source: `docs/app-api.md` and `purchases.py` in thermitehash/ha-laundry-hub at v0.2.6 (`f5f2288`). The app was first
written against assumed shapes, then aligned to the released server. Each feature appears only when `api_info`
lists its capability, so v0.2.3–v0.2.5 servers keep working.

## Compatibility

- **`api_info`** carries `api_versions_supported` (`[1]`) and `min_client` (starts at `1`). The app calls
  `laundry_hub/hello {client_api_versions: [1], client_build}` when either field is present. `hello` isn't listed
  in `capabilities`.
- **`client_build`** is the app's `CFBundleVersion`, a build number that counts up from 1 with version 1.1 (version
  1.0's builds were timestamps). `min_client` uses the same numbers.
- **Verdicts:**
  - `client_too_old`, or a build below `min_client` → the "Update Laundry Hub" (app) screen.
  - `server_too_old`, or a missing `changes`/`if_rev` → "Update Laundry Hub in Home Assistant".
  - No `hello` (≤ v0.2.5) → compatible if `api_version == 1`.
- **Unknown build:** if the app's build number can't be read, the `min_client` check is skipped rather than locking
  anyone out.
- **When it checks:** on every reconnect, and when a `subscribe` event carries an `integration_version` different
  from the last `api_info`. *Server request:* send `integration_version` in an event after Laundry Hub reloads, so an
  app that stays open notices an update.
- **New error codes the app knows:** `quantity_too_low`, `cannot_split`, `cannot_merge`, `invalid_owner`. Any other
  unknown code shows one "Some features need an app update" banner and nothing breaks.

## Purchase cards are groups (`purchase_groups`)

**Fields the app reads:**

| Field | App |
|---|---|
| `quantity`, `quantity_locked` | the ×N stepper (can't go below matched units); a lock icon; **Recount** sends `set_quantity {quantity: null}` |
| `history[] {id, order_ref, order_date, store, unit_price, currency, quantity}` (oldest first) | "Purchase history", shown newest first; **Split** lists these lines |
| `matches[] {garment_id, units}`, `remaining`, `dismissed_units` | "1 of 3 matched · 1 dismissed"; the card stays in the inbox until `remaining` is 0 |
| `garment_id` | first match; cards from before v0.2.6 read as one match of all units |
| `fit`, `size_cut`, `cut`, `brand` | detail line: brand · colour · size · size line · fit (or cut) |

**Commands:**

- `purchases/match {card_id, garment_id, units}`: the app sends `units: 1` while more than one unit remains, so
  each garment takes one unit. With one unit left it sends no `units` (all remaining).
- `purchases/set_quantity {card_id, quantity | null}`
- `purchases/split {card_id, purchase_id}` → `{card, new_card}`. Offered when the card has more than one purchase
  line and no matches.
- `purchases/merge {card_id, other_id}`: Select mode with exactly two cards.
- `purchases/dismiss {card_id, not_clothing?}`: dismisses the remaining units.
- `purchases/cleanup_seen`: the **Hide** button next to Settings → Purchase emails → "Cleanup: N removed, M
  grouped".

All of these send `if_rev` = **the card's** rev, even when a `garment_id` is present.

## Assignment (`purchase_assign`)

- **Fields:** the owner chip shows `owner`; a "Suggested: name" chip shows `suggested_owner` and assigns on tap.
- **Assigning:** `purchases/assign {card_ids, owner}` → `{cards}`, from the owner chip or Select → **Assign to…**.
- **Filters:** All / Unassigned / each person.
- **Members:** `data.purchases.cards` holds their assigned waiting cards, `archived` theirs, and `mine` the matched
  ones. They can match a card to their own garments and dismiss it (the "purchase" policy). Everything else,
  including "New garment from this", stays admin-only in the app; members enrol tags first (v0.2.4).

## v0.2.7

`data.purchases.cleanup` became `{not_clothing, health, grouped}`, or `{skipped: true}`. The app shows whatever
counts arrive, plus a **Hide** button that calls `purchases/cleanup_seen`. `purchases/reclassify` isn't used yet.

## Garments without a tag (`untagged_garments`, v0.2.8, tag `v0.2.8` = `434bc91`)

Checked against the released tag. Its `docs/app-api.md` and server code are identical to PR #11 at `a43e03f`, which
the app was first built against.

- **Attach sessions:** one at a time, and a new one replaces the old (`hub.start_link`); 2 minutes; only an
  **unknown** tag links, and a known tag's tap does its normal action. The app tracks one session, restores it
  from `data.link` after a full load, and the waiting card says a known tag won't move.
- **Gating:** `untagged_garments` and `wear_log` gate separately. Wore it, `wear_count` and `last_worn` need
  `wear_log`; No tag, To laundry / Clean and the tag tools need `untagged_garments`.

| Server | App |
|---|---|
| `uids` may be empty; `tagged`, `state_source`, `state_updated`, `state_confidence` | "No tag" badge and card icon; "Clean" for put away with no location; "set by hand … may have changed" when confidence < 0.6 |
| `garment/create` without `uid` (members: for themselves) | Add → "No tag (wardrobe only)"; members always; "New garment from this" defaults to it |
| `garment/manual_state {action: to_laundry \| put_away}` | To laundry / Clean quick actions (and the Move Siri intent) |
| `garment/attach_tag {uid?, replace?, move?}` | Attach tag / Replace tag (wait for the next tap, 2:00 countdown, Cancel → `attach_cancel`); Move tag here (`move: true` after a confirm); typed tag ID (advanced) |
| `garment/remove_tag {uid?}` | the − next to a tag, or Remove tag(s) |
| `unknown/link_candidates {uid}` → `{garments}` | the unknown-scan sheet's "Link to an untagged garment" list |
| `tap` → `{known: true, linked: true, garment}` | "Tag attached to …" |

## Wears (`wear_log`, v0.2.8)

`garment/wear` → `{wear: {id, at, source}, garment}`, and `garment/wear_undo {wear_id}`. Entries decode as
`WearEntry {id, at?, source, station?}`. v0.3's `{source: "station", station}` and any unknown source or key are
accepted, and only `manual` entries offer Undo. "Wore it" is on every
garment, with a 10 s Undo. The garment screen shows `wear_count` and `last_worn`.
