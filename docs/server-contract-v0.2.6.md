# What the app expects from Laundry Hub v0.2.6

Server v0.2.6 is still being built. The app's v0.2.6 features were written against the shapes below and a fake server
(`Packages/LaundryKit/Sources/FakeHA`). Each feature appears only when `api_info.capabilities` lists it, so a v0.2.5
server keeps working unchanged. If the real server ends up different, change the decoders in
`Sources/LaundryAPI` and the commands in `Commands.swift`. Every decoder is lenient: missing fields get defaults and
unknown fields are ignored.

## Compatibility (capability `hello`)

`api_info` gains:

```json
{"api_version": 1, "integration_version": "0.2.6", "min_client": 202611290000, "api_versions_supported": [1],
 "capabilities": ["hello", "...", "purchase_groups", "purchase_assign"]}
```

- `min_client` is the lowest app **build number** (`CFBundleVersion`, a UTC timestamp such as `202611290115`) the
  server accepts. Use `null` or leave it out for no minimum.
- `api_versions_supported` lists every app API version the server speaks.

`laundry_hub/hello` (policy: read):

```json
→ {"client_api_versions": [1], "client_build": 202611290115}
← {"compatible": true, "reason": null, "api_version": 1, "min_client": 202611290000, "min_server": null}
```

- `reason` is `"client_too_old"`, `"server_too_old"` or `null`.
- `min_server` is optional. Set it when the server knows that this client needs a newer Laundry Hub.

What the app does:

| Situation | App |
|---|---|
| `hello.reason == "client_too_old"`, or `client_build < min_client`, or every `api_versions_supported` > 1 | "Update Laundry Hub" (app update) screen |
| `hello.reason == "server_too_old"`, or `api_versions_supported` all < 1, or `changes`/`if_rev` missing | "Update Laundry Hub in Home Assistant" screen |
| No `hello` and no `min_client` (≤ v0.2.5) | Compatible if `api_version == 1` |
| Optional capability missing | The feature is hidden, with a "Needs Laundry Hub 0.2.6" note |
| Unknown error code or response shape | Logged. One "Some features need an app update" banner; everything else keeps working |

The app checks again on every reconnect, and when a `subscribe` event carries an `integration_version` different
from the last `api_info`. **Please include `integration_version` in an event when Laundry Hub reloads after an
update**, so an app that stays open notices.

## Purchase groups (capability `purchase_groups`)

A card can stand for several units of one product. New fields on purchase cards:

```json
{"id": "c2", "quantity": 3, "quantity_locked": false, "garment_ids": ["g4"],
 "history": [{"date": "2026-11-24", "store": "Old Navy", "price": 19.99, "currency": "USD", "quantity": 1, "order_ref": "ON-55102"}]}
```

- `garment_ids` holds the garments matched so far, one per unit. `garment_id` stays as the first one, for older
  clients.
- `quantity_locked` is set once someone changes the quantity by hand. Later emails must not change it.
- `history` lists every order line merged into the card, newest first.

Commands (all admin):

| Command | Params | Answer |
|---|---|---|
| `purchases/set_quantity` | `card_id`, `quantity` (≥ 1) | the card (`quantity_locked: true`) |
| `purchases/split` | `card_id`, `quantity` (units to move, 1…units−1) | `{cards: [original, new]}` |
| `purchases/merge` | `card_ids` (≥ 2; merged into the first) | the merged card; the others come back in `changes.deleted` |
| `purchases/match` | `card_id`, `garment_id` | matches **one unit** per call; the card becomes `matched` when `garment_ids.count == quantity` |

## Assignment (capability `purchase_assign`)

New fields on purchase cards: `owner` (the person it's for, or `null`) and `suggested_owner` (a person or `null`).

| Command | Policy | Params | Answer |
|---|---|---|---|
| `purchases/assign` | admin | `card_ids`, `owner` (person entity or `null`) | `{updated: n}` |
| `purchases/match` | admin, or a member when `card.owner` is their person and the garment is theirs | as above | as above |

For a member:

- `data.purchases.assigned` holds the waiting cards assigned to them.
- `changes.purchases` includes those cards, and cards that stop being theirs come back in `deleted`.
- Errors use the existing codes (`unauthorized`, `not_found`).

## Purchase email status

The app shows these when they're present (all optional):

- `data.purchases.unreadable` (v0.2.4): the app shows a count, and a retry button that calls
  `purchases/retry_unreadable`.
- `data.purchases.cleanup`: a `{name: count}` map. The app shows each name in words, for example
  `"duplicates_merged": 3` appears as "Duplicates Merged · 3".
