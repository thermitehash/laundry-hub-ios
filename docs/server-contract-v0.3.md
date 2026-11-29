# Server contract: Laundry Hub v0.3.0–v0.3.9

What the app relies on, from thermitehash/ha-laundry-hub `docs/app-api.md` at **v0.3.8**
(Heather runs v0.3.5). v0.3.9 is in progress: its fields below are guesses, gated so nothing
shows until the server sends them. Everything is additive to api_version 1; unknown fields are ignored.
The fake server (`Packages/LaundryKit/Sources/FakeHA/FakeHAServer+V3.swift`) implements these shapes.

| Capability | From | The app uses |
| --- | --- | --- |
| `wear_tracking` | 0.3.0 | `state: "wearing"`, `out {since, pile, wear_logged}`, `wash_count`, `cost_per_wear`; tap actions `wore`/`wearing`/`out`; `garment/pile_action` |
| `fit` | 0.3.0 | `fit_question`, `fit_hints`, `retire_suggested`, `fit` (only with Show fit scores); `fit/answer`, `fit/skip`, `fit/pause`, `fit/retire_dismiss`; `owner/settings` |
| — | 0.3.0 | `data.link.by`; a member sees someone else's session with `garment_id: null`; `link_busy` |
| `suggestions` | 0.3.1 | `suggest/get`, `suggest/respond`, `stats/get`, `data.suggestions`, `data.stats`; `schedule` |
| `donate_sell` | 0.3.1 | `still_want`, `listing`, `garment/still_want`, `garment/lifecycle`, `garment/listing` |
| `tryons` | 0.3.2 | `tryon/*`, `garment/returned`, `data.tryons`, `tried_before` on cards and garments |
| `care_suggest` | 0.3.7 | `care_status`, `care_suggestion`; `care/confirm`, `care/bulk_confirm`, `care/suggest`, `care/rules`, `care/rule_delete`; `purchases/new_garment` `care`; `data.care_rules` |
| `care_fields` | 0.3.8 | `care_confirmed {wash_bin, dry_type}`; `care/confirm` `fields` |
| `wash_settings` | 0.3.8 | zone `settings` and `summary`; `zone/settings` |
| `loads` | 0.3.8 | `load/plan`, `load/start`, `load/done`, `load/cancel`; `data.load` |
| `washer_link` | 0.3.8 | `washer/devices`, `washer/detect`, `washer/config`; `data.washer` |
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

## v0.3.7: care suggestions

- Purchase cards never need a wash bin or dry type. `purchases/new_garment {card_id, care}`:
  `"accept"` (confirmed if `confidence >= 0.75`), `"later"` (always to confirm), or
  `{wash_bin, dry_type}` (confirmed, and teaches a rule if it differs).
- Suggestion order: a learned care rule, then the AI (name, brand, type, colours, material,
  care text and the bin/dry-type names only), then a colour / material / care-text guess.
- While `to_confirm`, the garment's own `wash_bin`/`dry_type` hold the suggestion: the app
  sorts by them and shows "(suggested)".
- A phone tap: `available_actions` offers `in_wash:<every bin>`. Picking another bin confirms
  the wash bin and learns a rule; the answer's garment has `care_suggestion.undo_bin`. The app
  shows "Got it: … goes in Reds from now on." with Undo (`care/confirm` with the old bin).
- `care/rule_delete` is admin-only; `unknown_rule` when it's gone.

## v0.3.8: settings, loads and the washer

- Wash bin `settings`: `cycle`, `water_temperature`, `spin`, `soil`, `detergent`, `softener`,
  `bubble_soak`, `extra_rinse`, `wrinkle_prevent`, `cycle_minutes`, `notes`. Dry type
  `settings`: `method` (machine | hang | flat | drip), `cycle`, `heat`, `dryness`, `minutes`,
  `instructions`. Defaults come from the zone's name. `zone/settings` takes only what changed
  (`null` = back to the default); `invalid_setting` otherwise.
- `load/plan {wash_bin}`: `wash_summary`, `notes`, `cycle_minutes`, `machine {count, garments,
  heat, dryness, minutes, label, reason, text}`, `take_out {count, label, text, groups}`,
  `suggested`, `combo`. Garment refs: `{id, name, owner, dry_type, photo, photo_url,
  suggested}`. Members: only their own garments in the lists, counts household-wide, no
  `reason`.
- Loads, one at a time: `load/start` (`load_running`, `empty_bin`), `load/done {step: wash |
  all}` (`no_load`), `load/cancel`. With a linked washer, start puts the bin's settings on the
  machine (only if `apply_settings` and it isn't running) and starts it only if
  `remote_start` is on and the machine allows remote control. `data.load` adds `applied`
  (the read-back), `status`, and for members `machine_count` / `take_out_count`.
- After the wash phase, take-out garments are `drying`. At the end, machine-dried garments
  are `put_away` with `location: "laundry"` (clean, not put away: the app's "Clean (to put
  away)"). With a separate dryer they're `drying` in between.
- `washer/config` with no fields reads; `roles` merges (`null` clears). The 19 roles:
  machine_state, job_state, completion_time, time_remaining, progress, power, remote_control,
  water_temperature, spin, soil, detergent, softener, bubble_soak, extra_rinse,
  wrinkle_prevent, dry_heat, dry_level, dry_time, start. Members' `data.washer` has only
  `{mode, combo, status, profile_name}`.
- `changes` carries neither the load nor the washer: the app re-reads `data` while a load
  runs (at most every 20 s, on `changed` events).

## v0.3.9 (in progress; guessed names, all optional)

| Feature | What the app looks for | Without it |
| --- | --- | --- |
| Pause washer / Resume | capability `washer_pause`; `load/pause`, `load/resume`; `data.washer.status.remote_control`, `.paused` | No buttons |
| Clean (to put away) tile | nothing new: garments `put_away` at `laundry` (the sensor's meaning) | The tile already works on 0.3.8 |
| "(suggested)" in notifications and the Wash a bin list | refs' `suggested` (0.3.8) | Already shown |
| Washer gone → Manual | `data.washer.connected: false` (mode switched to `manual`) | No banner |

"Re-detect" uses 0.3.8 commands: `washer/detect` on the saved device, then `washer/config`
with its roles and `mode: device`.

## Server wishlist (from 1.3)

- A command for the phone-tap Undo (today it's only the `LH_CARE|<id>|undo` notification
  action, which also forgets the rule).
- `load/start` starts a washer remotely for members too when remote start is on. The app always
  asks first; the server could make remote start admin-only.
- `tryon/from_card` on an unassigned card: assign the acting person (queued). The app shows
  "Assign it first" until then.

