//
//  ESignLoader.swift
//  LiveContainerSwiftUI
//
//  Networking layer for ESign style sources.
//
//  Unlock protocol (matches the aggregated ESign source and the reference client):
//    1. GET <source>                     -> catalog, entries locked / without URLs
//    2. GET <source>?udid=<UDID>         -> restored unlock: full catalog if this
//                                           device already redeemed a code
//    3. POST <unlockURL> udid=&code=     -> redeem a code, then repeat step 2
//
//  The unlock code is never appended to the catalog URL: those sources reject it
//  with "解锁码已使用" even when the code is valid.
//

import Foundation

struct ESignRequestOption: Sendable {
    var unlockCode: String?
    /// UDID typed by the user. Empty by default - nothing is pre-filled.
    var deviceIdentifier: String = ""
    var timeout: TimeInterval = 40
    var maximumPayloadSize: Int = 64 * 1024 * 1024
    /// Overall budget for the unlock dance (probe + restore + redeem + re-read).
    /// The reference tracks this with a dedicated unlock timeout task.
    var unlockTimeout: TimeInterval = 45
    /// Reference `SourceURLPolicy.NetworkTransitionPolicy`. Defaults to allowing
    /// local addresses because a self hosted ESign server on the LAN is a normal
    /// setup for this app; the strict mode is opt-in.
    var transitionPolicy: ESignNetworkTransitionPolicy = .explicitLocalNetwork
}

/// Mirrors `SourceURLPolicy.NetworkTransitionPolicy`.
enum ESignNetworkTransitionPolicy: String, Sendable {
    case publicInternetOnly
    case explicitLocalNetwork
}

struct ESignLoadResult: Sendable {
    let source: ESignSource
    let data: Data
    /// True when the catalog only became available through the device UDID.
    let unlocked: Bool
}

/// Per-host rate limit gate. Mirrors the reference `SourceRetryAfterGate`
/// (`[host: Entry{status, deadline}]`): once a host answers 429/503 we refuse to
/// hammer it again until `Retry-After` (or a short backoff) has elapsed.
actor ESignRetryGate {
    static let shared = ESignRetryGate()

    private var entries: [String: (status: Int, deadline: Date)] = [:]

    func activeDeadline(for host: String) -> Date? {
        guard let entry = entries[host] else { return nil }
        if entry.deadline <= Date() {
            entries[host] = nil
            return nil
        }
        return entry.deadline
    }

    func record(host: String, status: Int, retryAfter: String?) {
        let fallback: TimeInterval = status == 429 ? 30 : 15
        let deadline = Self.parseRetryAfter(retryAfter) ?? Date().addingTimeInterval(fallback)
        entries[host] = (status, deadline)
    }

    func clear(host: String) {
        entries[host] = nil
    }

    /// `Retry-After` is either a number of seconds or an HTTP date.
    static func parseRetryAfter(_ value: String?) -> Date? {
        guard let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let seconds = Double(raw) { return Date().addingTimeInterval(seconds) }
        for format in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEEE, dd-MMM-yy HH:mm:ss zzz"] {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "GMT")
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }
}

/// Collapses concurrent loads of the same source + credentials into a single
/// request (reference: `waitForInflightFetch(sourceURL:unlockCode:deviceID:
/// requestFingerprint:)`). Refreshing a source twice, or probing it from two
/// surfaces at once, must not fetch 20k entries twice.
actor ESignInflight {
    static let shared = ESignInflight()

    private var tasks: [String: Task<ESignLoadResult, Error>] = [:]

    func load(key: String,
              operation: @escaping @Sendable () async throws -> ESignLoadResult) async throws -> ESignLoadResult {
        if let existing = tasks[key] {
            return try await existing.value
        }
        let task = Task { try await operation() }
        tasks[key] = task
        defer { tasks[key] = nil }
        return try await task.value
    }
}

/// One wall clock budget shared by every request of a single load, so a slow source
/// cannot stretch the three passes (probe / restore / redeem) into minutes even
/// though each individual request is still inside its own timeout.
/// Reference: `SourceRequestDeadline`.
struct ESignRequestDeadline: Sendable {
    let startedAt: Date
    let budget: TimeInterval

    init(budget: TimeInterval) {
        self.startedAt = Date()
        self.budget = budget
    }

    var remaining: TimeInterval { max(0, budget - Date().timeIntervalSince(startedAt)) }
    var isExpired: Bool { remaining <= 0 }

    func check(host: String) throws {
        if isExpired {
            throw ESignSourceError.timeout(host)
        }
    }
}

enum ESignLoader {

    static let userAgent = "LiveContainer-ESignSource/2.0 (iPhone; iOS)"
    // MARK: - Public

    static func load(url: URL, option: ESignRequestOption) async throws -> ESignLoadResult {
        let key = requestFingerprint(url: url, option: option)
        return try await ESignInflight.shared.load(key: key) {
            try await withUnlockTimeout(option.unlockTimeout) {
                try await loadCore(url: url, option: option)
            }
        }
    }

    /// Identity of one logical fetch: endpoint + device UDID + unlock code.
    static func requestFingerprint(url: URL, option: ESignRequestOption) -> String {
        let udid = option.deviceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let code = option.unlockCode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "\(url.absoluteString)|\(udid)|\(code)"
    }

    /// Runs `operation` with a hard wall clock budget. The reference keeps a
    /// dedicated `__unlockTimeoutTask` so a hanging source can never leave the
    /// unlock sheet spinning forever.
    private static func withUnlockTimeout<T: Sendable>(
        _ seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let work = Task { try await operation() }
        let timeout = Task {
            try? await Task.sleep(nanoseconds: UInt64(max(1, seconds) * 1_000_000_000))
            work.cancel()
        }
        defer { timeout.cancel() }
        do {
            return try await work.value
        } catch is CancellationError {
            throw ESignSourceError.unlockTimeout
        } catch {
            if Task.isCancelled { throw ESignSourceError.unlockTimeout }
            throw error
        }
    }

    private static func loadCore(url: URL, option: ESignRequestOption) async throws -> ESignLoadResult {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw ESignSourceError.unsupportedAddress(url.host ?? url.absoluteString)
        }
        guard let host = url.host, !host.isEmpty else {
            throw ESignSourceError.invalidAddress(url.absoluteString)
        }
        if isFakeIPHost(host) {
            throw ESignSourceError.fakeIP(host)
        }
        if option.transitionPolicy == .publicInternetOnly, isPrivateOrReservedHost(host) {
            throw ESignSourceError.noSafePublicAddress(host)
        }

        let udid = option.deviceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        // Overall budget for the whole dance, checked before each pass.
        let deadline = ESignRequestDeadline(budget: option.unlockTimeout)

        // 1st pass: plain catalog.
        try deadline.check(host: host)
        let plainData = try await fetch(url: url, option: option)
        let plainSource = try await parseOffMain(plainData, url)
        // A web catalog / external installer source never exposes apps: leave it
        // to the UI instead of walking into the unlock flow. Before giving up, give a
        // JS rendered catalog one chance through a real web view (reference
        // `SourceWebViewRetryFetcher`).
        if plainSource.format.isBrowsable == false {
            if plainSource.format == .webCatalog,
               let html = try? await ESignWebViewFetcher.shared.fetchHTML(from: url),
               let reparsed = try? await parseOffMain(Data(html.utf8), url),
               !reparsed.apps.isEmpty {
                return ESignLoadResult(source: reparsed, data: Data(html.utf8), unlocked: false)
            }
            return ESignLoadResult(source: plainSource, data: plainData, unlocked: false)
        }
        if isUnlocked(plainSource) {
            return ESignLoadResult(source: plainSource, data: plainData, unlocked: false)
        }

        // 2nd pass: restore the unlock with the device UDID only.
        if !udid.isEmpty {
            try deadline.check(host: host)
            do {
                let restored = try await loadWithUDID(url: url, udid: udid, option: option)
                if isUnlocked(restored.source) {
                    return restored
                }
            } catch let error as ESignSourceError where error.isTransportFailure {
                // Surfacing "cannot reach the host" beats silently pretending the
                // device was simply not unlocked yet.
                throw error
            }
        }

        // 3rd pass: redeem the unlock code, then re-read the catalog.
        guard let code = option.unlockCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
            throw ESignSourceError.unlockRequired
        }
        guard !udid.isEmpty else {
            throw ESignSourceError.unlockDeviceUDIDRequired
        }
        let unlockEndpoint = plainSource.unlockURL ?? url
        try deadline.check(host: host)
        let message = try await redeemCode(endpoint: unlockEndpoint, udid: udid, code: code, option: option)
        do {
            let redeemed = try await loadWithUDID(url: url, udid: udid, option: option)
            guard isUnlocked(redeemed.source) else {
                throw ESignSourceError.unlockNoDownloads
            }
            return redeemed
        } catch {
            // The redemption endpoint answered, but the catalog still has no URLs.
            if let mapped = mapUnlockMessage(message) { throw mapped }
            throw ESignSourceError.unlockNoDownloads
        }
    }

    /// Re-reads the catalog with `?udid=` (restore unlock / after redeeming).
    static func loadWithUDID(url: URL, udid: String, option: ESignRequestOption) async throws -> ESignLoadResult {
        guard let withUDID = urlWithUDID(url, udid: udid) else {
            throw ESignSourceError.unsupportedAddress(url.absoluteString)
        }
        let data = try await fetch(url: withUDID, option: option)
        let source = try await parseOffMain(data, url)
        return ESignLoadResult(source: source, data: data, unlocked: isUnlocked(source))
    }

    /// Parsing tens of thousands of entries must not run on the main actor.
    private static func parseOffMain(_ data: Data, _ url: URL) async throws -> ESignSource {
        try await Task.detached(priority: .userInitiated) {
            try ESignParser.parse(data: data, sourceURL: url)
        }.value
    }

    static func isUnlocked(_ source: ESignSource) -> Bool {
        source.hasDownloadableApps
    }

    /// Re-validates a stored UDID without redeeming anything.
    static func restore(url: URL, option: ESignRequestOption) async throws -> ESignLoadResult {
        let udid = option.deviceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty else { throw ESignSourceError.unlockDeviceUDIDRequired }
        return try await withUnlockTimeout(option.unlockTimeout) {
            let result = try await loadWithUDID(url: url, udid: udid, option: option)
            guard isUnlocked(result.source) else { throw ESignSourceError.restoreUnlockFailed }
            return result
        }
    }

    // MARK: - URL helpers

    static func urlWithUDID(_ url: URL, udid: String) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var items = components.queryItems ?? []
        items.removeAll { $0.name.lowercased() == "udid" }
        items.append(URLQueryItem(name: "udid", value: udid))
        components.queryItems = items
        return components.url
    }

    // MARK: - Unlock redemption

    /// POSTs the code to the unlock endpoint. Returns the server message (may be
    /// empty). The caller verifies success by re-reading the catalog.
    static func redeemCode(endpoint: URL, udid: String, code: String, option: ESignRequestOption) async throws -> String {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = option.timeout
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        let body = "udid=\(urlEncode(udid))&code=\(urlEncode(code))&unlock_code=\(urlEncode(code))"
        request.httpBody = Data(body.utf8)

        let host = endpoint.host ?? endpoint.absoluteString
        let data: Data
        do {
            let (payload, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse {
                switch http.statusCode {
                case 200...299:
                    break
                case 401, 403:
                    // The unlock endpoint itself rejected the code.
                    throw ESignSourceError.invalidCode
                case 500...599:
                    throw ESignSourceError.serverApplication(host)
                default:
                    // 408 / 409 / 425 / 429 ... are transport level. Parsing their
                    // body as an unlock message is what made a rate limited request
                    // look like "your code is used up".
                    throw ESignSourceError.httpStatus(host, http.statusCode)
                }
            }
            data = payload
        } catch let error as ESignSourceError {
            throw error
        } catch {
            throw ESignSourceError.networkFailed(host)
        }

        if let object = ESignParser.decodeObject(from: data) as? [String: Any] {
            if let message = ESignParser.firstString(object, ["msg", "message", "error", "info"]) {
                return message
            }
        }
        return String(data: data.prefix(512), encoding: .utf8) ?? ""
    }

    /// Four state classification of the unlock endpoint answer, matching the
    /// reference `QNQUnlockMessageKind { used, invalid, success, unknown }`.
    enum ESignUnlockMessageKind: Equatable, Sendable {
        case used
        case invalid
        case success
        case unknown
    }

    static func unlockMessageKind(_ message: String) -> ESignUnlockMessageKind {
        let lowered = message.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowered.isEmpty { return .unknown }
        if lowered.contains("已使用") || lowered.contains("used") || lowered.contains("已用过") {
            return .used
        }
        if lowered.contains("无效") || lowered.contains("错误") || lowered.contains("invalid")
            || lowered.contains("过期") || lowered.contains("expired") || lowered.contains("不存在") {
            return .invalid
        }
        if lowered.contains("udid") || lowered.contains("设备") {
            // The code exists but is not bound to this device.
            return .invalid
        }
        if lowered.contains("成功") || lowered.contains("success") || lowered.contains("已解锁")
            || lowered == "ok" || lowered.contains("\"code\":0") {
            return .success
        }
        return .unknown
    }

    /// Maps an unlock endpoint message onto a user facing error.
    static func mapUnlockMessage(_ message: String) -> ESignSourceError? {
        switch unlockMessageKind(message) {
        case .used: return .codeAlreadyUsed
        case .invalid:
            let lowered = message.lowercased()
            if lowered.contains("udid") || lowered.contains("设备") {
                return .restoreUnlockFailed
            }
            return .invalidCode
        case .success, .unknown: return nil
        }
    }

    // MARK: - Fetching

    static func fetch(url: URL, option: ESignRequestOption) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = option.timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = option.timeout
        config.timeoutIntervalForResource = option.timeout * 2
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }

        let host = url.host ?? url.absoluteString
        if let deadline = await ESignRetryGate.shared.activeDeadline(for: host) {
            // Still inside the Retry-After window: report the rate limit instead of
            // firing another request the server already asked us to hold.
            _ = deadline
            throw ESignSourceError.httpStatus(host, 429)
        }
        do {
            // Stream instead of buffering the whole body: the reference aborts a
            // catalog as soon as it exceeds its bounded decode policy, and a 64 MB
            // ceiling that is only checked after the fact does not bound anything.
            let (bytes, response) = try await session.bytes(for: request)
            if let http = response as? HTTPURLResponse {
                switch http.statusCode {
                case 200...299:
                    await ESignRetryGate.shared.clear(host: host)
                case 429, 503:
                    await ESignRetryGate.shared.record(host: host, status: http.statusCode,
                                                       retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
                    throw ESignSourceError.httpStatus(host, http.statusCode)
                case 401, 403: throw ESignSourceError.httpStatus(host, http.statusCode)
                case 404: throw ESignSourceError.httpStatus(host, 404)
                case 500...599: throw ESignSourceError.serverApplication(host)
                default: throw ESignSourceError.httpStatus(host, http.statusCode)
                }
                if http.expectedContentLength > 0,
                   http.expectedContentLength > Int64(option.maximumPayloadSize) {
                    throw ESignSourceError.payloadTooLarge(host)
                }
            }

            var data = Data()
            data.reserveCapacity(1 << 20)
            var chunk = [UInt8]()
            chunk.reserveCapacity(64 * 1024)
            for try await byte in bytes {
                chunk.append(byte)
                if chunk.count >= 64 * 1024 {
                    data.append(contentsOf: chunk)
                    chunk.removeAll(keepingCapacity: true)
                    if data.count > option.maximumPayloadSize {
                        throw ESignSourceError.payloadTooLarge(host)
                    }
                }
            }
            data.append(contentsOf: chunk)
            if data.count > option.maximumPayloadSize {
                throw ESignSourceError.payloadTooLarge(host)
            }
            if data.isEmpty {
                throw ESignSourceError.parseFailed
            }
            return data
        } catch let error as ESignSourceError {
            throw error
        } catch let error as NSError {
            switch error.code {
            case NSURLErrorTimedOut: throw ESignSourceError.timeout(host)
            case NSURLErrorAppTransportSecurityRequiresSecureConnection: throw ESignSourceError.atsBlocked(host)
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
                 NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorSecureConnectionFailed:
                throw ESignSourceError.networkFailed(host)
            case NSURLErrorBadURL, NSURLErrorUnsupportedURL: throw ESignSourceError.unsupportedAddress(host)
            default: throw ESignSourceError.networkFailed(host)
            }
        }
    }

    static func urlEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }

    // MARK: - Manifest

    /// Resolves an `itms-services` manifest (`.plist`) into the real IPA URL.
    static func resolveManifest(_ url: URL, timeout: TimeInterval = 30) async -> URL? {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/xml, text/xml, */*", forHTTPHeaderField: "Accept")
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  let dict = plist as? [String: Any],
                  let items = dict["items"] as? [[String: Any]],
                  let firstItem = items.first,
                  let assets = firstItem["assets"] as? [[String: Any]] else {
                return nil
            }
            for asset in assets {
                if let kind = asset["kind"] as? String, kind == "software-package",
                   let raw = asset["url"] as? String,
                   let resolved = URL(string: raw) {
                    return resolved
                }
            }
        } catch {
            return nil
        }
        return nil
    }

    // MARK: - Helpers

    /// Fake-IP pools used by Clash / Surge / Quantumult: `198.18.0.0/15` and the
    /// `198.51.100.0/24` TEST-NET-2 block. Value based, so every /15 address is
    /// covered instead of just the two the old string check knew about.
    static func isFakeIPHost(_ host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 >= 0 && $0 <= 255 }) else { return false }
        if parts[0] == 198 && (parts[1] == 18 || parts[1] == 19) { return true }
        if parts[0] == 198 && parts[1] == 51 && parts[2] == 100 { return true }
        return false
    }

    /// Loopback / link local / CGNAT / private ranges. Used by the strict
    /// `publicInternetOnly` transition policy.
    static func isPrivateOrReservedHost(_ host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ $0 >= 0 && $0 <= 255 }) else {
            let lowered = host.lowercased()
            return lowered == "::1" || lowered.hasPrefix("fc") || lowered.hasPrefix("fd")
                || lowered.hasPrefix("fe80")
        }
        switch parts[0] {
        case 0, 10, 127: return true
        case 100: return (64...127).contains(parts[1])
        case 169: return parts[1] == 254
        case 172: return (16...31).contains(parts[1])
        case 192: return parts[1] == 168
        case 224...255: return true
        default: return false
        }
    }
}
