# Server contract: Laundry Hub v0.3.0–v0.3.15

What the app relies on, from thermitehash/ha-laundry-hub `docs/app-api.md` and source at
**v0.3.15** (tag e10fc58).

Everything is additive to api_version 1; unknown fields are ignored.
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
| `washer_pause` | 0.3.9 | `load/pause {resume?}`; `can_pause`, `can_resume`, `paused` |
| `washer_fallback` | 0.3.9 | `data.washer.fallback`, `offline_text`, `redetect`; plan `instructions`, `offline` |
| `clean_to_put_away` | 0.3.9 | `GET /api/states/sensor.laundry_hub_clean_to_put_away` (count, `by_person`) |
| `tryon_assign` | 0.3.9 | `tryon/from_card {owner}`, `owner_needed`; `data.me` |
| `care_undo` | 0.3.11 | `care/undo_learned {garment_id, event_id}`; tap results' `event_id`, `learned` |
| `remote_start_admin` | 0.3.11 | `load/start {confirm_remote_start}`; `data.washer.remote_start_allowed` |
| `power_candidates` | 0.3.12 | `washer/power_candidates`; `data.washer.power_candidates` (power mode) |
| `dry_set_by_hand` | 0.3.14 | `load/dry_set` → `dry.hand_done` ("Done, I set it") |
| `clean_counts` | 0.3.14 | `data.clean_to_put_away {total, by_person}` |
| `flow` | 0.3.15 | `data.flow`, garments' `flow` / `to_put_away`, `garment/list {state}` (progress flow on Home) |
| (none) | 0.3.13 | `washer/devices` `others`, `best`; `roles_text`, `roles_derived`, `roles_missing`; `by_hand`, `hand_text` |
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

## v0.3.30

- `data.units` (capability `weather_units`): `{temperature: "°F"|"°C", wind_speed: "mph"|"km/h"}`. `weather` stays in
  °C and km/h; convert for display only.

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

## v0.3.9: pause, offline fallback, clean to put away, try-on owner

Capabilities `washer_pause`, `washer_fallback`, `clean_to_put_away` (always listed on 0.3.9) and
`tryon_assign` (with the wardrobe on).

- **Pause / Resume:** `load/pause {resume?: bool}` (tap) → `{load}`; `cant_pause` otherwise. The server
  uses the washer's own operating option (pause / run). `data.load` and `data.washer` carry `can_pause` /
  `can_resume` (members too); `data.load.paused`. The app shows the button only while one is true and
  re-reads `data` after a press.
- **Offline fallback:** after 10 minutes with every mapped washer entity unavailable, `mode` becomes
  `manual` and `data.washer` gains `fallback {since, previous_mode, device_name, device_id}`,
  `offline_text` (members get it too) and `redetect {devices, power_sensors: [{entity_id, name}]}`
  (available ones only, never the old washer). Re-detect: `washer/config {device_id}` or
  `{mode: "power", power_entity}`. Any change to mode, device or roles clears it; it never clears itself.
- **Plan:** `instructions` (written steps) and `offline`. Refs' `suggested` is true while any of the
  garment's care is unconfirmed (0.3.8: the dry type only).
- **Clean (to put away):** `sensor.laundry_hub_clean_to_put_away` (state = count; attributes `garments`,
  `by_person`, `truncated`). It isn't in `data`, so the app reads `GET /api/states/<entity_id>` with its
  token. Admins: the count; members: `by_person[their person]`. No capability or unreadable: counted locally.
- **Try-on from an unassigned card:** `tryon/from_card {card_id, owner?}`. The card is assigned first, to
  `owner` (admins) or the acting person. Members only themselves (`unauthorized`); an admin who isn't a
  household person must pass `owner` (`owner_needed`). `data.me` = the acting person or `null`.
- `owner/settings` and `data.owners[...]` include `owner`. `data.unowned_garments` counts active
  garments without an owner (they get no stats sensors). Stats sensors exist per garment owner.
- The station "check" blink is server-side only.

What the first 1.3 branch guessed, and what v0.3.9 really sends:

| Feature | Guessed | v0.3.9 |
| --- | --- | --- |
| Pause / Resume | `load/pause`, `load/resume`; `status.remote_control`, `status.paused`; admin-only | `load/pause {resume}`; `can_pause`, `can_resume`, `paused`; tap policy |
| Washer gone | `data.washer.connected: false` | `fallback`, `offline_text`, `redetect` |
| Re-detect | `washer/detect` on the saved device | `redetect` lists; `washer/config {device_id}` or `{mode: power, power_entity}` |
| Clean (to put away) | counted locally | `sensor.laundry_hub_clean_to_put_away` (REST) |
| "(suggested)" | refs' `suggested` | same field; now any unconfirmed care |
| Whose was this? | waited for a capability | `tryon_assign`, `tryon/from_card {owner}`, `data.me`, `owner_needed` |

## v0.3.10–v0.3.13: washer parity (app 1.4)

- **0.3.10 (`assign_unowned`):** `washer/config` takes `power_quiet_minutes` (default 5) and `power_dry_watts`
  (default 700); `washer/devices` adds `power_sensors`. The app shows both fields once a power sensor is chosen.
  `garment/assign_unowned {owner}` (admin) → `{updated}` gives every active garment without an owner to one person;
  the app uses it from 1.17.
- **0.3.11 (`care_undo`, `remote_start_admin`, `calibrate_drying`):**
  - Phone-tap results carry `event_id` and `learned {event_id, previous_bin, wash_bin, rule_id}`; the garment's
    `care_suggestion.learned` too. Undo sends `care/undo_learned {garment_id, event_id}` (own) → `{undone, garment}`;
    `unknown_event` for a stale one. The app re-reads care rules afterwards.
  - `load/start {wash_bin, confirm_remote_start}`: the machine starts only for an admin who confirms.
    `data.washer.remote_start_allowed` (false for members) decides whether the app asks.
  - `washer/calibrate` isn't used in 1.4.
- **0.3.12 (`power_candidates`):** `washer/power_candidates` → `{sensors: [{entity_id, name, watts, source}]}`, SPAN
  first; `data.washer.power_candidates` while in power mode; `power_entity` is validated (`invalid_power_sensor`,
  `null` clears). Dry summaries join with " · ". `washer/devices` → `{devices: [{…, integration, roles_filled,
  roles_total, combo}], reason, power_sensors}`.
- **0.3.13 (no capability; the app checks the fields):** `washer/devices` adds `others` and each item's `candidate`
  and `best`. `washer/detect` and a linked washer config add `roles_text`, `roles_filled`, `roles_total`,
  `roles_missing`, `roles_derived`. One entity per role (`duplicate_role`). Plans' `machine` and loads' `dry` add
  `by_hand` and `hand_text`.

## v0.3.14: Done I set it, clean counts, resume (app 1.5)

- **`dry_set_by_hand`:** `load/dry_set` (tap policy, members too) → `{load}`; the load's `dry.hand_done` becomes
  `true` and the app hides the by-hand banner for that load. `nothing_to_set` when there's no load or no drying to
  set by hand. The "Done, I set it" button shows only on a running load and only with the capability (the plan
  keeps the steps without a button, as the panel does).
- **`clean_counts`:** `data.clean_to_put_away` → `{total, by_person: {person: count}}`; a member's `total` is only
  their own. `changes` doesn't carry it, so the app uses it while the clean garments it sees are the ones it saw at
  that `data` read, then the 0.3.9 sensor, then its own count.
- **Resume is a remote start (no capability):** `can_resume` is true only while `remote_start_allowed`, always
  false for members; `load/pause {resume: true}` from a member → `remote_start_admin`. The app already shows Resume
  only on `can_resume`, so nothing changed beyond the new error code being known.
- **Roles (no capability):** `roles_text` counts calculated roles apart; Time remaining takes a duration sensor
  only and Completion time a timestamp only (`invalid_role_entity`, shown with the server's message). The app
  already built its roles line from the numbers.

## v0.3.15: progress flow (app 1.6)

- **`flow`:** Standby pile → Laundry bin → Drying → Closet, from `flow.py`:
  - `wearing` → standby, or `wearing` while someone has it on (0.3.31, `flow_wearing`; not a step);
  - `in_wash` → bin;
  - `drying`, or `put_away` at the laundry → drying (the latter is also `to_put_away`);
  - any other `put_away` → closet;
  - anything else (`new`) → untracked;
  - archived garments and drafts aren't counted.
- **`data.flow`:** `{standby, bin, drying, drying_put_away, closet, untracked}` for the requesting user's own
  garments (admins too). `drying` includes `drying_put_away`. It's `null` when the user isn't linked to a person,
  and the app then hides the strip.
- **Garment views:** each adds `flow` (the step, `untracked`, or `null` when archived) and `to_put_away`. The app
  takes each garment's step only from these fields and never maps state itself, so a server mapping change
  can't make it disagree.
  - Counts: `data.flow` while the person's garments still have the steps they had at that read. After that
    (`changes` doesn't carry `data.flow`), they're counted from the garments' fields, which every `changes`
    pass refreshes.
  - A garment moved offline carries an optimistic step (flow.py's rules, as a guess) until the server's record
    arrives.
- **`garment/list {state?}` (read):** `{state, garments, flow}`, the caller's own active garments sorted by name.
  It's in the command set and the fake server. The app filters its own cache instead, which works offline and
  live.

## v0.3.16: per-card purchase review (app 1.7)

Built against the `v0.3.16` tag (PR #30, `eaf0ec0`): `docs/app-api.md` "Purchase review, one card at a time",
`websocket.py` (`ws_purchases_new_garment`, `ws_purchases_review_values`) and `prefill.py`.

- **Capability `purchase_prefill`.** The whole per-card review is gated on it. Without it, Purchases is exactly 1.6
  plus "Reviewing one purchase at a time, prefilled from the email needs Laundry Hub 0.3.16." for admins.
- **Cards** add `order_key` and `review_fields: {field: {value, source, …}}` (`PurchaseCard.orderKey` /
  `.reviewFields`, decoded additively and kept in the cached server JSON):
  - `name`, `brand`, `color`, `material`, `care`, `quantity` (a number, read as text): `source: "email"`;
  - `size`: `{value, label, system, cut, note, raw, source}`; the review shows `value` ("L Tall");
  - `wash_bin`, `dry_type`: `{value, source: "suggested", basis}` with `basis` `care`, `material` or `history`;
  - a missing field is blank; a malformed entry is skipped (counted in `DecodeIssues`), never fatal.
- **`purchases/review_values {card_id, owner?}`** (read, purchase policy) → `{card_id, owner, fields}`. Called when
  leaving the owner step; only `wash_bin` / `dry_type` are taken from it, and only if the user hasn't picked them.
- **`purchases/new_garment {card_id, owner?, size?, care?, fields?}`**: admins send `owner` (a person or `null`),
  members leave it out; `size` is the field's text (≤20); `fields` sends brand / colour / material / care as text
  or `null`, and `name` only when not empty (closet.js `reviewAdd`). Each call matches one unit.
- **Tag it now** = `garment/attach_tag {garment_id}` without `uid` (`AppModel.startAttach`); **Wardrobe only** =
  just `new_garment`.
- **Next item in this order**: the same card while it still waits with units left, then another waiting card with
  the same `order_key` not yet opened in this review.

## Server wishlist

- Shipped in v0.3.11 and used by 1.4: `care/undo_learned` (phone-tap Undo removes the learned rule) and admin-only
  remote start (`remote_start_allowed`). Done in v0.3.9: `tryon/from_card` on an unassigned card.
- Shipped in v0.3.14 and used by 1.5: the `data` Clean (to put away) count and "Done, I set it". Nothing is waiting.

## v0.3.17: `if_rev` on every write (app 1.10)

Built against ha-laundry-hub PR #31: `docs/app-api.md` "`if_rev` on every write" and `docs/releases/v0.3.17.md`.

- **Capability `if_rev_all`.** Every write declares `if_rev` / `if_revs`. Laundry Hub 0.3.16 and older refuse
  `if_rev` on 28 later writes (`LaundryCommand.revNeedsIfRevAll`, the exact list), e.g. `tryon/from_card`
  ("not a valid option at 'if_rev'"). Without the capability the app sends those writes without `if_rev`
  (`LaundryStore.serverRev`); with it they get the record's rev, and a `card_id` write's conflict is `kind: "purchase"`.
- FakeHA refuses `if_rev` on those writes with `invalid_format` unless `if_rev_all` is listed; scenario `v0316`.

## v0.3.18: pickers, suggestions and care symbols in the purchase review (app 1.11)

Built against ha-laundry-hub PR #32: `docs/app-api.md` "Structured review, suggestions and care symbols (0.3.18)"
and `docs/releases/v0.3.18.md`.

- **Capabilities** `review_suggestions`, `structured_review`, `care_symbols` (wardrobe on) and `purchase_reread`
  (purchase emails connected). The pickers show only with `structured_review` and a `review_vocabulary`; otherwise
  the 0.3.16 text boxes.
- **`data.review_vocabulary`** (`ReviewVocabulary`): kinds with their size systems, Length and Fit & shape rows;
  sizes (letters, US numbers, regions, lengths, waist and inseam inches, genders, shoe sizes to women's 15, widths,
  US → UK/EU conversions); colors (max 3, families with shades, patterns); materials (max 4, groups); care groups,
  symbols (`pick`, `add`, `never`) and `turns_off`. Labels are US English; keys keep the server's spelling.
- **Cards add `review_structured`**: `values` (each `{value, source}`, source `email` or `name`) and `options`
  (brand, size, colors, materials, basis). `review_fields.brand` may be `source: "store"`.
- **`purchases/new_garment` adds `review`** (`StructuredValues.json(blend:)`); with it the app sends `size: null`
  and only `name` and `brand` in `fields`. Refusals are `invalid_review_value`.
- **`purchases/reread {card_ids}`** (admins): "Read the email again" when a card has no color or size.
- FakeHA serves the same vocabulary (`DemoVocabulary`, copied from the server's `tests/panel/vocabulary.json`),
  a simplified prefill, `review` validation and `purchases/reread`. The demo reports 0.3.18; scenario `v0317`
  keeps the text boxes.
