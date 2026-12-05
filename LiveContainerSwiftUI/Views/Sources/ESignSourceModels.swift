//
//  ESignSourceModels.swift
//  LiveContainerSwiftUI
//
//  ESign (轻松签 / 全能签 / QNQ) style software source support.
//  The data model, field aliasing and unlock semantics mirror the
//  ESign-compatible source implementation that ships in SideKite 2.x.
//

import Foundation

// MARK: - Categories

/// Built-in category buckets of an ESign style source.
/// SideKite exposes exactly five buckets plus an "all" pseudo bucket.
enum ESignCategory: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case all
    case app
    case game
    case media
    case plugin
    case tool

    var id: String { rawValue }

    /// Localization key used by the segmented control.
    var titleKey: String {
        switch self {
        case .all: return "lc.sources.all_apps"
        case .app: return "lc.sources.filter_category_app"
        case .game: return "lc.sources.filter_category_game"
        case .media: return "lc.sources.filter_category_media"
        case .plugin: return "lc.sources.filter_category_plugin"
        case .tool: return "lc.sources.filter_category_tool"
        }
    }

    var symbolName: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .app: return "app.badge"
        case .game: return "gamecontroller"
        case .media: return "play.rectangle"
        case .plugin: return "puzzlepiece.extension"
        case .tool: return "wrench.and.screwdriver"
        }
    }

    /// Maps an arbitrary raw category string (English / Chinese / pinyin / numeric id)
    /// to a bucket. ESign sources in the wild use all of those spellings.
    static func match(_ raw: String?) -> ESignCategory {
        guard let raw else { return .app }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return .app }

        if value.contains("game") || value.contains("游戏") || value.contains("youxi") || value == "2" {
            return .game
        }
        if value.contains("media") || value.contains("video") || value.contains("music")
            || value.contains("影音") || value.contains("影视") || value.contains("yingyin")
            || value.contains("video") || value == "3" {
            return .media
        }
        if value.contains("plugin") || value.contains("tweak") || value.contains("插件")
            || value.contains("chajian") || value == "4" {
            return .plugin
        }
        if value.contains("tool") || value.contains("util") || value.contains("工具")
            || value.contains("gongju") || value == "5" {
            return .tool
        }
        if value.contains("app") || value.contains("应用") || value.contains("软件")
            || value.contains("yingyong") || value == "1" {
            return .app
        }
        return .app
    }
}

/// Paid / free filter of a source. SideKite only enables them for ESign style sources.
enum ESignPriceFilter: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case all
    case free
    case paid

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .all: return "lc.sources.filter_all"
        case .free: return "lc.sources.filter_free"
        case .paid: return "lc.sources.filter_paid"
        }
    }
}

// MARK: - App model

/// One entry of the version history list.
struct ESignAppVersion: Identifiable, Hashable, Sendable {
    let id: String
    var version: String
    var buildVersion: String?
    var sizeBytes: Int64?
    var releaseDate: Date?
    var downloadURL: URL?
    var notes: String?

    var sizeText: String? {
        guard let sizeBytes, sizeBytes > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: sizeBytes)
    }

    var displayVersion: String {
        if let buildVersion, !buildVersion.isEmpty, buildVersion != version {
            return "\(version) (\(buildVersion))"
        }
        return version
    }
}

/// A single app entry of an ESign style source.
struct ESignApp: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var bundleIdentifier: String
    var version: String
    var buildVersion: String?
    var displayVersion: String {
        if let buildVersion, !buildVersion.isEmpty, buildVersion != version {
            return "\(version) (\(buildVersion))"
        }
        return version
    }

    var developer: String?
    var subtitle: String?
    var appDescription: String?
    var iconURL: URL?
    var screenshotURLs: [URL]
    var downloadURL: URL?
    var sizeBytes: Int64?
    var updateDate: Date?
    var minOSVersion: String?
    var permissions: String?
    var category: ESignCategory
    var isPaid: Bool
    /// Reference `SourceAppDisplayItem.isPaidBySource`: the catalog itself marked
    /// this row as paid, as opposed to a price derived state.
    var isPaidBySource: Bool = false
    var isLocked: Bool
    /// Mirrors `isLanZouCloud`: the download goes through a LanZou (蓝奏云) share
    /// page, which cannot be fetched with a plain URLSession request.
    var isLanZouCloud: Bool = false
    /// Resolved primary action: install an IPA, open a web page, join a TestFlight
    /// beta, or hand the entry over as a bookmark.
    var actionKind: ESignAppActionKind = .download
    /// URL the user can open to buy / fetch an unlock code for this app.
    var payURL: URL?
    var codeURL: URL?
    var sourceIdentifier: String
    /// Raw category string as returned by the source (kept for the metadata chips).
    var rawCategory: String?
    /// Full version history, newest first.
    var versions: [ESignAppVersion]

    var sizeText: String? {
        guard let sizeBytes, sizeBytes > 0 else { return nil }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB, .useKB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: sizeBytes)
    }

    var isDownloadable: Bool { downloadURL != nil }

    func matches(query: String) -> Bool {
        if query.isEmpty { return true }
        let q = query.lowercased()
        if name.lowercased().contains(q) { return true }
        if bundleIdentifier.lowercased().contains(q) { return true }
        if let developer, developer.lowercased().contains(q) { return true }
        if let subtitle, subtitle.lowercased().contains(q) { return true }
        if let appDescription, appDescription.lowercased().contains(q) { return true }
        return false
    }
}

// MARK: - Source model

/// Announcement block rendered right below the source header.
struct ESignAnnouncement: Hashable, Sendable {
    var title: String?
    var content: String
    var date: Date?
}

/// One entry of an ESign source `news` array. The reference implementation keeps
/// these as first class rows (carousel + "show all") instead of flattening them
/// into the single announcement string, so the structured form is preserved here.
struct ESignNews: Identifiable, Hashable, Sendable {
    var id: String
    var identifier: String?
    var title: String?
    var caption: String?
    var date: Date?
    var imageURL: URL?
    var tintColorHex: String?
    var url: URL?
    var notify: Bool

    /// Plain text used when the news row has to be rendered as an announcement.
    var bodyText: String {
        let caption = caption?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let caption, !caption.isEmpty { return caption }
        return title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    var announcement: ESignAnnouncement? {
        let text = bodyText
        guard !text.isEmpty else { return nil }
        return ESignAnnouncement(title: title == text ? nil : title, content: text, date: date)
    }
}

/// How the payload of a source was recognised. Mirrors the reference split
/// between plain JSON catalogs, encrypted QNQ payloads, web catalogs and
/// external installer links.
enum ESignSourceFormat: String, Hashable, Sendable {
    case json
    case qnq
    case webCatalog
    case externalInstaller

    /// Web catalogs and external installers carry no downloadable app list, so the
    /// unlock flow must not run for them.
    var isBrowsable: Bool {
        switch self {
        case .json, .qnq: return true
        case .webCatalog, .externalInstaller: return false
        }
    }

    var badgeKey: String? {
        switch self {
        case .json, .qnq: return nil
        case .webCatalog: return "lc.sources.web_catalog_source"
        case .externalInstaller: return "lc.sources.external_installer_source"
        }
    }

    var symbolName: String {
        switch self {
        case .json, .qnq: return "shippingbox"
        case .webCatalog: return "safari"
        case .externalInstaller: return "arrow.up.forward.app"
        }
    }
}

/// What the row's primary action does (reference `SourceAppActionKind`).
enum ESignAppActionKind: String, Hashable, Sendable {
    case download
    case web
    case bookmark
    case testFlight
}

/// A parsed ESign style source document.
struct ESignSource: Identifiable, Hashable, Sendable {
    var id: String { url.absoluteString }

    let url: URL
    var name: String
    var identifier: String?
    var subtitle: String?
    var description: String?
    var iconURL: URL?
    var headerURL: URL?
    var tintColorHex: String?
    var websiteURL: URL?
    /// Endpoint that validates an unlock code (`unlockURL` in ESign sources).
    var unlockURL: URL?
    /// Purchase / recharge page advertised by the source.
    var payURL: URL?
    var announcement: ESignAnnouncement?
    /// Structured `news` entries, in source order. Empty for plain ESign sources
    /// that only carry the flat `message` field.
    var news: [ESignNews] = []
    /// Detected payload shape. `webCatalog` / `externalInstaller` sources render a
    /// badge instead of an app list.
    var format: ESignSourceFormat = .json
    var apps: [ESignApp]
    /// Precomputed during parsing: walking `apps` on every SwiftUI body pass is
    /// far too expensive for catalogs with tens of thousands of entries.
    var availableAppCount: Int = 0
    var paidAppCount: Int = 0
    var lockedAppCount: Int = 0

    /// True when the source was recognised as an ESign / QNQ style source
    /// (i.e. it carries at least one app with download info).
    var isESignStyle: Bool { availableAppCount > 0 }

    var categoriesInUse: [ESignCategory] {
        var seen = Set<ESignCategory>()
        var result: [ESignCategory] = []
        for app in apps where !seen.contains(app.category) {
            seen.insert(app.category)
            result.append(app.category)
        }
        let order: [ESignCategory] = [.app, .game, .media, .plugin, .tool]
        return order.filter { seen.contains($0) }
    }

    var hasPaidApps: Bool { paidAppCount > 0 }
    var hasLockedApps: Bool { lockedAppCount > 0 }
    var hasDownloadableApps: Bool { availableAppCount > 0 }

    func apps(category: ESignCategory, price: ESignPriceFilter, query: String) -> [ESignApp] {
        apps.filter { app in
            if category != .all && app.category != category { return false }
            if price == .free && app.isPaid { return false }
            if price == .paid && !app.isPaid { return false }
            return app.matches(query: query)
        }
    }
}

// MARK: - Unlock state

/// Title + message pair of the unlock dialog, mirroring the reference
/// `SourceUnlockDialogStatus` so success and failure share one presentation.
struct ESignUnlockDialogStatus: Equatable, Sendable {
    var title: String
    var message: String
}

/// Persisted unlock state of one source.
struct ESignUnlockRecord: Codable, Hashable, Sendable {
    var code: String?
    var unlockedAt: Date
    var expiresAt: Date?

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt < Date()
    }

    var isUsable: Bool { !isExpired }
}

// MARK: - Load errors

/// Errors surfaced exactly like SideKite's `sources.err_*` catalog.
enum ESignSourceError: LocalizedError, Equatable {
    case invalidAddress(String)
    case unsupportedAddress(String)
    case networkFailed(String)
    case timeout(String)
    case httpStatus(String, Int)
    case serverApplication(String)
    case payloadTooLarge(String)
    case parseFailed
    case encryptedPayload(String)
    case atsBlocked(String)
    case fakeIP(String)
    /// Reference `SourceNetworkBoundaryError.noSafePublicAddresses`.
    case noSafePublicAddress(String)
    case locked
    case unlockRequired
    case unlockDeviceUDIDRequired
    case restoreUnlockFailed
    case invalidCode
    case codeAlreadyUsed
    case unlockTimeout
    case unlockNoDownloads
    case unexpected

    /// Localization key of the user facing message.
    var messageKey: String {
        switch self {
        case .invalidAddress, .unsupportedAddress: return "lc.sources.err_unsupported_address %@"
        case .networkFailed: return "lc.sources.err_network_failed %@"
        case .timeout: return "lc.sources.err_timeout_server %@"
        case .httpStatus: return "lc.sources.err_http_status %@ %@"
        case .serverApplication: return "lc.sources.err_server_application %@"
        case .payloadTooLarge: return "lc.sources.err_payload_too_large %@"
        case .parseFailed: return "lc.sources.err_parse_failed"
        case .encryptedPayload: return "lc.sources.err_encrypted_payload %@"
        case .atsBlocked: return "lc.sources.err_ats_blocked %@"
        case .fakeIP: return "lc.sources.err_vpn_fake_ip %@"
        case .noSafePublicAddress: return "lc.sources.err_no_safe_public %@"
        case .locked: return "lc.sources.locked"
        case .unlockRequired: return "lc.sources.unlock_device_udid_required"
        case .unlockDeviceUDIDRequired: return "lc.sources.unlock_device_udid_required"
        case .restoreUnlockFailed: return "lc.sources.restore_unlock_failed"
        case .invalidCode: return "lc.sources.code_invalid"
        case .codeAlreadyUsed: return "lc.sources.code_used"
        case .unlockTimeout: return "lc.sources.unlock_timeout"
        case .unlockNoDownloads: return "lc.sources.unlock_no_downloads"
        case .unexpected: return "lc.sources.err_unexpected"
        }
    }

    /// Transport level failures: the source could not be read at all. Callers use
    /// this to decide whether a failed restore attempt should be surfaced instead
    /// of silently falling through to "not unlocked yet".
    var isTransportFailure: Bool {
        switch self {
        case .networkFailed, .timeout, .httpStatus, .serverApplication, .payloadTooLarge,
             .atsBlocked, .unsupportedAddress, .invalidAddress, .fakeIP, .noSafePublicAddress, .unexpected:
            return true
        default:
            return false
        }
    }

    var errorDescription: String? {
        switch self {
        case .invalidAddress(let host), .unsupportedAddress(let host):
            return "lc.sources.err_unsupported_address %@".localizeWithFormat(host)
        case .networkFailed(let host):
            return "lc.sources.err_network_failed %@".localizeWithFormat(host)
        case .timeout(let host):
            return "lc.sources.err_timeout_server %@".localizeWithFormat(host)
        case .httpStatus(let host, let code):
            return "lc.sources.err_http_status %@ %@".localizeWithFormat(host, String(code))
        case .serverApplication(let host):
            return "lc.sources.err_server_application %@".localizeWithFormat(host)
        case .payloadTooLarge(let host):
            return "lc.sources.err_payload_too_large %@".localizeWithFormat(host)
        case .parseFailed:
            return "lc.sources.err_parse_failed".loc
        case .encryptedPayload(let host):
            return "lc.sources.err_encrypted_payload %@".localizeWithFormat(host)
        case .atsBlocked(let host):
            return "lc.sources.err_ats_blocked %@".localizeWithFormat(host)
        case .fakeIP(let host):
            return "lc.sources.err_vpn_fake_ip %@".localizeWithFormat(host)
        case .noSafePublicAddress(let host):
            return "lc.sources.err_no_safe_public %@".localizeWithFormat(host)
        case .locked:
            return "lc.sources.locked".loc
        case .unlockRequired, .unlockDeviceUDIDRequired:
            return "lc.sources.unlock_device_udid_required".loc
        case .restoreUnlockFailed:
            return "lc.sources.restore_unlock_failed".loc
        case .invalidCode:
            return "lc.sources.code_invalid".loc
        case .codeAlreadyUsed:
            return "lc.sources.code_used".loc
        case .unlockTimeout:
            return "lc.sources.unlock_timeout".loc
        case .unlockNoDownloads:
            return "lc.sources.unlock_no_downloads".loc
        case .unexpected:
            return "lc.sources.err_unexpected".loc
        }
    }
}

// MARK: - Sort

enum ESignSortMode: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case name
    case date
    case size
    case version
    case source

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .name: return "lc.sources.sort_name"
        case .date: return "lc.sources.sort_date"
        case .size: return "lc.sources.sort_size"
        case .version: return "lc.sources.sort_version"
        case .source: return "lc.sources.sort_source"
        }
    }

    func sort(_ apps: [ESignApp], ascending: Bool) -> [ESignApp] {
        let sorted: [ESignApp]
        switch self {
        case .name:
            sorted = apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .date:
            sorted = apps.sorted { ($0.updateDate ?? .distantPast) < ($1.updateDate ?? .distantPast) }
        case .size:
            sorted = apps.sorted { ($0.sizeBytes ?? 0) < ($1.sizeBytes ?? 0) }
        case .version:
            sorted = apps.sorted { $0.version.localizedStandardCompare($1.version) == .orderedAscending }
        case .source:
            sorted = apps.sorted { $0.sourceIdentifier.localizedStandardCompare($1.sourceIdentifier) == .orderedAscending }
        }
        return ascending ? sorted : sorted.reversed()
    }
}

// MARK: - Recommended sources

struct ESignRecommendedSource: Identifiable, Hashable, Sendable {
    let id = UUID()
    let name: String
    let url: String
    let notes: String?
}
