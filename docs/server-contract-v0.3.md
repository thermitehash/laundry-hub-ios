# Server contract: Laundry Hub v0.3.0–v0.3.6

What the app relies on, from thermitehash/ha-laundry-hub `docs/app-api.md` at **v0.3.6**
(Heather runs v0.3.5). Everything is additive to api_version 1; unknown fields are ignored.
The fake server (`Packages/LaundryKit/Sources/FakeHA/FakeHAServer+V3.swift`) implements these shapes.

| Capability | From | The app uses |
| --- | --- | --- |
| `wear_tracking` | 0.3.0 | `state: "wearing"`, `out {since, pile, wear_logged}`, `wash_count`, `cost_per_wear`; tap actions `wore`/`wearing`/`out`; `garment/pile_action` |
| `fit` | 0.3.0 | `fit_question`, `fit_hints`, `retire_suggested`, `fit` (only with Show fit scores); `fit/answer`, `fit/skip`, `fit/pause`, `fit/retire_dismiss`; `owner/settings` |
| — | 0.3.0 | `data.link.by`; a member sees someone else's session with `garment_id: null`; `link_busy` |
| `suggestions` | 0.3.1 | `suggest/get`, `suggest/respond`, `stats/get`, `data.suggestions`, `data.stats`; `schedule` |
| `donate_sell` | 0.3.1 | `still_want`, `listing`, `garment/still_want`, `garment/lifecycle`, `garment/listing` |
| `tryons` | 0.3.2 | `tryon/*`, `garment/returned`, `data.tryons`, `tried_before` on cards and garments |
| `smart_add` | 0.3.4 | `import/preview`, `import/screenshot`, `garment/from_photos`, `import/save`, `garment/refresh_from_link`, `garment/drafts`; `care`, `styling_notes`, `styled_with`, `related_items`, `styled_owned` |

## v0.3.5

- **Suggestions are stored per person** and survive restarts. The server remakes them (local
  ranking, no AI) after midnight, when the day type changes, or when the forecast changes the
  clothes. `refreshed_because` says which. The app shows the stored one at every sync and
  launch (`suggest/get` with `refresh: false` for people who have one; `data.suggestions` on
  full reads). It asks for a new one only on Suggest again / Occasion / Athletic or the morning
  notification. Full reads are capped at every 3 hours, for stats.
- **`weather`** adds `high_c`, `low_c`, `precip_chance`, `wind_kmh`, `layer` (bool), `source`
  (`forecast` | `current`) and `window` (`[start, end]`). The forecast covers the hours the
  person is out: the shift on work days, the morning push time to the evening on days off, the
  next 12 hours on demand.
- **`garment/drafts`**: `list` | `create` | `edit` | `keep` | `discard`, with `edits` (name, brand,
  size, color, material, care, type, subtype, wash_bin, dry_type; `owner` for admins only,
  members get `owner_not_allowed`). `keep` takes `edits` in the same call. Answer:
  `{drafts, count, action, done}`. Drafts come oldest first, as full garment views plus
  `draft: {created, read_by, fields_read, duplicates}`. Admins may pass `owner` to list one
  person's drafts.
- `schedule.shift_hours`.

## v0.3.6 (display only in 1.2)

- `window_label` on a suggestion ("Shift 06:30–18:30 from calendar", "Day 07:05–21:00",
  "Next 12 hours"). A calendar work event's own start and end set the shift.
- `schedule.evening` ("Evening ends at").
- `data.weather`: `{entity, name, available, hourly, twice_daily, daily, recommended}`.

## Checked against the server source (v0.3.6)

- `tryon/from_card` files the try-on under the **card's** `owner`. An unassigned card's try-on
  has no person, so no per-person list shows it (the panel has the same limit). The app
  offers "Tried — returning" only on assigned cards.
- `owner/settings` answers with the person's settings (`owner_view`) and no `owner` key. That
  includes `weight_entity` and `measurements`, which the app never decodes.
