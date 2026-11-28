# How the app uses Laundry Hub v0.2.6

Source: `docs/app-api.md` and `purchases.py` in thermitehash/ha-laundry-hub at v0.2.6 (`f5f2288`). The app was first
written against assumed shapes, then aligned to the released server. Each feature appears only when `api_info`
lists its capability, so v0.2.3–v0.2.5 servers keep working.

## Compatibility

- **`api_info`** carries `api_versions_supported` (`[1]`) and `min_client` (starts at `1`). The app calls
  `laundry_hub/hello {client_api_versions: [1], client_build}` when either field is present. `hello` isn't listed
  in `capabilities`.
- **`client_build`** is the app's `CFBundleVersion`, a UTC timestamp such as `202611281530`. To ever block old apps,
  set **`min_client` in that numbering**. Any timestamp build is ≥ 1, so the default never blocks.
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
