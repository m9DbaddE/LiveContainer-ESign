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
}

struct ESignLoadResult: Sendable {
    let source: ESignSource
    let data: Data
    /// True when the catalog only became available through the device UDID.
    let unlocked: Bool
}

enum ESignLoader {

    static let userAgent = "LiveContainer-ESignSource/2.0 (iPhone; iOS)"

    // MARK: - Public

    static func load(url: URL, option: ESignRequestOption) async throws -> ESignLoadResult {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw ESignSourceError.unsupportedAddress(url.host ?? url.absoluteString)
        }
        guard let host = url.host, !host.isEmpty else {
            throw ESignSourceError.invalidAddress(url.absoluteString)
        }
        if isFakeIPHost(host) {
            throw ESignSourceError.fakeIP(host)
        }

        let udid = option.deviceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1st pass: plain catalog.
        let plainData = try await fetch(url: url, option: option)
        let plainSource = try await parseOffMain(plainData, url)
        if isUnlocked(plainSource) {
            return ESignLoadResult(source: plainSource, data: plainData, unlocked: false)
        }

        // 2nd pass: restore the unlock with the device UDID only.
        if !udid.isEmpty {
            if let restored = try? await loadWithUDID(url: url, udid: udid, option: option),
               isUnlocked(restored.source) {
                return restored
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
        source.apps.contains { ($0.downloadURL?.absoluteString.isEmpty == false) && !$0.isLocked }
    }

    /// Re-validates a stored UDID without redeeming anything.
    static func restore(url: URL, option: ESignRequestOption) async throws -> ESignLoadResult {
        let udid = option.deviceIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !udid.isEmpty else { throw ESignSourceError.unlockDeviceUDIDRequired }
        let result = try await loadWithUDID(url: url, udid: udid, option: option)
        guard isUnlocked(result.source) else { throw ESignSourceError.restoreUnlockFailed }
        return result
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
            if let http = response as? HTTPURLResponse, http.statusCode == 403 || http.statusCode == 401 {
                throw ESignSourceError.invalidCode
            }
            if let http = response as? HTTPURLResponse, http.statusCode >= 500 {
                throw ESignSourceError.serverApplication(host)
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

    /// Maps an unlock endpoint message onto a user facing error.
    static func mapUnlockMessage(_ message: String) -> ESignSourceError? {
        let lowered = message.lowercased()
        if lowered.isEmpty { return nil }
        if lowered.contains("已使用") || lowered.contains("used") || lowered.contains("已用过") {
            return .codeAlreadyUsed
        }
        if lowered.contains("无效") || lowered.contains("错误") || lowered.contains("invalid")
            || lowered.contains("过期") || lowered.contains("expired") || lowered.contains("不存在") {
            return .invalidCode
        }
        if lowered.contains("udid") || lowered.contains("设备") {
            return .restoreUnlockFailed
        }
        return nil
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
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse {
                switch http.statusCode {
                case 200...299: break
                case 401, 403: throw ESignSourceError.locked
                case 404: throw ESignSourceError.httpStatus(host, 404)
                case 500...599: throw ESignSourceError.serverApplication(host)
                default: throw ESignSourceError.httpStatus(host, http.statusCode)
                }
            }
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

    static func isFakeIPHost(_ host: String) -> Bool {
        let parts = host.split(separator: ".")
        guard parts.count == 4 else { return false }
        guard let first = Int(parts[0]), let second = Int(parts[1]) else { return false }
        return first == 198 && (second == 18 || second == 19)
    }
}
