//
//  ESignSourcesStore.swift
//  LiveContainerSwiftUI
//
//  Source list state: persistence, refresh pipeline, pagination, sorting and the
//  unlock lifecycle (UDID typed by the user, optional unlock code).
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
    /// Re-validating the stored UDID only - the reference shows a distinct
    /// "Restoring unlock..." progress state for this.
    case restoring
    case unlocked
    case failed(String)
}

// MARK: - Store

@MainActor
final class ESignSourcesStore: ObservableObject {

    static let shared = ESignSourcesStore()

    /// How many app rows are materialised per source before scrolling extends it.
    static let initialPageSize = 30
    static let pageSize = 30

    struct Entry: Identifiable, Hashable {
        var id: String { stored.url }

        var stored: ESignStoredSource
        var source: ESignSource?
        var isLoading: Bool = false
        var error: String?
        var lastUpdated: Date?
        var categorySelection: ESignCategory = .all
        var priceSelection: ESignPriceFilter = .all
        /// Per-source sorting (reference: `SourceAppsSheet.__sortBy/__sortAscending`).
        /// The aggregate screen keeps its own global `sortMode`.
        var sortMode: ESignSortMode = .date
        var sortAscending: Bool = true
        var isExpanded: Bool = false
        var unlockRecord: ESignUnlockRecord?
        var unlockState: ESignUnlockState = .idle
        var needsUnlock: Bool = false
        /// Rows currently rendered for this source (dynamic pagination).
        var visibleCount: Int = ESignSourcesStore.initialPageSize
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
            if unlockRecord != nil { return false }
            guard let source else { return needsUnlock }
            return !source.hasDownloadableApps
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
                && lhs.visibleCount == rhs.visibleCount
                && lhs.refreshProgress == rhs.refreshProgress
        }

        func hash(into hasher: inout Hasher) {
            hasher.combine(id)
        }
    }

    @Published private(set) var entries: [Entry] = []
    @Published var isRefreshingAll = false
    /// Reference `SourceListContentView.multiSelection` / `SourceBatchActionBar`:
    /// selecting sources on the list itself, not only inside the manage sheet.
    @Published var isSelectingSources = false
    @Published var selectedSourceIDs: Set<String> = []
    /// Bundle identifiers already installed in LiveContainer. Reference rows show
    /// `checkmark.circle.fill` for those (`SourceAppRow` state symbols).
    @Published var installedBundleIDs: Set<String> = []

    func updateInstalledBundleIDs(_ ids: [String]) {
        let next = Set(ids.filter { !$0.isEmpty })
        if next != installedBundleIDs {
            installedBundleIDs = next
        }
    }
    /// Transient feedback for the sources screen (`sources.refreshed` etc.).
    @Published var notice: String?
    /// 0...1 progress of the running batch (reference: `catalog.batchOperation.progress`).
    @Published var refreshAllProgress: Double = 0
    private var refreshAllCancelled = false
    /// Number of sources that failed during the last "refresh all" pass.
    @Published var lastRefreshFailureCount = 0
    @Published var searchQuery = "" {
        didSet { if oldValue != searchQuery { resetPagination() } }
    }
    /// Default ordering: release date, oldest first ("先发布的在前"); the user can
    /// switch the mode and the direction in the sort sheet.
    @Published var sortMode: ESignSortMode = .date
    @Published var sortAscending = true
    @Published var browseCategory: ESignCategory = .all
    @Published var browsePrice: ESignPriceFilter = .all
    /// Device UDID typed by the user. Empty by default - nothing is pre-filled.
    @Published var deviceUDID: String = ""

    private let storeFileName = "ESignSources.json"
    private let cacheDirectoryName = "ESignSourceCache"
    private let defaultsKey = "LCEsignSourceList"
    private static let deviceUDIDAccount = "deviceUDID.v1"
    private var hasLoaded = false
    private var memoryCache: [String: ESignSource] = [:]
    private var memoryCacheOrder: [String] = []
    private var sortedCache: [String: (key: String, apps: [ESignApp])] = [:]
    private var totalSizeCache: [String: (key: String, bytes: Int64)] = [:]
    private var allAppsCache: (key: String, apps: [ESignApp])?

    init() {
        deviceUDID = ESignKeychain.load(account: Self.deviceUDIDAccount)
            .flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    // MARK: - Loading

    func loadIfNeeded() {
        guard !hasLoaded else { return }
        hasLoaded = true
        loadStoredSources()
        Task { await refreshAllSources() }
    }

    func loadStoredSources() {
        pruneCacheIfNeeded()
        if let stored = readStoredSources(), !stored.isEmpty {
            entries = stored.sorted { $0.sortOrder < $1.sortOrder }.map { makeEntry(from: $0) }
        } else {
            entries = []
        }
        migrateLegacySources()
        for index in entries.indices {
            let urlString = entries[index].stored.url
            entries[index].unlockRecord = unlockRecord(for: urlString)
            if let url = URL(string: urlString) {
                if let cached = memoryCache[urlString] {
                    touchMemoryCache(urlString)
                    entries[index].source = cached
                } else if let data = cachedData(for: url) {
                    // Parsing 20k+ entries takes a while: keep it off the main
                    // thread so switching to the sources tab never stalls.
                    if let meta = cachedMetadata(for: url) {
                        entries[index].lastUpdated = meta.fetchedAt
                    }
                    scheduleCachedParse(data: data, url: url, entryID: urlString)
                }
            }
            if entries[index].unlockRecord != nil {
                entries[index].unlockState = .unlocked
            }
        }
    }

    private func scheduleCachedParse(data: Data, url: URL, entryID: String) {
        Task { [weak self] in
            let parsed = try? await Task.detached(priority: .userInitiated) {
                try ESignParser.parse(data: data, sourceURL: url)
            }.value
            guard let self, let parsed else { return }
            self.storeMemoryCache(parsed, for: entryID)
            guard let index = self.entries.firstIndex(where: { $0.id == entryID }) else { return }
            self.entries[index].source = parsed
            self.entries[index].lastUpdated = Date()
        }
    }

    private func makeEntry(from stored: ESignStoredSource) -> Entry {
        Entry(stored: stored)
    }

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
        let stored = entries.map { $0.stored }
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

    // MARK: - Device UDID

    func updateDeviceUDID(_ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        deviceUDID = trimmed
        if trimmed.isEmpty {
            ESignKeychain.delete(account: Self.deviceUDIDAccount)
        } else {
            ESignKeychain.save(Data(trimmed.utf8), account: Self.deviceUDIDAccount)
        }
    }

    // MARK: - Mutations

    @discardableResult
    func addSource(urlString: String, customName: String? = nil) async -> String? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = normalizeURL(trimmed) else {
            return "lc.sources.error.invalidUrl".loc
        }
        if entries.contains(where: { $0.stored.url == url.absoluteString }) {
            return "lc.sources.url_exists".loc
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
        dropMemoryCache(id)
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
        entries[index].visibleCount = Self.initialPageSize
        invalidateSortedCaches()
    }

    func setPriceFilter(_ filter: ESignPriceFilter, for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].priceSelection = filter
        entries[index].visibleCount = Self.initialPageSize
        invalidateSortedCaches()
    }

    /// Per-source sorting. The aggregate screen keeps `sortMode`.
    func setSortMode(_ mode: ESignSortMode, for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].sortMode = mode
        entries[index].visibleCount = Self.initialPageSize
        invalidateSortedCaches()
    }

    func setSortAscending(_ ascending: Bool, for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].sortAscending = ascending
        entries[index].visibleCount = Self.initialPageSize
        invalidateSortedCaches()
    }

    func clearFilters(for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].categorySelection = .all
        entries[index].priceSelection = .all
        entries[index].visibleCount = Self.initialPageSize
    }

    /// Extends the rendered window of one source (infinite scrolling).
    func loadMore(for id: String) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let total = sortedApps(for: entries[index]).count
        guard entries[index].visibleCount < total else { return }
        entries[index].visibleCount = min(entries[index].visibleCount + Self.pageSize, total)
    }

    func resetPagination() {
        for index in entries.indices {
            entries[index].visibleCount = Self.initialPageSize
        }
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

    /// Applies a user defined source order (reference: `SourceSortSheet` saves the
    /// dragged order through `onSave([SavedSource])`).
    func applySourceOrder(_ orderedIDs: [String]) {        guard !orderedIDs.isEmpty else { return }
        var rank: [String: Int] = [:]
        for (index, id) in orderedIDs.enumerated() { rank[id] = index }
        entries.sort { lhs, rhs in
            let l = rank[lhs.id] ?? Int.max
            let r = rank[rhs.id] ?? Int.max
            if l == r { return lhs.displayName < rhs.displayName }
            return l < r
        }
        resortOrder()
        persist()
    }

    func removeSources(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        for id in ids { removeSource(id: id) }
        selectedSourceIDs.subtract(ids)
        if entries.isEmpty { endSourceSelection() }
    }

    // MARK: - Multi selection (reference `CatalogDrawingMultiSelection`)

    func beginSourceSelection(startingWith id: String? = nil) {
        isSelectingSources = true
        if let id { selectedSourceIDs = [id] }
    }

    func endSourceSelection() {
        isSelectingSources = false
        selectedSourceIDs.removeAll()
    }

    func toggleSourceSelection(_ id: String) {
        if selectedSourceIDs.contains(id) {
            selectedSourceIDs.remove(id)
        } else {
            selectedSourceIDs.insert(id)
        }
    }

    func selectAllSources() {
        selectedSourceIDs = Set(entries.map { $0.id })
    }

    /// Newline separated source URLs, for export / sharing.
    func exportSourceText(ids: Set<String>? = nil) -> String {
        entries
            .filter { ids == nil || ids!.contains($0.id) }
            .map { $0.stored.url }
            .joined(separator: "\n")
    }

    func cancelRefreshAll() {
        refreshAllCancelled = true
    }

    func refreshAllSources() async {
        await refreshSources(ids: entries.map { $0.id })
    }

    /// Refreshes the given sources sequentially, publishing progress so the
    /// progress card can show and cancel the batch.
    func refreshSources(ids: [String]) async {
        guard !ids.isEmpty else { return }
        isRefreshingAll = true
        refreshAllCancelled = false
        refreshAllProgress = 0
        lastRefreshFailureCount = 0
        for (index, id) in ids.enumerated() {
            if refreshAllCancelled { break }
            await refreshSource(id: id)
            refreshAllProgress = Double(index + 1) / Double(ids.count)
        }
        lastRefreshFailureCount = entries.filter { $0.error != nil }.count
        isRefreshingAll = false
        refreshAllProgress = 0
        if !refreshAllCancelled {
            notice = lastRefreshFailureCount > 0
                ? "lc.sources.refresh_all_partial".loc
                : "lc.sources.refresh_all_done".loc
        }
    }

    func refreshSource(id: String) async {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        guard let url = entries[index].url else {
            entries[index].error = "lc.sources.error.invalidUrl".loc
            return
        }
        entries[index].isLoading = true
        entries[index].refreshProgress = 0.05
        let option = ESignRequestOption(unlockCode: entries[index].unlockRecord?.code,
                                        deviceIdentifier: deviceUDID)
        do {
            let result = try await ESignLoader.load(url: url, option: option)
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[current].source = result.source
            storeMemoryCache(result.source, for: id)
            invalidateSortedCaches()
            entries[current].error = nil
            entries[current].lastUpdated = Date()
            entries[current].isLoading = false
            entries[current].refreshProgress = nil
            entries[current].needsUnlock = false
            if result.unlocked {
                entries[current].unlockState = .unlocked
                saveUnlockRecord(ESignUnlockRecord(code: entries[current].unlockRecord?.code,
                                                   unlockedAt: Date(), expiresAt: nil),
                                 for: entries[current].stored.url)
            }
            storeCache(result.data, for: url, appCount: result.source.apps.count)
            if !isRefreshingAll {
                // A single source refresh announces itself; the batch has its own
                // "all refreshed" notice.
                notice = "lc.sources.refreshed".loc
            }
        } catch {
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return }
            entries[current].isLoading = false
            entries[current].refreshProgress = nil
            let message = (error as? ESignSourceError)?.errorDescription ?? error.localizedDescription
            entries[current].error = message
            if let sourceError = error as? ESignSourceError {
                switch sourceError {
                case .unlockRequired, .unlockDeviceUDIDRequired, .restoreUnlockFailed:
                    entries[current].unlockState = .idle
                    entries[current].needsUnlock = true
                    entries[current].error = nil
                default:
                    break
                }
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
            entries[index].needsUnlock = false
            entries[index].error = nil
        }
    }

    @discardableResult
    func clearUnlock(urlString: String) -> Bool {
        let account = Self.unlockAccount(for: urlString)
        ESignKeychain.delete(account: account)
        // Reference `SourceUnlockPersistenceStatus`: a delete that did not take must be
        // reported, otherwise the UI claims the unlock is gone while it is still there.
        let cleared = ESignKeychain.load(account: account) == nil
        if cleared, let index = entries.firstIndex(where: { $0.stored.url == urlString }) {
            entries[index].unlockRecord = nil
            entries[index].unlockState = .idle
        } else if !cleared {
            notice = "lc.sources.unlock_cleanup_pending".loc
        }
        return cleared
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
        guard !deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "lc.sources.unlock_device_udid_required".loc
        }

        entries[index].unlockState = .unlocking
        entries[index].refreshProgress = 0.1
        let option = ESignRequestOption(unlockCode: trimmed, deviceIdentifier: deviceUDID)
        do {
            let result = try await ESignLoader.load(url: url, option: option)
            // Reference `SourceUnlockResult{success, message}`: a redemption only
            // counts when the catalog actually exposes downloadable apps.
            guard result.source.hasDownloadableApps else {
                guard let current = entries.firstIndex(where: { $0.id == id }) else { return nil }
                entries[current].refreshProgress = nil
                entries[current].unlockState = .idle
                entries[current].needsUnlock = true
                return "lc.sources.unlock_no_downloads".loc
            }
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return nil }
            entries[current].source = result.source
            storeMemoryCache(result.source, for: id)
            entries[current].error = nil
            entries[current].lastUpdated = Date()
            entries[current].refreshProgress = nil
            entries[current].needsUnlock = false
            saveUnlockRecord(ESignUnlockRecord(code: trimmed, unlockedAt: Date(), expiresAt: nil),
                             for: entries[current].stored.url)
            // Reference `SourceUnlockPersistenceStatus`: the unlock works for this
            // session, but if it could not be stored the user has to redeem again
            // after a restart - say so instead of pretending it was saved.
            if unlockRecord(for: entries[current].stored.url) == nil {
                notice = "lc.sources.unlock_not_remembered".loc
            }
            storeCache(result.data, for: url, appCount: result.source.apps.count)
            return nil
        } catch {
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return nil }
            entries[current].refreshProgress = nil
            let mapped = (error as? ESignSourceError) ?? .unexpected
            entries[current].unlockState = .failed(mapped.errorDescription ?? "")
            return mapped.errorDescription ?? error.localizedDescription
        }
    }

    /// Re-validates the stored UDID against the source (no code needed).
    @discardableResult
    func restoreUnlock(id: String) async -> String? {
        guard let index = entries.firstIndex(where: { $0.id == id }), let url = entries[index].url else {
            return "lc.sources.error.invalidUrl".loc
        }
        guard !deviceUDID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "lc.sources.unlock_device_udid_required".loc
        }
        entries[index].unlockState = .restoring
        entries[index].refreshProgress = 0.1
        let option = ESignRequestOption(unlockCode: entries[index].unlockRecord?.code, deviceIdentifier: deviceUDID)
        do {
            let result = try await ESignLoader.restore(url: url, option: option)
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return nil }
            entries[current].source = result.source
            storeMemoryCache(result.source, for: id)
            entries[current].error = nil
            entries[current].lastUpdated = Date()
            entries[current].refreshProgress = nil
            entries[current].needsUnlock = false
            saveUnlockRecord(ESignUnlockRecord(code: entries[current].unlockRecord?.code,
                                               unlockedAt: Date(), expiresAt: nil),
                             for: entries[current].stored.url)
            storeCache(result.data, for: url, appCount: result.source.apps.count)
            return nil
        } catch {
            guard let current = entries.firstIndex(where: { $0.id == id }) else { return nil }
            entries[current].refreshProgress = nil
            let mapped = (error as? ESignSourceError) ?? .unexpected
            entries[current].unlockState = .failed(mapped.errorDescription ?? "")
            return mapped.errorDescription ?? error.localizedDescription
        }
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
        entries.compactMap { $0.source?.apps }.flatMap { $0 }
    }

    func allAppsFiltered() -> [ESignApp] {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = "\(browseCategory.rawValue)|\(browsePrice.rawValue)|\(query)|\(sortMode.rawValue)|\(sortAscending)|\(entries.count)"
        if let cached = allAppsCache, cached.key == key { return cached.apps }
        // Qualify ids with the owning source URL: the same bundle id / download URL
        // can legitimately appear in several sources, and duplicate ids make
        // SwiftUI drop rows from the aggregate list.
        var pool: [ESignApp] = []
        for entry in entries {
            guard let source = entry.source else { continue }
            let prefix = entry.id
            for app in source.apps {
                var copy = app
                copy.id = "\(prefix)::\(app.id)"
                pool.append(copy)
            }
        }
        let filtered = pool.filter { app in
            if browseCategory != .all && app.category != browseCategory { return false }
            if browsePrice == .free && app.isPaid { return false }
            if browsePrice == .paid && !app.isPaid { return false }
            return app.matches(query: query)
        }
        let sorted = sortMode.sort(filtered, ascending: sortAscending)
        allAppsCache = (key, sorted)
        return sorted
    }

    /// Sorting/filtering 20k+ entries is O(n log n); cache it per entry so
    /// scrolling only extends the visible window.
    func sortedApps(for entry: Entry) -> [ESignApp] {
        let key = "\(entry.categorySelection.rawValue)|\(entry.priceSelection.rawValue)|\(searchQuery)|\(entry.sortMode.rawValue)|\(entry.sortAscending)|\(entry.source?.apps.count ?? 0)"
        if let cached = sortedCache[entry.id], cached.key == key { return cached.apps }
        let sorted = entry.sortMode.sort(filteredApps(for: entry), ascending: entry.sortAscending)
        sortedCache[entry.id] = (key, sorted)
        return sorted
    }

    /// Summing `sizeBytes` over 20k+ entries on every body pass is far too
    /// expensive, so the total is memoised per source snapshot.
    func totalSize(for entry: Entry) -> Int64 {
        guard let source = entry.source else { return 0 }
        let key = "\(source.apps.count)|\(source.apps.first?.id ?? "")"
        if let cached = totalSizeCache[entry.id], cached.key == key { return cached.bytes }
        let bytes = source.apps.reduce(Int64(0)) { $0 + max(0, $1.sizeBytes ?? 0) }
        totalSizeCache[entry.id] = (key, bytes)
        return bytes
    }

    func invalidateSortedCaches() {
        sortedCache.removeAll()
        allAppsCache = nil
        totalSizeCache.removeAll()
    }

    // MARK: - Cache

    /// Disk budget of the catalog cache (reference: `SourceCacheDiskPolicy`).
    /// Without these limits a handful of 11 MB catalogs fill the cache directory.
    /// The entry count also covers the per-catalog metadata sidecar files.
    private static let cacheMaximumEntryCount = 48
    private static let cacheMaximumTotalBytes = 96 * 1024 * 1024
    private static let cacheMaximumEntryBytes = 32 * 1024 * 1024
    private static let cacheMaximumAge: TimeInterval = 14 * 24 * 60 * 60

    /// Sidecar metadata of one cached catalog (reference `SourceCacheEntry` keeps the
    /// same facts next to the payload).
    struct ESignCacheMetadata: Codable, Equatable {
        var fetchedAt: Date
        var requestFingerprint: String
        var appCount: Int
    }

    func cachedData(for url: URL) -> Data? {
        guard let fileURL = cacheFileURL(for: url) else { return nil }
        return try? Data(contentsOf: fileURL)
    }

    func cachedMetadata(for url: URL) -> ESignCacheMetadata? {
        guard let metaURL = cacheMetaURL(for: url), let data = try? Data(contentsOf: metaURL) else { return nil }
        return try? JSONDecoder().decode(ESignCacheMetadata.self, from: data)
    }

    func storeCache(_ data: Data, for url: URL, appCount: Int = 0) {
        guard let fileURL = cacheFileURL(for: url) else { return }
        guard data.count <= Self.cacheMaximumEntryBytes else {
            try? FileManager.default.removeItem(at: fileURL)
            if let metaURL = cacheMetaURL(for: url) { try? FileManager.default.removeItem(at: metaURL) }
            return
        }
        try? data.write(to: fileURL, options: .atomic)
        if let metaURL = cacheMetaURL(for: url) {
            let meta = ESignCacheMetadata(fetchedAt: Date(),
                                          requestFingerprint: "\(data.count)-\(appCount)",
                                          appCount: appCount)
            if let encoded = try? JSONEncoder().encode(meta) {
                try? encoded.write(to: metaURL, options: .atomic)
            }
        }
        pruneCacheIfNeeded()
    }

    /// Drops expired entries first, then the oldest ones until the count and byte
    /// budgets are satisfied again.
    func pruneCacheIfNeeded() {
        guard let directory = cacheDirectoryURL() else { return }
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return }

        struct CacheFile { let url: URL; let date: Date; let size: Int }
        let now = Date()
        var entries: [CacheFile] = files.compactMap { file in
            guard let values = try? file.resourceValues(forKeys: Set(keys)),
                  let date = values.contentModificationDate else { return nil }
            return CacheFile(url: file, date: date, size: values.fileSize ?? 0)
        }

        for entry in entries where now.timeIntervalSince(entry.date) > Self.cacheMaximumAge {
            try? FileManager.default.removeItem(at: entry.url)
        }
        entries.removeAll { now.timeIntervalSince($0.date) > Self.cacheMaximumAge }

        entries.sort { $0.date < $1.date }
        var total = entries.reduce(0) { $0 + $1.size }
        while entries.count > Self.cacheMaximumEntryCount || total > Self.cacheMaximumTotalBytes {
            guard let oldest = entries.first else { break }
            try? FileManager.default.removeItem(at: oldest.url)
            total -= oldest.size
            entries.removeFirst()
        }
    }

    func removeCache(for url: URL) {
        if let fileURL = cacheFileURL(for: url) {
            try? FileManager.default.removeItem(at: fileURL)
        }
        if let metaURL = cacheMetaURL(for: url) {
            try? FileManager.default.removeItem(at: metaURL)
        }
    }

    private func cacheDirectoryURL() -> URL? {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let caches else { return nil }
        let directory = caches.appendingPathComponent(cacheDirectoryName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        return directory
    }

    private func cacheFileURL(for url: URL) -> URL? {
        cacheFileURL(for: url, suffix: "json")
    }

    /// Sidecar metadata (`fetchedAt` / fingerprint / app count), so a cold start can
    /// show when a source was last refreshed without parsing the catalog.
    private func cacheMetaURL(for url: URL) -> URL? {
        cacheFileURL(for: url, suffix: "meta.json")
    }

    private func cacheFileURL(for url: URL, suffix: String) -> URL? {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let caches else { return nil }
        let directory = caches.appendingPathComponent(cacheDirectoryName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent("\(hex).\(suffix)")
    }

    // MARK: - Memory cache (LRU)

    /// Reference `SourcesManager`: memoryCache / memoryCacheLRU /
    /// memoryCacheTotalCost. Evicting an entry never loses data - the catalog still
    /// lives on disk - it only costs a re-parse next time.
    private static let memoryCacheMaximumEntries = 8
    private static let memoryCacheMaximumCost = 200_000

    func storeMemoryCache(_ source: ESignSource, for id: String) {
        memoryCache[id] = source
        memoryCacheOrder.removeAll { $0 == id }
        memoryCacheOrder.append(id)
        trimMemoryCache()
    }

    private func touchMemoryCache(_ id: String) {
        guard memoryCache[id] != nil else { return }
        memoryCacheOrder.removeAll { $0 == id }
        memoryCacheOrder.append(id)
    }

    private func trimMemoryCache() {
        var total = memoryCache.values.reduce(0) { $0 + $1.apps.count }
        while (memoryCache.count > Self.memoryCacheMaximumEntries || total > Self.memoryCacheMaximumCost),
              let oldest = memoryCacheOrder.first {
            memoryCacheOrder.removeFirst()
            if let removed = memoryCache.removeValue(forKey: oldest) {
                total -= removed.apps.count
            }
        }
    }

    private func dropMemoryCache(_ id: String) {
        memoryCache.removeValue(forKey: id)
        memoryCacheOrder.removeAll { $0 == id }
    }
}
