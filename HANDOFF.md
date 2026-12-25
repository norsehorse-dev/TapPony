# TapPony handoff: Phase A start (Sep 25, 2026)

Both repos were scaffolded in one session: `~/Apps/TapPony` (iOS) and `~/Apps/TapPonyAndroid`. This file is identical in both.

## What exists

**Shared contract**
- `PROFILE_SCHEMA.md`: profile document, template syntax, modifiers, escaping contexts, host policy, UID canonical order, request assembly, NDEF and variable rules.
- `fixtures/`: 79 template vectors, 60 host-policy vectors and 8 URL-template vectors, 11 UID and 14 chip vectors, 5 signing vectors, 14 variable-builder vectors, 20 request-assembly vectors.
- `tools/fixtures/`: the Python reference implementation and generator. Every vector has a hand-checked expectation, so a reference bug can't silently become the contract.

**Cores**
- Android `:core` (pure Kotlin/JVM): compiled and tested in the cloud session. All 10 conformance tests pass, and they fail when a fixture is deliberately broken.
- iOS `TapPonyKit`: a line-for-line port of `:core`. No Swift toolchain was reachable from the session, so it is source-only. It had two independent read-through reviews against the Kotlin, with fixes applied. `swift test` on the Mac is its first real compile.
- Both cores write profiles byte-for-byte identically. A pinned literal in each test suite checks this.

**Apps (source-only, first compile on the Mac)**
- iOS: XcodeGen project, Core NFC reader with extended reads (GET_VERSION, READ_SIG, READ_CNT, DESFire GetVersion, ISO 15693 system info, FeliCa PMm), NDEF read, and a fake reader for the simulator. Also URLSession sender with the same-host redirect policy, Keychain secrets, profile files, Scan / Profiles / Settings tabs, profile editor with validation and Test send, preset picker, and the **Read NFC Tag** Shortcuts action returning a TagReading entity.
- Android: Gradle project (AGP 8.13.2, Kotlin 2.1.0, compileSdk 36, minSdk 26), reader mode on the Scan screen with a 2 s same-UID dedupe, and a tag reader with the same extended reads. Also OkHttp sender with the same redirect policy, Keystore-wrapped secrets, profile files, and Scan / Profiles / Settings screens with the editor, validation, Test send and presets. Strings are in resources.
- Everything is free, and there is no billing code. Plus features will sit behind one gate when they arrive (planning doc, section 9).

## Build and test

```
cd ~/Apps/TapPony/Packages/TapPonyKit && swift test
cd ~/Apps/TapPony && xcodegen generate && xcodebuild -scheme TapPony -destination 'platform=iOS Simulator,name=iPhone 17' build
cd ~/Apps/TapPonyAndroid && ./gradlew :core:test :app:assembleDebug
```

## Known decisions and open risks

- **iOS ISO 7816 AID list** includes `D2760000850101` because a session polling ISO 14443 without that key is commonly refused with "Missing required entitlement". As a result, DESFire and other Type 4 tags carrying an NDEF app arrive as ISO 7816 tags (tag type `iso7816`), not `mifare_desfire`. The spike should confirm both the entitlement behavior and what a DESFire card reports.
- **iOS read order**: NDEF is read before the MIFARE extended commands. An NTAG answers READ_CNT with a NAK when its counter is off, which drops it to idle and would lose the NDEF read.
- **iOS editor lists** use index-based bindings. Deleting the last header or field while its text field is focused can crash on some iOS versions; test it on device and switch to identifiable rows if it does.
- **Android header values** must be ASCII (OkHttp rule). A non-ASCII device label in a header fails the send with a clear message rather than crashing.
- **Deprecations to expect on the iOS 26 SDK**: `openAppWhenRun` and `.tabItem` may warn. They are warnings only.

## Next: Phase A remainder

1. Done Sep 25, 2026: `swift test`, the iOS simulator build, `:core:test` and `:app:assembleDebug` all pass on the Mac (after two setup fixes: the iOS 18 platform declaration in Package.swift and a local `local.properties` for the SDK path).
2. Hardware spike, one evening, both phones: NTAG213/215/216, Ultralight EV1, a MIFARE Classic 1K fob, DESFire EV1 and EV3 (one in random-ID mode), ICODE SLIX. For each tag, record UID bytes and order on both platforms and append them to `fixtures/uid_vectors.json` under `hardware`.
3. Confirm the Read NFC Tag action returns its value to a running shortcut (the plan's Phase A check).
4. Then Phase B: history (SwiftData / Room), the Test view polish, response message extraction, and error copy for every read state.

## Phase B progress (Sep 25, 2026, Android first while tags are in the mail)

- **Both cores:** response message extraction (`after.messageField`, PROFILE_SCHEMA.md section 11) and history CSV export (section 12), with new fixtures `message_vectors.json` (23 cases) and `history_csv_vectors.json`. Kotlin: 12 of 12 conformance tests green in the cloud. Swift: twins written; run `swift test` to confirm.
- **Android:** Room history (bodies kept only when the profile opts in, secrets masked, secrets echoed by a server masked too), History tab with All / OK / Failed filters, detail view, Export CSV through the share sheet, Clear. Retention in Settings: 7, 30 (default), 90, 365 days, or until the 1,000-scan cap. The server message shows on the Scan result, and the editor has an "After sending" section (Show from the reply, Keep bodies).
- **iOS app:** not yet wired to history or the server message. That comes after the NTAG215 stickers confirm iPhone reads.
- **Known difference:** non-integer JSON numbers in a server message can print differently on each platform (Kotlin `1.5E-5`, Swift `1.5e-05`). The spec allows platform shortest form; integers and simple decimals match.

## Phase C part 1 (Sep 25, 2026, Android)

- **Offline queue:** per-profile "Save and send later when offline" (`after.queueOffline`, spec section 13, in both cores). Only transport failures queue (no connection, DNS, timeout), never bad URLs or build errors. The queue stores variables, not rendered requests, so secrets never reach it. WorkManager flushes it oldest first when a network is back, and also on app start and from "Send now" on the Scan screen. Items older than 24 hours are dropped into history as `network_error`. Room is now at DB version 2, with a real migration, so existing history survives.
- **Batch mode:** a Batch chip on the Scan screen gives a running count and a per-tag result list. "Each tag once per batch" is in Settings, on by default. Sounds and a vibration on every read follow the profile's sound and haptic switches.
- **Entry points:** a `tappony://scan?profile=<id>` link for other apps, launcher long-press shortcuts for up to four profiles, "Add to home screen" in the editor, and a Quick Settings tile that opens TapPony on the Scan tab. Android only reads tags with an app in the foreground, so these save taps rather than scanning in the background.
- **Design calls:** a live scan with a connection is sent immediately even while older scans wait in the queue, so a receiver can get them out of order. Use `{timestamp}` and `{seq}` to reorder.
- **Next in Phase C:** the rules engine (tag-to-profile routing, a new cross-platform spec and fixtures) and response rules with spoken confirmation.

## Phase C part 2 (Sep 25, 2026, Android)

- **Rules engine:** spec section 14, both cores, `rules_vectors.json` (12 routing cases, validation, and a pinned encoding). Rules match on UID (separator- and case-insensitive), tag type, chip, maker, content, NDEF text, or NDEF link, using is, starts with, contains, or a pattern. The first match wins and fans out to every profile it lists. With no match, the scan goes to the Scan-screen profile or nowhere, as chosen. Android keeps rules in `rules.json` and edits them on a Rules screen reached from Profiles, with reordering and "Use last scanned tag".
- **Result text and speech:** spec section 15, `after.successText`, `after.failureText` and `after.speak` in both cores, `result_text_vectors.json`. Android shows the text large on the result card and speaks the result with the phone's own text-to-speech.
- **Kotlin core:** 14 of 14 conformance tests green in the cloud. Swift twins written; `swift test` still to run.
- **Still open for Phase C:** the iOS side of all of Phase B and C (history, reply message, queue, rules, speech, Shortcuts "Scan and Send", Control Center), after the stickers confirm iPhone reads.


## Hardware check and iOS catch-up (Sep 26, 2026)

- **Hardware check passed:** the same NTAG215 sticker reads on both phones with the same UID and chip. The iPhone Read NFC Tag shortcut returns the UID, and `swift test` is green. Phase A is closed. The UID bytes still need to go into `fixtures/uid_vectors.json` under `hardware`.
- **iOS now matches Android for Phases B and C.** Source only, first compile on the Mac:
  - **History:** SQLite in Application Support (`history.sqlite`, the `history` and `queue` tables use the same columns as Android's Room database), a History tab with filters, a detail sheet, CSV export through the share sheet, and Clear. The 1,000-entry cap and the retention setting are applied on every write.
  - **Reply and results:** the reply message and the success/failure text on the result card. Secrets are masked in response bodies, errors, headers and result text. Sound uses the system ACK/NACK tones. The haptic reports the result, because Core NFC already vibrates on the read itself. Speech uses `AVSpeechSynthesizer`.
  - **Offline queue:** same rules as Android. It flushes when the app becomes active, when `NWPathMonitor` sees the network come back while the app is running, after any send that got a response, and on Send now. There is no `BGAppRefreshTask`, because the plan allows no background modes, so a queued scan waits until TapPony is next open.
  - **Batch mode:** `restartPolling()` after each tag. A new session starts when the system ends one at 60 seconds. A tag held in place is reported once. "Each tag once per batch" is in Settings. The count and the last result show on the NFC sheet.
  - **Rules:** `rules.json`, a Rules screen reached from Profiles (reorder with Edit, swipe to delete, "Use last scanned tag"), and routing with fan-out to several profiles.
  - **Entry points:**
    - `tappony://scan?profile=<id>` opens the Scan tab and starts a read. The profile editor has "Copy scan link".
    - Shortcuts has **Scan and Send**, with an optional profile. It returns sent, status, message, result text, UID and queued.
    - A new `TapPonyWidgets` extension holds a Control Center / Action button control and a Home Screen and Lock Screen widget. All of them open `tappony://scan` through `OpenURLIntent`.
- **Review fixes (both platforms where noted):**
  - Secrets echoed back percent-encoded or form-encoded are now masked too (iOS and Android).
  - An ATS refusal isn't queued, and `*.home.arpa` gets an ATS exception to match the host policy.
  - The iOS queue retries with backoff while the app is open (30 seconds, doubling up to 10 minutes). A kick that arrives mid-flush runs another flush afterwards, and a failed database write can no longer drop a queued scan.
  - Speech ducks other audio and plays even when the phone is on silent.
  - Scan and Send ends a running batch and refuses to start while another read is in progress.
  - A batch stops by itself after three sessions in a row with no tag, which is about three minutes idle.
- **Check on device:**
  - The control opens TapPony through the custom scheme. If it doesn't, move `OpenScanIntent` into both targets with `openAppWhenRun`.
  - A tag left on the phone during batch mode is sent only once.
  - `header:Name` messages: iOS merges repeated headers with ", ", while Android takes the first.
- **Deferred:** a per-profile Control Center control. Its profile picker runs in the extension and would need an App Group to share the profile list. For now, the control uses the active profile, the same as the Android tile.
- **First build on the Mac:** `xcodegen generate` now creates two targets. Automatic signing registers `com.tappony.app.widgets` on first build. After installing, add the control from Control Center's edit mode.

## Phase D: own tags (Sep 26, 2026, both platforms)

- **Spec:**
  - Section 16 is new: the tags registry (`tags.json`) and launch links.
  - Section 14 adds the `tag_label` rule field, and a tag's own default profile now sits between a matching rule and the active profile (it also beats "send nothing").
  - Section 10 defines a launch that arrives without a tag read: empty UID variables and tag type `launch_link`.
  - New fixtures: `tags_vectors.json` (registry codec, lookup, token encoding, token validation), 6 new routing cases, and the `launch_without_tag` variables case.
  - Kotlin core: 15 of 15 green in the cloud. The Swift twin has matching tests (`testTags`) and still needs `swift test`.
- **Tags tab on both platforms:**
  - Write a launch link, a link, text, or "Mirror UID" (the tag's own UID as a Text record).
  - Optional permanent lock, behind a second confirmation.
  - "Your tags" lets you name a tag, add notes, and pick its own profile.
  - Writing a launch link registers the tag with a new 22-character token.
  - Android writes in reader mode, and formats blank tags when it has to. It checks that the tag can be locked before writing. iOS writes through a Core NFC tag session.
- **Routing:** every scan looks the tag up in the registry by token, then by UID (never a random UID). That gives `{tag_label}` and the tag's own profile.
- **Launch links:** `https://tappony.app/t/?k=<token>`.
  - Android: `NDEF_DISCOVERED`, plus App Links with autoVerify.
  - iOS: background tag reading through the Associated Domains entitlement `applinks:tappony.app` and `NSUserActivity.ndefMessagePayload`, plus universal links.
  - A registered token sends to the tag's route. An unknown token opens the Scan tab and sends nothing.
- **Site files:** `site/.well-known/` in the iOS repo holds the AASA file and an `assetlinks.json` template. The Android signing fingerprint is still a placeholder. Background launch needs tappony.app live with both files.
- **Check on device:**
  - Write each record type to an NTAG215 and read it back with another NFC app.
  - A launch link written on the iPhone opens TapPony from the Lock Screen notification and sends.
  - The same on Android with the app closed, and it doesn't send twice when the app comes up.
  - Locking works only on a spare sticker; it is permanent.
- **Still open for Phase D:** the tappony.app site itself on the Pony family shell (index, privacy, support, receiver docs).

## Phase E part 1: gate audit and locales (Sep 30, 2026, both platforms)

- **Entitlement gate:** `Entitlements` (`App/Model/Entitlements.swift`, `app/.../Entitlements.kt`). `plus` is always true in 1.0, so nothing changes for users. Every Plus feature from planning section 8 that exists in code checks it:
  - more than 3 profiles (the New profile button)
  - rules, including the Rules entry on the Profiles tab and routing itself
  - batch mode (Scan toggle, Settings section, `setBatch`)
  - offline queue (the editor toggle and the engine)
  - response rules: reply field, custom result text, spoken result (editor and engine)
  - more than 25 named tags, plus tag notes and a tag's own profile
  - The engine-level checks are the real gate; the UI checks only hide controls.
- **Not built, so not gated:** encrypted all-profile export with QR handoff, and named custom UID formats. Both are on the Plus list in section 8. Drop them from the listing or build them before the unlock ships.
- **Settings:** a new "Everything is free" line above About.
- **String freeze:** Android `values-de`, `-es`, `-fr`, `-pt-rBR`, `-ru`, `-b+zh+Hans`, plus `xml/locales_config.xml` for the per-app language picker. iOS `Localizable.xcstrings`, `InfoPlist.xcstrings`, `AppShortcuts.xcstrings` and `Widgets/Localizable.xcstrings`, with the same six languages. Brand-name preset titles are marked not translatable.
- **Review:** these are machine drafts. The security wording needs a native reader for ru, zh-Hans and pt-BR: the local network and plain HTTP warnings, the secrets text, locking, random-ID tags and the free note.
- **iOS catalog keys** were written by hand from the source. After `xcodegen`, the first build syncs the catalogs. Any key that shows as new and untranslated in Xcode is one that was missed, so send those back for a second pass.
- **Translation sweep:** every user-visible string now comes from resources on both platforms. Newly localized: the auth and body type choices, server error codes (bad URL, redirect limits, deleted profile, and on Android the common connection failures), latency units, the Test button while testing, Export, and preset profile names, which now take the localized preset title.
- **Settings, Oct 5:** Support (help and receiver docs, feedback email with app and OS version only, privacy policy, plus Rate on iOS), More from NorseHorse (every Pony app linking to its product site, plus the family page at pony.norsehor.se), and About with Version, Source code and Licenses. Replaces the old link to norsehor.se, which has no public site.
- **Language picker, Oct 5:** Settings opens with a Language row for the seven shipped languages, same approach as PGPony. iOS sets AppleLanguages and re-points Bundle.main, with a live switch through the root locale and .id(); CFBundleLocalizations lists all seven. Android moved to AppCompatActivity and AppCompatDelegate.setApplicationLocales, with AppLocalesMetadataHolderService so the choice sticks on Android 8 to 12.
- **Language sweep, Oct 5:** all Settings strings checked in six languages on both platforms. Speech now uses TapPony's language rather than the phone's. On Android 8 to 12, text built outside an activity (spoken results, launcher shortcut labels, the Quick Settings tile subtitle, a new blank profile's name) goes through LanguageManager.localized so it follows the in-app choice, and shortcuts resync when the language changes. iOS History timestamps use the app language with the phone's region.
- **App Store submission setup, Oct 5:** fastlane per the iOS screenshots playbook. TapPonySnapshots scheme and UITests/SnapshotTests capture five screens (Scan, Profile, Rules, Tags, History) on iPhone 17 Pro Max in all seven languages from Debug-only DemoSeed data (-seedDemo, also resets the in-app language so each run follows -AppleLanguages). Metadata for seven locales in fastlane/metadata, all URLs on tappony.app, no third-party trademarks. Review notes (gitignored, contact files copied from VaultPony) explain the app, a no-tag no-server test path through tappony.app/echo/, and the Pony brand. Lanes: screenshots, release (submit:true to submit), metadata, nuke_screenshots, fix_screenshots, whats_new, urls.
- **fastlane Ruby, Oct 5:** fastlane 2.x doesn't resolve on Homebrew's Ruby 4, so run fastlane under ruby@3.4: `export PATH="/opt/homebrew/opt/ruby@3.4/bin:$PATH"` in the shell first. The Gemfile pins fastlane >= 2.228 so bundler can't fall back to 1.x.

## +0.1.0: custom timeout and pending responses (Dec 23, 2026, both platforms)

Android 1.3.0 (versionCode 130) and iOS 1.1.0. Both requests came from a tester. Decisions are in `PLANNING_UPDATE_0_1_0.md`, the behavior in `PROFILE_SCHEMA.md` section 17.

- **Timeout:** a Timeout (seconds) field in the editor's Request section, 1 to 600, default 15. It is the total for one send on both platforms. iOS now sets `timeoutIntervalForResource` too, and Android gives each redirect hop only what is left.
- **202:** shown, spoken and logged as pending, with a Pending filter in History, a `pending` outcome in the CSV and an optional `after.pendingText`. This changes what existing users with a 202 server see: it used to be a green success with `successText`.
- **Waiting for the answer:** when the 202 has a `Location` on the same scheme, host and port, `ScanEngine` asks it with GET until the status is something other than 202 or the timeout runs out. `Pending` in both cores holds the URL, delay and header rules. The scan is never sent twice.
- **Stop waiting** on the Scan tab after 3 seconds. A scan stopped before any response is logged as a network error and never goes into the offline queue.
- **iOS Shortcuts:** Scan and Send caps at 25 seconds and returns a new Pending property.
- **Strings:** 11 new keys on Android and 12 on iOS, in all seven languages. Machine drafts, so they need the same native read as the rest.
- **Checked:** both builds, their tests and the device checks passed on Dec 23. Before that, Kotlin core 16 of 16. The Android `ScanEngine` and `Sender` were run against a local test server through a stand-in for OkHttp (final answer, refusal, no or foreign `Location`, dropped check, timeout, stop).
- **Device checks:**
  - Timeout 60 against a server that sleeps 45 s succeeds with the phone left alone, past its normal screen timeout. Sleeping 75 s fails at about 60 s.
  - A 202 with no `Location` shows pending at once.
  - A 202 with `Location` ends with the final answer, and the server logs one POST.
  - Stop waiting, before and after the 202.
  - iOS: the same server through Scan and Send in Shortcuts returns within 25 seconds.

## iPhone Duo support (Dec 25, 2026, iOS 1.1.0)

- **Layout:** built with the iOS 27.1 SDK, the app fills both displays, and the system moves the tab bar and toolbar to the side. The app stays portrait only. The inner display ignores that and always resizes. The normal layout runs full width there, as in RelayPony.
- **Bars:** toolbar buttons that were text or a bare image (Export CSV, Clear, New profile, Close) now carry a title and a symbol. The system leaves a text-only item out of the side bar. Save and Cancel stay text.
- **Pickers:** the tag record type and the body type are menus instead of segments, because the translated names were too long.
- **Screenshots:** `tools/duo-screenshots.sh outer` and `inner`, taken from RelayPony's script, with `-demoScreen` in DemoSeed. They are plain captures like the existing iPhone set.
- **Not covered:** nothing moves out of the way of the fold when the phone is half open, and NFC on a real Duo is untested. A developer reported on Apple's forums that ISO 7816 reads on iPhone Duo fail with error 102 while on Wi-Fi (thread 856466). In TapPony that could affect Type 4 tags such as DESFire, not NTAG stickers.
