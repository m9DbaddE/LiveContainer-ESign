//
//  ESignSourcesStore.swift
//  LiveContainerSwiftUI
//
//  Source list state: persistence, refresh pipeline, per-source filters and
//  unlock lifecycle. Mirrors the behaviour of the reference ESign source
//  manager (memory cache + disk cache + unlock restore).
//

import Foundation
import SwiftUI
import CryptoKit

// MARK: - Stored model

struct ESignStoredSource: Codable, Hashable, Identifiable, Sendable {
    var id: String { url }
    var url: String
    var customName: String?
    var addedAt: Date
    var sortOrder: Int

    var displayURL: URL? { URL(string: url) }
}

enum ESignUnlockState: Equatable, Sendable {
    case idle
    case unlocking
    case unlocked
    case failed(String)
}

// MARK: - Store

@MainActor
final class ESignSourcesStore: ObservableObject {

    struct Entry: Identifiable, Hashable {
        var id: String { stored.url }

        var stored: ESignStoredSource
        var source: ESignSource?
        var isLoading: Bool = false
        var error: String?
        var lastUpdated: Date?
        var categorySelection: ESignCategory = .all
        var priceSelection: ESignPriceFilter = .all
        var isExpanded: Bool = false
        var unlockRecord: ESignUnlockRecord?
        var unlockState: ESignUnlockState = .idle
        /// True when the last refresh reported that the source needs unlocking.
        var needsUnlock: Bool = false
        /// Non nil while a refresh is running, 0...1
        var refreshProgress: Double?

        var url: URL? { URL(string: stored.url) }

        var displayName: String {
            if let customName = stored.customName, !customName.isEmpty { return customName }
            if let source { return source.name }
            if let host = URL(string: stored.url)?.host { return host }
            return stored.url
        }

        var subtitle: String {
            if let subtitle = source?.subtitle, !subtitle.isEmpty { return subtitle }
            return URL(string: stored.url)?.host ?? stored.url
        }

        var iconURL: URL? {
            if let icon = source?.iconURL { return icon }
            return source?.apps.first(where: { $0.iconURL != nil })?.iconURL
        }

        var appCount: Int { source?.apps.count ?? 0 }

        var isLocked: Bool {
            if unlockRecord?.isUsable == true { return false }
            guard let source, !source.apps.isEmpty else { return unlockRecord != nil }
            return source.apps.allSatisfy { $0.downloadURL == nil || $0.isLocked }
        }

        static func == (lhs: Entry, rhs: Entry) -> Bool {
            lhs.id == rhs.id
                && lhs.isLoading == rhs.isLoading
                && lhs.error == rhs.error
                && lhs.source?.apps.count == rhs.source?.apps.count
                && lhs.categorySelection == rhs.categorySelection
                && lhs.priceSelection == rhs.priceSelection
                && lhs.isExpanded == rhs.isExpanded
                && lhs.unlockState == rhs.unlockState
                && lhs.needsUnlock == rhs.needsUnlock
                && lhs.refreshProgress == rhs.refreshProgress
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    @Published private(set) var entries: [Entry] = []
    @Published var isRefreshingAll = false
    /// Number of sources that failed during the last "refresh all" pass.
    @Published var lastRefreshFailureCount = 0
    @Published var searchQuery = ""
    @Published var sortMode: ESignSortMode = .name
    @Published var sortAscending = true
    @Published var browseAllApps = false
    @Published var browseCategory: ESignCategory = .all
    @Published var browsePrice: ESignPriceFilter = .all

    private let storeFileName = "ESignSources.json"
    private let cacheDirectoryName = "ESignSourceCache"
    private let defaultsKey = "LCEsignSourceList"
    private var hasLoaded = false

    static let recommendedSources: [ESignRecommendedSource] = [
        ESignRecommendedSource(
            name: "全能签 / QNQ Style Source",
            url: "https://example.com/qnq_source.json",
            notes: "lc.sources.recommended.qnq"
        ),
        ESignRecommendedSource(
            name: "ESign Style Source",
            url: "https://example.com/esign_source.json",
            notes: "lc.sources.recommended.esign"
        )
    ]

    // MARK: - Loading

    func loadIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true
        loadStoredSources()
        Task { await refreshAllSources() }
    }

    func loadStoredSources() {
        if let stored = readStoredSources(), !stored.isEmpty {
            entries = stored.sorted { $0.sortOrder < $1.sortOrder }.map { makeEntry(from: $0) }
        } else {
            entries = []
        }
        migrateLegacySources()
        for index in entries.indices {
            let urlString = entries[index].stored.url
            entries[index].unlockRecord = unlockRecord(for: urlString)
            if let url = URL(string: urlString), let data = cachedData(for: url),
               let cached = try? ESignParser.parse(data: data, sourceURL: url) {
                entries[index].source = cached
            }
            if entries[index].unlockRecord?.isUsable == true {
                entries[index].unlockState = .unlocked
            }
        }
    }

    private func makeEntry(from stored: ESignStoredSource) -> Entry {
        Entry(stored: stored)
    }

    /// Imports sources registered by the previous (AltStore style) store.
    private func migrateLegacySources() {
        let legacy = UserDefaults.standard.array(forKey: "LCAltStoreSourceURLs") as? [String] ?? []
        guard !legacy.isEmpty else { return }
        var changed = false
        for urlString in legacy {
            guard !entries.contains(where: { $0.stored.url == urlString }) else { continue }
            let stored = ESignStoredSource(url: urlString, customName: nil, addedAt: Date(), sortOrder: entries.count)
            entries.append(makeEntry(from: stored))
            changed = true
        }
        if changed { persist() }
    }

    private func readStoredSources() -> [ESignStoredSource]? {
        if let data = try? Data(contentsOf: storeFileURL()),
           let list = try? JSONDecoder().decode([ESignStoredSource].self, from: data) {
            return list
        }
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let list = try? JSONDecoder().decode([ESignStoredSource].self, from: data) {
            return list
        }
        return nil
    }

    private func persist() {
        let stored = entries.map { entry -> ESignStoredSource in
            var value = entry.stored
            if let source = entry.source, (value.customName ?? "").isEmpty {
                value.customName = nil
                _ = source
            }
            return value
        }
        if let data = try? JSONEncoder().encode(stored) {
            try? data.write(to: storeFileURL(), options: .atomic)
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
        UserDefaults.standard.set(stored.map { $0.url }, forKey: "LCAltStoreSourceURLs")
    }

    private func storeFileURL() -> URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return documents.appendingPathComponent(storeFileName)
    }

    // MARK: - Mutations

    @discardableResult
    func addSource(urlString: String, customName: String? = nil) async -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = normalizeURL(trimmed) else {
            return "lc.sources.error.invalidUrl".loc
        }
        if entries.contains(where: { $0.stored.url == url.absoluteString }) {
            return "lc.sources.error.duplicate".loc
        }
        let stored = ESignStoredSource(url: url.absoluteString,
                                       customName: (customName?.isEmpty ?? true) ? nil : customName,
                                       addedAt: Date(),
                                       sortOrder: entries.count)
        entries.append(makeEntry(from: stored))
        persist()
        await refreshSource(id: stored.url)
        return nil
    }

    @discardableResult
    func importSources(from text: String) async -> Int {
        var imported = 0
        let lines = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
        for line in lines {
            let raw = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = normalizeURL(raw) else { continue }
            if entries.contains(where: { $0.stored.url == url.absoluteString }) { continue }
            let stored = ESignStoredSource(url: url.absoluteString, customName: nil, addedAt: Date(), sortOrder: entries.count)
            entries.append(makeEntry(from: stored))
            imported += 1
        }
        if imported > 0 {
            persist()
            await refreshAllSources()
        }
        return imported
    }

    func removeSource(id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        if let url = URL(string: entries[index].stored.url) {
            removeCache(for: url)
        }
        clearUnlock(urlString: entries[index].stored.url)
        entries.remove(at: index)
        resortOrder()
        persist()
    }

    func updateSource(id: String, urlString: String?, customName: String?) async {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        var entry = entries[index]
        if let urlString, let url = normalizeURL(urlString), url.absoluteString != entry.stored.url {
            let oldURL = entry.url
            entry.stored.url = url.absoluteString
            entry.source = nil
            entry.error = nil
            if let oldURL { removeCache(for: oldURL) }
        }
        if let customName {
            entry.stored.customName = customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : customName
        }
        entries[index] = entry
        persist()
        await refreshSource(id: entry.id)
    }

    func moveSource(from source: IndexSet, to destination: Int) {
        entries.move(fromOffsets: source, toOffset: destination)
        resortOrder()
        persist()
    }

    func setExpanded(_ expanded: Bool, for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isExpanded = expanded
    }

    func toggleExpanded(_ id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isExpanded.toggle()
    }

    func setCategory(_ category: ESignCategory, for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].categorySelection = category
    }

    func setPriceFilter(_ filter: ESignPriceFilter, for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].priceSelection = filter
    }

    func clearFilters(for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].categorySelection = .all
        entries[index].priceSelection = .all
    }

    private func resortOrder() {
        for index in entries.indices {
            entries[index].stored.sortOrder = index
        }
    }

    func normalizeURL(_ raw: String) -> URL? {
        guard !raw.isEmpty else { return nil }
        if raw.hasPrefix("/") { return URL(fileURLWithPath: raw) }
        if let url = URL(string: raw), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            return url
        }
        if let url = URL(string: "https://" + raw), url.host != nil {
            return url
        }
        return nil
    }

    // MARK: - Refresh

    func refreshAllSources() async {
        guard !entries.isEmpty else { return }
        isRefreshingAll = true
        lastRefreshFailureCount = 0
        for id in entries.map({ $0.id }) {
            await refreshSource(id: id)
        }
        lastRefreshFailureCount = entries.filter { $0.error != nil }.count
        isRefreshingAll = false
    }

    func refreshSource(id: String) async {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        guard let url = entries[index].url else {
            entries[index].error = "lc.sources.error.invalidUrl".loc
            return
        }
        entries[index].isLoading = true
        entries[index].refreshProgress = 0.05
        let unlockCode = entries[index].unlockRecord?.isUsable == true ? entries[index].unlockRecord?.code : nil
        let option = ESignRequestOption(unlockCode: unlockCode,
                                        deviceIdentifier: ESignDeviceIdentity.shared.identifier)

        do {
            let result = try await ESignLoader.load(url: url, option: option)
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[current].source = result.source
            entries[current].error = nil
            entries[current].lastUpdated = Date()
            entries[current].isLoading = false
            entries[current].refreshProgress = nil
            entries[current].needsUnlock = false
            if result.unlocked {
                entries[current].unlockState = .unlocked
            }
            storeCache(result.data, for: url)
        } catch {
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[current].isLoading = false
            entries[current].refreshProgress = nil
            let message = (error as? ESignSourceError)?.errorDescription ?? error.localizedDescription
            entries[current].error = message
            if let sourceError = error as? ESignSourceError, case .unlockRequired = sourceError {
                entries[current].unlockState = .idle
                entries[current].needsUnlock = true
                entries[current].error = nil
            }
        }
    }

    // MARK: - Unlock

    func unlockRecord(for urlString: String) -> ESignUnlockRecord? {
        guard let data = ESignKeychain.load(account: Self.unlockAccount(for: urlString)),
              let record = try? JSONDecoder().decode(ESignUnlockRecord.self, from: data) else {
            return nil
        }
        return record
    }

    func saveUnlockRecord(_ record: ESignUnlockRecord, for urlString: String) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        ESignKeychain.save(data, account: Self.unlockAccount(for: urlString))
        if let index = entries.firstIndex(where: { $0.stored.url == urlString }) {
            entries[index].unlockRecord = record
            entries[index].unlockState = .unlocked
            entries[index].error = nil
        }
    }

    func clearUnlock(urlString: String) {
        ESignKeychain.delete(account: Self.unlockAccount(for: urlString))
        if let index = entries.firstIndex(where: { $0.stored.url == urlString }) {
            entries[index].unlockRecord = nil
            entries[index].unlockState = .idle
        }
    }

    static func unlockAccount(for urlString: String) -> String {
        let digest = SHA256.hash(data: Data(urlString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "unlock.\(hex)"
    }

    /// Unlocks a source with the supplied code. Returns nil on success.
    @discardableResult
    func unlockSource(id: String, code: String) async -> String? {
        guard let index = entries.firstIndex(where: { $0.id == id }), let url = entries[index].url else {
            return "lc.sources.error.invalidUrl".loc
        }
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "lc.sources.code_invalid".loc }

        entries[index].unlockState = .unlocking
        entries[index].refreshProgress = 0.1
        let option = ESignRequestOption(unlockCode: trimmed,
                                        deviceIdentifier: ESignDeviceIdentity.shared.identifier)
        do {
            let result = try await ESignLoader.load(url: url, option: option)
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return nil }
            entries[current].source = result.source
            entries[current].error = nil
            entries[current].lastUpdated = Date()
            entries[current].refreshProgress = nil
            entries[current].needsUnlock = false
            let record = ESignUnlockRecord(code: trimmed, unlockedAt: Date(), expiresAt: nil)
            saveUnlockRecord(record, for: entries[current].stored.url)
            storeCache(result.data, for: url)
            return nil
        } catch {
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return nil }
            entries[current].refreshProgress = nil
            let mapped = (error as? ESignSourceError) ?? .unexpected
            entries[current].unlockState = .failed(mapped.errorDescription ?? "")
            return mapped.errorDescription ?? error.localizedDescription
        }
    }

    /// Re-validates a stored unlock record against the source.
    @discardableResult
    func restoreUnlock(id: String) async -> String? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return "lc.sources.error.invalidUrl".loc
        }
        guard let record = unlockRecord(for: entries[index].stored.url), let code = record.code, !code.isEmpty else {
            return "lc.sources.restore_unlock_failed".loc
        }
        return await unlockSource(id: id, code: code)
    }

    // MARK: - Derived data

    var totalAppCount: Int {
        entries.reduce(0) { $0 + $1.appCount }
    }

    func filteredApps(for entry: Entry) -> [ESignApp] {
        guard let source = entry.source else { return [] }
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return source.apps(category: entry.categorySelection, price: entry.priceSelection, query: query)
    }

    var allApps: [ESignApp] {
        entries.flatMap { entry -> [ESignApp] in
            guard let source = entry.source else { return [] }
            if entry.unlockRecord?.isUsable != true && source.apps.allSatisfy({ $0.downloadURL == nil }) {
                return []
            }
            return source.apps
        }
    }

    func allAppsFiltered() -> [ESignApp] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = allApps.filter { app in
            if browseCategory != .all && app.category != browseCategory { return false }
            if browsePrice == .free && app.isPaid { return false }
            if browsePrice == .paid && !app.isPaid { return false }
            return app.matches(query: query)
        }
        return sortMode.sort(filtered, ascending: sortAscending)
    }

    func sortedApps(for entry: Entry) -> [ESignApp] {
        sortMode.sort(filteredApps(for: entry), ascending: sortAscending)
    }

    // MARK: - Cache

    func cachedData(for url: URL) -> Data? {
        guard let fileURL = cacheFileURL(for: url) else { return nil }
        return try? Data(contentsOf: fileURL)
    }

    func storeCache(_ data: Data, for url: URL) {
        guard let fileURL = cacheFileURL(for: url) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func removeCache(for url: URL) {
        guard let fileURL = cacheFileURL(for: url) else { return }
        try? FileManager.default.removeItem(at: fileURL)
    }

    private func cacheFileURL(for url: URL) -> URL? {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let caches else { return nil }
        let directory = caches.appendingPathComponent(cacheDirectoryName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hex).json")
    }
}
