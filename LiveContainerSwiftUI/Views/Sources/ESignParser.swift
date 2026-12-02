//
//  ESignParser.swift
//  LiveContainerSwiftUI
//
//  Tolerant catalog parser for ESign style sources.
//
//  ESign / 轻松签 / 全能签 sources come in a wide range of shapes:
//  * plain JSON documents, plist documents or arrays of apps
//  * nested containers (`apps`, `applist`, `data`, `list`, `items`, ...)
//  * base64 / hex AES encrypted QNQ payloads
//  * dozens of aliases for every logical field
//
//  The alias tables below intentionally mirror the reference implementation so
//  that a source that works in SideKite works here as well.
//

import Foundation

enum ESignParser {

    // MARK: - Field alias tables

    enum Keys {
        static let name = ["name", "title", "sourceName", "source_name", "repoName", "sname", "appName_title"]
        static let sourceName = ["name", "title", "sourceName", "source_name", "repoName", "sname"]
        static let identifier = ["identifier", "id", "sourceId", "source_id", "bundleId", "bundle"]
        static let subtitle = ["subtitle", "sub", "caption", "shortDescription", "short_description"]
        static let description = ["description", "desc", "intro", "detail", "detailText", "sourceDescription", "notice"]
        static let icon = ["iconURL", "iconUrl", "icon", "sourceicon", "sourceIcon", "logo", "logo_url", "logoUrl", "image", "imageURL", "avatar"]
        static let header = ["headerURL", "headerUrl", "header", "banner", "bannerURL", "bannerUrl", "cover"]
        static let tint = ["tintColor", "color", "tint", "themeColor"]
        static let website = ["website", "web", "home", "homepage", "homePage", "site", "link"]
        static let announcement = ["announcement", "announcementContent", "message", "msg", "notice", "bulletin",
                                   "gonggao", "gg"]
        static let announcementTitle = ["announcementTitle", "newsTitle", "noticeTitle", "title"]

        static let apps = ["apps", "applist", "appList", "applications", "applicationsList", "data", "list", "items",
                           "result", "results", "content", "applistdata", "appListData", "softlist", "softList",
                           "软件", "应用"]

        // app level
        static let appName = ["appName", "app_name", "displayName", "display_name", "name", "title", "appname", "softName", "label"]
        static let bundleId = ["bundleId", "bundleID", "bundleid", "bundle_id", "bundle", "bundleIdentifier", "bid",
                               "appid", "appId", "appBundleId", "package"]
        static let version = ["versionString", "version_name", "versionName", "appVersion", "version", "ver", "appversion"]
        static let build = ["buildVersion", "buildVersionString", "buildNumber", "build_number", "build", "buildversion"]
        static let download = ["downloadURL", "downloadUrl", "download_url", "ipa_url", "ipaUrl", "ipaURL", "plist_url",
                               "plistUrl", "file_url", "fileUrl", "downurl", "downUrl", "down_url", "down",
                               "url", "ipa", "link", "download", "plist", "file", "installUrl", "install_url",
                               "latestDownloadURL"]
        static let size = ["fileSize", "filesize", "size_bytes", "file_size", "appSize", "appsize", "size", "length", "fileSizeBytes"]
        static let appIcon = ["iconURL", "iconUrl", "icon_url", "icon", "artworkURL", "artworkUrl", "logo", "logo_url",
                              "appicon", "appicon_url", "image", "imageURL", "img", "pic"]
        static let screenshots = ["screenshotURLs", "screenshots", "screenshotURL", "screenshot", "preview", "previewImages",
                                  "images", "imgs", "imgList", "screenShots", "sliderImages"]
        static let developer = ["developerName", "developer", "author", "publisher", "dev", "team", "corp", "company"]
        static let appSubtitle = ["subtitle", "sub", "short", "caption", "desc_short"]
        static let appDescription = ["localizedDescription", "description", "versionDescription", "desc", "detail",
                                     "intro", "appDescription", "descriptionText", "longDescription", "detailText",
                                     "content", "summary"]
        static let date = ["versionDate", "version_date", "updateTime", "updateDate", "update_time", "upTime", "fullDate",
                           "date", "updated", "releaseDate", "time"]
        static let minOS = ["minOSVersion", "minOsVersion", "minOS", "minimumOSVersion", "minimumOsVersion",
                            "minimum_os_version", "minos", "min_os", "os"]
        static let permissions = ["appPermissions", "permissions", "perms", "permission"]
        static let category = ["category", "cat", "sourceCategoryRaw", "typename", "typeName", "type", "class",
                               "categoryName", "kind", "classify", "classification"]
        static let isLocked = ["isLocked", "locked", "lock", "is_lock", "needCode", "codeRequired", "needAuth"]
        static let isPaid = ["isPaid", "paid", "is_paid", "isPay", "needPay", "pay", "price", "isCharge", "charge"]
        static let isLanZouCloud = ["isLanZouCloud", "lanzou", "isLanzou"]
        static let payURL = ["payURL", "payUrl", "payurl", "pay_url", "paymentURL", "paymentUrl", "payment_url",
                             "buyURL", "buyUrl", "buyurl", "buy_url", "purchaseURL", "purchaseUrl", "purchase_url",
                             "shopURL", "shopUrl", "shop_url", "rechargeURL", "recharge_url",
                             "codeURL", "codeUrl", "codeurl", "code_url", "getCodeURL", "getCodeUrl", "get_code_url",
                             "kamiURL", "kamiUrl", "kami_url", "cardURL", "cardUrl", "card_url"]
        static let unlockURL = ["unlockURL", "unlockUrl", "unlockurl", "unlock_url", "verifyURL", "verifyUrl",
                                "verify_url", "activeURL", "active_url", "authURL", "auth_url"]
        static let codeURL = ["codeURL", "codeUrl", "codeurl", "code_url", "getCodeURL", "getCodeUrl", "get_code_url",
                              "kamiURL", "kamiUrl", "kami_url", "cardURL", "cardUrl", "card_url",
                              "unlockURL", "unlockUrl", "unlock_url", "verifyURL", "verifyUrl", "verify_url"]
        static let versions = ["versions", "versionList", "version_list", "history"]
    }

    // MARK: - Entry point

    static func parse(data: Data, sourceURL: URL) throws -> ESignSource {
        // HTML bodies must be classified before the encrypted-blob path: a web
        // catalog would otherwise be treated as a QNQ cipher text and fail.
        if let format = webFormat(in: data) {
            return webSource(format: format, sourceURL: sourceURL, data: data)
        }
        if let object = decodeObject(from: data) {
            // The document parses as JSON but declares itself encrypted: only a
            // successfully decoded payload may be used, otherwise report the
            // dedicated `encryptedPayloadUnsupported` error.
            if ESignQNQCrypto.isQNQPayloadMarker(object) {
                if let decrypted = ESignQNQCrypto.decodeEncryptedData(data) {
                    var source = try buildSource(from: decrypted, sourceURL: sourceURL)
                    source.format = .qnq
                    return source
                }
                print("[ESign] encrypted payload did not match known QNQ decoders for \(sourceURL.absoluteString)")
                throw ESignSourceError.encryptedPayload(sourceURL.host ?? sourceURL.absoluteString)
            }
            return try buildSource(from: object, sourceURL: sourceURL)
        }
        // Maybe the whole body is an encrypted QNQ blob.
        switch ESignQNQCrypto.decodeDetailed(data) {
        case .success(let object):
            var source = try buildSource(from: object, sourceURL: sourceURL)
            source.format = .qnq
            return source
        case .failure(let error):
            if case .keyError = error {
                print("[ESign] encrypted payload did not match known QNQ decoders for \(sourceURL.absoluteString) "
                      + "(\(ESignQNQCrypto.decoders.count) decoders tried)")
            }
        }
        // Diagnosis breadcrumb for a source that advertises itself as QNQ flavoured.
        if ESignQNQCrypto.looksLikeQNQURL(sourceURL) {
            print("[ESign] QNQ source \(sourceURL.absoluteString) did not decode as a catalog")
        }
        throw ESignSourceError.parseFailed
    }

    /// Recognises a payload that is not a JSON/plist catalog but a web page.
    /// The reference probes `ios.daotengguai.cn/index/index/detail/id/...` style
    /// detail pages and treats `external.source.action.` links as installer
    /// hand-offs; both end up as a non browsable source with a badge.
    static func webFormat(in data: Data) -> ESignSourceFormat? {
        guard let text = String(data: data.prefix(4096), encoding: .utf8) else { return nil }
        let head = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let looksHTML = head.hasPrefix("<!doctype html") || head.hasPrefix("<html")
            || head.contains("<head") || head.contains("<body")
        guard looksHTML else { return nil }
        if head.contains("external.source.action.") || text.contains("external.source.action.") {
            return .externalInstaller
        }
        return .webCatalog
    }

    /// A source document that carries a page instead of a catalog. It has no apps
    /// and no unlock endpoint; the UI only shows the badge and a hint.
    static func webSource(format: ESignSourceFormat, sourceURL: URL, data: Data) -> ESignSource {
        let text = String(data: data, encoding: .utf8) ?? ""
        let title = firstHTMLTitle(text) ?? sourceURL.host ?? "lc.sources.web_catalog_source".loc
        return ESignSource(
            url: sourceURL,
            name: title,
            identifier: nil,
            subtitle: sourceURL.absoluteString,
            description: nil,
            iconURL: nil,
            headerURL: nil,
            tintColorHex: nil,
            websiteURL: sourceURL,
            unlockURL: nil,
            payURL: nil,
            announcement: nil,
            format: format,
            apps: []
        )
    }

    /// Best effort extraction of `<title>` for the source card header.
    static func firstHTMLTitle(_ html: String) -> String? {
        guard let open = html.range(of: "<title", options: .caseInsensitive),
              let close = html.range(of: "</title>", options: .caseInsensitive, range: open.upperBound..<html.endIndex)
        else { return nil }
        var inner = String(html[open.upperBound..<close.lowerBound])
        if let gt = inner.firstIndex(of: ">") {
            inner = String(inner[inner.index(after: gt)...])
        }
        let trimmed = inner.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func decodeObject(from data: Data) -> Any? {
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return object
        }
        if let object = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            return object
        }
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // JSON wrapped in a JSON string
            if trimmed.hasPrefix("\""), let innerData = trimmed.data(using: .utf8),
               let innerString = try? JSONDecoder().decode(String.self, from: innerData) {
                return ESignQNQCrypto.decodeEncryptedString(innerString)
                    ?? decodeObject(from: Data(innerString.utf8))
            }
            if !trimmed.isEmpty, !trimmed.hasPrefix("{"), !trimmed.hasPrefix("[") {
                return ESignQNQCrypto.decodeEncryptedString(trimmed)
            }
        }
        return nil
    }

    // MARK: - Source building

    /// True when the payload only carries locked / non downloadable entries.
    static func needsUnlock(apps: [ESignApp]) -> Bool {
        if apps.isEmpty { return true }
        return apps.allSatisfy { $0.downloadURL == nil || $0.isLocked }
    }

    /// Heuristic: does this document claim that a code or an authorisation is
    /// required before apps become available?
    static func payloadIndicatesLock(data: Data) -> Bool {
        guard let object = decodeObject(from: data) else { return false }
        return payloadIndicatesLock(object: object, depth: 0)
    }

    static func payloadIndicatesLock(object: Any, depth: Int) -> Bool {
        guard depth < 3 else { return false }
        if let dict = object as? [String: Any] {
            for key in ["isLocked", "locked", "lock", "needCode", "need_code", "codeRequired", "auth",
                        "needAuth", "encrypted", "isEncrypt", "isEncrypted", "is_qnq", "isQNQ"] {
                if let value = dict[key] {
                    if let bool = value as? Bool, bool { return true }
                    if let number = value as? NSNumber, number.boolValue { return true }
                    if let string = value as? String,
                       ["1", "true", "yes", "locked"].contains(string.lowercased()) { return true }
                }
            }
            for key in ["message", "msg", "notice", "tips", "error"] {
                if let string = dict[key] as? String {
                    let lowered = string.lowercased()
                    if lowered.contains("unlock") || lowered.contains("解锁") || lowered.contains("授权")
                        || lowered.contains("验证码") || lowered.contains("卡密") {
                        return true
                    }
                }
            }
            for (_, value) in dict {
                if payloadIndicatesLock(object: value, depth: depth + 1) { return true }
            }
        }
        if let list = object as? [Any] {
            for item in list.prefix(5) where payloadIndicatesLock(object: item, depth: depth + 1) {
                return true
            }
        }
        return false
    }

    /// Wrappers such as `{"code":200,"data":{"name":...,"applist":[...]}}` keep
    /// the source level metadata one level down. Merge it back to the top so the
    /// card shows the real name / icon / announcement.
    static func sourceMetadata(from root: [String: Any], sourceURL: URL) -> [String: Any] {
        if firstString(root, Keys.sourceName) != nil {
            return root
        }
        for candidate in ["data", "result", "info", "source", "meta", "catalog"] {
            if let nested = root[candidate] as? [String: Any],
               firstString(nested, Keys.sourceName) != nil {
                var merged = nested
                for (key, value) in root where merged[key] == nil {
                    merged[key] = value
                }
                return merged
            }
        }
        return root
    }

    static func buildSource(from object: Any, sourceURL: URL) throws -> ESignSource {
        var rootDict: [String: Any]?
        var appObjects: [[String: Any]] = []

        if let array = object as? [Any] {
            appObjects = array.compactMap { $0 as? [String: Any] }
        } else if var dict = object as? [String: Any] {
            rootDict = dict
            appObjects = extractAppList(from: &dict, sourceURL: sourceURL)
            rootDict = dict
        } else {
            throw ESignSourceError.parseFailed
        }

        // An empty array (or an empty container) is a valid, empty catalog.
        guard !appObjects.isEmpty || rootDict != nil else {
            return ESignSource(
                url: sourceURL,
                name: sourceURL.host ?? "lc.sources.unknownSource".loc,
                identifier: nil,
                subtitle: nil,
                description: nil,
                iconURL: nil,
                headerURL: nil,
                tintColorHex: nil,
                websiteURL: nil,
                unlockURL: nil,
                payURL: nil,
                announcement: nil,
                apps: []
            )
        }

        let root = sourceMetadata(from: rootDict ?? [:], sourceURL: sourceURL)
        let name = firstString(root, Keys.sourceName)
            ?? sourceURL.host
            ?? "lc.sources.unknownSource".loc

        let announcement = parseAnnouncement(from: root)
        let news = parseNews(from: root, base: sourceURL)

        var apps: [ESignApp] = []
        // No collapsing: the app count must equal the number of rows the source
        // actually ships. Locked catalogs carry no download URLs, and ESign sources
        // routinely repeat the same payload URL across several entries.
        for (index, appObject) in appObjects.enumerated() {
            guard let app = buildApp(from: appObject, sourceURL: sourceURL,
                                     sourceIdentifier: name, rowIndex: index) else { continue }
            apps.append(app)
        }

        if apps.isEmpty && appObjects.count > 0 {
            // The container existed but nothing usable was inside it.
            throw ESignSourceError.parseFailed
        }

        return ESignSource(
            url: sourceURL,
            name: name,
            identifier: firstString(root, Keys.identifier),
            subtitle: firstString(root, Keys.subtitle),
            description: firstString(root, Keys.description),
            iconURL: firstURL(root, Keys.icon, base: sourceURL),
            headerURL: firstURL(root, Keys.header, base: sourceURL),
            tintColorHex: firstString(root, Keys.tint),
            websiteURL: firstURL(root, Keys.website, base: sourceURL),
            unlockURL: firstURL(root, Keys.unlockURL, base: sourceURL),
            payURL: firstURL(root, Keys.payURL, base: sourceURL),
            announcement: announcement,
            news: news,
            apps: apps,
            availableAppCount: apps.reduce(0) { $0 + ((($1.downloadURL != nil) && !$1.isLocked) ? 1 : 0) },
            paidAppCount: apps.reduce(0) { $0 + ($1.isPaid ? 1 : 0) },
            lockedAppCount: apps.reduce(0) { $0 + ($1.isLocked ? 1 : 0) }
        )
    }

    /// Finds the app array, digging through nested containers and encrypted payloads.
    static func extractAppList(from dict: inout [String: Any], sourceURL: URL) -> [[String: Any]] {
        // 1. direct containers
        for key in Keys.apps {
            if let value = dict[key] {
                if let list = appArray(from: value, sourceURL: sourceURL) {
                    return list
                }
                if let nested = value as? [String: Any] {
                    var inner = nested
                    let found = extractAppList(from: &inner, sourceURL: sourceURL)
                    if !found.isEmpty {
                        dict[key] = inner
                        return found
                    }
                }
            }
        }

        // 2. value scan: first array whose elements look like app entries
        for (key, value) in dict {
            if let list = value as? [Any] {
                let candidates = list.compactMap { $0 as? [String: Any] }
                if candidates.contains(where: looksLikeApp) {
                    return candidates
                }
                _ = key
            }
        }

        // 3. nested dictionary scan
        for (_, value) in dict {
            if var nested = value as? [String: Any] {
                let found = extractAppList(from: &nested, sourceURL: sourceURL)
                if !found.isEmpty { return found }
            }
        }

        return []
    }

    static func appArray(from value: Any, sourceURL: URL) -> [[String: Any]]? {
        if let list = value as? [Any] {
            let candidates = list.compactMap { $0 as? [String: Any] }
            if !candidates.isEmpty && candidates.contains(where: looksLikeApp) {
                return candidates
            }
            return nil
        }
        if let string = value as? String {
            if let object = ESignQNQCrypto.decodeEncryptedString(string) {
                return appArray(from: object, sourceURL: sourceURL)
            }
            return nil
        }
        if let data = value as? Data {
            if let object = ESignQNQCrypto.decodeEncryptedData(data) {
                return appArray(from: object, sourceURL: sourceURL)
            }
        }
        if let nested = value as? [String: Any] {
            var inner = nested
            let found = extractAppList(from: &inner, sourceURL: sourceURL)
            if !found.isEmpty { return found }
        }
        return nil
    }

    static func looksLikeApp(_ dict: [String: Any]) -> Bool {
        // `bundleIdentifier` and `downloadURL` are both optional in the reference
        // model, so a bare `name` is already a valid app row.
        if Keys.appName.contains(where: { dict[$0] != nil }) { return true }
        let hasDownload = Keys.download.contains { dict[$0] != nil }
        let hasBundle = Keys.bundleId.contains { dict[$0] != nil }
        return hasDownload || hasBundle
    }

    /// Classifies what the primary row action should do (reference
    /// `SourceAppActionKind{download, web, bookmark, testFlight}`).
    static func actionKind(for downloadURL: URL?, flags: [String: Any]) -> ESignAppActionKind {
        if firstBool(flags, ["testflight", "isTestFlight", "is_testflight"]) == true {
            return .testFlight
        }
        guard let downloadURL else { return .bookmark }
        let host = downloadURL.host?.lowercased() ?? ""
        if host.contains("testflight.apple.com") || host.contains("beta.itunes.apple.com") {
            return .testFlight
        }
        if downloadURL.scheme?.lowercased() == "itms-services" { return .download }
        let path = downloadURL.path.lowercased()
        if path.hasSuffix(".ipa") || path.hasSuffix(".plist") || path.hasSuffix(".ipa.txt") {
            return .download
        }
        // Anything else is a page that has to be opened rather than downloaded.
        return .web
    }

    // MARK: - App building

    static func buildApp(from dict: [String: Any], sourceURL: URL, sourceIdentifier: String, rowIndex: Int = 0) -> ESignApp? {
        let name = firstString(dict, Keys.appName)
        var downloadString = firstString(dict, Keys.download)
        var versionString = firstString(dict, Keys.version)
        var buildString = firstString(dict, Keys.build)
        var sizeValue = firstSize(dict, Keys.size)
        var dateValue = firstDate(dict, Keys.date)

        // AltStore / v2 style sources keep the payload inside `versions`.
        if downloadString == nil, let versionsValue = firstValue(dict, Keys.versions) {
            versionsValueLoop: for item in versionArray(versionsValue) {
                guard let versionDict = item as? [String: Any] else { continue }
                if let nested = firstString(versionDict, Keys.download) {
                    downloadString = nested
                    if versionString == nil { versionString = firstString(versionDict, Keys.version) }
                    if buildString == nil { buildString = firstString(versionDict, Keys.build) }
                    if sizeValue == nil { sizeValue = firstSize(versionDict, Keys.size) }
                    if dateValue == nil { dateValue = firstDate(versionDict, Keys.date) }
                    break versionsValueLoop
                }
            }
        }

        let downloadURL = resolveDownloadURL(downloadString, base: sourceURL)

        guard let name, !name.isEmpty else { return nil }
        if name.count > 512 { return nil }

        let bundleId = firstString(dict, Keys.bundleId) ?? ""
        let categoryRaw = firstString(dict, Keys.category)

        let isLocked = firstBool(dict, Keys.isLocked) ?? false
        let isPaid = firstBool(dict, Keys.isPaid) ?? false
        let isLanZouCloud = firstBool(dict, Keys.isLanZouCloud) ?? false
        // Reference `SourceAppActionKind`: the row's primary action follows from what
        // the payload actually points at.
        let actionKind = Self.actionKind(for: downloadURL, flags: dict)
        let versions = buildVersionHistory(from: dict, base: sourceURL)

        let app = ESignApp(
            id: appIdentifier(bundleIdentifier: bundleId, name: name,
                              version: versionString ?? "", downloadURL: downloadURL,
                              rowIndex: rowIndex),
            name: name,
            bundleIdentifier: bundleId,
            version: versionString ?? "",
            buildVersion: buildString,
            developer: firstString(dict, Keys.developer),
            subtitle: firstString(dict, Keys.appSubtitle),
            appDescription: firstString(dict, Keys.appDescription),
            iconURL: firstURL(dict, Keys.appIcon, base: sourceURL),
            screenshotURLs: urlList(dict, Keys.screenshots, base: sourceURL),
            downloadURL: downloadURL,
            sizeBytes: sizeValue,
            updateDate: dateValue,
            minOSVersion: firstString(dict, Keys.minOS),
            permissions: firstString(dict, Keys.permissions),
            category: ESignCategory.match(categoryRaw),
            isPaid: isPaid,
            isPaidBySource: isPaid,
            isLocked: isLocked,
            isLanZouCloud: isLanZouCloud,
            actionKind: actionKind,
            payURL: firstURL(dict, Keys.payURL, base: sourceURL),
            codeURL: firstURL(dict, Keys.codeURL, base: sourceURL),
            sourceIdentifier: sourceIdentifier,
            rawCategory: categoryRaw,
            versions: versions
        )
        return app
    }

    /// Unique identifier for one row. The reference keeps a `_stableId` per entry;
    /// the property that actually matters is uniqueness - duplicate ids make
    /// SwiftUI drop rows silently, which reads as a wrong app count.
    static func appIdentifier(bundleIdentifier: String, name: String, version: String,
                              downloadURL: URL?, rowIndex: Int) -> String {
        let base: String
        if !bundleIdentifier.isEmpty {
            base = version.isEmpty ? bundleIdentifier : "\(bundleIdentifier)|\(version)"
        } else if let downloadURL, !downloadURL.absoluteString.isEmpty {
            base = downloadURL.absoluteString
        } else {
            base = "\(name)|\(version)"
        }
        return "\(base)#\(rowIndex)"
    }

    /// Builds the version history list. Falls back to a single synthetic entry
    /// carrying the top level download information.
    static func buildVersionHistory(from dict: [String: Any], base: URL) -> [ESignAppVersion] {
        var result: [ESignAppVersion] = []
        if let versionsValue = firstValue(dict, Keys.versions) {
            for (index, item) in versionArray(versionsValue).enumerated() {
                guard let versionDict = item as? [String: Any] else { continue }
                let version = firstString(versionDict, Keys.version) ?? ""
                let download = resolveDownloadURL(firstString(versionDict, Keys.download), base: base)
                let entry = ESignAppVersion(
                    id: "\(version)-\(index)",
                    version: version,
                    buildVersion: firstString(versionDict, Keys.build),
                    sizeBytes: firstSize(versionDict, Keys.size),
                    releaseDate: firstDate(versionDict, Keys.date),
                    downloadURL: download,
                    notes: firstString(versionDict, Keys.appDescription)
                )
                if !entry.version.isEmpty || entry.downloadURL != nil {
                    result.append(entry)
                }
            }
        }
        if result.isEmpty {
            let version = firstString(dict, Keys.version) ?? ""
            let download = resolveDownloadURL(firstString(dict, Keys.download), base: base)
            if !version.isEmpty || download != nil {
                result.append(ESignAppVersion(
                    id: "current",
                    version: version,
                    buildVersion: firstString(dict, Keys.build),
                    sizeBytes: firstSize(dict, Keys.size),
                    releaseDate: firstDate(dict, Keys.date),
                    downloadURL: download,
                    notes: firstString(dict, Keys.appDescription)
                ))
            }
        }
        return result
    }

    static func versionArray(_ value: Any) -> [Any] {
        if let list = value as? [Any] { return list }
        if let string = value as? String, let object = ESignQNQCrypto.decodeEncryptedString(string) as? [Any] {
            return object
        }
        return []
    }

    /// Handles `itms-services://?action=download-manifest&url=...` wrappers,
    /// relative URLs and escaped URLs.
    static func resolveDownloadURL(_ raw: String?, base: URL) -> URL? {
        guard var raw, !raw.isEmpty else { return nil }
        raw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        raw = raw.replacingOccurrences(of: " ", with: "%20")

        if raw.lowercased().hasPrefix("itms-services://") {
            if let components = URLComponents(string: raw),
               let inner = components.queryItems?.first(where: { $0.name.lowercased() == "url" })?.value,
               let innerURL = URL(string: inner) {
                return innerURL
            }
            return nil
        }

        // Percent-encoded absolute URL
        if raw.lowercased().hasPrefix("http%3a") || raw.lowercased().hasPrefix("https%3a") {
            if let decoded = raw.removingPercentEncoding, let url = URL(string: decoded) {
                return url
            }
        }

        if raw.hasPrefix("//"), let url = URL(string: "https:" + raw) {
            return url
        }

        if let url = URL(string: raw), url.scheme != nil {
            return url
        }

        return URL(string: raw, relativeTo: base)?.absoluteURL
    }

    // MARK: - Value helpers

    static func firstValue(_ dict: [String: Any], _ keys: [String]) -> Any? {
        for key in keys {
            if let value = dict[key], !(value is NSNull) {
                return value
            }
        }
        // case-insensitive fallback
        let lowered = Dictionary(dict.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { first, _ in first })
        for key in keys {
            if let value = lowered[key.lowercased()], !(value is NSNull) {
                return value
            }
        }
        return nil
    }

    static func firstString(_ dict: [String: Any], _ keys: [String]) -> String? {
        guard let value = firstValue(dict, keys) else { return nil }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed == "null" { return nil }
            return trimmed
        }
        if let number = value as? NSNumber {
            return number.stringValue
        }
        return nil
    }

    static func firstBool(_ dict: [String: Any], _ keys: [String]) -> Bool? {
        guard let value = firstValue(dict, keys) else { return nil }
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            let lowered = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["1", "true", "yes", "y", "是", "付费", "收费", "locked", "lock"].contains(lowered) { return true }
            if ["0", "false", "no", "n", "否", "免费", "free", "unlocked"].contains(lowered) { return false }
        }
        return nil
    }

    static func firstURL(_ dict: [String: Any], _ keys: [String], base: URL) -> URL? {
        guard let raw = firstString(dict, keys) else { return nil }
        return resolveURL(raw, base: base)
    }

    static func resolveURL(_ raw: String, base: URL) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("//"), let url = URL(string: "https:" + trimmed) { return url }
        if let url = URL(string: trimmed), url.scheme != nil { return url }
        return URL(string: trimmed, relativeTo: base)?.absoluteURL
    }

    static func urlList(_ dict: [String: Any], _ keys: [String], base: URL) -> [URL] {
        guard let value = firstValue(dict, keys) else { return [] }
        if let list = value as? [Any] {
            return list.compactMap { item -> URL? in
                if let string = item as? String { return resolveURL(string, base: base) }
                if let nested = item as? [String: Any] {
                    if let url = firstString(nested, ["url", "src", "image", "imageURL", "path"]) {
                        return resolveURL(url, base: base)
                    }
                }
                return nil
            }
        }
        if let string = value as? String {
            let separators = CharacterSet(charactersIn: ",;\n ")
            let parts = string.components(separatedBy: separators).filter { !$0.isEmpty }
            return parts.compactMap { resolveURL($0, base: base) }
        }
        return []
    }

    static func firstSize(_ dict: [String: Any], _ keys: [String]) -> Int64? {
        guard let value = firstValue(dict, keys) else { return nil }
        if let number = value as? NSNumber {
            return number.int64Value
        }
        if let string = value as? String {
            return parseSize(string)
        }
        return nil
    }

    /// Supports raw byte counts as well as human readable strings such as
    /// `12.3 MB`, `1.2G`, `980 KiB`.
    static func parseSize(_ raw: String) -> Int64? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        if let plain = Int64(trimmed) { return plain }

        let pattern = "^([0-9]+(?:\\.[0-9]+)?)\\s*([kmgt]?i?b|[kmgt])?$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              match.numberOfRanges >= 2,
              let numberRange = Range(match.range(at: 1), in: trimmed),
              let value = Double(trimmed[numberRange]) else {
            return nil
        }
        var unit = "b"
        if match.numberOfRanges >= 3, let unitRange = Range(match.range(at: 2), in: trimmed) {
            unit = String(trimmed[unitRange])
        }
        let multiplier: Double
        switch unit {
        case "k", "kb": multiplier = 1024
        case "ki", "kib": multiplier = 1024
        case "m", "mb": multiplier = 1024 * 1024
        case "mi", "mib": multiplier = 1024 * 1024
        case "g", "gb": multiplier = 1024 * 1024 * 1024
        case "gi", "gib": multiplier = 1024 * 1024 * 1024
        case "t", "tb": multiplier = 1024 * 1024 * 1024 * 1024
        default: multiplier = 1
        }
        return Int64(value * multiplier)
    }

    static func firstDate(_ dict: [String: Any], _ keys: [String]) -> Date? {
        guard let value = firstValue(dict, keys) else { return nil }
        if let number = value as? NSNumber {
            return dateFromTimestamp(number.doubleValue)
        }
        if let string = value as? String {
            return parseDate(string)
        }
        return nil
    }

    static func dateFromTimestamp(_ value: Double) -> Date? {
        guard value > 0 else { return nil }
        if value > 1_000_000_000_000 { // milliseconds
            return Date(timeIntervalSince1970: value / 1000)
        }
        return Date(timeIntervalSince1970: value)
    }

    static var dateFormatters: [DateFormatter] {
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ssZ",
            "yyyy-MM-dd'T'HH:mm:ss.SSSZ",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd",
            "yyyy/MM/dd HH:mm:ss",
            "yyyy/MM/dd",
            "MM-dd-yyyy"
        ]
        return formats.map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            return formatter
        }
    }

    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let timestamp = Double(trimmed) { return dateFromTimestamp(timestamp) }
        if let iso = ISO8601DateFormatter().date(from: trimmed) { return iso }
        for formatter in dateFormatters {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    static func parseAnnouncement(from root: [String: Any]) -> ESignAnnouncement? {
        // Legacy sources stuff the announcement into `news` as a plain string; the
        // structured array form is handled by `parseNews` instead.
        if let rawNews = root["news"] as? String {
            let trimmed = rawNews.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return ESignAnnouncement(title: nil, content: trimmed, date: nil) }
        }
        guard let value = firstValue(root, Keys.announcement) else { return nil }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : ESignAnnouncement(title: nil, content: trimmed, date: nil)
        }
        if let dict = value as? [String: Any] {
            let content = firstString(dict, ["content", "text", "body", "message", "value", "caption", "desc", "description"])
                ?? firstString(dict, ["title"])
            guard let content, !content.isEmpty else { return nil }
            return ESignAnnouncement(
                title: firstString(dict, ["title", "name", "head"]),
                content: content,
                date: firstDate(dict, ["date", "time", "updateTime", "createTime"])
            )
        }
        if let list = value as? [Any] {
            let strings = list.compactMap { $0 as? String }
            if !strings.isEmpty {
                return ESignAnnouncement(title: nil, content: strings.joined(separator: "\n"), date: nil)
            }
            if let first = list.first as? [String: Any] {
                return parseAnnouncement(from: ["announcement": first])
            }
        }
        return nil
    }

    /// Parses the structured `news` array (`AltSourceNews` in the reference).
    /// Entries keep identifier / caption / image / tint / url so the UI can render
    /// a carousel and a "show all" list instead of one flattened string.
    static func parseNews(from root: [String: Any], base: URL) -> [ESignNews] {
        let keys = ["news", "newsList", "news_list", "announcements", "announcementList", "noticeList", "bulletins"]
        guard let value = firstValue(root, keys) else { return [] }

        var items: [Any] = []
        if let list = value as? [Any] {
            items = list
        } else if let dict = value as? [String: Any] {
            if let nested = firstValue(dict, ["list", "items", "data", "news"]), let list = nested as? [Any] {
                items = list
            } else {
                items = [dict]
            }
        }

        var result: [ESignNews] = []
        var seen = Set<String>()
        for (index, item) in items.enumerated() {
            guard let dict = item as? [String: Any] else { continue }
            let caption = firstString(dict, ["caption", "content", "text", "body", "message", "desc", "description", "summary"])
            let title = firstString(dict, ["title", "name", "head", "subject"])
            guard caption != nil || title != nil else { continue }
            let identifier = firstString(dict, ["identifier", "id", "key", "uuid"])
            let id = identifier ?? "news-\(index)"
            guard !seen.contains(id) else { continue }
            seen.insert(id)
            result.append(ESignNews(
                id: id,
                identifier: identifier,
                title: title,
                caption: caption,
                date: firstDate(dict, ["date", "time", "updateTime", "createTime", "publishedAt"]),
                imageURL: firstURL(dict, ["imageURL", "imageUrl", "image", "iconURL", "iconUrl", "icon", "pic"], base: base),
                tintColorHex: firstString(dict, ["tintColor", "color", "tint"]),
                url: firstURL(dict, ["url", "link", "href"], base: base),
                notify: firstBool(dict, ["notify", "notification"]) ?? false
            ))
        }
        return result
    }
}
