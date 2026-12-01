//
//  ESignLoader.swift
//  LiveContainerSwiftUI
//
//  Networking layer for ESign style sources: bounded fetch, error mapping,
//  unlock parameter injection and unlock state detection.
//

import Foundation

struct ESignRequestOption: Sendable {
    var unlockCode: String?
    var deviceIdentifier: String
    var timeout: TimeInterval = 20
    var maximumPayloadSize: Int = 24 * 1024 * 1024
}

struct ESignLoadResult: Sendable {
    let source: ESignSource
    let data: Data
    /// True when the response required (and accepted) unlock credentials.
    let unlocked: Bool
}

enum ESignLoader {

    static let userAgent = "LiveContainer-ESignSource/1.0 (iPhone; iOS)"

    // MARK: - Public

    /// QNQ style sources are frequently published as a bare host; the catalog is
    /// then served from `/api.php?act=applist`. Try the given address first and
    /// fall back to that endpoint for host-only addresses.
    static func candidateURLs(for url: URL) -> [URL] {
        var list = [url]
        let path = url.path
        if path.isEmpty || path == "/" {
            if var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
                components.path = "/api.php"
                components.queryItems = [URLQueryItem(name: "act", value: "applist")]
                if let apiURL = components.url, apiURL != url {
                    list.append(apiURL)
                }
            }
        }
        return list
    }

    static func load(url: URL, option: ESignRequestOption) async throws -> ESignLoadResult {
        var lastError: ESignSourceError = .parseFailed
        let candidates = candidateURLs(for: url)
        for (index, candidate) in candidates.enumerated() {
            do {
                return try await loadSingle(url: candidate, option: option)
            } catch let error as ESignSourceError {
                lastError = error
                // Only fall back on "nothing usable here" style failures.
                let isLast = index == candidates.count - 1
                switch error {
                case .unlockRequired, .parseFailed, .unsupportedAddress(_),
                     .httpStatus(_, _), .serverApplication(_):
                    if isLast { throw error }
                    continue
                default:
                    throw error
                }
            } catch {
                lastError = .unexpected
                if index == candidates.count - 1 { throw lastError }
            }
        }
        throw lastError
    }

    private static func loadSingle(url: URL, option: ESignRequestOption) async throws -> ESignLoadResult {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw ESignSourceError.unsupportedAddress(url.host ?? url.absoluteString)
        }
        guard let host = url.host, !host.isEmpty else {
            throw ESignSourceError.invalidAddress(url.absoluteString)
        }
        if isFakeIPHost(host) {
            throw ESignSourceError.fakeIP(host)
        }

        var requestOption = option
        requestOption.deviceIdentifier = ESignDeviceIdentity.shared.identifier

        // 1st pass: plain request.
        let first = try await fetch(url: url, option: requestOption, withCredentials: false)
        let firstSource = try ESignParser.parse(data: first, sourceURL: url)

        let requiresUnlock = ESignParser.needsUnlock(apps: firstSource.apps)
        guard requiresUnlock else {
            return ESignLoadResult(source: firstSource, data: first, unlocked: false)
        }

        // Not unlocked yet and no code available: report the unlock requirement.
        guard let code = requestOption.unlockCode?.trimmingCharacters(in: .whitespacesAndNewlines), !code.isEmpty else {
            if firstSource.apps.isEmpty && ESignParser.payloadIndicatesLock(data: first) {
                throw ESignSourceError.unlockRequired
            }
            return ESignLoadResult(source: firstSource, data: first, unlocked: false)
        }

        // 2nd pass: credentialed request.
        let second = try await fetch(url: url, option: requestOption, withCredentials: true)
        var secondSource = try ESignParser.parse(data: second, sourceURL: url)
        if secondSource.apps.isEmpty {
            // Some sources answer the unlock probe with a status document.
            throw mapUnlockFailure(data: second)
        }
        let downloadable = secondSource.apps.contains { $0.downloadURL != nil }
        guard downloadable else {
            throw ESignSourceError.unlockNoDownloads
        }
        // Unlocked payloads are no longer considered locked per-entry.
        secondSource = ESignSource(
            url: secondSource.url,
            name: secondSource.name,
            identifier: secondSource.identifier,
            subtitle: secondSource.subtitle,
            description: secondSource.description,
            iconURL: secondSource.iconURL,
            headerURL: secondSource.headerURL,
            tintColorHex: secondSource.tintColorHex,
            websiteURL: secondSource.websiteURL,
            announcement: secondSource.announcement,
            apps: secondSource.apps.map { app in
                var copy = app
                copy.isLocked = false
                return copy
            }
        )
        return ESignLoadResult(source: secondSource, data: second, unlocked: true)
    }

    /// Resolves an `itms-services` manifest (`.plist`) into the real IPA URL.
    /// ESign sources frequently expose `plist_url` instead of a direct download.
    static func resolveManifest(_ url: URL, timeout: TimeInterval = 20) async -> URL? {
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

    /// Performs a plain fetch without parsing, used for unlock verification.
    static func probe(url: URL, option: ESignRequestOption) async throws -> ESignLoadResult {
        try await load(url: url, option: option)
    }

    // MARK: - Fetching

    static func fetch(url: URL, option: ESignRequestOption, withCredentials: Bool) async throws -> Data {
        var requestURL = url
        if withCredentials, let code = option.unlockCode, !code.isEmpty {
            requestURL = urlWithCredentials(url: url, code: code, deviceIdentifier: option.deviceIdentifier) ?? url
        }

        var request = URLRequest(url: requestURL)
        request.httpMethod = "GET"
        request.timeoutInterval = option.timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")
        if withCredentials, let code = option.unlockCode, !code.isEmpty {
            request.setValue(code, forHTTPHeaderField: "X-Unlock-Code")
            request.setValue(option.deviceIdentifier, forHTTPHeaderField: "X-Device-UDID")
            request.setValue(option.deviceIdentifier, forHTTPHeaderField: "X-UDID")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let body = "udid=\(urlEncode(option.deviceIdentifier))&code=\(urlEncode(code))&unlock_code=\(urlEncode(code))"
            request.httpBody = Data(body.utf8)
            request.httpMethod = "POST"
        }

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
                case 200...299:
                    break
                case 401, 403:
                    throw ESignSourceError.locked
                case 404:
                    throw ESignSourceError.httpStatus(host, 404)
                case 500...599:
                    throw ESignSourceError.serverApplication(host)
                default:
                    throw ESignSourceError.httpStatus(host, http.statusCode)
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
            case NSURLErrorTimedOut:
                throw ESignSourceError.timeout(host)
            case NSURLErrorAppTransportSecurityRequiresSecureConnection:
                throw ESignSourceError.atsBlocked(host)
            case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
                 NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorSecureConnectionFailed:
                throw ESignSourceError.networkFailed(host)
            case NSURLErrorBadURL, NSURLErrorUnsupportedURL:
                throw ESignSourceError.unsupportedAddress(host)
            default:
                throw ESignSourceError.networkFailed(host)
            }
        }
    }

    static func urlWithCredentials(url: URL, code: String, deviceIdentifier: String) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var items = components.queryItems ?? []
        let existing = Set(items.map { $0.name.lowercased() })
        func append(_ name: String, _ value: String) {
            if !existing.contains(name.lowercased()) {
                items.append(URLQueryItem(name: name, value: value))
            }
        }
        append("udid", deviceIdentifier)
        append("code", code)
        append("unlock_code", code)
        append("kami", code)
        components.queryItems = items
        return components.url
    }

    static func urlEncode(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
    }

    // MARK: - Unlock failure mapping

    static func mapUnlockFailure(data: Data) -> ESignSourceError {
        if let object = ESignParser.decodeObject(from: data) as? [String: Any] {
            let message = (ESignParser.firstString(object, ["message", "msg", "error", "errmsg", "info"]) ?? "").lowercased()
            if let code = ESignParser.firstValue(object, ["code", "status", "errno", "ret"]) as? NSNumber {
                switch code.intValue {
                case 401, 403, 1001, 1002:
                    return .invalidCode
                case 409:
                    return .codeAlreadyUsed
                default:
                    break
                }
            }
            if message.contains("used") || message.contains("已使用") || message.contains("已用过") {
                return .codeAlreadyUsed
            }
            if message.contains("invalid") || message.contains("error") || message.contains("无效")
                || message.contains("失败") || message.contains("expired") || message.contains("过期") {
                return .invalidCode
            }
            if let success = ESignParser.firstBool(object, ["success", "ok", "result"]), !success {
                return .invalidCode
            }
        }
        return .invalidCode
    }

    // MARK: - Helpers

    static func isFakeIPHost(_ host: String) -> Bool {
        // 198.18.0.0/15 is the range most VPN clients use for Fake-IP.
        let parts = host.split(separator: ".")
        guard parts.count == 4 else { return false }
        guard let first = Int(parts[0]), let second = Int(parts[1]) else { return false }
        return first == 198 && (second == 18 || second == 19)
    }
}
