# Privacy audit (app 1.5, build 7)

What the iPhone app sends, to whom, and what it links. This was checked against the source on 2026-11-29 for the App
Store privacy label and thermitehash/ha-laundry-hub `PRIVACY.md`. Re-check it when a dependency, a network call
or a permission is added.

## Verdict

- The app talks only to the **user's own Home Assistant**: the home address, or the remote URL the user entered.
- No developer server exists, and none is contacted.
- There are no third-party SDKs, no analytics, no crash reporter, no ads and no tracking.
- The App Store privacy label is therefore **Data Not Collected**.

## Every network destination

| Destination | When | What is sent | Code |
|---|---|---|---|
| User's Home Assistant (WebSocket `/api/websocket`) | Signed in, while the app is open (and in background refresh) | The HA access token, Laundry Hub commands and edits | `HAClient/LaundryClient.swift`, `HAClient/WebSocketTransport.swift` |
| User's Home Assistant (entity list, 1.16) | Settings → Days & suggestions, when a person's days come from a calendar | A request for the entity list (`config/entity_registry/list_for_display`). Only the calendars' ids and names are used; nothing from it is stored | `HAClient/LaundryClient.swift` (`calendars`) |
| User's Home Assistant (HTTP) | Photos, the Clean (to put away) sensor (`/api/states/…`), token refresh and revoke (`/auth/token`) | Photos the user adds, the token | `HAClient/LaundryClient.swift`, `HAClient/Auth.swift` |
| User's Home Assistant login page | Sign in with Home Assistant (`ASWebAuthenticationSession`) | The user types their HA credentials into HA's own page | `App/Auth/SignInView.swift` |
| Home network (Bonjour `_home-assistant._tcp`) | Sign-in screen; and (1.8) after connecting when the account is missing its Home or Remote address, and before using a Home address the app found itself | A local multicast browse; nothing about the user. The token is never sent to a found address until its instance id (`uuid`) matches | `HAClient/Discovery.swift`, `HAClient/AddressFinder.swift` |
| An address typed in Settings → Home / Remote (1.9) | Only when the user saves it (or taps Use on a suggested Home address) | One connect with the current access token to read `get_config` and `auth/current_user` and check it's the same Home Assistant; nothing is saved if it isn't. OAuth refresh tokens never go there | `HAClient/LaundryClient.swift` (`checkAddress`) |
| Links the user taps (product pages, Privacy, Support) | Only when tapped | Opened in Safari / `SFSafariViewController`, outside the app's data | `GarmentDetailView`, `GarmentV3Sections`, `AboutSection` |
| Share sheet (Share diagnostics) | Only when the user shares it | The app's own log, without tokens, wherever the user sends it | `SettingsView`, `HAClient/Diagnostics.swift` |

Not sent by the app:

- **The OAuth client page** `https://thermitehash.github.io/laundry-hub-ios/client/` (GitHub Pages) is fetched by
  the user's **Home Assistant**, not by the app. HA reads it at sign-in to check the `laundryhub://auth` redirect.
  The request carries nothing about the user beyond the server's IP address.
- **Smart add, AI descriptions, care suggestions and product links** run on the user's Home Assistant; the app only
  sends the request there.
- **Demo mode** ("Try the demo") runs on an in-process fake server (`FakeHA`). The `homeassistant.local` and
  `example.ui.nabu.casa` addresses shown in Settings are labels only and are never contacted.

## Third-party SDKs and frameworks

- **None.** `Packages/LaundryKit/Package.swift` has no dependencies, and the Xcode project has no remote Swift
  packages.
- The app links only Apple frameworks: Foundation, SwiftUI, UIKit, SwiftData, Observation, Network, Security,
  AuthenticationServices, SafariServices, CoreNFC, PhotosUI, UniformTypeIdentifiers, ImageIO, CoreGraphics,
  UserNotifications, BackgroundTasks, WidgetKit, AppIntents and os.
- None of these collect data for the developer.
- The app's own modules are LaundryAPI, HAClient, Store, NFC, LaundryUI and FakeHA (demo mode).

## Notifications

All notifications are **local**: the app schedules them itself with `UNUserNotificationCenter` and
`UNTimeIntervalNotificationTrigger` (`App/Core/Notifications.swift`). There is no remote push:

- no `registerForRemoteNotifications`;
- no `aps-environment` entitlement;
- no push service.

Home Assistant Companion app notifications are separate: they come from the user's own HA automations, and this app
doesn't send or receive them.

## Stored on the phone

| What | Where | Removed |
|---|---|---|
| HA access token (and the server addresses) | Keychain item `account`, shared with the share extension and widgets | Sign out; first launch after a reinstall (1.5) |
| Garment cache, queued edits | SwiftData store in the App Group | Sign out; Settings → Reset local data; uninstall |
| Photo thumbnails, queued photos | App Group `Library/Caches/LaundryHub` | Sign out; uninstall |
| Diagnostics log (no tokens; from 1.9 the Remote address is masked) | App container `Application Support/Diagnostics` | Uninstall |
| Settings | UserDefaults (app and App Group) | Uninstall |

## Privacy manifest

`Config/PrivacyInfo.xcprivacy` is in the app, the share extension and the widget. It declares:

- `NSPrivacyTracking` false, no tracking domains, no collected data types;
- required-reason APIs, as actually used:
  - **UserDefaults:** `CA92.1` (the app's own settings), `1C8F.1` (the App Group shared with the widget and the
    share extension);
  - **File timestamp:** `C617.1`. Photo-cache modification dates for least-recently-used eviction
    (`Store/Photos.swift`), and the diagnostics log's size via `attributesOfItem` (`HAClient/Diagnostics.swift`),
    both inside the app's own containers.
- Not used: system boot time (`systemUptime`, `mach_absolute_time`), disk space and active keyboards.
  `ContinuousClock` isn't a required-reason API.

## Permissions

Each permission is asked for only when a feature first needs it. The strings match PRIVACY.md "iPhone permissions".

| Permission | Asked when | String |
|---|---|---|
| NFC | The first Scan | "To read a garment's tag when you hold it to your iPhone. Laundry Hub never writes to tags." |
| Camera | The first time Camera is chosen for a photo, or Match with camera in a purchase review (1.11) | "To take photos of your garments and their labels, and to name the color of a garment when you match it with the camera. Photos go only to your own Home Assistant; color matching stays on your iPhone." Color matching reads frames in memory only: nothing is saved or sent. |
| Photo library | Never: the system photo picker runs outside the app and hands over only what the person picks | "To pick garment photos and product-page screenshots. Only the photos you choose are used, and they go only to your own Home Assistant." (kept for any future direct read) |
| Notifications | The first time there's something to notify about with notifications on, or when they're turned on | iOS shows its own prompt (no Info.plist string) |
| Local network | The sign-in screen's search for Home Assistant | "To find your Home Assistant server on your home network." |
