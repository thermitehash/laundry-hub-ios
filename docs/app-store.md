# App Store Connect: Laundry Hub: NFC Wardrobe

Field-by-field values for App Store Connect. They're used now for external TestFlight (Beta App Review) and later
for the App Store at 1.0. The plan:

1. A public TestFlight link in the ha-laundry-hub README.
2. The App Store at 1.0.

The privacy policy is `PRIVACY.md` in thermitehash/ha-laundry-hub. The evidence for every privacy answer is in
[privacy-audit.md](privacy-audit.md).

## App information

| Field | Value |
|---|---|
| Name | Laundry Hub: NFC Wardrobe |
| Subtitle (30) | Know where every garment is |
| Bundle ID | `com.thermitehash.laundryhub` |
| Primary category | Lifestyle |
| Secondary category | Utilities |
| Age rating | 4+ (no objectionable content, no web browsing, no user-generated content shared with others) |
| Devices | iPhone only (phone NFC is the core feature) |
| Content rights | No third-party content |

## URLs

| Field | URL |
|---|---|
| Privacy Policy URL | https://github.com/thermitehash/ha-laundry-hub/blob/main/PRIVACY.md |
| Support URL | https://github.com/thermitehash/ha-laundry-hub/issues |
| Marketing URL (optional) | https://github.com/thermitehash/ha-laundry-hub |

The app's Settings → About links to the same Privacy and Support URLs (`LHPrivacyURL` / `LHSupportURL` in
`Config/App-Info.plist`).

## Promotional text (170)

> Tap a garment to your iPhone and Laundry Hub knows where it is: closet, wash bin, dryer or back. Works with your
> own Home Assistant.

## Description

> Laundry Hub works with your own Home Assistant to track every NFC-tagged garment, from closet to wash bin and back.
>
> Hold a garment's tag to your iPhone to see where it belongs, move it to the wash, or put it away. Laundry Hub's
> tap stations in your home do the same for the whole household, and the app stays in sync with them.
>
> • Know what's clean, what's in the wash and what's missing
> • Wash a bin: the right washer and dryer settings for every garment, and what to take out before drying
> • Follow a load on a timer, a smart-plug power sensor or a linked washer
> • Care suggestions that learn from how you sort
> • Today's outfit with the forecast, wear stats and fit check-ins
> • Purchases from your order emails, with try-on and return reminders
> • Household members see only their own clothes
> • Works offline: changes sync when you're back
>
> Requires the free Laundry Hub integration on your own Home Assistant server (self-hosted). Without one, try the
> demo from the first screen.
>
> Privacy: no accounts, no analytics, no tracking. Your data stays on your iPhone and your own Home Assistant.

Mention Home Assistant only descriptively. Don't use the HA logo or a "Works with Home Assistant" badge without
certification.

## Keywords (100)

`nfc,wardrobe,closet,laundry,clothes,garment,tags,home assistant,washer,dryer,outfit,organizer`

That's 93 characters. App Store keywords don't need spaces after commas; "home assistant" is a phrase on purpose.

## App Privacy (the privacy label)

| Question | Answer |
|---|---|
| Do you or your third-party partners collect data from this app? | **No: Data Not Collected** |
| Tracking | No |

Why this is correct:

- The app sends data only to a server the user runs and controls (their Home Assistant).
- Apple's definition of "collect" means transmitting off the device in a way that lets the developer or partners
  access it. That doesn't happen here.
- There are no SDKs and no crash reporter.

See [privacy-audit.md](privacy-audit.md).

## Export compliance

| Question | Answer |
|---|---|
| Does your app use encryption? | Yes, but only exempt encryption: standard HTTPS/TLS through Apple's URLSession, and the Keychain |
| `ITSAppUsesNonExemptEncryption` | `false` (already in `Config/App-Info.plist`, so builds skip the question) |
| Proprietary or non-standard encryption | None |
| Documentation upload | Not required |

## App Review information

**Sign-in required:** No demo account is needed. Leave username and password empty.

**Notes for the reviewer:**

> Laundry Hub is the companion app for a self-hosted Home Assistant integration (github.com/thermitehash/ha-laundry-hub).
> Each user runs their own Home Assistant server at home; there is no service or account run by the developer, so we
> can't provide a login.
>
> To review every feature without a server, tap **Try the demo** on the first screen. It opens a sample household on
> the device: closet, wash bins, a linked washer, purchases, outfits and settings. Nothing in the demo goes over the
> network. Settings → Leave the demo returns to the first screen.
>
> NFC: Scan reads the UID of NFC tags sewn into garments (it never writes). In the demo, unknown tags open Add.
> Notifications are local, scheduled by the app (for example when a wash load finishes).
>
> Privacy: no accounts, analytics, tracking or third-party SDKs. The app talks only to the user's own Home
> Assistant. Policy: github.com/thermitehash/ha-laundry-hub/blob/main/PRIVACY.md

**Contact:** the developer's name, email and phone. These are entered in App Store Connect only, never in this repo.

## Beta App Review (external TestFlight)

| Field | Value |
|---|---|
| Group | "Public" (external), public link on, open to anyone with the link |
| Tester limit | Optional (e.g. 200) |
| What to Test | See docs/testflight.md "What to Test" |
| Beta App Description | The Description above, first paragraph plus the self-hosted requirement |
| Feedback email | The developer's address (App Store Connect only) |
| Review notes | As above |

## Screenshots

- Required: 6.9" and 6.5" iPhone. The 6.3" (iPhone 17) and 6.1" sizes are scaled from those.
- Use the demo household from `make screenshots` (iPhone 17 Pro Max / 18 Pro).
- Show Home, Closet, a garment, Wash a bin, the load card and Settings → Washer. Never use a real household.
