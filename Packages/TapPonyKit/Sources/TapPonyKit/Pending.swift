import Foundation

/// HTTP 202: the server has the scan but no final answer yet. PROFILE_SCHEMA.md
/// section 17. Mirrors com.tappony.core.Pending; pinned by fixtures/pending_vectors.json.
public enum Pending {

    public static let status = 202
    public static let defaultDelaySeconds = 2

    private static let blanks = CharacterSet(charactersIn: " \t")
    private static let notOnStatus: Set<String> = [
        "content-type", "content-length", "content-encoding",
        "x-tappony-timestamp", "x-tappony-nonce", "x-tappony-signature",
    ]

    private struct Parts {
        var scheme: String
        var authority: String
        var path: String
    }

    /// Where to ask for the final answer: `location` resolved against `base`,
    /// same scheme, host and port only. Nil when there is nowhere to ask.
    public static func statusUrl(base: String, location: String?, allowLocalHttp: Bool) -> String? {
        guard let location else { return nil }
        let loc = string(location.trimmingCharacters(in: blanks).unicodeScalars.prefix { $0 != "#" })
        guard !loc.isEmpty,
              !loc.unicodeScalars.contains(where: { $0.value <= 0x20 || $0.value == 0x7F || $0 == "\\" }),
              let b = parts(base) else { return nil }
        let origin = "\(b.scheme)://\(b.authority)"
        let url: String
        if hasScheme(loc) {
            url = loc
        } else if loc.hasPrefix("//") {
            url = "\(b.scheme):\(loc)"
        } else if loc.hasPrefix("/") {
            url = origin + loc
        } else if loc.hasPrefix("?") {
            url = origin + (b.path.isEmpty ? "/" : b.path) + loc
        } else {
            let directory = b.path.lastIndex(of: "/").map { String(b.path[...$0]) } ?? "/"
            url = origin + directory + loc
        }
        guard let u = parts(url), normalized(u) == normalized(b),
              HostPolicy.check(url, allowLocalHttp: allowLocalHttp).allowed else { return nil }
        return url
    }

    /// Seconds to wait before the next status check.
    public static func delaySeconds(_ retryAfter: String?) -> Int {
        let v = (retryAfter ?? "").trimmingCharacters(in: blanks)
        guard (1...9).contains(v.unicodeScalars.count), v.unicodeScalars.allSatisfy({ (0x30...0x39).contains($0.value) }),
              let n = Int(v) else { return defaultDelaySeconds }
        return max(n, 1)
    }

    /// One status check: a GET with the request's own headers, never its body, body headers or signature.
    public static func statusRequest(_ original: PreparedRequest, url: String, timeoutSeconds: Int) -> PreparedRequest {
        PreparedRequest(method: "GET", url: url,
                        headers: original.headers.filter { !notOnStatus.contains(Encoding.asciiLower($0.0)) },
                        body: nil, timeoutSeconds: timeoutSeconds, followRedirects: original.followRedirects)
    }

    // MARK: Scalar-level parsing, like the Kotlin regexes

    private static func string<S: Sequence>(_ s: S) -> String where S.Element == Unicode.Scalar {
        var out = String.UnicodeScalarView()
        out.append(contentsOf: s)
        return String(out)
    }

    private static func isScheme<S: Sequence>(_ s: S) -> Bool where S.Element == Unicode.Scalar {
        var first = true
        for c in s {
            let letter = (0x41...0x5A).contains(c.value) || (0x61...0x7A).contains(c.value)
            let digit = (0x30...0x39).contains(c.value)
            guard letter || (!first && (digit || c == "+" || c == "." || c == "-")) else { return false }
            first = false
        }
        return !first
    }

    private static func hasScheme(_ s: String) -> Bool {
        let u = s.unicodeScalars
        guard let colon = u.firstIndex(of: ":") else { return false }
        return isScheme(u[..<colon])
    }

    private static func parts(_ url: String) -> Parts? {
        let u = Array(url.unicodeScalars)
        guard let colon = u.firstIndex(of: ":"), isScheme(u[..<colon]),
              u.count > colon + 2, u[colon + 1] == "/", u[colon + 2] == "/" else { return nil }
        let rest = u[(colon + 3)...]
        let authority = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let path = rest[authority.endIndex...].prefix { $0 != "?" && $0 != "#" }
        return Parts(scheme: string(u[..<colon]), authority: string(authority), path: string(path))
    }

    private static func normalized(_ p: Parts) -> [String] {
        let scheme = Encoding.asciiLower(p.scheme)
        var authority = Encoding.asciiLower(p.authority)
        let port = scheme == "https" ? ":443" : scheme == "http" ? ":80" : ""
        if !port.isEmpty && authority.hasSuffix(port) { authority.removeLast(port.count) }
        return [scheme, authority]
    }
}
