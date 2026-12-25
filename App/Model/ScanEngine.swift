import Foundation
import Security
import TapPonyKit
import UIKit

/// What the Scan tab shows after a tag.
struct ScanOutcome: Equatable, Identifiable {
    let id = UUID()
    var scanTimeMs: Int64
    var profileId: String
    var profileName: String
    var uid: String
    var chip: String
    var tagType: String
    var randomUid: Bool
    var request: PreparedRequest?
    var result: SendResult?
    var buildError: String?
    /// The piece of the reply picked by the profile's messageField, if any.
    var message: String? = nil
    /// Got no response and went into the offline queue instead of history.
    var queued: Bool = false
    /// The profile's success, pending or failure text, rendered (PROFILE_SCHEMA.md section 15).
    var resultText: String? = nil

    var outcome: String { HistoryCsv.outcome(buildError: buildError, status: result?.status) }

    /// The server has the scan but gave no final answer (status 202).
    var pending: Bool { outcome == HistoryCsv.pending }

    /// Built and sent, but no HTTP response came back (a transport failure, not a bad URL or header).
    var isNoResponse: Bool {
        buildError == nil && result != nil && result?.status == nil && result?.transportFailure == true
    }

    /// History entry; bodies only when the profile keeps them, and never secrets (the request is already masked).
    func historyEntry(keepBodies: Bool) -> HistoryEntry {
        HistoryEntry(
            timeMs: scanTimeMs,
            profileId: profileId,
            profileName: profileName,
            uid: uid,
            chip: chip,
            tagType: tagType,
            outcome: outcome,
            status: result?.status,
            latencyMs: result?.latencyMs,
            error: buildError ?? result?.error ?? "",
            message: message,
            request: request.map { "\($0.method) \($0.url)" } ?? "",
            requestBody: keepBodies ? request?.body.map { String($0.prefix(HistoryStore.keptBodyChars)) } : nil,
            responseBody: keepBodies ? result?.responseBody.map { String($0.prefix(HistoryStore.keptBodyChars)) } : nil
        )
    }

    static func == (a: ScanOutcome, b: ScanOutcome) -> Bool { a.id == b.id }
}

/// The scan pipeline, same shape as Android's ScanEngine: reading -> variables
/// -> request (TapPonyKit) -> send (URLSession). The network call never runs
/// inside the NFC read; the read finishes first.
@MainActor
final class ScanEngine: ObservableObject {
    let settings: AppSettings
    private let sender = Sender()

    /// One send the user can give up on.
    private final class Wait {
        var task: Task<SendResult, Never>?
        var slow = false
    }

    private var waits: [Wait] = []
    private static let slowNs: UInt64 = 3_000_000_000

    /// Some send has taken a few seconds, so the Scan tab offers to stop it.
    @Published private(set) var waiting = false

    /// Gives up on every answer still outstanding. A scan the server already accepted ends as pending.
    func stopWaiting() {
        for w in waits { w.task?.cancel() }
    }

    private func publish() {
        waiting = waits.contains { $0.slow }
        // iOS suspends the app soon after Auto-Lock, which would cut a long wait short.
        UIApplication.shared.isIdleTimerDisabled = !waits.isEmpty
    }

    init(settings: AppSettings) { self.settings = settings }

    static func nonce() -> String {
        var b = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        return Encoding.hexLower(b)
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    func context(_ p: Profile, scanTimeMs: Int64, test: Bool = false, tagLabel: String = "") -> SendContext {
        SendContext(
            scanTimeMs: scanTimeMs,
            sendTimeMs: Self.nowMs(),
            timeZone: TimeZone.current.identifier,
            profileName: p.name,
            profileId: p.id,
            deviceLabel: settings.deviceLabel,
            platform: "ios",
            nonce: Self.nonce(),
            seq: test ? 0 : settings.nextSeq(p.id),
            tagLabel: tagLabel
        )
    }

    /// A real scan: send, then either queue it (no response, profile opted in)
    /// or record it in history. `maxSeconds` caps the profile's timeout where
    /// iOS won't allow a longer one.
    func run(_ p: Profile, reading: TagReading, scanTimeMs: Int64, history: HistoryStore?, queue: OfflineQueue?,
             tagLabel: String = "", maxSeconds: Int? = nil) async -> ScanOutcome {
        let ctx = context(p, scanTimeMs: scanTimeMs, tagLabel: tagLabel)
        let vars = Variables.build(reading, ctx)
        var outcome = await send(p, vars, scanTimeMs: ctx.scanTimeMs, sendTimeMs: ctx.sendTimeMs, wait: true, maxSeconds: maxSeconds)
        if let queue, p.after.queueOffline, Entitlements.offlineQueue, outcome.isNoResponse,
           queue.enqueue(p, scanTimeMs: scanTimeMs, variables: vars, error: outcome.result?.error ?? "") {
            outcome.queued = true
            outcome.resultText = nil
            return outcome
        }
        history?.record(outcome.historyEntry(keepBodies: p.after.keepBodies))
        if outcome.result?.status != nil { queue?.kick() }
        return outcome
    }

    /// Sends a queued scan again (PROFILE_SCHEMA.md section 13): the stored
    /// variables with {sent_at} set to now, rebuilt against the current profile
    /// and secrets, signed with the real send time. It never waits for a pending
    /// answer, so one slow server can't hold up the scans behind it.
    func resend(_ p: Profile, storedVariables: [String: String], scanTimeMs: Int64) async -> ScanOutcome {
        let now = Self.nowMs()
        var vars = storedVariables
        vars["sent_at"] = Variables.isoUtc(now)
        return await send(p, vars, scanTimeMs: scanTimeMs, sendTimeMs: now, wait: false)
    }

    /// The editor's Test send: clearly fake sample values, never a real tag.
    func test(_ p: Profile) async -> ScanOutcome {
        let ctx = context(p, scanTimeMs: Self.nowMs(), test: true)
        return await send(p, Variables.sample(ctx), scanTimeMs: ctx.scanTimeMs, sendTimeMs: ctx.sendTimeMs, wait: true)
    }

    /// Sends `req` in a task the user can stop, and keeps the phone awake meanwhile.
    private func exchange(_ req: PreparedRequest, allowLocalHttp: Bool) async -> SendResult {
        let w = Wait()
        let task = Task { await self.talk(req, allowLocalHttp: allowLocalHttp) }
        w.task = task
        waits.append(w)
        publish()
        let slow = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.slowNs)
            guard !Task.isCancelled else { return }
            w.slow = true
            self?.publish()
        }
        let result = await task.value
        slow.cancel()
        waits.removeAll { $0 === w }
        publish()
        return result
    }

    /// The send itself and, after a 202, the status checks until there is a
    /// final answer. PROFILE_SCHEMA.md section 17.
    private func talk(_ req: PreparedRequest, allowLocalHttp: Bool) async -> SendResult {
        let started = Date()
        let deadline = started.addingTimeInterval(TimeInterval(req.timeoutSeconds))
        var current = await sender.send(req, allowLocalHttp: allowLocalHttp)
        if current.status == nil && Task.isCancelled {
            // Stopped by the user, so it must not go into the offline queue and out again later.
            current.error = "stopped"
            current.transportFailure = false
            return current
        }
        guard current.pending,
              var url = Pending.statusUrl(base: req.url, location: current.header("Location"), allowLocalHttp: allowLocalHttp) else {
            return current
        }
        while current.pending && !Task.isCancelled {
            let pause = Pending.delaySeconds(current.header("Retry-After"))
            guard Date().addingTimeInterval(TimeInterval(pause)) < deadline else { break }
            try? await Task.sleep(nanoseconds: UInt64(pause) * 1_000_000_000)
            if Task.isCancelled { break }
            let left = Int(deadline.timeIntervalSinceNow.rounded(.up))
            guard left > 0 else { break }
            let next = await sender.send(Pending.statusRequest(req, url: url, timeoutSeconds: left), allowLocalHttp: allowLocalHttp)
            // No response to a status check: the scan itself is safe with the server, so just ask again.
            guard next.status != nil else { continue }
            current = next
            if next.pending, let moved = Pending.statusUrl(base: url, location: next.header("Location"), allowLocalHttp: allowLocalHttp) {
                url = moved
            }
        }
        current.latencyMs = Int(Date().timeIntervalSince(started) * 1000)
        return current
    }

    private func send(_ p: Profile, _ vars: [String: String], scanTimeMs: Int64, sendTimeMs: Int64,
                      wait: Bool, maxSeconds: Int? = nil) async -> ScanOutcome {
        let secrets = SecretStore.all()
        var o = ScanOutcome(scanTimeMs: scanTimeMs, profileId: p.id, profileName: p.name,
                            uid: vars["uid"] ?? "", chip: vars["chip"] ?? "", tagType: vars["tag_type"] ?? "",
                            randomUid: vars["random_uid"] == "true", request: nil, result: nil, buildError: nil)
        var req: PreparedRequest
        do {
            req = try RequestBuilder.build(p, variables: vars, secrets: secrets, sendUnix: sendTimeMs / 1000)
        } catch let e as RequestError {
            o.buildError = e.code
            o.resultText = Entitlements.responseRules
                ? ResultText.render(p.after.failureText, status: nil, message: nil, uid: o.uid, profile: p.name) : nil
            return o
        } catch {
            o.buildError = "\(error)"
            o.resultText = Entitlements.responseRules
                ? ResultText.render(p.after.failureText, status: nil, message: nil, uid: o.uid, profile: p.name) : nil
            return o
        }
        if let maxSeconds { req.timeoutSeconds = min(req.timeoutSeconds, maxSeconds) }
        let raw: SendResult
        if wait {
            raw = await exchange(req, allowLocalHttp: p.request.allowLocalHttp)
        } else {
            raw = await sender.send(req, allowLocalHttp: p.request.allowLocalHttp)
        }
        // A server that echoes a secret back must not get it onto the screen or into kept history.
        let values = secrets.values.filter { !$0.isEmpty }.sorted { $0.utf16.count > $1.utf16.count }
        // Literal, then percent- and form-encoded, so a URL or form echo is caught too.
        func mask(_ text: String) -> String {
            var out = text
            for v in values { out = out.replacingOccurrences(of: v, with: RequestBuilder.mask, options: .literal) }
            for v in values { out = out.replacingOccurrences(of: Encoding.percent(v), with: RequestBuilder.mask, options: .literal) }
            for v in values { out = out.replacingOccurrences(of: Encoding.form(v), with: RequestBuilder.mask, options: .literal) }
            return out
        }
        var result = raw
        result.responseBody = raw.responseBody.map(mask)
        result.error = raw.error.map(mask)
        let headers = raw.responseHeaders.map { ($0.name, mask($0.value)) }
        let message = Entitlements.responseRules
            ? ResponseMessage.extract(field: p.after.messageField, headers: headers, body: result.responseBody) : nil
        var template: String?
        if Entitlements.responseRules {
            template = result.pending ? p.after.pendingText : result.ok ? p.after.successText : p.after.failureText
        }
        o.request = RequestBuilder.masked(req, secrets: secrets)
        o.result = result
        o.message = message
        o.resultText = ResultText.render(template, status: result.status, message: message, uid: o.uid, profile: p.name).map(mask)
        return o
    }
}
