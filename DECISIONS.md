# Decisions

Decisions made while building Laundry Hub for iOS, newest last. Each says what was chosen and why.

## Checks on GitHub

- **2026-12-23: The macOS tests no longer start on their own on GitHub.** GitHub had no macOS runner free for most runs,
  cancelled them after 15 minutes and emailed Heather a failure each time. The tests run on Heather's Mac
  (`make package-test-mac`, `make test`); the GitHub job still starts by hand: Actions → CI → Run workflow.
- **2026-12-23: The design token check is its own Linux job**, so it still runs on every push and pull request.

## Server contract

1. **Built against Laundry Hub v0.2.3 = PR #6 (`5f4fc0c`), not a release.** When work started the server repo's
   latest release was v0.2.2. v0.2.3 then appeared as open PR #6 ("App API for the iPhone app"). The app follows its
   `docs/app-api.md` and `websocket.py` exactly: `changes` returns `purchases` and `deleted` (kinds `garment`, `zone`,
   `unknown_tag`, `purchase`), conflicts carry `kind`, `record_id` and `current`, bulk commands take `if_revs`.
   The decoders also accept the names in the original prompt (`purchase_cards`, `tombstones`), so a rename either way
   doesn't break sync.
2. **Unknown tombstone kinds are skipped, not fatal.** A newer server may delete kinds this app doesn't know.
3. **`changes` carries no snapshot meta** (station health, purchase status). The app re-reads `data` on
   pull-to-refresh in Settings and Purchases and after purchase actions, instead of on every event.
4. **Fixtures are transcribed, not copied.** The server's tests build responses in Python, not JSON files, so
   `Tests/LaundryAPITests/Fixtures` was hand-built from the v0.2.3 view code (source commit noted in its README).
   `scripts/dump_server_fixtures.py` regenerates them from the server's own test harness; it needs Python 3.14,
   which isn't installed on this Mac, so it hasn't been run yet.

## Architecture

5. **No third-party dependencies.** Websocket: `URLSessionWebSocketTask`. Persistence: SwiftData. Discovery: Network
   (`NWBrowser`). Images: ImageIO. Tests: Swift Testing and XCTest.
6. **One local package, `LaundryKit`**, with modules `LaundryAPI`, `HAClient`, `Store`, `NFC`, `LaundryUI` and
   `FakeHA`. It also builds for macOS, so `swift test` runs all 68 unit and integration tests in about a minute
   without a simulator. The screens (`App/Features/*`) stay in the app target because they're iOS-only SwiftUI.
7. **The cache stores the server's JSON per record** (`CachedRecord {kind, id, rev, json}`) rather than one SwiftData
   model per field. New server fields survive a round trip and there's no schema migration when the server grows.
8. **The cache holds only server truth; pending writes are replayed in memory.** The UI shows server truth plus the
   outbox. Dropping an entry (conflict, expired tap, refusal) reverts that change cleanly, with no "undo" logic.
   Local mutations are idempotent, so replaying after a restart is safe.
9. **Queued writes rebase onto our own results.** After a write succeeds, later queued writes for the same garment
   that were based on the old rev move to the new rev. Without this, two offline edits to one garment would conflict
   with each other.
10. **Garments created offline get a local id** (`local-…`). The `local_id` is stripped before sending, and queued
    edits and photo uploads are re-pointed at the real id when the server answers.
11. **Subscribe before catching up.** On every connect the app subscribes first and then runs `changes`, so a change
    landing between the two isn't missed. A test caught the original order missing such changes.
12. **Widgets read a small JSON summary** written to the App Group on every cache change, not the SwiftData store. It
    is fast and safe to read from an extension, and timelines reload only when counts change.
13. **App Intents live in the app target.** They need the shared store and engine. `ScanLaundryTagIntent` is compiled
    into both the app and the widget extension, so the Control Center control can use it; it signals the app through
    App Group defaults and a notification.
14. **`FakeHA` ships in the app for demo mode.** "Explore with sample data" runs the whole stack (websocket protocol,
    revs, conflicts, photos) against an in-process fake. The same fake drives the integration and UI tests, and gives
    App Review a way in without a Home Assistant.

## Connection and auth

15. **Internal vs external URL is chosen by reachability, not SSID.** Reading the SSID needs the location permission
    and the Access Wi-Fi Information entitlement. The app tries the internal URL with a 3 s timeout
    (`/manifest.json`, served without auth), then the external one.
16. **OAuth uses an ephemeral `ASWebAuthenticationSession`**, so the HA web login doesn't share cookies with Safari.
    `client_id` is `https://thermitehash.github.io/laundry-hub-ios/client/`, served from `docs/client/index.html`.
17. **Tokens refresh 60 s before expiry**, and concurrent callers share one refresh. An `auth_invalid` triggers one
    forced refresh before the app shows "Sign in again".
18. **The Keychain falls back to the default group** when the shared access group entitlement is missing (unsigned
    simulator and CI builds).

## Phone NFC

19. **UIDs are formatted exactly as the stations send them:** upper-case hex, no separators. This matches
    `models.normalize_uid` and `packages/tap-station.yaml`. Tests cover a known NTAG213 UID.
20. **Read only.** `NFCTagReaderSession(.iso14443)` with the `TAG` format, and no NDEF write entitlement. Info.plist
    lists the standard NDEF AID under `iso7816.select-identifiers` because Core NFC requires that key for ISO 14443
    polling. That key allows selecting the application, never writing.
21. **Offline taps are answered from the cache.** The available actions are computed the way the server does
    (closets, the garment's bin, its dry type). Choosing one queues it, and it expires after 10 minutes.
22. **Members move garments with tap actions.** `garment/set_location` is admin-only on the server, so the app uses
    `tap {uid, action}` for members on their own garments (Detail, Move intent).
23. **Siri phrases must include the app name.** App Shortcuts reject utterances without it, so plain "Scan laundry
    tag" isn't possible. The phrases are "Scan laundry tag with Laundry Hub" and "Laundry Hub scan tag".

## UI

24. **`Permissions.allows(command, garment)` mirrors the server's policy table** (`read` / `own` / `tap` / `admin`
    plus member field limits). Every hidden control derives from it, and it's tested per command.
25. **Home tiles show two covers plus "+N"** (the panel shows three), so tiles fit a two-column phone grid. At
    accessibility text sizes, grids switch to a single column.
26. **SF Pro, not Inter**, as the brief allowed. Dark-mode colours use the panel's dark tokens.

## Release

27. **iPhone only.** iPads have no NFC reader, and supporting them would require iPad screenshots and layouts for
    review. Every screen already adapts its width, so turning it on later is a build-setting change.
28. **The build number is a UTC timestamp**, passed by `make archive` (`CURRENT_PROJECT_VERSION=yyyyMMddHHmm`). Every
    upload is unique and increasing without a version-bump commit; `Base.xcconfig` keeps `1` for local builds.
29. **`ITSAppUsesNonExemptEncryption = NO`.** The only encryption is Apple's TLS, which is exempt, and declaring it
    in Info.plist skips the compliance question on every build.
30. **No "iPhone" in App Intent text.** App Store Connect rejects intent titles and descriptions containing reserved
    words such as iPhone, Siri or Apple (ITMS-90626, build 202611280511). Intent and widget strings say "phone".
31. **The saved sign-in survives updates.** The Keychain item persists across app updates and is deleted only by
    Sign out (auth errors show "Sign in again" but keep it). Saving updates the item in place rather than
    delete-then-add, so a failed write can't lose it. `StoredAccountTests` pins the exact JSON that 1.0 writes, for
    long-lived and OAuth tokens; any later version that can't read it fails CI instead of signing everyone out.
32. **The store name is "Laundry Hub: NFC Wardrobe".** "Laundry Hub" was taken, and "Laundry Hub for Home Assistant"
    put a third-party trademark in the name, which App Review can reject and the owner can contest. Home Assistant is
    mentioned only descriptively, in the subtitle and description. The home-screen name stays "Laundry Hub".

## First-use fixes (after build 202611280602)

33. **The 1.0 wake crash was the background-refresh handler.** The crash log shows `_dispatch_assert_queue_fail` in
    `closure #1 in LaundryHubApp.init()`, called from `BGTaskScheduler`. The handler closure was formed in main-actor
    code, so Swift 6 inserted a main-actor check, and iOS runs the handler on a background queue. Registration now
    lives in a nonisolated function and hops to the main actor explicitly. The task completes exactly once, from
    whichever of finish or expiration comes first.
34. **The cache belongs to one (server URL, HA user id).** The user comes from HA's `auth/current_user`. Any other
    owner, including none (1.0's sample data), wipes records, outbox, photo caches and rev, followed by a full `data`
    load. This was bug 1: `changes since <sample rev>` never removed sample garments, because the server doesn't know
    their ids. Sign-in always starts from an empty cache too.
35. **A one-time migration (cache format 2) wipes any older cache** on the first launch of this build.
36. **The server's rev is the truth.** A stored rev newer than `api_info.rev` is treated as a reset (full load), and
    `changes` never keeps a larger local rev (1.0 used `max`).
37. **Sample data is DEBUG-only and memory-only.** It's used for previews and UI tests (`-demo`). Release builds have
    no "Explore with sample data" button, and the widgets never see sample data. App Review will need a demo Home
    Assistant login or a reinstated demo mode before a public App Store release (decision 14 is superseded).
38. **Lists decode per record.** One malformed garment or card is skipped, counted and logged, instead of emptying
    the whole list. Skips raise the one-per-session "Some features need an app update" banner.
39. **Suspend on background, rebuild on foreground.** The socket is closed when the app goes to the background and a
    fresh one opens when it's active again. The system kills suspended sockets without telling the app. Connects are
    single-flight, so a background refresh and the reconnect loop never open two sockets. The handshake times out
    after 15 s, and backoff wake-ups carry an id so an old timer can't resume a newer wait.
40. **Crash-safe diagnostics.** Every line goes to OSLog (subsystem `com.thermitehash.laundryhub`) and to a 2 × 256 KB
    rotating file in Application Support, written synchronously. Lines hold states, revs, counts and error text, never
    tokens or signed URLs. Settings → Sync → Share diagnostics adds a header with versions and sync state.
41. **One Scan button.** It's a raised circle over the tab bar's centre slot (Home · Closet · Scan · Add · Settings),
    and the centre tab starts a scan instead of being selected. Sheets and full-screen flows overlay a copy. Each copy
    is positioned from the key window's bounds and safe area, so the frame is identical everywhere; a UI test checks
    it to ±1 pt.
42. **Sheets with the Scan button open at full height.** iOS 26 shows medium-detent sheets as floating, inset cards
    and scales their content outside SwiftUI's coordinate space, so no in-sheet button can land on the same screen
    spot (measured 8 pt off). Full-height sheets aren't scaled.
43. **Members always see an Add tab** (an explanation screen), so the tab bar layout and the Scan slot are the same
    for every role. Member enrolment (v0.2.4 `member_enroll`) isn't built in the app yet.
44. **Right swipe on a purchase reveals Match / New garment without a full-swipe action.** A full swipe fired the
    wrong action in testing. Left swipe offers Dismiss (full swipe) and Not clothing.
45. **v0.2.6 features follow the released server** (`f5f2288`), as described in `docs/server-contract-v0.2.6.md`.
    They were first built against assumed shapes, then aligned when 0.2.6 shipped: pairwise merge, split by
    purchase line, `matches`/`remaining`, `units` on match, and card-rev `if_rev`. Purchase groups and assignment
    each appear only when `api_info` lists their capability.
    Missing optional capabilities show "Needs Laundry Hub 0.2.6" notes. Missing required ones (`changes`, `if_rev`)
    show the HA-update screen.
46. **The update screens block reads and writes but keep the cache.** The outbox waits. Retry reconnects and checks
    again; the check also runs on every reconnect and when an event reports a new `integration_version`.
47. **`describe_fields` and `reset_field` are admin-only** (server v0.2.4), so the description editor is hidden for
    members. Purchase cards show v0.2.5's `cut`.
48. **The app-icon badge (purchases to review) is opt-in.** Turning it on asks for badge permission only.
49. **`engine.stop()` records the offline state itself.** Before, the state listener was cancelled first, so a
    stopped engine still reported "connected". This also cut the sync tests from about 80 s to 2 s.
50. **`hello` runs whenever `api_info` has `min_client` or `api_versions_supported`.** v0.2.6 doesn't list `hello`
    as a capability.
51. **An unreadable build number skips the `min_client` check.** Test runners (and any non-integer
    `CFBundleVersion`) would otherwise read as build 0 and be locked out by `min_client: 1`.
52. **Matching a multi-unit card takes one unit per garment** (`units: 1`), and the last unit takes all remaining.
    The server's default is all remaining units, which would make one garment swallow a pack of three.
53. **Purchase commands carry the card's `if_rev`.** v0.2.6 compares `if_rev` with the card, so the outbox no longer
    uses the garment's rev for `purchases/match`.

## Garments without a tag (server v0.2.8)

54. **Garments are identified by `id` only.** `uids` may be empty or null, and a lone `uid` (null allowed) is
    accepted too. The Add flow's wardrobe step used to find the new garment by its tag; it now follows the local id
    to the server's id (`garment(resolving:)`). Tag lookups remain only where a tag is the input: taps, typed IDs,
    and the "tag already on X" check.
55. **Untagged garments that are put away show as "Clean"** (a new `LocationKey.clean`), matching the server's
    "clean, somewhere". The quick actions To laundry / Clean replace the Move card for them, and the Move Siri
    intent maps to the same two actions.
56. **"Attach tag" never writes to a tag.** It asks the server to link the next unknown tap (at a station or from
    the Scan button) for 2 minutes, with a countdown and Cancel. A phone tap answered with `linked: true` shows
    "Tag attached to …".
57. **"Move tag here" needs a pick and one confirm.** Pick the garment that has the tag by name, photo, owner and
    type, choose which tag if it has several, then confirm. A tag already on another garment is never moved by a
    tap or a typed ID alone: typing one that's in use says so and points to Move tag here.
58. **An unknown phone scan asks "New garment" or "Link to an untagged garment…".** Candidates come from
    `unknown/link_candidates` (likeliest first), or from the cache when offline. Without `untagged_garments` the old
    behaviour stays (straight to Add).
59. **Wore it works offline, and Undo always works.** Online, the server's wear id is kept for `wear_undo`.
    Offline, the queued write is dropped. If it was sent within the 10 s, the id from its answer is used. The
    toast sits with the banners at the top, clear of the Scan button.
60. **Members can add wardrobe-only garments for themselves** (owner forced, no tag choice, no location), and
    attach, move, replace and remove tags on their own garments, exactly as the server allows. "New garment from
    this" on an assigned purchase card opens that flow.
61. **Build numbers restart at 1 with version 1.1.** App Store Connect requires a new version for a lower build
    number, because 1.0 used timestamps. `make bump` increments `CURRENT_PROJECT_VERSION` in `Config/Base.xcconfig`;
    the server's `min_client` uses the same small numbers (it starts at 1). Decision 28 is superseded.
62. **Connects carry a generation.** A connect that started before `stop()`/`reconnect()` and finishes afterwards
    closes its own socket instead of replacing the newer connection. CI's reconnect-storm test caught the race.
63. **One attach session at a time, app-wide.** v0.2.8 keeps a single link session and a new one replaces the old,
    so the app holds one `attachSession` (restored from `data.link`) instead of a countdown per garment screen, which
    could show a stale wait.
64. **Wear entries have a typed, tolerant model** (`WearEntry`): any `source`, an optional `station`, unknown keys
    ignored, and only `manual` is undoable. That's ready for v0.3's station wears.
65. **TestFlight uploads for internal testing only** use `make testflight INTERNAL=1`, which sets
    `testFlightInternalTestingOnly`. Those builds can't go to external testers or App Review.
66. **"Add a garment" is a full-height sheet with Cancel, not a tab.** The Add tab, Home's button, an unknown tag and
    "New garment from this" all open the same sheet (`Router.addRequest`), which waits for any closing sheet first. With
    nothing entered, Cancel and a swipe down close it at once. "Entered" means a photo, a typed tag ID, or any field
    changed from how the form opened, so a purchase card's prefilled name doesn't count and choosing a tag doesn't
    either. Otherwise they ask "Discard this garment?" (Keep editing / Discard). It's an alert because iOS 26 hides a
    confirmation dialog's cancel button. After Save the button reads Done and keeps the garment.
67. **Nothing reaches Home Assistant before Save.** Photos moved into the details form and stay on the phone as JPEG
    until Save, then queue behind the create (the outbox remaps the `local-` id). So Discard never has a server-side
    draft to delete. Import from a link and purchase details stay on the step after Save, because they need the
    server's id.
68. **Add ends any Attach tag session.** While Add waits for a tap, an open v0.2.8 attach session would take that tap
    for its own garment. So Add sends `attach_cancel` when it starts waiting and again when it closes, and clears the
    `data.link` copy so a stale "Waiting for the tag…" can't come back. A phone Scan inside the Add sheet feeds the
    tag to the form instead of tapping it, and closing the sheet stops the scan.
69. **Settings → Server rows have one source: `ServerRoute`.** It's built from the account's saved home and remote URLs
    plus the URL of the live connection. Home Assistant shows Home, Remote and a Using badge. Sync → Server shows the
    same active address with (Home) or (Remote). The old rows read the saved sign-in URL, which is why LTE showed the
    home IP.
70. **Network changes re-pick the address live.** An `NWPathMonitor`, built outside the main actor (see the wake
    crash), calls `LaundryClient.networkChanged()` when the status or interfaces change. Offline, it retries at once.
    Connected, it reconnects when home now answers (back on home Wi-Fi) or stops answering, which also gets you off
    a remote socket that would otherwise stay up at home. Diagnostics log "using Home/Remote scheme://host:port",
    never a path, query, username or token.
71. **The demo has a home and a remote address** (`homeassistant.local:8123`, `example.ui.nabu.casa`). `-demoNetwork
    remote` simulates cellular through the selector's injectable probe, so UI tests check both routes.

## Server v0.3 features (1.2, Laundry Hub v0.3.4)

72. **One design spec, generated.** `design/tokens.json` is the server's file, copied verbatim, with its tag in
    `design/UPSTREAM`. `scripts/gen_tokens.py` writes `LaundryUI/Tokens.generated.swift`: colours, state colours,
    type, spacing, radii, shadows, touch size and SF Symbol icons. The app target's first build phase runs it with
    `--check`, so a hand edit or a stale file fails the build. CI adds `--upstream`, which fails when the copy drifts
    from the server's tag. The phase can't read a sibling checkout (Xcode's script sandbox), so the server comparison
    lives in CI and `make check-tokens`. Swift keywords among icon names (`return`) are backticked.
73. **Every v0.3 feature is gated on its own capability**: `wear_tracking`, `fit`, `suggestions`, `donate_sell`,
    `tryons`, `smart_add`. The wardrobe features also need the wardrobe on, as the server lists them. Absent features
    are hidden. Settings → Laundry Hub features lists each one as On or "Needs Laundry Hub 0.3.x". If the server is
    new enough but the wardrobe is off, it says "Needs the wardrobe turned on". Admins also get a short note where a
    feature would be: Status on the garment page, Wearing on the quick actions, smart add in Add.
74. **v0.3 garment fields live in `Garment.v3` (`GarmentV3`)**, decoded from the same flat JSON. That keeps the long
    `Garment` initialiser, and every caller, unchanged. The cache stores the extras under `v3`; decoding accepts both.
    `GarmentState` gains `wearing`: "Wearing", or "Out" when `out.pile` is set. `LocationKey.wearing` ("Out") feeds the
    Closet filter and Home's Out tile.
75. **Body data never reaches the phone's cache.** `OwnerSettings` decodes fit opt-in, child mode, Show fit scores,
    pause, the pile reminder and the schedule. It reads `notify` only as "a target is set", and never decodes
    `weight_entity` or `measurements`; a test checks that the encoded settings carry neither. The app has no weight or
    measurement settings: they stay in the panel. Fit scores show only when the server sends `fit`, which follows the
    person's Show fit scores setting.
76. **Notifications are planned on the phone** (`NotificationPlanner`, pure and tested), because Laundry Hub notifies
    through Home Assistant's notify services, which only reach the companion app:
    - the fit question: the server's text as is, Tight/Snug/Just right/Loose/Baggy + Skip + Pause 30 days, or Yes/No/
      Skip for a child; one at a time, the oldest first;
    - the pile reminder: up to three out garments at the person's time, each with Back to closet / To laundry;
    - today's outfit at the morning time or an hour before the shift: it names the outfit with Wear this / Skip when
      the server already has one for that day; otherwise it opens Home, which asks for one;
    - returns still open after 14 days: Sent back / Refunded.

    The mode is Automatic, Always or Off. Automatic skips people Home Assistant already notifies, so nothing
    arrives twice. Bodies hold garment names and the server's neutral text only; a test checks that no weight,
    measurement or score words can appear. A button press is queued in the outbox and flushed for a few seconds, so
    it works when iOS launches the app in the background.
77. **Answers skip `if_rev`.** Fit answers, skip and pause, pile actions, Wear this / Skip, try-on updates and
    owner settings don't depend on the record's other fields. A notification answered an hour later shouldn't
    bounce with a conflict because a station tap moved the rev (`LaundryCommand.revFree`).
78. **`changes` doesn't carry the per-person feeds** (suggestions, stats, Tried & returned, settings, drafts), so:
    - after each sync the engine reads them, debounced 1.2 s and throttled to every 15 s;
    - with suggestions or try-ons, a connect does a full `data` read when the last one is over 3 hours old;
    - it calls `suggest/get` with `refresh: false` only for people who already have a suggestion, because otherwise
      the server would compute one (an AI call) on every sync.

    A suggestion is computed only on "Suggest an outfit" / "Suggest again", Occasion and Athletic, or when the
    morning notification is tapped.
79. **Attach sessions show who started them.** Your own session reads "Waiting for a tap (Alex)…", as the panel does.
    Someone else's, from `data.link` with `garment_id` now optional, reads "Waiting for Sam to tap a tag on another
    garment.". The server's `link_busy` refusal ("Sam is linking a tag — try again in 90s") is shown as is, under the
    buttons, instead of a generic error banner.
80. **The fit details step sends once.** The follow-up (length and look & feel) collects both choices and sends them
    on Done; Done with nothing chosen is a Skip. The panel sends each tap separately, but the app clears the card
    locally after an answer, so sending per tap would hide the second question.
81. **"Store" keeps the panel's label.** The brief said "Store for the season". The button reads "Store", as in the
    panel and components.md ("identical labels"), and its VoiceOver hint says "Store for the season".
82. **Archived is a lifecycle filter.** The Archived chip shows donated, sold, for sale, returned and stored garments,
    with one chip per lifecycle to narrow it down. `ClosetFilters.lifecycles` is new; the old `archived` flag (include
    non-active garments) keeps its meaning.
83. **Tried & returned lives under Closet**, as in the panel: a "Tried & returned" chip with a count. It has outcome
    filters (All, Returning, Returned, Refunded, Overdue), totals, the 14-day reminder line, reason chips, size notes,
    "Left in store" and "Tried on in store". The in-store quick add takes an item photo and a label photo. Only the
    label goes to `tryon/read_label`; the item photo is uploaded to the new garment when it's bought. Reasons are split
    into a Fit row (too small/big/short/long, didn't fit right) and the rest. "Tried before" and size-notes badges
    show on purchase cards, on Add from a card, and in the smart-add preview.
84. **The smart-add preview is shared code** (`LaundryUI.SmartPreviewForm`), so Add and the Share extension show the
    same form. Only the fields the person changed go into `import/save`'s `edits`, so the server keeps what it read
    for the rest. Nothing is saved before "Add garment", which keeps 1.1 (3)'s rule. A link typed in Add counts as
    "entered" for "Discard this garment?".
85. **"Use link from clipboard?" uses the system Paste button.** The app only checks `hasURLs`, which needs no
    permission. Reading the link happens on the person's tap of Paste, so iOS never shows the paste-permission alert.
86. **The Share extension does the whole import itself.** It reads the shared keychain item and connects. If it
    can't finish (signed out, offline, or the store wants a screenshot), it parks the link in the App Group, and Add
    picks it up on the next open. Nothing shared is lost, and the extension never needs to open the app (which iOS
    doesn't allow). It links LaundryAPI, HAClient and LaundryUI only, not the cache.
87. **Drafts never appear as garments.** The store drops any `lifecycle: "draft"` record it's handed. Drafts live in
    `meta.drafts`, are reviewed one at a time (swipe right to keep, left to discard, or the buttons, with VoiceOver
    actions), and become garments only when kept. Edit fixes the name, brand and size, then keeps the draft.
88. **"New garment from this" still opens Add** and doesn't call `purchases/new_garment`. That command creates the
    garment on the server straight away, which would break 1.1 (3)'s "nothing is created until Save".
89. **Screenshots 27–33 use the panel's names.** The iOS 29 is the phone-tap answer with Wore it / Wearing / Out: the
    simulator can't show the NFC sheet, and the app doesn't wait for a station tap the way the panel does. A
    debug-only `laundryhub://scan?uid=` link produces it. The demo's server is now v0.3.4 with every capability, a few
    v0.3 fields (wears, cost per wear, a store page, two returns) and `-demoV3` scenarios for the rest. The admin is
    named Alex.
90. **1.2 is build 4.** Build numbers keep counting up across versions, because the server's `min_client` compares
    them.
91. **The fake server's v0.3 handler is split by feature.** One switch over every v0.3 command made a stack frame big
    enough to overflow Swift's cooperative threads in tests (SIGBUS).
92. **Server v0.3.5/0.3.6 folded into 1.2 (4)**, because Heather runs v0.3.5. Stored suggestions are shown at every sync
    and are never recomputed by the app except on request (decision 78 stands). Today shows the forecast window
    ("Forecast: Shift 07:00–19:00…", high, low, rain, wind, "bring a layer"). Settings shows the weather entity, its
    forecast types and "Evening ends at", display only. Contract: docs/server-contract-v0.3.md.
93. **The drafts queue follows `garment/drafts` v0.3.5 exactly:** oldest first; what the AI read ("Read by AI: name,
    brand, colour") and "You have N similar"; Edit keeps the draft with `edits` in one call (only changed fields;
    owner for admins only); admins can narrow the queue to one person. A failed keep puts the draft back.
94. **"Tried — returning" needs an assigned card.** The server files the try-on under the card's person, so an
    unassigned card's try-on would show in no list, the panel's included. Assign the card first.
95. **Dark screenshots are dark now.** The `-UIUserInterfaceStyle dark` launch argument never reached SwiftUI, so every
    earlier "-dark" screenshot was really light. The app reads the same default and applies `preferredColorScheme`
    (only when the argument is passed; otherwise it follows the system). All screenshots were regenerated on iPhone 17.

## 1.3: care suggestions, washer settings and loads (server v0.3.7–v0.3.9)

96. **Built against the released tags v0.3.7, v0.3.8 and v0.3.9** (`docs/app-api.md`, `care.py`, `laundry.py`,
    `websocket.py`). The first 1.3 branch guessed v0.3.9's names before it was tagged. Checked against tag v0.3.9
    (61c5904), the guesses for pause, the offline fallback and "Clean (to put away)" were wrong and were replaced
    (108–111). The table in docs/server-contract-v0.3.md lists each guess next to the real name.
97. **"New garment from this" calls `purchases/new_garment` when the server has `care_suggest`** (it never needs a bin
    any more). This replaces decision 88 on 0.3.7+ servers: the toast reads "Name added · Darks · Hang rod (suggested)"
    with Change, as in the panel. Review mode adds "New garment · decide care later". Older servers still open Add.
98. **Confirming care goes through the outbox without `if_rev`.** It sets only the fields it names, so a tap or edit in
    between can't conflict with it, and it works offline. The garment shows the confirmed fields at once.
99. **Wash bin and dry type are confirmed separately when the server has `care_fields`** ("Right" next to each). On 0.3.7
    a single "Right" isn't offered; Yes confirms both.
100. **Undo after a phone tap answers the wash bin** sends `care/confirm` with the previous bin, wash bin only. The
     server's own Undo is a notification action (`LH_CARE|<id>|undo`) the app can't send, and it also forgets the rule
     it just learned. A command for it is on the server wishlist. The rule stays until an admin deletes it.
101. **Loads, plans and the washer read live.** `changes` carries neither `data.load` nor `data.washer`, and nothing
     reads them except `data`. So while a load runs, a `changed` event re-reads the snapshot, at most every 20 s, and a
     connect re-reads it when the last known load was still running. The 3-hour cap stays for everything else.
102. **Nothing starts a washer without a tap and a confirmation.** In linked mode, Start load always asks: admins see
     "Start the washer now?" when remote start is on; members are told an admin may have turned remote start on (the
     server's `load/start` is open to members and starts the washer when remote start is on; a server note). Manual
     mode only starts the server's timer, so it doesn't ask. Pause / Resume follow 108.
103. **The machine-dry choice is an instruction when the washer has no dryer heat or dryness role** (Heather's Samsung,
     and any washer while manual or disconnected): "Set the dryer by hand: Low, Normal dry".
104. **"Clean (to put away)" shows the server's count on 0.3.9** (replaces the first version of this decision). The
     count is only exposed as `sensor.laundry_hub_clean_to_put_away` (state = count; `by_person`, `garments`,
     `truncated`); `data` has no field for it. So with `clean_to_put_away` the app reads it over HA's REST API
     (`GET /api/states/<entity_id>`, open to any signed-in user) after each full read and whenever the garments it
     sees enter or leave that state. Admins see the household count; a member sees their own person's count from
     `by_person`. On older servers, or if the sensor can't be read, it counts garments `put_away` at `laundry` as
     before. The tile still opens the list of the garments this device can see.
105. **App screenshots 34–38** (care to confirm, the care question, Wash a bin, the load, Settings → Washer) have no
     panel counterpart: the panel shows these inside 1-home, 4-settings and 5-detail, which were regenerated too.
106. **1.3 is build 5, not 1** (accepted in review). Builds keep counting up across versions (decision 90), so a future
     `min_client` raised to cover 1.2 (4) can't refuse 1.3.
107. **"Whose was this?" on an unassigned card (`tryon_assign`).** An admin's "Tried — returning" on a card with
     no owner opens a picker of household people, with `data.me` preselected and listed first. An admin who isn't a
     household person (`me: null`) must choose before the button turns on, so `owner_needed` can't happen from the app
     (the error code is still known, so it never shows the "update the app" note). A member can only pick
     themselves, so the app skips the picker and the server assigns the card to them. Before 0.3.9 an admin still
     sees "Tried — returning: Assign it first".
108. **Pause / Resume use `load/pause {resume?}` and the server's `can_pause` / `can_resume`.** The guesses
     (`load/resume`, `status.remote_control`, `status.paused`, admin-only) are gone. The server decides when they're
     offered (linked, not status-only, not offline, remote control on, running or paused) and the app shows the
     button only while `data.load.can_pause` or `can_resume` is true. `load/pause` is a tap command, so members get the
     button too. After a press the app re-reads `data`, since the flags only come there. The phase reads "Paused"
     while `paused` is true. Nothing pauses automatically.
109. **The offline fallback is the server's `data.washer.fallback`.** The guess (`connected: false`) is gone. The
     banner shows the server's `offline_text` ("Washer not connected — settings shown as instructions"), and members
     see it too. Re-detect, for admins, offers only what `redetect` lists: washers available now (never the one that
     went away) and power sensors. It sends `washer/config {device_id, mode: device}` or
     `{mode: power, power_entity}`, which clears the fallback; the server never switches back on its own. With
     nothing available, the banner says so and Manual keeps working. The plan's `instructions` (written steps) are
     shown whenever the washer isn't linked or the plan says `offline`.
110. **`data.me`, `data.unowned_garments` and `owner` in owner settings are decoded.** The stats section tells admins
     "N garments have no owner yet, so they aren't in anyone's stats" (stats sensors exist per garment owner). Owner
     settings already took the person from the answer's `owner`.
111. **The demo is now Laundry Hub 0.3.9** with all four new capabilities. The `v038` scenario turns them off to test
     the older-server paths; `washerRunning` is a remotely started load (Pause offered); `washerGone` is the fallback
     with a power sensor to re-detect with. The station "check" blink is server-side only: nothing in the app.

## 1.4: washer parity with the panel (server v0.3.10–v0.3.13)

112. **Built against tag v0.3.13** (e77653a; `docs/app-api.md`, `laundry.py`, `care.py`, `websocket.py` and the panel's
     `settings.js` / `home.js`). v0.3.14 hasn't shipped and nothing documents it yet (no tag, no PR, `main` is v0.3.13),
     so its two items wait instead of guessed names: the Clean count's `data` field (the sensor read and the local count
     stay) and the "Done, I set it" tick on drying by hand. Resume already shows only on `can_resume`, so the server's
     0.3.14 change (admin / remote-start only) needs nothing from the app.
113. **Phone-tap Undo is `care/undo_learned {garment_id, event_id}`** with `care_undo` (0.3.11): the bin comes back,
     unconfirmed, and the rule that tap taught is removed (or put back as it was). The `event_id` comes from the tap
     result (or the suggestion's `learned`). Care rules are re-read after it. Older servers keep decision 100.
114. **Remote start follows `remote_start_allowed`** with `remote_start_admin` (0.3.11). Only then does Start load ask,
     and the admin chooses "Start the washer too" (`confirm_remote_start: true`) or "Start load only". Members and
     admins without remote start aren't asked: the server won't start the machine for them. This replaces decision
     102 on 0.3.11+; older servers still ask everyone.
115. **Pause for everyone the server offers it to, Resume only on `can_resume`.** They're two buttons now (Resume is
     the prominent one), so the app never shows Resume because Pause was offered.
116. **Settings → Washer follows the panel's layout** (v0.3.12/v0.3.13): the linked washer first with the roles summary
     and Roles / Hide roles; then the mode chips Manual / Power sensor / Linked washer (disabled until linked) with the
     panel's helper line; then the options. "Put the bin's settings on the washer" and "Start it remotely when allowed"
     are disabled with "Link a washer first". Every control saves on change and says "Saved"; there's no Save button.
     Number fields save after a short pause or on Return.
117. **The roles summary reads "N of 19 roles filled · M calculated · K not available"** (the panel's wording, built
     from `roles_derived` and `roles_missing`). With nothing calculated, the server's `roles_text` is shown as is. Role
     rows are two lines (the role, then the entity's friendly name with its id below); calculated roles say "Calculated
     from …"; unfilled ones are listed as "Not exposed by this washer".
118. **The power sensor is a picker** from `washer/power_candidates` (0.3.12, SPAN first, live watts, "None"), never
     free text; before 0.3.12 the entity id is typed as before. Running above, Finished after quiet and Drying draws
     above appear only once a sensor is chosen, as in the panel. Drying calibration (`washer/calibrate`) isn't in 1.4.
119. **Find washer is a sheet**: a spinner, then the best match first with a "Best match" badge, the rest under a
     collapsed "Other devices (N)", or "No washer found" with the server's reason and Use Manual mode. Re-detect after
     the offline fallback opens the same sheet without the washer that went away, plus "Or follow a power sensor" from
     `power_candidates` (the `redetect` lists before 0.3.12).
120. **Drying by hand shows the server's `hand_text`** in a banner on the plan and the load ("… (this washer can't take
     drying settings)"), as in the panel; it never implies the settings were applied. Without `by_hand` (before
     0.3.13) the app's own "Set the dryer by hand" line stays.
121. **Settings rows are two lines** (swatch, name, count, chevron; then the summary, with a divider below), the whole
     row opens the settings, "Light: …" only when one is assigned, dry summaries joined with " · " by the server, and
     only white-ish swatches get an outline (`ZoneDot`, luma > 225, everywhere in the app).
122. **The Closet tab's badge sits off the icon's top-right corner** (panel.css v0.3.12). The system tab badge covers
     the icon and can't be moved, so the tab draws its icon with the badge beside it, in the tab's colours (accent when
     selected), padded evenly so the symbol lines up with the other tabs. VoiceOver reads the count as the tab's value.
123. **The two flaky tests were fixed, not rerun.**
     - `networkChangeSwitchesLiveBothWays`: a real race. When `reconnect()` cancelled a run loop that was connecting
       or waiting on the old socket, that loop could still set the state to offline after the new loop had started
       (the CI log shows "connecting → offline" right after the switch). A cancelled loop now leaves the state alone,
       and only clears the connection it owns. The test waits on the client's state stream (90 s failsafe) instead of
       a 10 s clock deadline: the CI simulator stalled the whole process ~29 s in that run. It now also switches back
       and forth 12 times.
     - The decode-issues race: one process-wide tally was added to and reset by every suite decoding in parallel.
       `DecodeIssues.collect { … }` keeps a task-local tally, used by the test and by the sync engine's reads.
     - Also fixed while adding tests: the fake server ran out of stack (SIGBUS) on the cooperative pool's 512 KB
       threads; the fake actor now runs on its own executor with an 8 MB stack.
     - Two more showed up in PR #7's CI and under a local full-CPU stress loop (`yes` on every core, the suite
       12–15 times). Both were real app bugs:
       - `UntaggedTests.attachMoveReplaceAndRemoveTags` (5 of 12 loaded runs). A `changes` reply requested before
         a write could finish decoding after that write's result had been applied, and the store took the older
         record (rev 6 over rev 7). The next queued edit then went out with a stale `if_rev`, conflicted, and was
         dropped with a banner. This can happen on a slow phone too. Fix: the store never replaces a server record
         with an older rev. Full loads start from empty, so a real server reset still goes through.
         Regression test: `lateChangesReplyNeverRollsARecordBack`.
       - `freshTapsAreSent` (1 of 12): `SyncEngine.stop()` and `start()` each launched a bare Task, `client.stop()`
         and `client.start()`, which could run in either order and leave the client stopped. `start()` now waits
         for the pending stop.
       - After both fixes: 0 of 15 loaded runs failed.
       - I first took the move failure for a CI stall, so the store harness's `until` and the sign-in `wait` now
         count only time the process was running (each 10 ms poll adds at most 50 ms; failsafe 120 s or more). That
         didn't fix it, but it's kept because the stalls are real.
124. **Side-by-side screenshots.** The panel's 390×844 mobile screenshots (tag v0.3.13) are copied to
     `docs/screenshots/panel-mobile/`; the app's are taken on the iPhone 17e simulator (390×844 points) and placed next
     to each in `docs/screenshots/side-by-side/<name>-<light|dark>.png` (panel left, app right).

## 1.5: server v0.3.14 and distribution prep

125. **Built against tag v0.3.14 (04e8b4c)**, read from `docs/app-api.md` and the source at the tag. The new
     capabilities are `dry_set_by_hand` and `clean_counts`. The resume and roles changes have no capability, and the
     app needed none: it already showed Resume only on `can_resume`, and the new error codes
     (`nothing_to_set`, `invalid_role_entity`, `remote_start_admin`) are now known.
126. **"Done, I set it"** (`load/dry_set`, tap policy, so members too): a button on the by-hand banner of a running
     load, only with `dry_set_by_hand`. The answer's `dry.hand_done` hides the banner. The plan keeps the steps
     without a button, like the panel.
127. **Clean count source order:** `data.clean_to_put_away`, then the sensor, then local.
     - `changes` doesn't carry the field, and re-reading `data` on every garment move would be wasteful.
     - So the store remembers which clean garments it saw at the last full read and uses the server's `total` only
       while that set is unchanged.
     - After that it falls back to the 0.3.9 sensor (still refreshed as before), then the app's own count.
     - A member's `total` is already only their own.
128. **Side-by-side screenshots:**
     - Dark app shots for panel screens 5, 19 and 21 (`testPanelScreensDark`).
     - The panel set is refreshed from tag v0.3.14 (40 images). It adds 34-find-washer, 35-washer-roles and
       36-dry-by-hand. The app already used 34–39 for other screens, so its matching shots are 39-find-washer,
       40-washer-roles and 41-dry-by-hand, mapped in `scripts/side_by_side.swift`.
     - Every panel screen now has a side-by-side in light and dark.
     - The by-hand banner follows the panel: the steps and "Done, I set it" sit in one row, and wrap when there's
       no room.
129. **Privacy audit** (docs/privacy-audit.md):
     - The app contacts only the user's Home Assistant.
     - No third-party SDKs; only Apple frameworks.
     - Notifications are local only.
     - The OAuth client page on GitHub Pages is fetched by HA, not by the app.
130. **Privacy manifest kept, re-checked:** UserDefaults (`CA92.1`, `1C8F.1`) and file timestamps (`C617.1`: the
     photo-cache LRU and the diagnostics log size) are the only required-reason APIs. No boot time, disk space or
     keyboards.
131. **Permission strings in plain words, matching PRIVACY.md.**
     - Each permission is asked for when first needed: NFC at the first scan, camera when chosen, notifications at
       the first one, local network on the sign-in screen.
     - The photo picker needs no permission. A photo-library string is added anyway, in case a future feature reads
       the library directly.
132. **Settings → About:** the app version and build, the server version, and links to Privacy
     (ha-laundry-hub `PRIVACY.md`) and Support (ha-laundry-hub Issues, the contact PRIVACY.md gives). The URLs live
     in Info.plist (`LHPrivacyURL`, `LHSupportURL`).
133. **Try the demo in release builds.**
     - App Review can't sign in to a self-hosted server, so the sample household is on the first screen in every
       build.
     - It runs on the in-process fake server (FakeHA, already linked). Nothing goes over the network.
     - The account is never saved. While it runs, the widgets, notifications and background refresh are skipped.
     - Leave the demo, or the next launch, wipes its cache.
     - The UI-test scenario arguments (`-demoV3`, `-demoAPIVersion`, …) stay DEBUG-only.
134. **Keychain on reinstall:** iOS keeps Keychain items after the app is deleted. The first launch of a fresh
     install now removes the saved account.
     - Fresh install means: no `installedBuild` marker in UserDefaults, and no Diagnostics folder from an earlier
       launch.
     - A 1.4 upgrade has the folder, so it stays signed in.
     - Sign out already revoked the token on HA and removed it.
135. **External testing:** a public TestFlight group, 1.5 (7) submitted for Beta App Review. Field values are in
     docs/app-store.md (privacy label: Data Not Collected; export compliance: exempt TLS only, already declared with
     `ITSAppUsesNonExemptEncryption = false`).
136. **Minimum server per build** (README "Compatibility"): every build needs Laundry Hub 0.2.3 (API 1, `changes`,
     `if_rev`); newer features are capability-gated. The table lists, per build, the version that turns everything on.
137. **A UI test failure found a real layout bug.** `testFitAnswerShowsTheFollowUp` failed once on the iPhone 18 Pro.
     - The failure's view hierarchy showed only the last fit button. The five buttons were in a `LazyVGrid`, which
       builds only the rows on screen. A swipe moved the first row past the top before it was ever built, so
       "Snug" never existed. VoiceOver users could miss buttons the same way.
     - Now a plain `Grid`: one row of five when they fit, otherwise 3 + 2, all the same width. Passed 3 of 3 on the
       iPhone 18 Pro afterwards.
     - Also: `scripts/export_screenshots.sh` now exports only the tests' own `<number>-<name>` screenshots. XCTest's
       failure attachments (UI snapshots, hierarchies, screen recordings) had been landing in docs/screenshots,
       and eight had been committed since 1.3; they're removed.

## 1.6: progress flow (server v0.3.15)

138. **Built against v0.3.15 (tag e10fc58).** Gated on capability `flow`; hidden on older
     servers, and when `data.flow` is null (the user isn't linked to a person).
139. **(Replaced by 148.) Counts were computed on the phone with flow.py's mapping**, from the signed-in person's own garments
     (`data.me`), rather than read from `data.flow`.
     - `changes` doesn't carry `data.flow`. Reading the counts from it would mean a full `data` read after every
       tap, or counts that lag.
     - The store already has every garment the user can see (all of an admin's, all of a member's own), so the
       local count equals the server's. A test checks the two agree, and that every garment's server `flow`
       matches the app's mapping.
     - Offline taps move the strip at once.
140. **The strip** follows design/components.md "Progress flow" and panel.css `.flow`:
     - four steps in one row at 390 pt, chevrons between;
     - 52 pt accent-tint circles holding the SF Symbols from tokens.json (`tshirt`, `basket`, `dryer`, `hanger`),
       tinted with the state colours;
     - accent count badges on the top-right corner with a 2 pt card-colour ring;
     - "+N to put away" under Drying;
     - at 0: icon and label at 45 %, grey badge, and the step still opens.
     - It sits right under the summary line, above every other card.
141. **Tapping a step** opens the Closet tab filtered to that step (`ClosetFilters.flow` + `flowOwner`, closet.js
     `g.owner === data.me && g.flow === f.flow`):
     - title = the step, with a Home button in place of Select;
     - a removable "Yours · <step>" chip;
     - Drying grouped into "Drying · N" and "To put away · N";
     - "Nothing here right now" when empty;
     - a footer counting untracked garments.
142. **VoiceOver:** each step is one button element, labelled with the step and valued "N items" (plus ", N to put
     away" on Drying), so it reads "Laundry bin, 4 items, button". The chevrons are hidden from VoiceOver.
143. **Live updates:** the strip reads `LaundryStore.flowCounts`, which is recomputed from the observed garments,
     so every `changed` push (via `changes`) and every local edit redraws it. The Home widget shows household
     counts (in wash per bin, drying, missing, out), not the flow. It already re-saves and reloads its timelines
     whenever those counts change, from the same store updates, so no widget change was needed.
144. **Demo:** reports 0.3.15. The demo admin "Alex" is linked to `person.alex`, as a real admin usually is, so
     the demo shows Alex's flow.
     - `flow` scenario: one garment on the standby pile, one drying and one to put away, for the screenshots
       (the panel's 37-flow / 38-flow-drying match the app's 42-flow / 43-flow-drying).
     - `v0314` scenario: no flow.
145. **design/tokens.json and components.md** are synced from v0.3.15: the four flow icons and the "Progress flow"
     section. The colour tokens are unchanged.
146. **The 1.5 update signed people out. Fixed in 1.6.**
     - What happened: 1.5's fresh-install check (decision 134) looked for the Diagnostics folder with
       `URL.path()`. That percent-encodes "Application Support" as "Application%20Support", so the folder was
       never found. Every 1.4 → 1.5 update was taken for a reinstall, and the saved sign-in (token and server
       addresses) was deleted on the first launch.
     - Reported on a real phone after updating. It happens once per phone: 1.5 sets the install marker at first
       launch, so 1.5 → 1.6 is safe.
     - The fix (`InstallCheck`): `path(percentEncoded: false)`, and more than one sign of an earlier launch
       (Diagnostics, Photos, Outbox). 1.4 → 1.6 keeps the sign-in.
     - Tests: `InstallCheckTests` use a folder name with a space and fail on the old check. What was missing: no
       test exercised an update from an earlier build. One now does.
147. **UI-test `reveal()` scrolls gently, both ways.**
     - Two 1.6 UI-test failures, each on one device, were the helper overshooting: `swipeUp()` flings.
     - With the taller Home (the flow strip) it left Re-detect under the navigation bar (y = 65, not
       tappable). In Settings it left the Dryer row under the status bar, so the tap scrolled the list to
       the top instead of opening the row. The failure hierarchies showed both.
     - It now drags slowly up or down until the element sits in the middle band.
     - Separately, two tests changed with the demo: About expects 0.3.15, and "Whose was this?" now preselects
       Alex (`data.me`), since the demo admin is linked to a person.
148. **The flow comes from the server, not from flow.py's rules on the phone** (review of 1.6; replaces 139).
     - Each garment's step is its server `flow` / `to_put_away`. Counts are `data.flow` while the person's
       garments still have the steps they had at that full read, then counted from the garments' server
       fields, which every `changes` pass refreshes. A future server mapping can't make the app disagree.
     - Offline: a queued edit that moves a garment (state, location or lifecycle) stamps an optimistic step,
       using flow.py's rules only as a guess, until the server's record replaces it. Garments that didn't move
       keep the server's value.
     - Tests:
       - counting the garments' server fields equals `data.flow`, for an admin and for a member;
       - `aServerMappingChangeIsFollowed`: the fake server overrides one garment's step without changing its
         state, and the app follows;
       - `dataFlowIsUsedWhileCurrent`;
       - the optimistic stamp touches only moved garments.
     - The fake server keeps flow.py's rules (it stands in for flow.py), with `setFlowOverride` for a
       different mapping.

## 1.7 (10): per-card purchase review (Laundry Hub 0.3.16)

Decided without asking, with Laundry Hub v0.3.16 (`docs/app-api.md`, `frontend/closet.js`, panel screenshots 39–42)
as the source of truth.

149. **Four steps, like the panel, not three.** The brief listed Owner → Details (with wash bin and dry type) →
     Finish. The panel's review (closet.js `purchaseReview`, screenshots 39–42) has care as its own step: Whose is
     it? → details → care → finish. The app follows the panel, so the two match step for step and the dots read
     "Step n of 4" (members: of 3).
150. **Members skip "Whose is it?"**, as in the panel (`reviewStepFor`). The server only lets a member add a
     garment for themselves, so the step would have one choice. Members don't send `owner`, and they don't call
     `review_values`: their card's `review_fields` is already for them.
151. **The owner step preselects `data.me`**, or "No owner" for an admin not linked to a person (closet.js
     `freshReview`). The owner chosen last carries over to the next unit or item within the same review only.
     Closing the review forgets it.
152. **A full-screen cover over Purchases, not in place.** The panel swaps its list for the review. On iOS a cover
     keeps the list, with its scroll position, untouched underneath, so Done (or finishing) returns to exactly
     where you were with no scroll bookkeeping.
153. **Wardrobe only on the last unit closes the review with a toast**, as the panel does for a single card
     ("<name> added to the closet"). When the card or order has more, it shows "added" with Next item in this
     order and Done. **Tag it now always stays** on a "Tap the tag now" card (the server's `data.link` countdown)
     with Next / Done, so the user decides when to move on. Nothing finishes on its own.
154. **"Next item in this order" counts `updated` cards as waiting.** The contract says `status: "new"`. The
     panel's `nextInOrder` uses every unmatched card, and an `updated` card (a later email changed it) is still
     waiting for review. The same card comes first while it has units left.
155. **Tags show exactly the server's `source`:** "from email" for `email`, "suggested" for `suggested`, and a
     newer source as its own words (`by_user` → "by user"). The app never parses or guesses a value. Editing a
     field (any change to its text, or another chip) drops its tag. Typing the same value back doesn't bring it
     back.
156. **`review_values` fills only wash bin and dry type, and never overwrites a pick.** The text fields come from
     the card's `review_fields`, which don't depend on the owner. A later `review_values` (going Back and choosing
     another owner) updates wash bin and dry type unless the user already picked one, as in closet.js
     `reviewStep`. If the call fails (offline), the review carries on with the card's values.
157. **`new_garment` sends what closet.js `reviewAdd` sends:** `fields` with brand / colour / material / care as
     text or `null`, and `name` only when not empty. `size` is the field's text (≤20) or `null`. `care` is "later"
     when Decide care later is on, `{wash_bin, dry_type}` with whatever was chosen, else "accept".
158. **The card's photo and title open the review only when the review is offered** (0.3.16 and the user may
     add from that card). Otherwise they stay plain text, so 0.3.15 behaves exactly as 1.6. The top Review button
     and its flow are unchanged.
159. **Not clothing and It's a garment I have** show on the first step, as in the panel. Both close the review
     afterwards: they end that card, and the panel returns to Purchases too.
160. **VoiceOver.** A field reads "Size, M Tall, from email" (label = field name, value = text and tag). The tag
     beside the label is hidden, because the field already says it. Chips read "Wash bin, Darks, selected,
     suggested". Dots read "Step 2 of 4". The card's Review button reads "Review <name>". The photo and title are
     buttons with the hint "Opens the review of this purchase".
161. **The keyboard gets a Done button and keeps focus** (`@FocusState`). Without it, the first keystroke in a
     prefilled field removed its tag and re-rendered the label row. The UI test caught later keystrokes being lost.
162. **FakeHA follows prefill.py closely enough to test against.** Cards get `order_key` (`store_key:order_ref`)
     and `review_fields` (seeded email values plus the card's own; a wash bin and dry type from care or fabric
     text first, else from the owner's past garments of that brand). `review_values` follows the same rules.
     `new_garment` takes owner / size / fields and matches one unit per call. An older capability set (scenario
     `v0315`) sends neither field. The demo now reports 0.3.16. Scenario `order` adds a second item to the
     Northfold order.

## 1.8 (11): missing Home / Remote address added automatically (app-only)

163. **Where the address comes from.** After a connect (the reconnect loop, not the sign-in check), when the
     account lacks its Home or Remote address, the app reads core's `get_config` over the connection it already
     has. `internal_url` fills Home, `external_url` fills Remote. Bonjour on home Wi-Fi is the fallback when
     `get_config` has none. A typed address is never replaced.
164. **How "same instance" is proved, without sending the token.** Core serves its instance id (`uuid`) only in
     its Bonjour TXT record; no authenticated API returns it (`/api/discovery_info` is gone), and the server is
     not changed for this (app-only). So an address is saved only when exactly one Bonjour record with a `uuid`:
     - announces the address the account already uses (its Remote, or its Home),
     - has the signed-in server's location name and version (from `get_config`),
     - and announces the candidate address too, with `get_config` agreeing when it has one.
     A second instance claiming the same address, a missing `uuid`, or any disagreement means nothing is saved.
     That `uuid` is pinned in the account (`ServerConfig.found.instanceID`); later finds must match it.
165. **A found Home address is checked again before every use.** `EndpointSelector` uses it only after it
     answers and a Bonjour record with the pinned `uuid` announces it on the current network (3 s browse, early
     exit). Without that, the app uses Remote. Typed addresses aren't checked, as before.
166. **A found Remote address must be https** and is checked only when saved. Off home Wi-Fi there is no Bonjour
     to ask; TLS then guarantees the host is the one Home Assistant itself named. Plain-http remotes are never added.
167. **Away from home nothing is saved.** `get_config` alone can't prove the address belongs to this instance,
     so the app waits until it's on home Wi-Fi (or Local Network access is on). It tries once per connection.
168. **Settings → Home Assistant** shows "Found automatically" under the row's name, and a "Remove found …
     address" button (with a confirmation). Remove clears the address, reconnects if it was in use, and stops the
     app adding that address again until the next sign-in.
169. **Stored additively.** `ServerConfig.found` is optional, so 1.7 accounts decode unchanged and an account
     with nothing found saves the same JSON as before. Sign-out cancels a find in progress, so it can't write the
     account back after the Keychain was cleared.
170. **Demo and UI tests:** the demo never runs the finder. `-demoFoundHome` marks the demo's Home address as found
     (screenshots 48, and the Remove test).

## 1.9 (12): edit addresses and the token after sign-in; one Home Assistant per account (app-only)

Heather signed in with only her Remote (Nabu Casa) address and a long-lived token. 1.8's finder saved no Home
address: her Bonjour TXT `external_url` is her own domain, not the Nabu Casa address she signed in with, so no
record "announced the address the account already uses" (decision 164), and there was no way to add it by hand.

171. **Settings → Home / Remote: Add, Edit, Clear.** Tapping a row opens a sheet with one field. Save first
     connects once to the new address with the existing credentials (no saving during the check) and compares
     `get_config`'s `location_name` and `version`, and the HA user id from `auth/current_user`, with the open
     connection's (with the pinned identity when offline). Any failure (unreachable, sign-in rejected, another
     server, the other slot's address) shows the reason and changes nothing. A typed address is "typed", so editing
     clears that slot's "Found automatically". Clear needs the other address to exist: the last one can't go.
     Clearing remembers not to add that address back by itself (`found.removedHome/Remote`).
172. **The check sends the current access token to the typed address**, as signing in does, because connecting is
     the only proof that works off home Wi-Fi. An OAuth refresh token never goes to it: refreshes use the address
     already in use.
173. **Settings → Access token** (long-lived accounts) shows "••••••" plus the last 4 characters. Replace takes a new
     token in a SecureField, connects with it (to the address in use, else the best reachable one), checks it's the
     same Home Assistant (location name and version; another user of the same server is allowed and the cache then
     follows that user, as for any sign-in), then saves it. A rejected token keeps the old one. The addresses are
     not touched. OAuth accounts show "Signed in with Home Assistant"; the demo shows "Demo".
174. **Masking.** The Remote address is never shown in full: Settings rows, Sync → Server, the diagnostics header
     and every diagnostics line show the first 4 characters of the host, "…" and the domain ("nz78…ui.nabu.casa").
     Hosts that are private IPs, `.local` or single-label names are shown in full, so the Home address (a LAN IP)
     is readable. The Remote Edit sheet starts empty with the masked value as its placeholder; Home's starts with
     its current value. Tokens are never logged.
175. **One Home Assistant per account (Heather's rule).** The first successful connect pins the server's identity
     in the account (`ServerConfig.pinned`: location name, version, HA user id, and the Bonjour `uuid` when 1.8's
     finder proved one). Every connect through either address reads it again (`get_config` + `auth/current_user`,
     two small requests) before the connection counts as up. When it differs, that address is closed before
     anything else is sent, marked mismatched for this run, and the other address is tried. Nothing is read into
     the cache and no outbox write is sent through a mismatched address: the sync engine only runs on a connection
     that passed. Settings shows "Home points to a different Home Assistant than Remote. Laundry Hub isn't syncing
     through it." with Edit Home, and diagnostics log which field differed (no addresses). The mark clears when that
     address is edited, cleared or removed, and on the next launch (it is checked again then). The Add/Edit check
     applies the same rule before saving, so a mismatched address can't be saved in the first place.
176. **Which differences count.** The user id is random per instance and stable across updates, so a different user
     id, location name or `uuid` means another server. A different *version* alone is an HA update (the pin follows)
     only when the user id matches; otherwise it's another server. The Add/Edit check compares two live reads, so
     there the version must match exactly.
177. **An address that rejects the token** is treated like a mismatch when another address exists: the other one is
     tried, and the app is signed out only when every address rejects it. Before 1.9 a Home address pointing at
     another server signed the app out.
178. **A server that refuses `get_config` or `auth/current_user`** (not seen in practice) is used without a check and
     nothing is pinned; another server couldn't have accepted this token anyway. A timeout or dropped socket during
     the check counts as a failed connect and is retried.
179. **The cache key no longer follows the addresses.** The cache belongs to `(server, HA user)`, where "server" was
     the account's primary address (Home, else Remote). Adding Home would have changed it and wiped the cache and
     the outbox (1.8's finder had the same problem). 1.9 freezes that value (`ServerConfig.cacheServer`) the first
     time the identity is pinned or an address is edited, using the 1.8 formula, so updating keeps the cache.
180. **Laundry Hub's own `entry_id` isn't part of the identity**: it comes only in the full `data` snapshot, after
     the connection is already trusted. The HA user id is the stronger per-instance check and is read at connect.
181. **Found-address suggestion.** When the finder can't prove the instance but exactly one Bonjour record on this
     network has the same location name and version as `get_config` (and the pinned `uuid`, if any) and its
     `internal_url` answers, Settings shows "Found 192.168.1.38:8123 on your network. Use as Home?" Use runs the same
     check as a typed address and saves it as typed. Not now hides it until the next launch. Nothing is saved
     without Use.
182. **Finder diagnostics.** When the finder saves nothing it logs why: no nearby records (not on home Wi-Fi, or
     Local Network access off), no `uuid`, remote address mismatch (the likely cause for Heather), version/location
     mismatch, a different pinned `uuid`, or more than one instance. No URLs, no tokens.
183. **Edits touch one field.** Every account change goes through `TokenProvider.modifyServer`, which applies the
     change to the latest saved config (the finder's own saves too), so an edit of Home can't overwrite Remote or the
     token, and a token replace can't touch either address. New fields are optional: 1.8 accounts decode unchanged
     (tests decode the exact 1.8 JSON), and nothing new is written until something new is known.
184. **Demo and screenshots.** The demo's Remote is `nz78demo4kq.ui.nabu.casa` (to show masking). New flags:
     `-demoRemoteOnly` (Heather's account shape), `-demoToken` (a long-lived token, for Access token → Replace),
     `-demoSuggestHome`, `-demoMismatch`. Screenshots 50–57 at 390×844 (iPhone 17e), light and dark. The demo's
     address check always passes (one fake server); the two-server cases are unit tests with two FakeHA instances.

## 1.10 (13): "Tried — returning" saves again (Laundry Hub 0.3.17 optional)

Heather's tap on "Tried — returning" (Alegria Paloma) showed "Added to Tried & returned", then "wasn't saved: not a
valid option at 'if_rev'. Got 350". The app sends `if_rev` with every queued write that names a record, as the
server's app guide says. Laundry Hub 0.3.16's `tryon/from_card` (and 27 other later writes) didn't declare it, so
Home Assistant refused the message. The server was fixed in ha-laundry-hub 0.3.17 (capability `if_rev_all`).

185. **These writes go without `if_rev` unless the server lists `if_rev_all`**
     (`LaundryCommand.revNeedsIfRevAll`, the exact list 0.3.17 added). This makes the fix work on Heather's 0.3.16
     today and keeps the conflict check once she updates. Without `if_rev`, a card changed elsewhere is overwritten
     rather than reported, as with every write before 1.0's conflict handling; acceptable for one tap.
186. **The success toast stays optimistic.** Writes are queued and applied at once so they work offline; waiting
     for the server would break that. Instead, when a queued write is refused or conflicts, `SyncEngine.onWriteFailed`
     fires and the app takes down the current toast, so "Added to …" never sits next to "… wasn't saved". The local
     change was already rolled back (the card returns to To review).
187. **FakeHA refuses `if_rev` on those writes like 0.3.16 did** (`invalid_format`) unless `if_rev_all` is listed,
     so a regression fails the tests instead of a TestFlight build. The demo now reports 0.3.17; scenario `v0316`
     gives the old behaviour.
188. **Version 1.10 (13).** App-side only; no UI change beyond the toast, so no new screenshots.

## 1.11 (14): pickers, suggestions and care symbols in the purchase review (Laundry Hub 0.3.18)

Heather's Lands' End vest showed empty Brand, Size, Colour, Material and Care with no suggestions. The server
(ha-laundry-hub 0.3.18) now sends every choice and prefills what the email, the product name and the store give;
the app shows the same pickers as the panel. Mockups approved in the project thread before building.

189. **Pickers only with `structured_review` and a vocabulary.** Older servers, or a snapshot without
     `review_vocabulary`, keep 1.7's text boxes, so nothing breaks before Heather updates. Name and Brand stay text
     (brands are open-ended); Brand gets tap-to-use chips (the store's own brand first, then the owner's).
190. **Every choice comes from the server.** The app hard-codes no sizes, colors, materials or symbols; it only
     knows how to lay them out. The rules that need to run while tapping (one symbol per row, "Do not" turns its
     row off, `turns_off`, three colors, four materials, blend adds up to 100) are in `ReviewVocabulary` and
     `PurchaseReviewState`, and the server checks them again (`invalid_review_value`).
191. **Size by kind.** The kind's `size_systems` decide which ways of sizing are offered (first = default), with
     "As printed" always last for odd tags. Changing the kind drops a size and Fit & shape rows that no longer fit.
     Length is its own row (letter and number sizes only); `Saved as …` shows the label the closet will store.
192. **Waist × inseam uses menus**, not chips: 41 × 21 chips would be a wall. Shoe sizes stay chips (one row per
     half size is what the tag shows).
193. **Live camera color match** reads the middle of the frame four times a second (AVFoundation, nothing saved or
     sent), shows the nearest color or shade by name in large type, and announces it to VoiceOver when it changes
     (at most every 1.5 s). "From a photo" averages the middle 40% of a picked photo. Both use the server's colors
     in CIE Lab, the same math as the panel. Multicolor and metallic are never guessed. The camera permission
     string now mentions color matching.
194. **Care symbols are drawn in SwiftUI** (`CareGlyph`, ISO 3758 shapes ported from the panel's SVG paths), not
     images, so they follow Dynamic Type colors and dark mode. Each chip shows the word tags print (Cold, Warm,
     Hot…) and the temperature; VoiceOver reads "Wash Temperature, Cold 30 degrees".
195. **Blend percentages** are optional; with Blend on they must add up to 100 before Next (a stepper in 5s).
196. **"Read the email again"** shows for admins only when the card has neither color nor size and purchase emails
     are connected; after it the review restarts from the refreshed card, keeping the step, owner and count.
197. **US English labels.** The vocabulary's labels are US (Gray, Color). The app's own strings were checked: "Colour"
     became "Color" in Smart add, the AI preview form and the closet's field labels; taxonomy values show "Gray" and
     "Multicolor" while stored keys stay `grey` and `multicolour`.
198. **FakeHA** serves the server's exact vocabulary (`DemoVocabulary`) with a simplified prefill, the `review`
     checks and `purchases/reread`. The demo reports 0.3.18; scenario `v0317` keeps the text boxes (the 1.7 UI test
     runs there).
199. **Version 1.11 (14).** Screenshots 48–49 (pickers, care symbols), light and dark; 45–46 now show the pickers.
200. **1.11 (14) UI tests on 390×844 (iPhone 17e).** The color and care-symbol grids are lazy, so the tests scroll to a
     swatch or symbol before checking it, and scroll up on the Care step (the review keeps its scroll offset between
     steps). The `review-shape` identifier moved from the Fit & shape DisclosureGroup to its title: on the group it
     replaced every chip's own identifier (VoiceOver labels were unaffected). Test-only and identifier-only: the
     uploaded 1.11 (14) build behaves the same for users.
201. **1.11 (15): the review opens each step at its top, and nothing scrolls under the Scan button.** Next, Back and
     the next card scroll back to the card's header (a `ScrollViewReader` on `state.step` and `state.cardID`). The
     single-card review's cover uses `.scanButton(band: true)`: the space it reserves for the Scan button is filled
     with the surface color and a hairline, so chips and buttons stop at the band instead of passing beneath the
     button mid-scroll ("Flat" on Care, "From a photo" on Details). Other screens keep the clear reserve. While the
     keyboard is up the band rides above it like the clear reserve did; the review has one text box in picker mode
     (Size as printed), so that was left alone.
202. **1.11 (15): Match with camera fixed.** On Heather's iPhone 1.11 (14) showed a black picture and never matched.
     The camera now runs exactly as long as the sheet's `.task` (cancelled when the sheet closes, restarted by Try
     again) instead of being stopped from `onDisappear`, which also ended the frame stream for good. Each start gets
     its own stream. Setup failures, runtime errors and interruptions are caught and shown in the panel ("No picture
     from the camera" with the reason and Try again), and nothing within 4 s says so too, instead of a silent black
     screen. Each step is written to Share diagnostics under `[camera]`, so a remaining failure on a device can be
     read from the log. The pixel averaging and color matching are unchanged.
203. **"Gentle / Delicate".** Care tags print either word for the same cycle (one bar under the tub), so the app shows
     the Gentle chip as "Gentle / Delicate" (two lines, read as "Gentle or Delicate"). Display only, applied when the
     vocabulary is decoded: the symbol's code and label stay as Laundry Hub sends them, so nothing stored changes. The
     server already reads "delicate" in an email as this symbol. The panel shows the server's word, "Gentle"; the next
     Laundry Hub release changes its vocabulary word to match, and then this app override is a no-op.
204. **Cancel in the purchase review keeps the choices so far, not the item.** Heather tapped Done on "Add it to the
     closet" and nothing was saved: Done only closed the review. Her call (2026-12-21): the button becomes Cancel,
     and Cancel saves the options chosen so far but doesn't add the item. The draft (owner, text fields, pickers,
     care, and the step reached) is kept on this iPhone per card and restored when that card's review is opened
     again, then deleted once the item is added. A card opened and closed without changes keeps nothing new. After
     an item is added the button reads Done again. Drafts stay on the device for now (no server command), so the
     panel and other phones don't see them; syncing them would need a Laundry Hub change behind a capability.
     (An ask-first dialog was built first and replaced by this.)
205. **Add errors show in the review.** The app's error banners sit behind the full-screen review, so a refused or
     timed-out Add looked like nothing happened. The review now takes that banner's text and shows it on the last
     step ("Not added: … Try again."). If Home Assistant saved the garment but its answer couldn't be read, the
     review refreshes and closes with "Added to the closet" instead of staying silent.

## 1.12 (16): manage closets and wash bins in the app (Laundry Hub 0.3.19)

Heather asked for closet renaming, adding and deleting in the app, then the same for wash bins ("basket types"), with
everything inside moved before a delete, and a way to move an untagged garment. The server (ha-laundry-hub 0.3.19)
stores closets as data and adds the commands behind `manage_closets` and `manage_bins`. Mockups approved in the
project thread ("Looks good. Build it.") before building.

206. **Closets come from the server.** With `manage_closets`, `data.closets` (and `changes`) carry every closet as a
     zone-shaped record; the store keeps them as zones of type `closet` and every screen (Home tiles, Closet chips,
     the garment's Move row, Add's "Where is it now?", the default iPhone tap action) lists them in the server's
     order. Older servers send no closets, so the app keeps the two fixed closets: nothing changes before Heather
     updates. Closet ids all start with `closet_`; the two seeded ones keep `closet_1` / `closet_2`, so tap stations
     and saved filters keep working.
207. **Names follow renames everywhere.** Labels go through one closet directory the store refreshes on every
     change (`Station.setClosets`), so a rename shows on the cards, filters and detail headers without each view
     looking it up. A garment pointing at a closet that no longer exists reads "Deleted closet" (the server moves
     them first, so this only shows for a moment while syncing).
208. **Manage is admin-only and online-only.** Add, rename and delete are sent directly (not queued): a delete
     moves other people's garments, so it must be checked against the server's current state. Members and older
     servers see the Closets list without the chevrons or "Add closet".
209. **Delete asks where things go, then asks once more.** A closet with garments offers every other closet or
     "Not put away" (tagged garments then wait in the laundry room, untagged ones are just clean); the default is
     the first other closet. A bin offers every other bin. The red button names the count ("Move 23 and delete
     Closet 2") and an alert repeats it with "This can't be undone." An empty closet or bin skips the radio list.
     The last closet and the last wash bin can't be deleted (button off, with a footnote).
210. **Wash bin name and color live on the bin's settings page.** Name and Color sit above the washer settings, the
     garment count and "Delete wash bin…" below, as in the mockup; one Save sends the settings first and then the
     rename/recolor, because the rename reloads Laundry Hub on the server (bins are config subentries) and the
     server pins the settings across it. After any bin change the app catches up twice (2 s and 5 s) the way the
     panel reloads its page. New bins copy a bin's washer settings ("Start from", default the first bin).
     Colors are the panel's eight swatches; a bin's own odd color stays selectable.
211. **Untagged garments get a Move row** (with `manage_closets`): one button per closet plus To laundry and
     "Clean, not put away". `garment/manual_state` with `closet` puts it there; the change shows at once and is
     queued like the other untagged actions. Older servers keep To laundry / Clean.
212. **Dry types are not managed in the app.** Heather asked for closets and basket types; dry types (Dryer, Hang
     rod, Lay flat) can still be changed in Home Assistant. The server commands accept dry types, so adding it later
     is UI only.
213. **Siri / Shortcuts keep Closet 1 and Closet 2.** App Intents' choices are fixed at build time, so the "put away
     in" intent still offers the two seeded closets (they still exist unless deleted). Added closets are reachable
     from the app.
214. **The closet sheet is presented from the Settings list, not from its section.** SwiftUI applies a `.sheet` on a
     `Section` to every row, and the copies closed each other: "Add closet" and a tap on a closet opened the sheet
     and it closed by itself about a second later. Found by the screenshot tests (58–61) before 1.12 (16) was
     uploaded, so the build number stays 16.
215. **Review drafts go with sign-out.** 1.11 (15)'s Cancel keeps a review's choices per card in UserDefaults, but
     sign-out and data resets wiped only the store, photos and outbox, so another person signing in on the same phone
     could see the previous account's choices on a purchase. `wipeLocalData` now removes every `reviewDraft.` key too
     (also clearing drafts between UI tests that launch with `-resetData`). Found by reading the code, not on a phone.
     Merged while 1.12 (16) was already uploading, so it ships in the next build.
216. **1.13 (17): Match a garment's color from its page.** Heather asked for the review's camera color picker on the
     garment page. The Color editor (Description → Color) gets Match with camera (only where the iPhone has a camera)
     and From a photo, the same `ColorCameraSheet` and `ColorSampler` as the purchase review. A match becomes one of
     the closet's color values the way Laundry Hub saves review picks: the shade when the closet has it as a color
     ("navy"), otherwise its family ("blue"). It's added to the picked colors (up to the usual 3) and saved with Save
     like any other pick, so it's locked as the user's value. No server change: it needs Laundry Hub 0.3.18's color
     vocabulary (`structured_review`); older servers show the plain color chips only. The sheet and photo handler sit
     on the Form, not the Section (#214).
217. **1.13 (17): Standby pile by hand.** Heather: "Need a standby tile option for not tagged items." A **Standby pile**
     button sits with Wore it on the garment page for any active garment not already on the pile, tagged or not
     (Laundry Hub 0.3.20, `standby_manual`, `garment/standby`). It's queued like the other quick actions and shown at
     once: out, "could wear again", so the Out row's Back to closet / To laundry take over. Older servers don't show it.
218. **1.13 (17): Whose closet.** Heather: assign closets to Home Assistant users as their default closet. In Settings →
     Closets, a closet's sheet has a **Whose closet** list (admins, Laundry Hub 0.3.20, `closet_people`): tap people to
     pick them, Save sends name and people together. A person already in another closet shows "Now: <closet>", since
     picking them moves them. The closets list names each closet's people. The untagged Move row lists the owner's
     closet first, and Back to closet is predicted locally the way the server decides (came-from closet, else the
     owner's closet). The member's own closet isn't shown elsewhere yet (not asked).
219. **1.13 (17): Clean goes to the owner's closet** (Heather 2026-12-21). For an untagged garment whose owner has a
     closet, the button reads "Clean, to <closet>" and sends that closet with `garment/manual_state`, so it works and
     shows at once on Laundry Hub 0.3.20 as well; 0.3.21 does the same server-side (`clean_to_closet`) for the panel.
     Without an owner closet it stays "Clean, not put away".
220. **1.14 (18): Where it is comes first on the garment page.** Heather: "show current location at top." The status chip
     and "No tag" sit above the photo, and nowhere else. The separate "Out" badge is gone (the chip says Wearing or
     Out) except on a missing garment, where the chip says Missing.
221. **1.14 (18): Only the owner's closet.** Heather: "Only show closets assigned to user assigned to clothing. Unless no
     user assigned." The page offers the closet assigned to the garment's owner (Settings → Whose closet). With no owner
     it offers every closet. Decided without asking: an owner with no closet assigned also gets every closet, so the
     garment can still be moved; and a garment sitting in someone else's closet still shows that closet as its location.
     Tagged garments follow the same rule.
222. **1.14 (18): One compact row of tiles.** Heather: "cleaner and take up less room." Wore it, Standby pile and the
     places it can go are equal tiles in one row (rows of three past four, one per row at accessibility text sizes),
     at least 56 pt tall. Actions that can't be used now are left out instead of greyed. Several closets become one
     "Put away" menu. "Clean, to <closet>" is gone because it did the same as the closet's own tile; "Clean, not put
     away" is in the menu when there's no owner's closet. While a garment is out, Back to closet / To laundry replace
     the closet and laundry tiles. The tagged garments' Move card is folded into the row, and the "no station sees it"
     note stays in the Tag section only.
223. **1.15 (19): What you're wearing.** Heather: "always keep iPhone app up to date and to match ha app." The Today's
     outfit card shows a person's pick instead of suggestions until midnight, as the panel does (Laundry Hub 0.3.28,
     `wearing_today`): Pick what I'm wearing, Change, Clear, Show suggestions. The Standby pile is listed first, then
     the closet, then everything else. Older servers show the card as before.
224. **1.15 (19): A pick needs a connection.** Other quick actions queue offline; this one doesn't, because sent a day
     late it would become the wrong day's outfit. The sheet says so and keeps the selection.
225. **1.15 (19): Picks from elsewhere.** `changes` doesn't carry `data.wearing`, so after a change the app reads
     `outfit_card` (one small call per six people). The app also applies the server's rules itself (same day, still out,
     not put on the pile since), so the card is right offline and at midnight.
226. **1.15 (19): No outfit reminder once dressed.** The server skips its morning outfit push for someone who already
     picked; the app's own local notification does the same and plans the next day's instead.
227. **1.15 (19): The picker's question sits in the list.** "What are you wearing?" was cut off between Cancel and Clear,
     so the sheet's title is "Wearing today" and the question (with the person's name for someone else) is the first line.
228. **1.16 (20): Days & suggestions.** Heather: "always keep iPhone app up to date and to match ha app." Settings has the
     panel's section of the same name: the weather source, and a page per person with where the days come from, the week
     or rotation, shift start and length, uniform days, single changed days, when the suggestion is sent, morning and
     evening end. It works with any Laundry Hub that has `suggestions`; no server change. Members see only themselves.
229. **1.16 (20): Today's outfit moved.** When the suggestion is sent, the weather and the evening end were in Wear & fit;
     they are now with the rest of the day settings, so nothing is in two places.
230. **1.16 (20): Fresh settings before editing.** `changes` doesn't carry people's settings, and a copy cached by an older
     build lacks the rotation, calendar and changed days. The page reads the server's settings when it opens and Save sends
     only what differs from them, so it needs a connection and can't overwrite a panel edit to another field.
231. **1.16 (20): Calendars are picked, not typed.** The list is HA's `config/entity_registry/list_for_display`, read only
     when the days come from a calendar. A chosen calendar that isn't in it (made in YAML without a unique id) stays
     selected; choosing such a calendar for the first time still needs the panel.
232. **1.16 (20): Uniform days show for a calendar or usual days only.** The server ignores that switch for a weekly plan or
     rotation, where Uniform is a day type to pick; the panel always shows it.
233. **1.16 (20): Weather source is still chosen in Configure**, as in the panel. The app shows it and opens that page
     (admins). Setting it in the app would need a new server command.
234. **1.17 (21): Garments without an owner.** Heather: keep the app matching the panel. Settings gets the panel's Assign
     all to one person (you preselected, asks first) and Review one by one, which opens the Closet with the new No owner
     filter. Admins only, as on the server; Assign all shows from Laundry Hub 0.3.10.
235. **1.17 (21): Its own section, not a footnote of Wardrobe stats.** The stats section is hidden until somebody owns a
     garment, which is exactly when all of them may need an owner.
236. **1.17 (21): The app counts them itself.** `changes` doesn't carry `data.unowned_garments`, so the server's number would
     stay put while reviewing one by one. An admin's phone has every garment, so its own count is the same and drops at once.
237. **1.17 (21): Assign all needs a connection** and isn't queued: sent later, it would also take garments added meanwhile.
238. **1.18 (22): A garment's Edit details opens the purchase review's pickers.** Heather: "opening any of the descriptor
     selectors is missing the items already chosen. Also selectors don't match the version we built." The garment page
     still had the old pickers, which can't hold a shade, a size's length, waist × inseam, a blend, Fit & shape or care
     symbols. The kind, color, pattern, material, Fit & shape and size rows (and Edit details) now open the review's
     pickers, filled from the server's `structured` values (Laundry Hub 0.3.29, `garment_structured`). Older servers
     keep the old editors.
239. **1.18 (22): Save sends only when something changed, and the server saves only what changed.** Before, Save on an
     editor that opened empty sent null and cleared the field. Subtype, seasons, occasions, formality and summary keep
     their own editors: the review has no picker for them.
240. **1.18 (22): The size keeps its extras.** The app's size model lacked kind, length, waist, inseam, region, gender and
     width, so saving the old Size editor dropped them. It now decodes and sends them back unchanged.
241. **1.18 (22): Members keep the old Size editor.** The server lets members change only their own garments' sizes, so
     the full pickers are admin-only, as `describe_fields` is.
242. **1.18 (22): Status moved into the ⋯ menu.** Heather: "shouldn't be so prominent. Would be used rarely … Maybe should
     be in top left dropdown submenu." Top left is Back, so Status is a submenu of the page's only menu (⋯, top right),
     with a checkmark on the current one; Returned still asks for the refund there. A garment that isn't Active shows its
     status beside where it is, and the sale listing card stays on the page.
243. **1.18 (22): Care symbols under the name.** Queued request (2026-12-21): "each garment page should show care icons
     near top." Shown when the garment has symbols from the review.
244. **1.18 (22): One "Out" badge.** An untagged garment on the Standby pile showed "Out" twice in the scan sheet; the
     badge beside the name now shows only when the garment is missing.
245. **1.18 (22): Screenshots 79–82**, the same names as the panel's (76–78 are 1.17's).
246. **1.18 (22): Status submenu found by label in the UI test.** On iOS 27 a nested Menu's items keep their labels but
     drop their accessibility identifiers, so the screenshot test looks for `status-stored` or the label "Stored".
247. **1.18 (22): The pickers sheet keeps a band under Scan**, as the purchase review does (1.11 (15)), so the Scan button
     never covers a chip such as White or Do not.
248. **1.19 (23): Weather in Home Assistant's units.** Heather: "Laundry hub should use same weather units as linked home
     assistant server. Including on iOS app." Today's outfit shows °F and mph, or °C and km/h, as Laundry Hub's
     `data.units` says (0.3.30, `weather_units`), not the iPhone's own region setting. Older servers don't say, so they
     keep °C and km/h.
249. **1.19 (23): Only what's shown changes.** The server still sends °C and km/h, and "wind" still appears from 25 km/h, so
     the same day reads the same in either unit. Care symbols keep the °C printed on labels.
250. **1.19 (23): Units come with the full read**, and are kept for offline use. A server updated to 0.3.30 while the app
     has an older cache triggers one; a unit change in Home Assistant shows on the next (at most every 3 hours, or at launch).
251. **1.20 (24): What you're wearing isn't on the Standby pile.** Heather: "If I'm wearing an item it should not show as
     in pile." Laundry Hub 0.3.31 (`flow_wearing`) says `flow: "wearing"` for a garment someone has on now; the app keeps
     it out of the pile's count, list and reminder, and the picker lists it under Wearing now. The server decides, so
     older servers count as before.
252. **1.20 (24): Offline guesses follow the same rule.** A phone's "Wearing" leaves the pile and "Standby pile" returns to
     it at once. With a server older than 0.3.31 the guess is replaced on the next sync. Midnight needs a sync too.
253. **1.20 (24): Numbers.** 1.20 (24) follows the weather change, 1.19 (23), with decisions 248-250.
