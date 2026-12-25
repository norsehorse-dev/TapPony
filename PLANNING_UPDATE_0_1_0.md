# TapPony update planning: +0.1.0 (Android 1.3.0, iOS 1.1.0)

Dec 14, 2026. Built and tested Dec 23, 2026. This file is identical in `~/Apps/TapPony` and `~/Apps/TapPonyAndroid`.

**Decided Dec 23, 2026.** Where the sections below say something else, this list wins.

- D1: 1 to 600 seconds.
- D2: the Scan and Send Shortcuts action caps a send at 25 seconds. The Android widget and tile only open the Scan tab, so they need no cap.
- D3: field wording is in both string files.
- D4: pending state plus status checks through `Location` (Option A and Option B together).
- D5: `pendingText` is behind the response rules gate. The pending state itself is always on.
- D6: a status URL is taken from the `Location` header only, never from the body.
- D7: not in this build. iOS 1.1.0 does not get copy buttons, duplicate profile or History search.
- One RC carries both requests.
- There is no separate `maxWaitSeconds` and no `after.pending` object. `request.timeoutSeconds` is the total for the send and the wait. A 200 with a pending body counts as final, since only the status decides.
- Stop waiting is offered once a send has run for 3 seconds, before or after the 202. Elapsed time is not shown.
- A scan resent from the offline queue does not wait. It is logged as pending.
- The screen stays on while a send is out, since iOS suspends the app after Auto-Lock.
- The behavior is specified in `PROFILE_SCHEMA.md` section 17 and pinned by `fixtures/pending_vectors.json`.

**Added Dec 25, 2026:** iPhone Duo support goes into iOS 1.1.0. Portrait only on the outer display and the normal layout at full width on the inner one, as in RelayPony 5.0.0. No separate wide layout.

Two requests from a tester (received Dec 13, 2026) drive this update:

1. Let the user choose the request timeout themselves, any duration.
2. When the server answers HTTP 202 with a JSON body of `{"status":"pending"}`, the app should understand that the real answer is not ready yet and wait for it.

## 1. Where the code stands today

| | Android | iOS |
|---|---|---|
| Released version | 1.2.0 (versionCode 120, tag v1.2.0) | 1.0.0 |
| Has 1.1.0 and 1.2.0 features (widget, copy buttons, duplicate profile, History search) | yes | not ported |

**Timeout.** `request.timeoutSeconds` already exists in the profile schema (`PROFILE_SCHEMA.md` section 1): 1 to 120, default 15. Both cores read and write it (`Profile.kt` line 113, `Profile.swift` line 154) and both senders use it. Neither profile editor has a control for it. `ProfileEditorScreen.kt` and `ProfileEditorView.swift` show method, URL, local HTTP and follow redirects, then go straight to headers. Today the only way to change the timeout is to import a profile JSON that carries a different value. So request 1 is mostly a missing editor field plus a decision on the upper limit.

**The two platforms do not time out the same way.**
- Android `Sender.kt` sets `callTimeout`, `connectTimeout` and `readTimeout` all to the profile value. `callTimeout` is a hard limit on the whole call, redirects included.
- iOS `Sender.swift` sets `URLRequest.timeoutInterval` and `timeoutIntervalForRequest`. Both are idle timers that restart whenever data arrives. `timeoutIntervalForResource` is left at the system default (7 days). A server that trickles bytes can therefore hold an iOS send open far past the profile value, while Android cuts it off.

**Status handling.** `SendResult.ok` is `status in 200..299` on both platforms. A 202 is a plain success: green "HTTP 202" on the Scan screen (`ScanScreen.kt` line 179), `after.successText` is used (`ScanEngine.kt` line 176), the scan is spoken as sent, and History records it as a success. There is no pending state anywhere, and nothing reads the body to decide the outcome except `after.messageField`, which only picks text to display.

## 2. Request 1: user-set timeout

### Proposed
- Add a **Timeout (seconds)** number field to the Request section of both editors, under Follow redirects. Numeric keyboard, shows the current value, empty falls back to 15.
- Raise the allowed range from 1..120 to **1..600** (10 minutes). Validation message when out of range, same style as the existing editor validation.
- iOS: also set `timeoutIntervalForResource` to the profile value so the number means "total time for this send" on both platforms.
- Test send in the editor uses the same value.
- No schema number bump. An older build that opens a profile with 300 clamps it to 120 on read, which is safe.

### Why not unlimited
"Any duration" taken literally would mean no upper limit. Reasons to keep one:
- A scan that waits on a request blocks the next scan result for that tag, and on iOS the **Scan and Send** Shortcuts action runs under the system's own time limit for app intents, which is much shorter than 10 minutes. A long timeout cannot be honored there.
- Android sends from the widget and the Quick Settings tile need a check that a long wait survives when the app is not in the foreground.
- Offline queue drain sends entries in scan order, so one slow entry holds everything behind it.

### Decisions needed
- D1. Upper limit: 600 s (recommended), 300 s, or keep 120 s and only add the field.
- D2. Whether the Shortcuts action and widget/tile sends cap the value lower than the profile says (recommended: cap at 25 s on the iOS intent path and say so in the field's footnote).
- D3. Wording of the field and its footnote in seven locales.

### Work
- Cores: change the clamp in `Profile.kt` and `Profile.swift`, update `PROFILE_SCHEMA.md` section 1, add clamp vectors (0, 1, 120, 121, 600, 601, missing, non-number) to the fixtures and regenerate from `tools/fixtures`. `request_vectors.json` already carries `timeoutSeconds`, so the request-assembly vectors need one case above 120.
- Android: editor field, validation string, `Sender.kt` unchanged.
- iOS: editor field, validation, `timeoutIntervalForResource` in `Sender.swift`.
- Strings: en, de, es, fr, zh-Hans, pt-BR, ru.

## 3. Request 2: HTTP 202 with `{"status":"pending"}`

The request can mean two different things, and they are very different in size. The tester has not said which one his server needs.

### Option A: show pending as its own state (small)
- A 202 response is shown as **Accepted, pending** in a neutral color, not as a green success.
- New optional `after.pendingText`, shown and spoken in place of `after.successText` when the result is pending.
- History gets a third outcome (sent, pending, failed) with its own filter chip.
- Pending is decided by status 202 alone. The body is not inspected, so a server that sends 202 with any body behaves the same.
- The offline queue treats pending like success: the server has the request, so it is not re-sent.

### Option B: wait for the final answer by polling (larger)
After a 202, the app keeps checking until the server gives a final answer, then shows that.
- **Where to poll.** Only the URL in the response's `Location` header, fetched with GET. Same scheme and same host as the original request, re-checked by the host policy on every poll, exactly like redirects. The original request is never sent again, because re-sending a POST would fire the user's webhook twice.
- **When to poll.** Honor `Retry-After` when present, otherwise every 2 seconds. Stop at a total wait limit set per profile (`after.pending.maxWaitSeconds`, default 30, limit tied to D1).
- **When it is final.** Any status other than 202. Optionally also when a named JSON field stops matching a pending value (`after.pending.field` = `status`, `after.pending.value` = `pending`), for servers that answer 200 with a pending body.
- **If there is no `Location` header.** Fall back to Option A's display. The app has nowhere to ask.
- **If the wait limit passes.** Show pending with "no final answer yet", record it as pending in History.
- Scan screen shows a waiting indicator with elapsed time and a Stop button.
- The same foreground and intent limits from section 2 apply, more strongly: polling for minutes will not work from the iOS Shortcuts action or a widget tap.

### Recommended
Ship Option A in this update together with the timeout field. Build Option B only after the tester answers the questions below, since B's design depends on what his server actually sends. If the answers point to B, it becomes rc2 of this update or its own +0.1.0.

### Questions for the tester before B is designed
- Q1. After the 202, how is the client supposed to get the final answer: a status URL (in a `Location` header or in the JSON body), the same URL asked again, or something else?
- Q2. Does the server send `Retry-After`?
- Q3. How long does the final answer normally take? This also sets the real need behind request 1.
- Q4. What does the final answer look like (status code and body) for success and for failure?
- Q5. Would it be enough for the app to show "accepted, pending" and stop there?

### Decisions needed
- D4. Option A only, A now and B later (recommended), or hold everything until the tester answers.
- D5. Whether pending handling sits behind the `responseRules` entitlement like `messageField`, `successText` and `failureText` do (recommended: `pendingText` behind the same gate, the pending state itself always on). Everything is free today either way.
- D6. For B: accept a status URL from the JSON body as well as from `Location`. Recommended no, header only, so a response body can never steer the app to a new host or path outside the redirect rules.

### Work for Option A
- Cores: `after.pendingText` in `Profile.kt` / `Profile.swift`, written and read like `successText`; schema section 1 updated; a profile round-trip fixture.
- `SendResult`: add `pending` (`status == 202`). Audit every use of `.ok` (`ScanViewModel.kt` lines 284 and 291, `ScanScreen.kt` lines 179 and 203, `ScanEngine.kt` line 176, and on iOS `ScanEngine.swift`, `Feedback.swift`, `ScanView.swift`, `HistoryView.swift`, `TagsView.swift` and `ScanAndSendIntent.swift`) and decide for each whether pending counts as ok.
- History: third outcome on both platforms. Check the stored format in `History.kt` and `History.swift` for whether old rows need a migration or can be read as-is.
- Speech: a third spoken line for pending.
- Android widget and iOS widget, if they show the last result.
- Strings in seven locales.

## 4. Scope and versions

- Android 1.3.0 (versionCode 130), iOS 1.1.0.
- D7. Does iOS 1.1.0 also catch up with Android's 1.1.0 and 1.2.0 features (copy buttons, duplicate profile, History search; the home screen widget needs its own look at what iOS already has in `Widgets/`)? Recommended: yes for copy buttons, duplicate profile and History search, since all three are small and the editor and History screens are being touched anyway.
- Not in this update: Option B polling (unless D4 says otherwise), any change to the schema number, any paid unlock.

## 5. Order of work

One RC at a time. The next RC is not started until the one before it is built and device-checked.

- **rc1: timeout.** Cores and fixtures, editor field on both platforms, iOS total-time fix, strings. Device check: a profile with a 60 s timeout against a server that sleeps 45 s succeeds on both phones; the same server sleeping 75 s fails as a timeout on both at about 60 s; a profile imported with 900 is clamped to the limit; the Shortcuts action behaves as decided in D2.
- **rc2: pending state (Option A).** Cores, `SendResult`, Scan screen, History, speech, strings. Device check: a server returning 202 shows pending on both phones, speaks the pending line, lands in History as pending, and is not re-sent by the offline queue.
- **rc3: iOS catch-up** (only if D7 is yes).
- **Release.** Android: commit, tag v1.3.0, reproducible-build gate, immutable GitHub release, Play bundle and per-locale notes. iOS: App Store submission, What's New in seven locales.

## 6. Tests to add

- Core: clamp vectors for the new range; `pendingText` round trip; byte-for-byte profile write parity between Kotlin and Swift still pinned.
- Android unit: `SendResult.pending`; ScanEngine picks `pendingText` on 202; queue does not re-send a pending result.
- iOS unit: the same three.
- Manual: the device checks listed under each RC.

## 7. Risks

- Changing what 202 means is a behavior change for existing users whose servers answer 202 and who see green today. The release notes need to say so plainly.
- Long timeouts on iOS outside the foreground. Needs a real device check before the field's footnote is written.
- Strings: seven locales, and missed strings have been a recurring problem. Plan the language pass as its own multi-agent step with a string-by-string check against `values/strings.xml` and the iOS string catalog.
